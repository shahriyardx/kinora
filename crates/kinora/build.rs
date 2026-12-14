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
        .map(|f| {
            // Compare the file name, not the path: Windows paths use `\`.
            let name = std::path::Path::new(&f).file_name().and_then(|n| n.to_str());
            QmlFile::from(f.as_str()).singleton(matches!(name, Some("Theme.qml" | "Config.qml")))
        });
    // kinora.png: the tray icon where the desktop has no "kinora" icon theme entry.
    let resources = [files("qml/icons", "svg"), vec!["qml/icons/kinora.png".into()], files("fonts", "ttf")].concat();
    CxxQtBuilder::new_qml_module(QmlModule::new("app.kinora").qml_files(qml))
        .qt_module("Quick")
        .qt_module("OpenGL")
        .qt_module("Network")
        .qt_module("Widgets")
        .files([
            "src/bridge/compress.rs",
            "src/bridge/discover.rs",
            "src/bridge/library.rs",
            "src/bridge/player.rs",
            "src/bridge/settings.rs",
            "src/bridge/share.rs",
            "src/bridge/streams.rs",
            "src/bridge/subtitles.rs",
            "src/bridge/torrents.rs",
            "src/bridge/native.rs",
        ])
        .cpp_files(["cpp/mpvitem.h", "cpp/mpvitem.cpp", "cpp/thumbs.h", "cpp/thumbs.cpp", "cpp/tray.h", "cpp/tray.cpp"])
        .qrc_resources(resources)
        .build();
    for d in ["qml", "qml/components", "qml/icons", "fonts"] {
        println!("cargo::rerun-if-changed={d}");
    }
}
