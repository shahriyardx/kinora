//! Compress for QML (the `Compress` singleton, on kinora_core::compress): a smaller copy of a video
//! on this computer, one file at a time. When it is done the library plays the copy; the original
//! stays until the user moves it to the Trash.
use core::pin::Pin;
use cxx_qt::{CxxQtThread, Threading};
use cxx_qt_lib::QString;
use kinora_core::compress::{self, Info, Level};
use serde::Serialize;
use serde_json::json;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Instant;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// ffmpeg is here: Compress is offered.
        #[qproperty(bool, available)]
        /// The graphics card encoder that works here ("" none, or not known yet).
        #[qproperty(QString, hardware)]
        /// JSON list of compress jobs: path, name, output, state ("queued", "running", "done",
        /// "failed"), progress 0–1, bytes (of the copy so far), size (of the original), eta (s), error.
        #[qproperty(QString, jobs)]
        type Compress = super::CompressRust;

        /// JSON about `path`: size, duration, codec, width, height, worthIt, estimates and
        /// hardwareEstimates ({smallest, balanced, best} in bytes), or {error}.
        #[qinvokable]
        fn info(self: Pin<&mut Compress>, path: &QString) -> QString;
        /// Starts (or queues) a copy of `path`; `level` is "smallest", "balanced" or "best".
        #[qinvokable]
        fn start(self: Pin<&mut Compress>, path: &QString, name: &QString, level: &QString, hardware: bool);
        /// Stops a running or waiting copy and deletes what it wrote.
        #[qinvokable]
        fn stop(self: Pin<&mut Compress>, path: &QString);
        /// Forgets a finished or failed job (Keep Both, or closing the message).
        #[qinvokable]
        fn dismiss(self: Pin<&mut Compress>, path: &QString);
        /// Moves the original of a finished job to the Trash. "" or why not.
        #[qinvokable]
        #[cxx_name = "trashOriginal"]
        fn trash_original(self: Pin<&mut Compress>, path: &QString) -> QString;
    }

    impl cxx_qt::Threading for Compress {}
    impl cxx_qt::Initialize for Compress {}
}

#[derive(Default)]
pub struct CompressRust {
    available: bool,
    hardware: QString,
    jobs: QString,
}

#[derive(Clone, Serialize)]
struct Job {
    path: String,
    name: String,
    output: String,
    state: &'static str,
    progress: f64,
    bytes: u64,
    size: u64,
    eta: f64,
    error: String,
    #[serde(skip)]
    stop: Arc<AtomicBool>,
}

static THREAD: OnceLock<CxxQtThread<qobject::Compress>> = OnceLock::new();
static JOBS: Mutex<Vec<Job>> = Mutex::new(Vec::new());
/// One copy at a time: each one uses every processor core already.
static TURN: Mutex<()> = Mutex::new(());
static FFMPEG: OnceLock<Option<PathBuf>> = OnceLock::new();
/// The graphics card encoder, once known (it takes a second or two to find out).
static HARDWARE: OnceLock<Option<&'static str>> = OnceLock::new();

fn ffmpeg() -> Option<&'static Path> {
    FFMPEG.get_or_init(compress::find_ffmpeg).as_deref()
}

/// `Compress.jobs` again (any thread).
fn publish() {
    let json = serde_json::to_string(&*JOBS.lock().unwrap()).unwrap_or_default();
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |q| q.set_jobs(QString::from(&json)));
    }
}

fn update(path: &str, f: impl FnOnce(&mut Job)) {
    if let Some(j) = JOBS.lock().unwrap().iter_mut().find(|j| j.path == path) {
        f(j);
    }
    publish();
}

impl cxx_qt::Initialize for qobject::Compress {
    fn initialize(mut self: Pin<&mut Self>) {
        let _ = THREAD.set(self.qt_thread());
        self.as_mut().set_available(ffmpeg().is_some());
        self.set_jobs(QString::from("[]"));
    }
}

fn sizes(info: &Info, hardware: bool) -> serde_json::Value {
    let [s, b, q] = Level::ALL.map(|l| info.estimate(l, hardware));
    json!({ "smallest": s, "balanced": b, "best": q })
}

