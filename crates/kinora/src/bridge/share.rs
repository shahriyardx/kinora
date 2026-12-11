//! LAN sharing for QML (docs/lan-sharing-design.md): the `Share` singleton (settings, devices nearby,
//! pairing dialogs, paired devices) and the service behind it on `crate::RT`: the HTTPS server, mDNS,
//! polling paired devices' libraries, the relay for mpv and the progress outbox. Internet sharing
//! (docs/internet-sharing-design.md) adds the connection server, codes, and QUIC as a second way.
use crate::platform::keep_awake::KeepAwake;
use core::pin::Pin;
use cxx_qt::{CxxQtThread, CxxQtType, Threading};
use cxx_qt_lib::QString;
use kinora_core::library::models::Title;
use kinora_core::share::client::Client;
use kinora_core::share::discovery::{Discovery, DiscoveryEvent, Found};
use kinora_core::share::export::{self, Shared, Snapshot, WireLibrary};
use kinora_core::share::identity::{self, Identity};
use kinora_core::share::net::{Net, ServerAddr, Status};
use kinora_core::share::peers::{Peer, Peers};
use kinora_core::share::merge;
use kinora_core::share::progress::{Outbox, ProgressUpdate};
use kinora_core::share::relay::Relay;
use kinora_core::share::server::{Host, Server};
use kinora_core::{paths, share};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::future::Future;
use std::hash::{Hash, Hasher};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, LazyLock, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tokio::sync::oneshot;

mod downloads;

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
        /// "Let my devices watch this library" (change it with `setEnabled`).
        #[qproperty(bool, enabled, READ, NOTIFY)]
        /// JSON {enabled, name, movies, series, videos, atLogin} (change one with `setOption`).
        #[qproperty(QString, options)]
        /// JSON [{id, name, paired}]: devices sharing on this network.
        #[qproperty(QString, nearby)]
        /// JSON [{id, name, online, watching}]: paired devices; `watching` is the title it plays from here.
        #[qproperty(QString, peers)]
        /// JSON of the open pairing dialog, "" when none: {kind: "connect" | "allow", id, name, code, waiting}.
        #[qproperty(QString, pairing)]
        /// Why the last pairing failed ("" when fine).
        #[qproperty(QString, error)]
        /// JSON [{title, name, state, progress, error}]: downloads from paired devices (`download`).
        #[qproperty(QString, downloads)]
        /// Internet sharing for Settings: JSON {state: "off" | "connecting" | "online" | "failed", text}.
        #[qproperty(QString, net_status, cxx_name = "netStatus")]
        /// This device's open code for another device ("" when none), as `K7PQ-4XMC`.
        #[qproperty(QString, code)]
        /// The desktop has a system tray: closing the window with sharing on hides it there. Checked
        /// again by `refresh` (a tray can appear after Kinora started at login).
        #[qproperty(bool, tray, READ, NOTIFY)]
        type Share = super::ShareRust;

        #[qinvokable]
        #[cxx_name = "setEnabled"]
        fn set_enabled(self: Pin<&mut Share>, on: bool);
        /// Downloads the files `paths` (JSON array of "kinora://…" item paths) of title `id`, named
        /// `name`, into `folder` (a folder or file: URL), or the download folder when it is "".
        #[qinvokable]
        fn download(self: Pin<&mut Share>, id: &QString, name: &QString, paths: &QString, folder: &QString);
        #[qinvokable]
        #[cxx_name = "cancelDownload"]
        fn cancel_download(self: Pin<&mut Share>, id: &QString);
        /// Where downloaded films (or series) go now.
        #[qinvokable]
        #[cxx_name = "downloadFolder"]
        fn download_folder(self: Pin<&mut Share>, series: bool) -> QString;
        /// Sets where downloaded films (or series) go: a folder or file: URL, "" for the default.
        #[qinvokable]
        #[cxx_name = "setDownloadFolder"]
        fn set_download_folder(self: Pin<&mut Share>, series: bool, folder: &QString);
        /// Sets one of `options`; `json` is the JSON-encoded value.
        #[qinvokable]
        #[cxx_name = "setOption"]
        fn set_option(self: Pin<&mut Share>, key: &QString, json: &QString);
        /// Starts pairing with a nearby device (the Connect dialog).
        #[qinvokable]
        #[cxx_name = "connectTo"]
        fn connect_to(self: Pin<&mut Share>, id: &QString);
        #[qinvokable]
        #[cxx_name = "cancelPairing"]
        fn cancel_pairing(self: Pin<&mut Share>);
        /// Allow / Deny in the Allow dialog; "Codes match" (true) or Cancel in the Connect dialog.
        #[qinvokable]
        #[cxx_name = "answerPairing"]
        fn answer_pairing(self: Pin<&mut Share>, allow: bool);
        #[qinvokable]
        #[cxx_name = "removePeer"]
        fn remove_peer(self: Pin<&mut Share>, id: &QString);
        #[qinvokable]
        fn refresh(self: Pin<&mut Share>);
        /// A new code that lets another device find this one over the internet (shown in `code`).
        #[qinvokable]
        #[cxx_name = "newCode"]
        fn new_code(self: Pin<&mut Share>);
        #[qinvokable]
        #[cxx_name = "closeCode"]
        fn close_code(self: Pin<&mut Share>);
        /// Starts pairing with the device that shows `code` (the Connect dialog).
        #[qinvokable]
        #[cxx_name = "connectCode"]
        fn connect_code(self: Pin<&mut Share>, code: &QString);
        /// Starts looking for devices (Settings → Sharing is open).
        #[qinvokable]
        #[cxx_name = "lookAround"]
        fn look_around(self: Pin<&mut Share>);
    }

    impl cxx_qt::Threading for Share {}
    impl cxx_qt::Initialize for Share {}
}

/// Sharing settings (`share/settings.json`). Off by default.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Options {
    pub enabled: bool,
    pub name: String,
    pub movies: bool,
    pub series: bool,
    pub videos: bool,
    pub at_login: bool,
    /// "Connect over the internet".
    pub internet: bool,
    /// The connection server as pasted: `host[:port]#fingerprint`.
    pub server: String,
}

impl Default for Options {
    fn default() -> Self {
        Options {
            enabled: false,
            name: device_name(),
            movies: true,
            series: true,
            videos: true,
            at_login: false,
            internet: false,
            server: String::new(),
        }
    }
}

impl Options {
    fn shared(&self) -> Shared {
        Shared { movies: self.movies, series: self.series, videos: self.videos }
    }
}

/// This computer's name (the default "Name on the network"); "Kinora" when unknown.
fn device_name() -> String {
    let name = if cfg!(windows) {
        std::env::var("COMPUTERNAME").ok()
    } else if cfg!(target_os = "macos") {
        std::process::Command::new("scutil").args(["--get", "ComputerName"]).output().ok().map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
    } else {
        std::fs::read_to_string("/proc/sys/kernel/hostname").or_else(|_| std::fs::read_to_string("/etc/hostname")).ok()
    };
    name.map(|n| n.trim().to_string()).filter(|n| !n.is_empty()).unwrap_or_else(|| "Kinora".into())
}

static OPTIONS: LazyLock<Mutex<Options>> = LazyLock::new(|| {
    let o = std::fs::read(share::dir().join("settings.json")).ok().and_then(|b| serde_json::from_slice(&b).ok());
    Mutex::new(o.unwrap_or_default())
});

pub fn options() -> Options {
    OPTIONS.lock().unwrap().clone()
}

fn change_options(f: impl FnOnce(&mut Options)) {
    let mut o = OPTIONS.lock().unwrap();
    f(&mut o);
    let dir = share::dir();
    let r = std::fs::create_dir_all(&dir).and_then(|_| std::fs::write(dir.join("settings.json"), serde_json::to_vec_pretty(&*o).unwrap_or_default()));
    if let Err(e) = r {
        eprintln!("kinora: could not save the sharing settings: {e}");
    }
}

