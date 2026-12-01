//! Small C++ helpers that have no Rust equivalent.
#[cxx::bridge]
pub mod ffi {
    unsafe extern "C++" {
        include!("kinora/cpp/mpvitem.h");
        fn kinora_init_graphics();
        fn kinora_fix_locale();
    }
}
