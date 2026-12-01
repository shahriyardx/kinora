mod bridge {
    pub mod native;
    pub mod player;
}

use cxx_qt_lib::{QGuiApplication, QQmlApplicationEngine, QUrl};

fn main() {
    bridge::native::ffi::kinora_init_graphics();
    let mut app = QGuiApplication::new();
    bridge::native::ffi::kinora_fix_locale();
    let mut engine = QQmlApplicationEngine::new();
    if let Some(engine) = engine.as_mut() {
        engine.load(&QUrl::from("qrc:/qt/qml/app/kinora/qml/Main.qml"));
    }
    let code = app.as_mut().map(|a| a.exec()).unwrap_or(1);
    // Exit without running destructors: mpv must not be torn down while the
    // render thread may still hold its render context.
    std::process::exit(code);
}
