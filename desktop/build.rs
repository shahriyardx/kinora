use cxx_qt_build::{CxxQtBuilder, QmlFile, QmlModule};

fn files(dir: &str, ext: &str) -> Vec<String> {
    let mut v: Vec<String> = std::fs::read_dir(dir)
        .unwrap()
        .filter_map(|e| {
            let p = e.ok()?.path();
            (p.extension()? == ext).then(|| p.to_string_lossy().into_owned())
        })
        .collect();
    v.sort();
    v
}

fn main() {
    let qml = [files("qml", "qml"), files("qml/components", "qml")]
        .concat()
        .into_iter()
        .map(|f| QmlFile::from(f.as_str()).singleton(f.ends_with("/Theme.qml") || f.ends_with("/Config.qml")));
    let resources = [files("qml/icons", "svg"), files("fonts", "ttf")].concat();
    CxxQtBuilder::new_qml_module(QmlModule::new("app.kinora").qml_files(qml))
        .qt_module("Quick")
        .qt_module("OpenGL")
        .qt_module("Network")
        .files([
            "src/bridge/discover.rs",
            "src/bridge/library.rs",
            "src/bridge/player.rs",
            "src/bridge/settings.rs",
            "src/bridge/streams.rs",
            "src/bridge/subtitles.rs",
            "src/bridge/torrents.rs",
            "src/bridge/native.rs",
        ])
        .cpp_files(["cpp/mpvitem.h", "cpp/mpvitem.cpp", "cpp/thumbs.h", "cpp/thumbs.cpp"])
        .qrc_resources(resources)
        .build();
    for d in ["qml", "qml/components", "qml/icons", "fonts"] {
        println!("cargo::rerun-if-changed={d}");
    }
}
