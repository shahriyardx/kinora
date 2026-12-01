use cxx_qt_build::{CxxQtBuilder, QmlModule};

fn main() {
    let qml: Vec<String> = std::fs::read_dir("qml")
        .unwrap()
        .chain(std::fs::read_dir("qml/components").unwrap())
        .filter_map(|e| {
            let p = e.ok()?.path();
            (p.extension()? == "qml").then(|| p.to_string_lossy().into_owned())
        })
        .collect();
    CxxQtBuilder::new_qml_module(QmlModule::new("app.kinora").qml_files(qml))
        .qt_module("Quick")
        .qt_module("OpenGL")
        .qt_module("Network")
        .files(["src/bridge/player.rs", "src/bridge/native.rs"])
        .cpp_files(["cpp/mpvitem.h", "cpp/mpvitem.cpp"])
        .build();
    println!("cargo::rerun-if-changed=qml");
    println!("cargo::rerun-if-changed=qml/components");
}