impl qobject::Compress {
    pub fn info(self: Pin<&mut Self>, path: &QString) -> QString {
        let Some(ffmpeg) = ffmpeg() else {
            return QString::from(&json!({ "error": "Compress is not installed." }).to_string());
        };
        // The graphics card check runs once, in the background; the window shows its switch after.
        if HARDWARE.get().is_none() {
            let thread = self.qt_thread();
            std::thread::spawn(move || {
                let found = *HARDWARE.get_or_init(|| compress::detect_hardware(ffmpeg));
                let _ = thread.queue(move |q| q.set_hardware(QString::from(found.unwrap_or(""))));
            });
        }
        let out = match compress::probe(ffmpeg, Path::new(&path.to_string())) {
            Ok(i) => json!({
                "size": i.size, "duration": i.duration, "codec": i.codec, "width": i.width, "height": i.height,
                "worthIt": i.worth_it(), "estimates": sizes(&i, false), "hardwareEstimates": sizes(&i, true),
            }),
            Err(e) => json!({ "error": e.to_string() }),
        };
        QString::from(&out.to_string())
    }

    pub fn start(self: Pin<&mut Self>, path: &QString, name: &QString, level: &QString, hardware: bool) {
        let (path, level) = (path.to_string(), Level::parse(&level.to_string()));
        let Some(ffmpeg) = ffmpeg() else { return };
        let stop = Arc::new(AtomicBool::new(false));
        {
            let mut jobs = JOBS.lock().unwrap();
            if jobs.iter().any(|j| j.path == path && matches!(j.state, "queued" | "running")) {
                return;
            }
            jobs.retain(|j| j.path != path);
            let size = std::fs::metadata(&path).map_or(0, |m| m.len());
            jobs.push(Job {
                path: path.clone(),
                name: name.to_string(),
                output: String::new(),
                state: "queued",
                progress: 0.0,
                bytes: 0,
                size,
                eta: 0.0,
                error: String::new(),
                stop: stop.clone(),
            });
        }
        publish();
        let encoder = if hardware { HARDWARE.get().copied().flatten() } else { None };
        std::thread::spawn(move || {
            let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
            if stop.load(Ordering::Relaxed) {
                return;
            }
            match run(ffmpeg, &path, level, encoder, &stop) {
                Ok(output) => {
                    let out = output.to_string_lossy().into_owned();
                    let bytes = std::fs::metadata(&output).map_or(0, |m| m.len());
                    crate::bridge::library::replace_path_later(path.clone(), out.clone());
                    update(&path, |j| {
                        (j.state, j.progress, j.bytes, j.eta, j.output) = ("done", 1.0, bytes, 0.0, out);
                    });
                }
                Err(_) if stop.load(Ordering::Relaxed) => {}
                Err(e) => update(&path, |j| (j.state, j.error) = ("failed", e.to_string())),
            }
        });
    }

    pub fn stop(self: Pin<&mut Self>, path: &QString) {
        let path = path.to_string();
        let mut jobs = JOBS.lock().unwrap();
        if let Some(j) = jobs.iter().find(|j| j.path == path) {
            j.stop.store(true, Ordering::Relaxed); // the worker deletes its .part
        }
        jobs.retain(|j| j.path != path || j.state == "done");
        drop(jobs);
        publish();
    }

    pub fn dismiss(self: Pin<&mut Self>, path: &QString) {
        let path = path.to_string();
        JOBS.lock().unwrap().retain(|j| j.path != path || matches!(j.state, "queued" | "running"));
        publish();
    }

    pub fn trash_original(self: Pin<&mut Self>, path: &QString) -> QString {
        let p = path.to_string();
        if Path::new(&p).exists() && !crate::bridge::native::ffi::kinora_move_to_trash(&p) {
            return QString::from("Could not move the original to the Trash.");
        }
        self.dismiss(path);
        QString::default()
    }
}

/// Makes the copy of `path`: "….mkv.part" while it runs, renamed when it is complete.
fn run(ffmpeg: &Path, path: &str, level: Level, encoder: Option<&str>, stop: &Arc<AtomicBool>) -> kinora_core::Result<PathBuf> {
    let input = Path::new(path);
    let info = compress::probe(ffmpeg, input)?;
    let output = compress::output_path(input);
    let part = compress::part_path(&output);
    update(path, |j| (j.state, j.output) = ("running", output.to_string_lossy().into_owned()));
    let started = Instant::now();
    let result = compress::run(ffmpeg, &compress::args(input, &part, &info, level, encoder), info.duration, stop, |p, bytes| {
        let elapsed = started.elapsed().as_secs_f64();
        let eta = if p > 0.01 { elapsed * (1.0 - p) / p } else { 0.0 };
        update(path, |j| (j.progress, j.bytes, j.eta) = (p, bytes, eta));
    });
    if let Err(e) = result {
        let _ = std::fs::remove_file(&part);
        return Err(e);
    }
    // A file of that name that appeared while it ran is never replaced: the copy takes a free name.
    let output = if output.exists() { compress::output_path(input) } else { output };
    std::fs::rename(&part, &output)?;
    Ok(output)
}