/// The local library as the library bridge last published it (and its `shape`), and what the server
/// serves from it (built on first use after a change: it lists subtitle files on disk).
struct Local {
    titles: Option<Arc<Vec<Title>>>,
    shape: u64,
    built: Option<Built>,
}

/// A snapshot and what it was built from.
struct Built {
    shared: Shared,
    shape: u64,
    titles: Arc<Vec<Title>>,
    at: Instant,
    snap: Arc<Snapshot>,
}

static LOCAL: Mutex<Local> = Mutex::new(Local { titles: None, shape: 0, built: None });

/// How long a paired device may hold a library request until something changes.
const LIBRARY_WAIT: Duration = Duration::from_secs(25);

/// While only watch progress changed, the snapshot is rebuilt at most this often.
const PROGRESS_REBUILD: Duration = Duration::from_secs(10);

/// A hash of the titles without watch progress (position, duration, last played, watched): it changes
/// when titles, items, names or pictures do, not every few seconds while something plays.
fn shape(titles: &[Title]) -> u64 {
    let mut titles = titles.to_vec();
    for i in titles.iter_mut().flat_map(|t| &mut t.items) {
        (i.position, i.duration, i.last_played, i.watched) = (0.0, 0.0, None, false);
    }
    let mut h = std::hash::DefaultHasher::new();
    serde_json::to_vec(&titles).unwrap_or_default().hash(&mut h);
    h.finish()
}

/// Called by the library bridge whenever its titles change (also on every progress save).
pub fn set_local(titles: Vec<Title>) {
    let shape = shape(&titles);
    {
        let mut l = LOCAL.lock().unwrap();
        (l.titles, l.shape) = (Some(Arc::new(titles)), shape);
    }
    kinora_core::share::server::library_changed();
}

fn local() -> Arc<Vec<Title>> {
    LOCAL.lock().unwrap().titles.clone().unwrap_or_default()
}

/// The kind of the open pairing dialog ("connect" or "allow"), None when `pairing` is "". Claimed here
/// (any thread) before the dialog shows, so a pairing request and Connect cannot replace each other's dialog.
static DIALOG: Mutex<Option<&'static str>> = Mutex::new(None);

/// Opens the dialog of `kind` in `open` unless another one is open (which stays as it is).
fn claim_dialog(open: &mut Option<&'static str>, kind: &'static str) -> bool {
    if open.is_some() {
        return false;
    }
    *open = Some(kind);
    true
}

static THREAD: OnceLock<CxxQtThread<qobject::Share>> = OnceLock::new();
static SVC: OnceLock<Arc<Svc>> = OnceLock::new();

fn queue(f: impl FnOnce(Pin<&mut qobject::Share>) + Send + 'static) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(f);
    }
}

/// Turns sharing on or off from another thread (the tray menu).
pub fn set_enabled_later(on: bool) {
    queue(move |s| s.set_enabled(on));
}

/// Publishes the device lists to QML again.
fn changed() {
    queue(|s| s.refresh());
}

/// The running service (None until it has started, a moment after launch).
fn svc() -> Option<&'static Arc<Svc>> {
    SVC.get()
}

struct Svc {
    id: Arc<Identity>,
    peers: Mutex<Peers>,
    outbox: Mutex<Outbox>,
    /// Started on first need (sharing on, a paired device, or Settings → Sharing opened): opening
    /// network sockets at every launch made Windows ask for firewall access on first start.
    discovery: std::sync::OnceLock<Option<Discovery>>,
    sharing: AtomicBool,
    /// Devices seen on the network, by id.
    found: Mutex<HashMap<String, Found>>,
    /// Paired devices whose last library request worked.
    online: Mutex<HashSet<String>>,
    /// Last address where each paired device answered (checked: its pinned identity), kept when
    /// it leaves the network (a computer that shuts down says goodbye, and the network search
    /// may not find it again for a long time) and saved, so it is tried at once after a restart.
    /// `share/addresses.json`.
    addresses: Mutex<HashMap<String, std::net::SocketAddr>>,
    /// Unchecked addresses of paired devices: from the network search (anyone on the network can
    /// announce any id) and from their requests. Tried, never saved.
    hints: Mutex<HashMap<String, std::net::SocketAddr>>,
    /// When a hint last woke the sync tasks, by device: fake announcements cannot keep
    /// restarting every waiting request.
    hinted: Mutex<HashMap<String, Instant>>,
    /// Cached libraries of paired devices (image names point into their cache), by id.
    remote: Mutex<BTreeMap<String, WireLibrary>>,
    /// Peers whose images are being downloaded.
    fetching: Mutex<HashSet<String>>,
    /// Library version of each peer whose images are all on disk.
    fetched: Mutex<HashMap<String, u64>>,
    /// What paired devices play from here: peer id → title name.
    watching: Mutex<HashMap<String, String>>,
    /// The Allow dialog's answer.
    answer: Mutex<Option<oneshot::Sender<bool>>>,
    /// The Connect dialog's pairing task, and its "Codes match" answer once the code shows.
    connecting: Mutex<Option<tokio::task::AbortHandle>>,
    confirm: Mutex<Option<oneshot::Sender<bool>>>,
    /// The routes and pairing state, for the LAN listener and internet connections alike.
    srv: OnceLock<Server>,
    /// Internet sharing while it is on with a valid server address.
    net: Mutex<Option<Arc<Net>>>,
    /// The HTTPS server task and its port while sharing is on.
    server: Mutex<Option<(tokio::task::JoinHandle<()>, u16)>>,
    /// Serializes `serve` and `stop_serving` (sharing turned on and off quickly).
    toggle: tokio::sync::Mutex<()>,
    /// Wakes the sync tasks at once (a device appeared, was paired or removed, or progress was queued).
    poll: tokio::sync::watch::Sender<()>,
    /// Paired devices with a running `sync` task.
    syncing: Mutex<HashSet<String>>,
}

/// Waits 10 s, or less when woken.
async fn pause(wake: &mut tokio::sync::watch::Receiver<()>) {
    let _ = tokio::time::timeout(Duration::from_secs(10), wake.changed()).await;
}

fn save_addresses(all: &HashMap<String, std::net::SocketAddr>) {
    let file = share::dir().join("addresses.json");
    if let Err(e) = std::fs::write(&file, serde_json::to_vec(all).unwrap_or_default()) {
        eprintln!("kinora: could not save {}: {e}", file.display());
    }
}

fn peer_dir(id: &str) -> PathBuf {
    share::dir().join("peers").join(id)
}

/// A plain image name from another device, safe to join to a folder (see `safe_image_name`).
fn plain(name: &str) -> bool {
    kinora_core::share::client::safe_image_name(name)
}

/// Points a peer library's image names into its cache folder, relative to the images folder
/// (`Library.images + posterFile` then finds them); names that are not plain file names are dropped.
fn localize(mut lib: WireLibrary, peer: &str) -> WireLibrary {
    let fix = |f: &mut Option<String>| *f = f.take().filter(|n| plain(n)).map(|n| format!("../share/peers/{peer}/images/{n}"));
    for t in &mut lib.titles {
        fix(&mut t.poster_file);
        fix(&mut t.backdrop_file);
        for i in &mut t.items {
            fix(&mut i.still_file);
        }
    }
    lib
}

