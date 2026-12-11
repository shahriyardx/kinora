//! Downloads from paired devices: a whole film or series (its files on other devices), one title at
//! a time, into the download folders (Settings → Library), then into the library, so it plays
//! when that device is off. An unfinished file stays as "<name>.part" and is continued next time.
use super::{queue, svc};
use kinora_core::library::models::{Item, Kind, MatchStatus, Title};
use kinora_core::share::download::{self, Target};
use kinora_core::share::export::{WireItem, WireTitle};
use kinora_core::share::merge;
use serde::Serialize;
use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

/// A title being downloaded, as QML sees it (`Share.downloads`).
#[derive(Clone, Serialize)]
struct Status {
    /// The title's id in the library (what QML knows it by).
    title: String,
    name: String,
    /// "queued", "downloading" or "failed".
    state: &'static str,
    /// 0–1 over all its files.
    progress: f64,
    error: String,
}

struct Job {
    status: Status,
    task: Option<tokio::task::AbortHandle>,
    /// The file being written, removed when the download is cancelled.
    part: Option<PathBuf>,
}

static JOBS: Mutex<Vec<Job>> = Mutex::new(Vec::new());
/// One title at a time: the files share one network, and the first one finishes sooner.
static TURN: LazyLock<tokio::sync::Semaphore> = LazyLock::new(|| tokio::sync::Semaphore::new(1));

/// `Share.downloads` again (any thread).
fn publish() {
    let list: Vec<Status> = JOBS.lock().unwrap().iter().map(|j| j.status.clone()).collect();
    let json = serde_json::to_string(&list).unwrap_or_default();
    queue(move |s| s.set_downloads(cxx_qt_lib::QString::from(&json)));
}

fn update(title: &str, f: impl FnOnce(&mut Job)) {
    if let Some(j) = JOBS.lock().unwrap().iter_mut().find(|j| j.status.title == title) {
        f(j);
    }
}

/// Downloads `paths` ("kinora://<device>/<item>") of title `title` into `folder`, or into the
/// download folder for its kind when there is none. A title already downloading is left as it is;
/// a failed one starts again (continuing its files).
pub fn start(title: String, name: String, paths: Vec<String>, folder: Option<PathBuf>) {
    {
        let mut jobs = JOBS.lock().unwrap();
        if let Some(i) = jobs.iter().position(|j| j.status.title == title) {
            if jobs[i].status.state != "failed" {
                return;
            }
            jobs.remove(i);
        }
        let status = Status { title: title.clone(), name, state: "queued", progress: 0.0, error: String::new() };
        jobs.push(Job { status, task: None, part: None });
    }
    let id = title.clone();
    let task = crate::RT.spawn(async move {
        let _turn = TURN.acquire().await;
        update(&id, |j| j.status.state = "downloading");
        publish();
        match run(&id, &paths, folder.as_deref()).await {
            Ok(()) => JOBS.lock().unwrap().retain(|j| j.status.title != id),
            Err(e) => update(&id, |j| {
                j.status.state = "failed";
                j.status.error = e;
            }),
        }
        publish();
    });
    update(&title, |j| j.task = Some(task.abort_handle()));
    publish();
}

/// Stops the download of `title` (its finished files stay) and removes its unfinished file.
pub fn cancel(title: &str) {
    let job = {
        let mut jobs = JOBS.lock().unwrap();
        jobs.iter().position(|j| j.status.title == title).map(|i| jobs.remove(i))
    };
    if let Some(j) = job {
        if let Some(t) = j.task {
            t.abort();
        }
        if let Some(p) = j.part {
            let _ = std::fs::remove_file(p);
        }
    }
    publish();
}

/// The title and item of "kinora://<device>/<item>" in that device's cached library.
fn find(path: &str) -> Option<(String, WireTitle, WireItem)> {
    let (peer, item) = merge::parse_remote(path)?;
    let remote = svc()?.remote.lock().unwrap();
    let lib = remote.get(peer)?;
    lib.titles.iter().find_map(|t| {
        let i = t.items.iter().find(|i| i.id == item)?;
        Some((peer.to_string(), t.clone(), i.clone()))
    })
}

