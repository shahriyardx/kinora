//! Small C++ helpers that have no Rust equivalent.
#[cxx::bridge]
pub mod ffi {
    unsafe extern "C++" {
        include!("kinora/cpp/mpvitem.h");
        include!("kinora/cpp/thumbs.h");
        include!("cxx-qt-lib/qqmlapplicationengine.h");
        type QQmlApplicationEngine = cxx_qt_lib::QQmlApplicationEngine;

        fn kinora_init_graphics();
        fn kinora_fix_locale();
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
    }
}