/// Image names of a cached (localized) library, as the peer sent them.
fn image_names(lib: &WireLibrary) -> Vec<String> {
    let mut names: Vec<String> = lib
        .titles
        .iter()
        .flat_map(|t| [&t.poster_file, &t.backdrop_file].into_iter().chain(t.items.iter().map(|i| &i.still_file)))
        .flatten()
        .map(|n| n.rsplit_once("/images/").map_or(n.as_str(), |(_, f)| f))
        .filter(|n| plain(n))
        .map(String::from)
        .collect();
    names.sort();
    names.dedup();
    names
}

/// `nearby` for QML: devices on the network, by name.
fn nearby_json(found: &HashMap<String, Found>, peers: &[Peer]) -> Value {
    let mut list: Vec<&Found> = found.values().collect();
    list.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()).then(a.id.cmp(&b.id)));
    list.iter().map(|f| json!({"id": f.id, "name": f.name, "paired": peers.iter().any(|p| p.id == f.id)})).collect()
}

/// `peers` for QML: paired devices, by name.
fn peers_json(peers: &[Peer], online: &HashSet<String>, watching: &HashMap<String, String>) -> Value {
    let mut list: Vec<&Peer> = peers.iter().collect();
    list.sort_by_key(|p| p.name.to_lowercase());
    list.iter()
        .map(|p| {
            let w = watching.get(&p.id).map_or("", String::as_str);
            json!({"id": p.id, "name": p.name, "online": online.contains(&p.id), "watching": w})
        })
        .collect()
}

impl Svc {
    async fn start() -> kinora_core::Result<Arc<Svc>> {
        let dir = share::dir();
        let id = Arc::new(Identity::load_or_create(&dir)?);
        let peers = Peers::load(dir.join("peers.json"));
        let mut remote = BTreeMap::new();
        for p in peers.all() {
            let cached = tokio::fs::read(peer_dir(&p.id).join("library.json")).await.ok();
            if let Some(lib) = cached.and_then(|b| serde_json::from_slice::<WireLibrary>(&b).ok()) {
                remote.insert(p.id.clone(), localize(lib, &p.id));
            }
        }
        Ok(Arc::new(Svc {
            id,
            peers: Mutex::new(peers),
            outbox: Mutex::new(Outbox::load(dir.join("outbox.json"))),
            discovery: std::sync::OnceLock::new(),
            sharing: AtomicBool::new(options().enabled),
            found: Mutex::default(),
            online: Mutex::default(),
            hints: Mutex::default(),
            hinted: Mutex::default(),
            addresses: Mutex::new(
                std::fs::read(dir.join("addresses.json")).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default(),
            ),
            remote: Mutex::new(remote),
            fetching: Mutex::default(),
            fetched: Mutex::default(),
            watching: Mutex::default(),
            answer: Mutex::default(),
            connecting: Mutex::default(),
            confirm: Mutex::default(),
            srv: OnceLock::new(),
            net: Mutex::default(),
            server: Mutex::default(),
            toggle: tokio::sync::Mutex::new(()),
            poll: tokio::sync::watch::channel(()).0,
            syncing: Mutex::default(),
        }))
    }

    fn peer(&self, id: &str) -> Option<Peer> {
        self.peers.lock().unwrap().get(id).cloned()
    }

    /// Where to reach paired device `id`: the checked address, else the hint; with `hint`, the
    /// other way round.
    fn address(&self, id: &str, hint: bool) -> Option<std::net::SocketAddr> {
        let checked = self.addresses.lock().unwrap().get(id).copied();
        let hinted = self.hints.lock().unwrap().get(id).copied();
        if hint { hinted.or(checked) } else { checked.or(hinted) }
    }

    /// A pinned client for paired device `id`: at `addr` on the home network, and over the
    /// internet while that is on. None when there is neither.
    fn client_at(&self, id: &str, addr: Option<std::net::SocketAddr>) -> Option<Client> {
        let p = self.peer(id)?;
        let c = match (addr, self.net()) {
            (Some(a), Some(net)) => Client::new(self.id.clone(), a, p.fingerprint).or_net(net),
            (Some(a), None) => Client::new(self.id.clone(), a, p.fingerprint),
            (None, Some(net)) => Client::remote(self.id.clone(), net, p.fingerprint),
            (None, None) => return None,
        };
        Some(c.named(&p.name))
    }

    /// A pinned client for paired device `id`, at its last checked address (else a hint), and
    /// over the internet while that is on.
    fn client(&self, id: &str) -> Option<Client> {
        self.client_at(id, self.address(id, false))
    }

    fn net(&self) -> Option<Arc<Net>> {
        self.net.lock().unwrap().clone()
    }

    fn srv(self: &Arc<Self>) -> Server {
        self.srv.get_or_init(|| Server::new(self.id.clone(), self.clone())).clone()
    }

    /// Starts, restarts or stops internet sharing to match the options; the status line follows.
    fn restart_net(self: &Arc<Self>) {
        let o = options();
        if let Some(old) = self.net.lock().unwrap().take() {
            old.stop(); // its session task keeps it alive otherwise
        }
        queue(|s| s.set_code(QString::default()));
        fn status(state: &str, text: &str) {
            let j = json!({"state": state, "text": text}).to_string();
            queue(move |s| s.set_net_status(QString::from(&j)));
        }
        if !o.internet {
            return status("off", "");
        }
        if o.server.is_empty() {
            return status("off", "Paste the address of a connection server to connect.");
        }
        let addr = match o.server.parse::<ServerAddr>() {
            Ok(a) => a,
            Err(e) => return status("failed", &e),
        };
        let net = match Net::start(self.id.clone(), addr, self.srv()) {
            Ok(n) => n,
            Err(e) => return status("failed", &format!("Could not start internet sharing: {e}")),
        };
        let (mut rx, me) = (net.status(), Arc::downgrade(&net));
        *self.net.lock().unwrap() = Some(net);
        let svc = self.clone();
        crate::RT.spawn(async move {
            loop {
                // A replaced connection (the options changed) no longer speaks for this device.
                let current = svc.net.lock().unwrap().as_ref().is_some_and(|n| std::ptr::eq(Arc::as_ptr(n), me.as_ptr()));
                if !current {
                    return;
                }
                let now = rx.borrow_and_update().clone();
                match now {
                    Status::Connecting => status("connecting", "Connecting…"),
                    Status::Online => {
                        status("online", "Connected. Paired devices can reach this one from anywhere.");
                        svc.wake(); // devices shown as off are asked again at once
                    }
                    Status::Failed(text) => status("failed", &text),
                }
                if rx.changed().await.is_err() {
                    return;
                }
            }
        });
        self.wake();
    }

    /// Saves `addr` as where paired device `id` answered. Only for checked addresses.
    fn remember(&self, id: &str, addr: std::net::SocketAddr) {
        let mut all = self.addresses.lock().unwrap();
        if all.get(id) != Some(&addr) {
            all.insert(id.to_string(), addr);
            save_addresses(&all);
        }
    }

    /// An unchecked address for paired device `id`. Wakes the sync tasks when it is new or the
    /// device is shown as off, at most every 2 s per device.
    fn hint(&self, id: &str, addr: std::net::SocketAddr) {
        let new = self.hints.lock().unwrap().insert(id.to_string(), addr) != Some(addr);
        if !new && self.is_online(id) {
            return;
        }
        self.nudge(id);
    }

    /// Wakes the sync tasks for device `id`, at most every 2 s per device (fake announcements,
    /// or a device calling in many times, cannot keep restarting every waiting request).
    fn nudge(&self, id: &str) {
        let mut hinted = self.hinted.lock().unwrap();
        if hinted.get(id).is_some_and(|t| t.elapsed() < Duration::from_secs(2)) {
            return;
        }
        hinted.insert(id.to_string(), Instant::now());
        drop(hinted);
        self.wake();
    }

    fn is_online(&self, id: &str) -> bool {
        self.online.lock().unwrap().contains(id)
    }