/// The folder downloaded films (or series) go to: Settings → Library, else the default.
pub fn folder(series: bool) -> PathBuf {
    let s = crate::bridge::settings::settings();
    let set = if series { s.download_series } else { s.download_movies };
    if set.trim().is_empty() { download::default_folder(series) } else { PathBuf::from(set) }
}

async fn run(title: &str, paths: &[String], into: Option<&Path>) -> Result<(), String> {
    let n = paths.len().max(1) as f64;
    for (k, path) in paths.iter().enumerate() {
        let Some((peer, t, i)) = find(path) else {
            return Err("This title is no longer on the other device.".into());
        };
        let device = svc().and_then(|s| s.peer(&peer)).map_or_else(|| "The other device".into(), |p| p.name);
        let Some(c) = svc().and_then(|s| s.client(&peer)) else {
            return Err(format!("{device} is off."));
        };
        let base = into.map_or_else(|| folder(t.kind == Kind::Series), Path::to_path_buf);
        let target = Target { kind: t.kind, name: &t.name, year: t.year, season: i.season, episode: i.episode, file: &i.file };
        let dest = download::path(&base, &target);
        if !dest.exists() {
            let dir = dest.parent().unwrap_or(&base).to_path_buf();
            std::fs::create_dir_all(&dir).map_err(|e| format!("Could not make the folder {}: {e}", dir.display()))?;
            let part = PathBuf::from(format!("{}.part", dest.display()));
            update(title, |j| j.part = Some(part));
            let mut shown = Instant::now();
            let result = c
                .download(&i.id, None, &dest, |done, total| {
                    if let Some(total) = total.filter(|t| *t > 0) {
                        let p = (k as f64 + done as f64 / total as f64) / n;
                        update(title, |j| j.status.progress = p);
                        if shown.elapsed() > Duration::from_millis(500) {
                            shown = Instant::now();
                            publish();
                        }
                    }
                })
                .await;
            update(title, |j| j.part = None);
            result.map_err(|e| match e {
                kinora_core::Error::Offline => format!("{device} is off or left the network. Download again to continue."),
                e => e.to_string(),
            })?;
            // Subtitles next to the video keep their names, so they are found with it.
            for (n, sub) in i.subs.iter().enumerate() {
                let Some(name) = download::subtitle_name(sub) else { continue };
                let file = dir.join(name);
                if !file.exists()
                    && let Err(e) = c.download(&i.id, Some(n), &file, |_, _| {}).await
                {
                    eprintln!("kinora: subtitle {sub}: {e}");
                }
            }
        }
        crate::bridge::library::add_downloaded_later(local_title(&peer, &t), local_item(&peer, &i, &dest));
        update(title, |j| j.status.progress = (k + 1) as f64 / n);
        publish();
    }
    Ok(())
}

/// A picture of the other device's cached library ("../share/peers/<id>/images/<name>"), copied
/// into this library's images; its name there, or None.
fn keep_image(peer: &str, name: &Option<String>) -> Option<String> {
    let name = name.as_deref()?;
    let plain = name.rsplit_once("/images/").map_or(name, |(_, f)| f);
    if !kinora_core::share::client::safe_image_name(plain) {
        return None;
    }
    let to = kinora_core::paths::images_dir().join(plain);
    if !to.exists() {
        std::fs::copy(super::peer_dir(peer).join("images").join(plain), &to).ok()?;
    }
    Some(plain.to_string())
}

fn local_title(peer: &str, t: &WireTitle) -> Title {
    Title {
        status: if t.tmdb_id.is_some() { MatchStatus::Matched } else { MatchStatus::Pending },
        tmdb_id: t.tmdb_id,
        overview: t.overview.clone(),
        rating: t.rating,
        genres: t.genres.clone(),
        cast: t.cast.clone(),
        poster_file: keep_image(peer, &t.poster_file),
        backdrop_file: keep_image(peer, &t.backdrop_file),
        ..Title::new(t.kind, t.name.clone(), t.year, vec![])
    }
}

fn local_item(peer: &str, i: &WireItem, dest: &Path) -> Item {
    Item {
        path: dest.to_string_lossy().into(),
        season: i.season,
        episode: i.episode,
        name: i.name.clone(),
        overview: i.overview.clone(),
        still_file: keep_image(peer, &i.still_file),
        position: i.position,
        duration: i.duration,
        last_played: i.last_played,
        watched: i.watched,
    }
}
