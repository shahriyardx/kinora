// Release builds are a GUI app on Windows: no console window next to Kinora.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod bridge {
    pub mod discover;
    pub mod library;
    pub mod native;
    pub mod player;
    pub mod settings;
    pub mod share;
    pub mod streams;
    pub mod subtitles;
    pub mod thumbs;
    pub mod torrents;
}
#[cfg(test)]
mod theme_contrast;
mod platform {
    pub mod autostart;
    pub mod keep_awake;
    pub mod media_keys;
    #[cfg(target_os = "macos")]
    pub mod macos;
    pub mod single_instance;
}

use bridge::native::ffi;
use cxx_qt_lib::{QQmlApplicationEngine, QUrl};
use std::sync::LazyLock;

/// The one tokio runtime for network and disk work; results go back to Qt with `CxxQtThread::queue`.
pub static RT: LazyLock<tokio::runtime::Runtime> = LazyLock::new(|| {
    tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build().expect("tokio runtime")
});

/// SIGTERM and Ctrl+C quit through Qt, so QML's aboutToQuit saves progress and stops the torrent helper.
fn quit_on_signals() {
    #[cfg(unix)]
    RT.spawn(async {
        use tokio::signal::unix::{SignalKind, signal};
        let (Ok(mut term), Ok(mut int)) = (signal(SignalKind::terminate()), signal(SignalKind::interrupt())) else { return };
        tokio::select! {
            _ = term.recv() => {}
            _ = int.recv() => {}
        }
        ffi::kinora_quit();
    });
}

fn main() {
    // glibc gives each new thread its own memory pool and keeps freed memory in it. mpv starts a
    // reading thread per video, and each pool kept that video's 200 MB read-ahead cache, so memory
    // grew by about that much per title. Two pools are plenty here. Must run before any thread starts.
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    {
        unsafe extern "C" {
            fn mallopt(param: i32, value: i32) -> i32;
        }
        const M_ARENA_MAX: i32 = -8;
        // SAFETY: plain glibc call, made before other threads exist.
        unsafe { mallopt(M_ARENA_MAX, 2) };
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.iter().any(|a| a == "--version") {
        println!("Kinora {}", env!("CARGO_PKG_VERSION"));
        return;
    }
    // Files and links for this launch; absolute so a running instance can open them.
    let targets: Vec<String> = args
        .iter()
        .filter(|a| !a.starts_with('-'))
        .map(|a| bridge::player::normalize_target(a))
        .collect();
    if platform::single_instance::hand_off(&targets) {
        return;
    }
    platform::single_instance::listen(bridge::library::open_later);
    #[cfg(target_os = "macos")]
    if let Err(error) = platform::macos::migrate() {
        eprintln!("Kinora could not import your Mac library: {error}");
        std::process::exit(1);
    }

    ffi::kinora_init_graphics();
    // `--background` (start at login) opens no window, but only while sharing is on: without it
    // there would be nothing to do and no tray icon to reach Kinora.
    let background = bridge::share::options().enabled;
    let qt_args: Vec<String> = std::env::args_os()
        .map(|a| a.to_string_lossy().into_owned())
        .filter(|a| background || a != "--background")
        .collect();
    ffi::kinora_create_app(&qt_args);
    ffi::kinora_fix_locale();
    #[cfg(target_os = "macos")]
    ffi::kinora_install_file_open_handler();
    quit_on_signals();
    let mut engine = QQmlApplicationEngine::new();
    if let Some(mut engine) = engine.as_mut() {
        ffi::kinora_register_thumbs(engine.as_mut());
        engine.load(&QUrl::from("qrc:/qt/qml/app/kinora/qml/Main.qml"));
    }
    let code = ffi::kinora_exec();
    // End the process here, without destructors or C/C++ exit handlers: mpv and Qt's render thread
    // are still running, and tearing either down (or Qt's global objects) can wait on the other.
    // Everything that must be kept was saved in aboutToQuit (Player.shutdown, Library, settings).
    unsafe extern "C" {
        fn _exit(code: i32) -> !;
    }
    // SAFETY: plain libc/CRT call; nothing runs after it.
    unsafe { _exit(code) }
}