    fn discovered(&self, ev: DiscoveryEvent) {
        match ev {
            DiscoveryEvent::Found(f) => {
                let (id, addr) = (f.id.clone(), f.addr);
                self.found.lock().unwrap().insert(id.clone(), f);
                if self.peer(&id).is_some() {
                    self.hint(&id, addr);
                }
            }
            DiscoveryEvent::Lost(id) => {
                self.found.lock().unwrap().remove(&id);
            }
        }
        changed();
    }

    /// Serves and announces this library (port 47821, or a free one when that is taken), unless
    /// sharing was turned off meanwhile (then `stop_serving` follows).
    async fn serve(self: &Arc<Self>) {
        let _one = self.toggle.lock().await;
        if !self.sharing() || self.server.lock().unwrap().is_some() {
            return;
        }
        // KINORA_SHARE_PORT: for running two copies on one computer (tests).
        let wanted = std::env::var("KINORA_SHARE_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(share::PORT);
        let listener = match tokio::net::TcpListener::bind(("0.0.0.0", wanted)).await {
            Ok(l) => Ok(l),
            Err(_) => tokio::net::TcpListener::bind(("0.0.0.0", 0)).await,
        };
        let listener = match listener {
            Ok(l) => l,
            Err(e) => {
                let text = format!("Could not start sharing: {e}");
                return queue(move |s| s.set_error(QString::from(&text)));
            }
        };
        let port = listener.local_addr().map_or(share::PORT, |a| a.port());
        let srv = self.srv();
        let task = tokio::spawn(async move {
            if let Err(e) = srv.serve_tcp(listener).await {
                let text = format!("Could not start sharing: {e}");
                queue(move |s| s.set_error(QString::from(&text)));
            }
        });
        if let Some((old, _)) = self.server.lock().unwrap().replace((task, port)) {
            old.abort();
        }
        self.announce();
    }

    /// The mDNS daemon, started (and browsing) on first call.
    fn discovery(self: &Arc<Self>) -> Option<&Discovery> {
        self.discovery
            .get_or_init(|| {
                let d = Discovery::new().map_err(|e| eprintln!("kinora: {e}")).ok()?;
                let s = self.clone();
                if let Err(e) = d.browse(move |ev| s.discovered(ev)) {
                    eprintln!("kinora: {e}");
                }
                Some(d)
            })
            .as_ref()
    }

    fn announce(self: &Arc<Self>) {
        let Some(port) = self.server.lock().unwrap().as_ref().map(|s| s.1) else { return };
        if let Some(d) = self.discovery() {
            d.withdraw(&self.id.device_id);
            if let Err(e) = d.announce(&self.id.device_id, &options().name, port) {
                eprintln!("kinora: {e}");
            }
        }
    }

    /// Open connections see `sharing() == false` and stop at once. Nothing when sharing was turned
    /// on again meanwhile (then `serve` follows, or already runs).
    async fn stop_serving(&self) {
        let _one = self.toggle.lock().await;
        if self.sharing() {
            return;
        }
        if let Some((task, _)) = self.server.lock().unwrap().take() {
            task.abort();
        }
        if let Some(d) = self.discovery.get().and_then(|d| d.as_ref()) {
            d.withdraw(&self.id.device_id);
        }
    }

    /// Wakes the sync tasks (they look at the device list again and send queued progress).
    fn wake(&self) {
        self.poll.send_replace(());
    }

    /// Starts a `sync` task for each paired device, again whenever one is paired.
    async fn poll_loop(self: Arc<Self>) {
        let mut wake = self.poll.subscribe();
        loop {
            let ids: Vec<String> = self.peers.lock().unwrap().all().iter().map(|p| p.id.clone()).collect();
            for id in ids {
                if self.syncing.lock().unwrap().insert(id.clone()) {
                    tokio::spawn(self.clone().sync(id));
                }
            }
            let _ = wake.changed().await;
        }
    }

    /// Keeps the library of paired device `id` current until it is removed. The device holds each
    /// request until its library changes (`LIBRARY_WAIT`), so a change shows within a second and an
    /// idle device costs one request every 25 s. Older versions answer at once: asked every 10 s.
    async fn sync(self: Arc<Self>, id: String) {
        let mut wake = self.poll.subscribe();
        // After a failure the other address is tried: a hint may be fake, a checked one old.
        let mut hint = false;
        while let Some(p) = self.peer(&id) {
            let addr = self.address(&id, hint);
            let Some(c) = self.client_at(&id, addr) else {
                self.set_online(&id, false, false);
                pause(&mut wake).await;
                continue;
            };
            let since = self.remote.lock().unwrap().get(&id).map_or(0, |l| l.version);
            let asked = Instant::now();
            let answer = tokio::select! {
                r = c.library(since, LIBRARY_WAIT) => Some(r),
                _ = wake.changed() => None,
            };
            let Some(answer) = answer else {
                // Woken: progress to send, or the device moved or was removed.
                self.flush(&id, &c).await;
                continue;
            };
            match answer {
                Ok(lib) => {
                    // Answered with its pinned identity there (not over the internet).
                    if let Some(a) = addr
                        && c.via_lan()
                    {
                        self.remember(&id, a);
                    }
                    hint = false;
                    let old_version = lib.is_none() && asked.elapsed() < Duration::from_secs(2);
                    let new = match lib {
                        Some(lib) => self.keep_library(&p, lib).await,
                        None => false,
                    };
                    self.set_online(&id, true, new);
                    self.fetch_images(&id, &c);
                    self.flush(&id, &c).await;
                    if old_version {
                        pause(&mut wake).await;
                    }
                }
                Err(e) => {
                    if self.set_online(&id, false, false) {
                        eprintln!("kinora: {}: {e}", p.name);
                    }
                    hint = !hint;
                    pause(&mut wake).await;
                }
            }
        }
        self.syncing.lock().unwrap().remove(&id);
        self.set_online(&id, false, false);
    }

    /// Marks device `id` on or off; shows the change (and a new library) in the app. Returns
    /// whether it was on before.
    fn set_online(&self, id: &str, on: bool, new_library: bool) -> bool {
        let on = on && self.peer(id).is_some();
        let was = {
            let mut online = self.online.lock().unwrap();
            if on { !online.insert(id.to_string()) } else { online.remove(id) }
        };
        if new_library || was != on {
            super::library::republish_later();
            changed();
        }
        was
    }

    /// Whether `id` is still paired. When it is not (removed meanwhile), its cache folder is removed
    /// (again: a write may have raced the removal).
    async fn still_paired(&self, id: &str) -> bool {
        if is_paired(self.peers.lock().unwrap().all(), id) {
            return true;
        }
        let _ = tokio::fs::remove_dir_all(peer_dir(id)).await;
        false
    }

    /// Caches a new library of `p` (file and memory).
    async fn keep_library(self: &Arc<Self>, p: &Peer, lib: WireLibrary) -> bool {
        if !self.still_paired(&p.id).await {
            return false;
        }
        let dir = peer_dir(&p.id);
        let _ = tokio::fs::create_dir_all(dir.join("images")).await;
        if let Err(e) = tokio::fs::write(dir.join("library.json"), serde_json::to_vec(&lib).unwrap_or_default()).await {
            eprintln!("kinora: could not cache the library of {}: {e}", p.name);
        }
        if !self.still_paired(&p.id).await {
            return false;
        }
        // Under the peers lock: `unpair` drops the cached library only after removing the peer.
        let peers = self.peers.lock().unwrap();
        if !is_paired(peers.all(), &p.id) {
            return false;
        }
        self.remote.lock().unwrap().insert(p.id.clone(), localize(lib, &p.id));
        self.fetched.lock().unwrap().remove(&p.id);
        true
    }

    /// Downloads the images of `id`'s cached library that are not on disk yet. Runs at every poll
    /// until all are there, so images that failed, or arrived while a download ran, come later.
    // ponytail: an image the peer cannot send is asked for again every poll; remember failures if that shows up.
    fn fetch_images(self: &Arc<Self>, id: &str, c: &Client) {
        let Some((version, names)) = self.remote.lock().unwrap().get(id).map(|l| (l.version, image_names(l))) else {
            return;
        };
        if self.fetched.lock().unwrap().get(id) == Some(&version) || !self.fetching.lock().unwrap().insert(id.to_string()) {
            return;
        }
        let (svc, c, id) = (self.clone(), c.clone(), id.to_string());
        tokio::spawn(async move {
            let dir = peer_dir(&id).join("images");
            let _ = tokio::fs::create_dir_all(&dir).await;
            let (mut got, mut all) = (false, true);
            for n in names {
                if !svc.still_paired(&id).await {
                    all = false;
                    break;
                }
                let file = dir.join(&n);
                if tokio::fs::try_exists(&file).await.unwrap_or(false) {
                    continue;
                }
                let ok = match c.image(&n).await {
                    Ok(data) => tokio::fs::write(&file, data).await.is_ok(),
                    Err(_) => false,
                };
                (got, all) = (got || ok, all && ok);
            }
            // still_paired also removes what the last write left after a Remove.
            if svc.still_paired(&id).await && all {
                svc.fetched.lock().unwrap().insert(id.clone(), version);
            }
            svc.fetching.lock().unwrap().remove(&id);
            if got {
                super::library::republish_later();
            }
        });
    }

    /// Sends progress queued for `peer`; what fails stays queued.
    async fn flush(&self, peer: &str, c: &Client) {
        let pending = self.outbox.lock().unwrap().pending(peer);
        let mut sent = Vec::new();
        for u in pending {
            if c.progress(&u).await.is_err() {
                break;
            }
            sent.push(u);
        }
        if !sent.is_empty() {
            self.outbox.lock().unwrap().sent(peer, &sent);
        }
    }
}

impl Host for Svc {
    fn sharing(&self) -> bool {
        self.sharing.load(Ordering::SeqCst)
    }

