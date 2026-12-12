//! Small C++ helpers that have no Rust equivalent.
#[cxx::bridge]

pub mod ffi {
    #[cfg(target_os = "macos")]
    extern "Rust" {
        fn kinora_open_from_finder(target: &str);
    }
    // The tray menu's Open Kinora and Sharing items.
    extern "Rust" {
        fn kinora_tray_open();
        fn kinora_tray_sharing(on: bool);
    }
    unsafe extern "C++" {
        include!("kinora/cpp/mpvitem.h");
        include!("kinora/cpp/thumbs.h");
        include!("kinora/cpp/tray.h");
        include!("cxx-qt-lib/qqmlapplicationengine.h");
        type QQmlApplicationEngine = cxx_qt_lib::QQmlApplicationEngine;

        fn kinora_init_graphics();
        fn kinora_fix_locale();
        #[cfg(target_os = "macos")]
        fn kinora_install_file_open_handler();
        /// Asks Qt to quit (any thread).
        fn kinora_quit();
        /// Native handle (HWND) of the main window, 0 when there is none yet.
        #[cfg(windows)]
        fn kinora_window_id() -> u64;
        /// Serves the newest scrub preview as `image://thumbs/<anything>`.
        fn kinora_register_thumbs(engine: Pin<&mut QQmlApplicationEngine>);
        /// Stores a BGR0 frame as the current preview. Callable from any thread.
        fn kinora_set_thumb(w: i32, h: i32, stride: i32, data: &[u8]);
        fn kinora_clear_thumb();
        /// Creates the QApplication (Qt Widgets, for the tray) from these arguments.
        fn kinora_create_app(args: &Vec<String>);
        fn kinora_exec() -> i32;
        fn kinora_tray_available() -> bool;
        /// Shows the tray icon while sharing is on; `watching` is "<device> is watching <title>" or "".
        fn kinora_tray_update(sharing: bool, watching: &str);
        /// Moves a file to the system Trash (the Recycle Bin on Windows); false if it could not.
        fn kinora_move_to_trash(path: &str) -> bool;
    }
}

#[cfg(target_os = "macos")]
fn kinora_open_from_finder(target: &str) {
    crate::bridge::library::open_later(vec![target.to_owned()]);
}

fn kinora_tray_open() {
    crate::bridge::library::open_later(vec![]);
}

fn kinora_tray_sharing(on: bool) {
    crate::bridge::share::set_enabled_later(on);
    if !on {
        // Without sharing there is no tray icon: bring the window back.
        crate::bridge::library::open_later(vec![]);
    }
}
