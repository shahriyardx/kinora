mod bridge {
    pub mod native;
    pub mod player;
    pub mod settings;
    pub mod thumbs;
}
mod platform {
    pub mod single_instance;
}

use bridge::native::ffi;
use cxx_qt_lib::{QGuiApplication, QQmlApplicationEngine, QUrl};

fn main() {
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
    platform::single_instance::listen(|targets| {
        if let Some(t) = bridge::player::THREAD.get() {
            let _ = t.queue(move |p| p.open_targets(targets));
        }
    });

    ffi::kinora_init_graphics();
    let mut app = QGuiApplication::new();
    ffi::kinora_fix_locale();
    let mut engine = QQmlApplicationEngine::new();
    if let Some(mut engine) = engine.as_mut() {
        ffi::kinora_register_thumbs(engine.as_mut());
        engine.load(&QUrl::from("qrc:/qt/qml/app/kinora/qml/Main.qml"));
    }
    let code = app.as_mut().map(|a| a.exec()).unwrap_or(1);
    // Exit without running destructors: mpv must not be torn down while the
    // render thread may still hold its render context.
    std::process::exit(code);
}