    fn name(&self) -> String {
        options().name
    }

    /// Called on a blocking thread (it may build the snapshot).
    fn snapshot(&self) -> Arc<Snapshot> {
        let shared = options().shared();
        let (titles, shape) = {
            let l = LOCAL.lock().unwrap();
            let titles = l.titles.clone().unwrap_or_default();
            if let Some(b) = &l.built
                && b.shared == shared
                && b.shape == l.shape
                && (Arc::ptr_eq(&b.titles, &titles) || b.at.elapsed() < PROGRESS_REBUILD)
            {
                return b.snap.clone();
            }
            (titles, l.shape)
        };
        // Built without the lock: `set_local` (GUI thread) must never wait for the disk.
        let snap = Arc::new(Snapshot::new(&titles, shared, paths::images_dir()));
        let mut l = LOCAL.lock().unwrap();
        if l.titles.as_ref().is_some_and(|t| Arc::ptr_eq(t, &titles)) {
            l.built = Some(Built { shared, shape, titles, at: Instant::now(), snap: snap.clone() });
        }
        snap
    }

    fn peer(&self, fingerprint: &str) -> Option<Peer> {
        self.peers.lock().unwrap().by_fingerprint(fingerprint).cloned()
    }

    fn paired(&self, peer: Peer) {
        self.peers.lock().unwrap().add(peer);
        self.wake();
        changed();
    }

    fn progress(&self, _from: &Peer, update: ProgressUpdate) {
        // Not on this async worker: the snapshot may need building.
        crate::RT.spawn_blocking(move || {
            let Some(svc) = svc() else { return };
            if let Some(path) = svc.snapshot().file(&update.item) {
                super::library::apply_remote_progress_later(path.to_string_lossy().into_owned(), update);
            }
        });
    }

    /// Knock knock: a request from a device shown as off means it is back. Ask it for its library
    /// at once (on the home network at the address it called from, its port as last known),
    /// instead of waiting for the network search or the next retry.
    fn seen(&self, from: &Peer, lan: Option<std::net::IpAddr>) {
        if self.is_online(&from.id) {
            return;
        }
        match lan {
            Some(ip) => {
                let port = self.address(&from.id, false).map_or(share::PORT, |a| a.port());
                self.hint(&from.id, std::net::SocketAddr::new(ip, port));
            }
            None => self.nudge(&from.id),
        }
    }

    fn watching(&self, from: &Peer, item: Option<&str>) {
        match item {
            Some(item) => {
                let name = local()
                    .iter()
                    .find(|t| t.items.iter().any(|i| export::item_id(&i.path) == item))
                    .map_or_else(String::new, |t| t.name.clone());
                self.watching.lock().unwrap().insert(from.id.clone(), name);
            }
            None => {
                self.watching.lock().unwrap().remove(&from.id);
            }
        }
        changed();
    }

