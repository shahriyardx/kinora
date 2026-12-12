//! Downloads from paired devices: a whole film or series (its files on other devices), one title at
//! a time, into the download folders (Settings → Library), then into the library, so it plays
//! when that device is off. An unfinished file stays as "<name>.part": pausing, a stop or a retry
//! continues it; cancelling removes it.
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
    /// The title's id in the library when the download started. It can change (the first finished
    /// file makes a local title), so QML also finds the title by `paths`.
    title: String,
    name: String,
    /// The "kinora://<device>/<item>" files it downloads.
    paths: Vec<String>,
    /// "queued", "downloading", "paused" or "failed".
    state: &'static str,
    /// 0–1 over all its files.
    progress: f64,
    /// The file being downloaded (1-based) of `count`, and its "S01E03" ("" for a film).
    index: usize,
    count: usize,
    code: String,
    /// Bytes per second and seconds left of the file being downloaded (0 when unknown).
    speed: f64,
    eta: f64,
    device: String,
    error: String,
}

struct Job {
    status: Status,
    folder: Option<PathBuf>,
    task: Option<tokio::task::AbortHandle>,
    /// The file being written: removed when the download is cancelled.
    part: Option<PathBuf>,
    /// Stopped because this device was off or left: starts again when it is back.
    waits_for: Option<String>,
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
/// download folder for its kind when there is none. A title already in the list is left as it is.
pub fn start(title: String, name: String, paths: Vec<String>, folder: Option<PathBuf>) {
    // Known before it starts, so a waiting row shows where it comes from too.
    let device = paths.first().and_then(|p| merge::parse_remote(p)).and_then(|(peer, _)| svc()?.peer(peer)).map(|p| p.name).unwrap_or_default();
    {
        let mut jobs = JOBS.lock().unwrap();
        if jobs.iter().any(|j| j.status.title == title) {
            return;
        }
        let count = paths.len();
        let status = Status {
            title: title.clone(),
            name,
            paths,
            state: "queued",
            progress: 0.0,
            index: 1,
            count,
            code: String::new(),
            speed: 0.0,
            eta: 0.0,
            device,
            error: String::new(),
        };
        jobs.push(Job { status, folder, task: None, part: None, waits_for: None });
    }
    spawn(&title);
}

/// Runs (again) the job of `title`: it waits for its turn, then downloads what is not there yet.
fn spawn(title: &str) {
    let id = title.to_string();
    let Some((paths, folder)) = JOBS.lock().unwrap().iter().find(|j| j.status.title == id).map(|j| (j.status.paths.clone(), j.folder.clone())) else {
        return;
    };
    update(&id, |j| {
        if let Some(t) = j.task.take() {
            t.abort(); // never two runs of one download
        }
        j.status.state = "queued";
        j.status.error.clear();
        j.waits_for = None;
    });
    let task = crate::RT.spawn(async move {
        let _turn = TURN.acquire().await;
        update(&id, |j| j.status.state = "downloading");
        publish();
        match run(&id, &paths, folder.as_deref()).await {
            Ok(()) => JOBS.lock().unwrap().retain(|j| j.status.title != id),
            Err((e, waits_for)) => update(&id, |j| {
                j.status.state = "failed";
                j.status.error = e;
                j.status.speed = 0.0;
                j.waits_for = waits_for;
            }),
        }
        publish();
    });
    update(title, |j| j.task = Some(task.abort_handle()));
    publish();
}

/// Stops the download of `title`, keeping what it has, until `resume`.
pub fn pause(title: &str) {
    update(title, |j| {
        if let Some(t) = j.task.take() {
            t.abort();
        }
        j.status.state = "paused";
        j.status.speed = 0.0;
        j.waits_for = None;
    });
    publish();
}

/// Continues a paused or stopped download.
pub fn resume(title: &str) {
    spawn(title);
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

/// Paired device `peer` can be reached again: downloads it stopped start again.
pub fn came_online(peer: &str) {
    let waiting: Vec<String> = JOBS.lock().unwrap().iter().filter(|j| j.status.state == "failed" && j.waits_for.as_deref() == Some(peer)).map(|j| j.status.title.clone()).collect();
    for t in waiting {
        spawn(&t);
    }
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

/// Why `run` stopped, and the device to wait for when it was off or left.
type Stop = (String, Option<String>);

async fn run(title: &str, paths: &[String], into: Option<&Path>) -> Result<(), Stop> {
    let n = paths.len().max(1) as f64;
    for (k, path) in paths.iter().enumerate() {
        let Some((peer, t, i)) = find(path) else {
            return Err(("This title is no longer on the other device.".into(), None));
        };
        let device = svc().and_then(|s| s.peer(&peer)).map_or_else(|| "The other device".into(), |p| p.name);
        let code = i.season.zip(i.episode).map(|(s, e)| format!("S{s:02}E{e:02}")).unwrap_or_default();
        update(title, |j| {
            j.status.index = k + 1;
            j.status.code = code;
            j.status.device = device.clone();
        });
        let Some(c) = svc().and_then(|s| s.client(&peer)) else {
            return Err((format!("{device} is off. The download continues when it is back."), Some(peer)));
        };
        let base = into.map_or_else(|| folder(t.kind == Kind::Series), Path::to_path_buf);
        let target = Target { kind: t.kind, name: &t.name, year: t.year, season: i.season, episode: i.episode, file: &i.file };
        let dest = download::path(&base, &target);
        if !dest.exists() {
            let dir = dest.parent().unwrap_or(&base).to_path_buf();
            std::fs::create_dir_all(&dir).map_err(|e| (format!("Could not make the folder {}: {e}", dir.display()), None))?;
            let part = PathBuf::from(format!("{}.part", dest.display()));
            update(title, |j| j.part = Some(part));
            publish();
            // Speed over the last half second or more.
            let mut mark: Option<(Instant, u64)> = None;
            let slow_start = Instant::now();
            let mut slow_from: Option<u64> = None;
            let result = c
                .download(&i.id, None, &dest, |done, total| {
                    if std::env::var_os("KINORA_TEST_SLOW").is_some() {
                        let first = *slow_from.get_or_insert(done);
                        let due = Duration::from_secs_f64((done - first) as f64 / 18e6);
                        if let Some(wait) = due.checked_sub(slow_start.elapsed()) {
                            std::thread::sleep(wait);
                        }
                    }
                    let now = Instant::now();
                    let (at, from) = *mark.get_or_insert((now, done));
                    let elapsed = now.duration_since(at);
                    if elapsed < Duration::from_millis(500) {
                        return;
                    }
                    mark = Some((now, done));
                    let speed = done.saturating_sub(from) as f64 / elapsed.as_secs_f64();
                    update(title, |j| {
                        j.status.speed = speed;
                        if let Some(total) = total.filter(|t| *t > 0) {
                            j.status.progress = (k as f64 + done as f64 / total as f64) / n;
                            j.status.eta = if speed > 0.0 { total.saturating_sub(done) as f64 / speed } else { 0.0 };
                        }
                    });
                    publish();
                })
                .await;
            match result {
                Ok(()) => update(title, |j| j.part = None),
                Err(kinora_core::Error::Offline) => {
                    return Err((format!("{device} is off or left the network. The download continues when it is back."), Some(peer)));
                }
                Err(e) => return Err((e.to_string(), None)),
            }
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