    fn ask_pair(&self, name: String, code: String) -> Pin<Box<dyn Future<Output = bool> + Send>> {
        // This device's own Connect dialog is open: Deny, and leave that dialog alone.
        if !claim_dialog(&mut DIALOG.lock().unwrap(), "allow") {
            return Box::pin(async { false });
        }
        let (tx, rx) = oneshot::channel();
        *self.answer.lock().unwrap() = Some(tx);
        // This device's code was used (it works once): it leaves Settings.
        if self.net().is_some_and(|n| !n.offering()) {
            queue(|s| s.set_code(QString::default()));
        }
        // The window may be hidden in the tray (or minimized): bring it up, as the tray's Open does.
        super::library::open_later(vec![]);
        queue(move |mut s| {
            s.as_mut().set_error(QString::default());
            s.set_pairing(QString::from(&json!({"kind": "allow", "name": name, "code": code}).to_string()));
        });
        Box::pin(async move {
            // Answered, timed out or cancelled by the other device: the dialog closes.
            struct Close;
            impl Drop for Close {
                fn drop(&mut self) {
                    queue(|s| s.close_dialog("allow"));
                }
            }
            let _close = Close;
            rx.await.unwrap_or(false)
        })
    }
}

/// Paired devices' cached libraries (for the merged library).
pub fn remote_libraries() -> Vec<(String, WireLibrary)> {
    svc().map(|s| s.remote.lock().unwrap().iter().map(|(id, l)| (id.clone(), l.clone())).collect()).unwrap_or_default()
}

/// Paired device id → (name, online).
pub fn devices() -> HashMap<String, (String, bool)> {
    let Some(s) = svc() else { return HashMap::new() };
    // Locks in the order `refresh` takes them: peers, then online.
    let peers = s.peers.lock().unwrap();
    let online = s.online.lock().unwrap();
    peers.all().iter().map(|p| (p.id.clone(), (p.name.clone(), online.contains(&p.id)))).collect()
}

/// Whether device `id` is among `peers` (cached data and queued progress are kept only for those).
fn is_paired(peers: &[Peer], id: &str) -> bool {
    peers.iter().any(|p| p.id == id)
}

/// Whether paired device `id` can be reached now: its last library request worked, and it has a
/// checked address on the home network or internet sharing is on.
pub fn reachable(id: &str) -> bool {
    let Some(s) = svc() else { return false };
    // One lock at a time (`refresh` takes found before online).
    let online = s.online.lock().unwrap().contains(id);
    online && (s.addresses.lock().unwrap().contains_key(id) || s.net().is_some())
}

/// Watch progress for an item of paired device `peer`: queued, and sent at once when it can be.
/// Nothing for a device that is no longer paired.
pub fn send_progress(peer: &str, u: ProgressUpdate) {
    let Some(svc) = svc() else { return };
    {
        // Under the peers lock: `unpair` clears the queue only after removing the peer.
        let peers = svc.peers.lock().unwrap();
        if !is_paired(peers.all(), peer) {
            return;
        }
        svc.outbox.lock().unwrap().push(peer, u);
    }
    if let Some(c) = svc.client(peer) {
        let peer = peer.to_string();
        crate::RT.spawn(async move { svc.flush(&peer, &c).await });
    }
}

/// The relay mpv plays paired devices' files through (127.0.0.1 only); started on the first remote play.
static RELAY: OnceLock<Relay> = OnceLock::new();

/// What mpv opens for `target`: a paired device's item (`kinora://<device>/<item>`) goes through the
/// relay, anything else as it is. None for a remote item while the relay is not running yet.
pub fn mpv_target(target: &str) -> Option<String> {
    resolve(target, RELAY.get())
}

fn resolve(target: &str, relay: Option<&Relay>) -> Option<String> {
    match merge::parse_remote(target) {
        Some((peer, item)) => relay.map(|r| r.url(peer, item)),
        None => Some(target.to_string()),
    }
}

/// Starts the relay (once); false when it could not.
pub async fn start_relay() -> bool {
    if RELAY.get().is_some() {
        return true;
    }
    match Relay::start(Arc::new(|peer: &str| svc()?.client(peer))).await {
        Ok(r) => {
            let _ = RELAY.set(r); // started twice at once: the spare one stops when dropped
            true
        }
        Err(e) => {
            eprintln!("kinora: could not start the relay: {e}");
            false
        }
    }
}

/// Relay URLs and file names of the subtitles next to a paired device's video.
pub fn sub_urls(target: &str) -> Vec<(String, String)> {
    let (Some((peer, item)), Some(relay), Some(svc)) = (merge::parse_remote(target), RELAY.get(), svc()) else { return vec![] };
    let remote = svc.remote.lock().unwrap();
    let subs = remote.get(peer).and_then(|l| l.titles.iter().flat_map(|t| &t.items).find(|i| i.id == item)).map(|i| i.subs.clone());
    subs.unwrap_or_default().into_iter().enumerate().map(|(n, name)| (relay.sub_url(peer, item, n), name)).collect()
}

/// The name of paired device `id`.
pub fn device_name_of(id: &str) -> String {
    svc().and_then(|s| s.peer(id)).map_or_else(|| "The other device".into(), |p| p.name)
}

/// Whom the Connect dialog pairs with.
enum Target {
    /// A device on this network.
    Nearby(Found),
    /// The device that shows this code, over the internet.
    Code(String),
}

/// Starts pairing with `target`; the dialog follows the steps.
fn pair(svc: &'static Arc<Svc>, target: Target) {
    let task = crate::RT.spawn(async move {
        let (client, id, name, lan) = match target {
            Target::Nearby(f) => (Client::for_pairing(svc.id.clone(), f.addr).named(&f.name), f.id, f.name, Some(f.addr)),
            Target::Code(code) => {
                let found = match svc.net() {
                    Some(net) => net.connect_code(&code).await.map(|(_, fp, name)| (net, fp, name)),
                    None => Err(kinora_core::Error::Message("Turn on Connect over the internet first.".into())),
                };
                let (net, fp, name) = match found {
                    Ok(f) => f,
                    Err(e) => {
                        svc.connecting.lock().unwrap().take();
                        let text = e.to_string();
                        return queue(move |s| s.set_error(QString::from(&text)));
                    }
                };
                let id = identity::device_id(&fp);
                let name = if name.trim().is_empty() { "The other device".to_string() } else { name };
                let (i, n) = (id.clone(), name.clone());
                queue(move |s| s.update_connect("", |d| (d["id"], d["name"]) = (i.into(), n.into())));
                (Client::for_pairing_net(svc.id.clone(), net, fp).named(&name), id, name, None)
            }
        };
        let confirm = {
            let id = id.clone();
            move |code: String| {
                let (tx, rx) = oneshot::channel();
                *svc.confirm.lock().unwrap() = Some(tx);
                queue(move |s| s.update_connect(&id, |d| d["code"] = code.into()));
                async move { rx.await.unwrap_or(false) }
            }
        };
        let r = client.pair(&options().name, confirm).await;
        svc.connecting.lock().unwrap().take();
        match r {
            Ok(peer) => {
                if let Some(addr) = lan {
                    svc.remember(&peer.id, addr); // pairing checked its identity there
                }
                svc.peers.lock().unwrap().add(peer);
                svc.wake();
                queue(move |s| s.close_dialog("connect"));
            }
            Err(e) => {
                let text = match e {
                    kinora_core::Error::Offline if lan.is_some() => format!("{name} is not reachable. Check that it is on and on the same network."),
                    kinora_core::Error::Offline => format!("{name} is not reachable."),
                    e => e.to_string(),
                };
                queue(move |s| s.set_error(QString::from(&text)));
            }
        }
        changed();
    });
    if let Some(old) = svc.connecting.lock().unwrap().replace(task.abort_handle()) {
        old.abort();
    }
}

/// Removes paired device `id` here: its cached library, queued progress and open connections go too.
fn unpair(svc: &Arc<Svc>, id: &str) {
    svc.peers.lock().unwrap().remove(id);
    svc.remote.lock().unwrap().remove(id);
    svc.online.lock().unwrap().remove(id);
    {
        let mut all = svc.addresses.lock().unwrap();
        if all.remove(id).is_some() {
            save_addresses(&all);
        }
    }
    svc.hints.lock().unwrap().remove(id);
    svc.watching.lock().unwrap().remove(id);
    let queued = svc.outbox.lock().unwrap().pending(id);
    svc.outbox.lock().unwrap().sent(id, &queued);
    let dir = peer_dir(id);
    crate::RT.spawn(async move {
        let _ = tokio::fs::remove_dir_all(dir).await;
    });
    svc.wake(); // its sync task stops
    kinora_core::share::server::library_changed(); // its waiting requests end (403)
}

pub struct ShareRust {
    enabled: bool,
    options: QString,
    nearby: QString,
    peers: QString,
    pairing: QString,
    error: QString,
    downloads: QString,
    net_status: QString,
    code: QString,
    tray: bool,
    /// Held while a paired device streams from here.
    awake: Option<KeepAwake>,
}

impl Default for ShareRust {
    fn default() -> Self {
        Self {
            enabled: false,
            options: QString::from("{}"),
            nearby: QString::from("[]"),
            peers: QString::from("[]"),
            pairing: QString::default(),
            error: QString::default(),
            downloads: QString::from("[]"),
            net_status: QString::from(r#"{"state":"off","text":""}"#),
            code: QString::default(),
            tray: super::native::ffi::kinora_tray_available(),
            awake: None,
        }
    }
}

impl cxx_qt::Initialize for qobject::Share {
    fn initialize(self: Pin<&mut Self>) {
        let _ = THREAD.set(self.qt_thread());
        self.refresh();
        // At login the tray may come up after Kinora: look again for a while (its icon then shows).
        crate::RT.spawn(async {
            for _ in 0..15 {
                tokio::time::sleep(Duration::from_secs(2)).await;
                changed();
            }
        });
        crate::RT.spawn(async {
            let svc = match Svc::start().await {
                Ok(s) => s,
                Err(e) => return eprintln!("kinora: sharing is not available: {e}"),
            };
            let svc = SVC.get_or_init(|| svc);
            // Look for devices only when there is a reason to; see `Svc::discovery`.
            if svc.sharing.load(Ordering::SeqCst) || !svc.peers.lock().unwrap().all().is_empty() {
                svc.discovery();
            }
            if svc.sharing.load(Ordering::SeqCst) {
                svc.serve().await;
            }
            svc.restart_net();
            tokio::spawn(svc.clone().poll_loop());
            super::library::republish_later();
            changed();
        });
    }
}

impl qobject::Share {
    /// Publishes settings and device lists to QML; keeps this device awake while someone watches.
    pub fn look_around(self: Pin<&mut Self>) {
        if let Some(svc) = svc() {
            crate::RT.spawn_blocking(move || {
                svc.discovery();
            });
        }
    }

    pub fn refresh(mut self: Pin<&mut Self>) {
        let tray = super::native::ffi::kinora_tray_available();
        if *self.tray() != tray {
            self.as_mut().rust_mut().tray = tray;
            self.as_mut().tray_changed();
        }
        let o = options();
        if *self.enabled() != o.enabled {
            self.as_mut().rust_mut().enabled = o.enabled;
            self.as_mut().enabled_changed();
        }
        let opts = json!({"enabled": o.enabled, "name": o.name, "movies": o.movies, "series": o.series, "videos": o.videos, "atLogin": o.at_login, "internet": o.internet, "server": o.server});
        self.as_mut().set_options(QString::from(&opts.to_string()));
        let Some(svc) = svc() else {
            return super::native::ffi::kinora_tray_update(o.enabled, "");
        };
        let (nearby, peers, streaming, line) = {
            let peers = svc.peers.lock().unwrap();
            let watching = svc.watching.lock().unwrap();
            // The tray menu's "<device> is watching <title>".
            let line = watching.iter().next().map_or_else(String::new, |(id, title)| {
                let name = peers.get(id).map_or("A device", |p| p.name.as_str());
                if title.is_empty() { format!("{name} is watching") } else { format!("{name} is watching {title}") }
            });
            (
                nearby_json(&svc.found.lock().unwrap(), peers.all()),
                peers_json(peers.all(), &svc.online.lock().unwrap(), &watching),
                !watching.is_empty(),
                line,
            )
        };
        super::native::ffi::kinora_tray_update(o.enabled, &line);
        self.as_mut().set_nearby(QString::from(&nearby.to_string()));
        self.as_mut().set_peers(QString::from(&peers.to_string()));
        if streaming != self.rust().awake.is_some() {
            self.as_mut().rust_mut().awake = streaming.then(KeepAwake::new);
        }
    }

    pub fn download(self: Pin<&mut Self>, id: &QString, name: &QString, paths: &QString, folder: &QString) {
        let paths: Vec<String> = serde_json::from_str(&paths.to_string()).unwrap_or_default();
        let folder = folder.to_string();
        let folder = (!folder.is_empty()).then(|| PathBuf::from(crate::bridge::player::normalize_target(&folder)));
        downloads::start(id.to_string(), name.to_string(), paths, folder);
    }

    pub fn cancel_download(self: Pin<&mut Self>, id: &QString) {
        downloads::cancel(&id.to_string());
    }

    pub fn download_folder(self: Pin<&mut Self>, series: bool) -> QString {
        QString::from(&*downloads::folder(series).to_string_lossy())
    }

    pub fn set_download_folder(self: Pin<&mut Self>, series: bool, folder: &QString) {
        let folder = folder.to_string();
        let folder = if folder.is_empty() { folder } else { crate::bridge::player::normalize_target(&folder) };
        crate::bridge::settings::update(|s| if series { s.download_series = folder } else { s.download_movies = folder });
    }

    pub fn set_enabled(mut self: Pin<&mut Self>, on: bool) {
        change_options(|o| o.enabled = on);
        self.as_mut().refresh();
        let Some(svc) = svc() else { return };
        svc.sharing.store(on, Ordering::SeqCst);
        kinora_core::share::server::library_changed(); // waiting requests end when sharing stops
        if on {
            crate::RT.spawn(svc.serve());
        } else {
            crate::RT.spawn(svc.stop_serving());
        }
    }

    pub fn set_option(self: Pin<&mut Self>, key: &QString, json: &QString) {
        let Ok(value) = serde_json::from_str::<Value>(&json.to_string()) else { return };
        let key = key.to_string();
        if key == "enabled" {
            return self.set_enabled(value.as_bool().unwrap_or(false));
        }
        change_options(|o| {
            let mut obj = serde_json::to_value(&*o).unwrap_or_default();
            obj[key.as_str()] = value;
            match serde_json::from_value::<Options>(obj) {
                Ok(new) => *o = new,
                Err(e) => eprintln!("kinora: bad value for sharing option {key}: {e}"),
            }
            if o.name.trim().is_empty() {
                o.name = device_name();
            }
            o.server = o.server.trim().to_string();
            o.name = o.name.trim().chars().take(64).collect();
        });
        kinora_core::share::server::library_changed(); // the shared categories may have changed
        if key == "name"
            && let Some(svc) = svc()
        {
            crate::RT.spawn(async { svc.announce() });
        }
        if (key == "internet" || key == "server")
            && let Some(svc) = svc()
        {
            crate::RT.spawn(async { svc.restart_net() });
        }
        if key == "atLogin" {
            let on = options().at_login;
            crate::RT.spawn_blocking(move || {
                if let Err(e) = crate::platform::autostart::set(on) {
                    let text = format!("Could not change the start at login: {e}");
                    queue(move |s| s.set_error(QString::from(&text)));
                }
            });
        }
        self.refresh();
    }

    pub fn connect_to(mut self: Pin<&mut Self>, id: &QString) {
        let Some(svc) = svc() else { return };
        let id = id.to_string();
        let Some(found) = svc.found.lock().unwrap().get(&id).cloned() else { return };
        // The error would land in the open dialog (and hide its buttons), so this is only logged; the
        // dialog is modal, so this is a click racing a pairing request that just opened.
        if !claim_dialog(&mut DIALOG.lock().unwrap(), "connect") {
            return eprintln!("kinora: Finish the open pairing first.");
        }
        self.as_mut().set_error(QString::default());
        let dialog = json!({"kind": "connect", "id": id, "name": found.name, "code": "", "waiting": false});
        self.as_mut().set_pairing(QString::from(&dialog.to_string()));
        pair(svc, Target::Nearby(found));
    }

    pub fn connect_code(mut self: Pin<&mut Self>, code: &QString) {
        let Some(svc) = svc() else { return };
        let code = code.to_string();
        if code.trim().is_empty() {
            return;
        }
        if !claim_dialog(&mut DIALOG.lock().unwrap(), "connect") {
            return eprintln!("kinora: Finish the open pairing first.");
        }
        self.as_mut().set_error(QString::default());
        // The id and name follow once the server found the device.
        let dialog = json!({"kind": "connect", "id": "", "name": "the other device", "code": "", "waiting": false});
        self.as_mut().set_pairing(QString::from(&dialog.to_string()));
        pair(svc, Target::Code(code));
    }

    pub fn new_code(mut self: Pin<&mut Self>) {
        let Some(net) = svc().and_then(|s| s.net()) else { return };
        self.as_mut().set_error(QString::default());
        crate::RT.spawn(async move {
            match net.offer(&options().name).await {
                Ok(code) => {
                    let c = code.clone();
                    queue(move |s| s.set_code(QString::from(&c)));
                    // It runs out after 10 minutes: it leaves Settings then (unless a newer one shows).
                    tokio::time::sleep(Duration::from_secs(kinora_core::share::net::CODE_SECS)).await;
                    queue(move |s| {
                        if s.code().to_string() == code {
                            s.set_code(QString::default());
                        }
                    });
                }
                Err(e) => {
                    let text = e.to_string();
                    queue(move |s| s.set_error(QString::from(&text)));
                }
            }
        });
    }

    pub fn close_code(mut self: Pin<&mut Self>) {
        self.as_mut().set_code(QString::default());
        if let Some(net) = svc().and_then(|s| s.net()) {
            crate::RT.spawn(async move { net.withdraw().await });
        }
    }

    pub fn cancel_pairing(mut self: Pin<&mut Self>) {
        if let Some(svc) = svc() {
            if let Some(task) = svc.connecting.lock().unwrap().take() {
                task.abort();
            }
            svc.confirm.lock().unwrap().take();
            if let Some(tx) = svc.answer.lock().unwrap().take() {
                let _ = tx.send(false);
            }
        }
        self.as_mut().set_error(QString::default());
        self.clear_pairing();
    }

    pub fn answer_pairing(self: Pin<&mut Self>, allow: bool) {
        let Some(svc) = svc() else { return };
        let kind = serde_json::from_str::<Value>(&self.pairing().to_string()).ok().and_then(|d| d["kind"].as_str().map(String::from));
        match kind.as_deref() {
            Some("allow") => {
                if let Some(tx) = svc.answer.lock().unwrap().take() {
                    let _ = tx.send(allow);
                }
                self.clear_pairing();
            }
            Some("connect") if allow => {
                let tx = svc.confirm.lock().unwrap().take();
                if let Some(tx) = tx {
                    let _ = tx.send(true);
                    let id = self.pairing_id();
                    self.update_connect(&id, |d| d["waiting"] = true.into());
                }
            }
            Some("connect") => self.cancel_pairing(),
            _ => {}
        }
    }

    pub fn remove_peer(self: Pin<&mut Self>, id: &QString) {
        let Some(svc) = svc() else { return };
        unpair(svc, &id.to_string());
        super::library::republish_later();
        self.refresh();
    }

    fn pairing_id(&self) -> String {
        serde_json::from_str::<Value>(&self.pairing().to_string()).ok().and_then(|d| d["id"].as_str().map(String::from)).unwrap_or_default()
    }

    /// Changes the Connect dialog for device `id` (if it is still the open one).
    fn update_connect(self: Pin<&mut Self>, id: &str, f: impl FnOnce(&mut Value)) {
        let Ok(mut d) = serde_json::from_str::<Value>(&self.pairing().to_string()) else { return };
        if d["kind"] == "connect" && d["id"] == id {
            f(&mut d);
            self.set_pairing(QString::from(&d.to_string()));
        }
    }

    /// Closes the dialog if it is of `kind` (an error stays up until Cancel).
    fn close_dialog(self: Pin<&mut Self>, kind: &str) {
        let open = serde_json::from_str::<Value>(&self.pairing().to_string()).is_ok_and(|d| d["kind"] == kind);
        if open && self.error().is_empty() {
            self.clear_pairing();
        }
    }

    /// Closes the pairing dialog, whichever it is.
    fn clear_pairing(self: Pin<&mut Self>) {
        *DIALOG.lock().unwrap() = None;
        self.set_pairing(QString::default());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use kinora_core::library::models::Kind;

    fn found(id: &str, name: &str) -> Found {
        Found { id: id.into(), name: name.into(), addr: "192.168.1.5:47821".parse().unwrap(), protocol: 1 }
    }

    fn peer(id: &str, name: &str) -> Peer {
        Peer { id: id.into(), name: name.into(), fingerprint: "f".into(), added: Default::default() }
    }

    #[test]
    fn device_lists_for_qml() {
        let found: HashMap<String, Found> = [found("b", "pc"), found("a", "Laptop")].into_iter().map(|f| (f.id.clone(), f)).collect();
        let peers = [peer("b", "PC"), peer("c", "Attic")];
        assert_eq!(
            nearby_json(&found, &peers),
            json!([{"id": "a", "name": "Laptop", "paired": false}, {"id": "b", "name": "pc", "paired": true}])
        );
        let online = HashSet::from(["b".to_string()]);
        let watching = HashMap::from([("b".to_string(), "Film".to_string())]);
        assert_eq!(
            peers_json(&peers, &online, &watching),
            json!([{"id": "c", "name": "Attic", "online": false, "watching": ""}, {"id": "b", "name": "PC", "online": true, "watching": "Film"}])
        );
    }

    #[test]
    fn watch_progress_does_not_change_the_shape() {
        let t = Title::new(Kind::Movie, "Film".into(), None, vec![Default::default()]);
        let mut played = t.clone();
        played.items[0].position = 600.0;
        played.items[0].duration = 5400.0;
        played.items[0].watched = true;
        played.items[0].last_played = Some(Default::default());
        assert_eq!(shape(std::slice::from_ref(&t)), shape(&[played]));
        let mut renamed = t.clone();
        renamed.name = "Other".into();
        assert_ne!(shape(std::slice::from_ref(&t)), shape(&[renamed]));
        assert_ne!(shape(std::slice::from_ref(&t)), shape(&[]));
    }

    #[test]
    fn data_is_kept_only_for_paired_devices() {
        let peers = [peer("a", "PC"), peer("b", "Laptop")];
        assert!(is_paired(&peers, "a"));
        assert!(!is_paired(&peers, "c"));
        assert!(!is_paired(&peers[1..], "a")); // removed
        assert!(!is_paired(&[], "a"));
    }

    #[test]
    fn one_pairing_dialog_at_a_time() {
        let mut open = None;
        assert!(claim_dialog(&mut open, "connect"));
        // A pairing request while Connect is open is denied; the Connect dialog stays.
        assert!(!claim_dialog(&mut open, "allow"));
        assert_eq!(open, Some("connect"));
        open = None;
        assert!(claim_dialog(&mut open, "allow"));
        // Connect while the Allow dialog is open is refused.
        assert!(!claim_dialog(&mut open, "connect"));
        assert_eq!(open, Some("allow"));
    }

    #[test]
    fn remote_targets_play_through_the_relay() {
        let rt = tokio::runtime::Runtime::new().unwrap();
        let relay = rt.block_on(Relay::start(Arc::new(|_: &str| None))).unwrap();
        let url = resolve("kinora://pc/ab", Some(&relay)).unwrap();
        assert!(url.starts_with("http://127.0.0.1:") && url.ends_with("/pc/ab"), "{url}");
        assert_eq!(resolve("kinora://pc/ab", None), None);
        assert_eq!(resolve("/films/a.mkv", None).as_deref(), Some("/films/a.mkv"));
        assert_eq!(resolve("https://x.tv/a.m3u8", Some(&relay)).as_deref(), Some("https://x.tv/a.m3u8"));
        drop(relay);
    }

    #[test]
    fn peer_images_stay_in_their_cache() {
        let mut t = Title::new(Kind::Movie, "Film".into(), None, vec![Default::default()]);
        t.poster_file = Some("w500_a.jpg".into());
        t.backdrop_file = Some("../../etc/passwd".into());
        t.items[0].still_file = Some(".hidden".into());
        let mut bad = Title::new(Kind::Movie, "Other".into(), None, vec![Default::default(), Default::default()]);
        bad.poster_file = Some("%2e%2e%2fx.jpg".into());
        bad.backdrop_file = Some("a b.jpg".into());
        bad.items[0].still_file = Some("x?y.jpg".into());
        bad.items[1].still_file = Some("x#y\n".into());
        let lib = export::library(&[t, bad], Shared { movies: true, series: true, videos: true });
        let lib = localize(lib, "pc");
        assert_eq!(image_names(&lib), ["w500_a.jpg"]);
        assert_eq!(lib.titles[0].poster_file.as_deref(), Some("../share/peers/pc/images/w500_a.jpg"));
        assert_eq!(lib.titles[0].backdrop_file, None);
        assert_eq!(lib.titles[0].items[0].still_file, None);
    }
}
