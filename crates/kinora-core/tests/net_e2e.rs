//! Internet sharing in one process: a real kinora-connect on 127.0.0.1 and three devices. The PC
//! gives a code, the laptop uses it, they pair and the laptop lists and streams over QUIC; later it
//! dials the PC by fingerprint. A stranger is refused, and wrong codes are limited.
use http_body_util::BodyExt;
use hyper::header::HeaderValue;
use kinora_core::library::models::{Item, Kind, Title};
use kinora_core::share::client::Client;
use kinora_core::share::export::{Shared, Snapshot};
use kinora_core::share::identity::Identity;
use kinora_core::share::net::{Net, Status};
use kinora_core::share::peers::Peer;
use kinora_core::share::progress::ProgressUpdate;
use kinora_core::share::server::{Host, Server};
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::Duration;

struct Dev {
    name: &'static str,
    snapshot: Arc<Snapshot>,
    peers: Mutex<Vec<Peer>>,
}

impl Host for Dev {
    fn sharing(&self) -> bool {
        true
    }
    fn name(&self) -> String {
        self.name.into()
    }
    fn snapshot(&self) -> Arc<Snapshot> {
        self.snapshot.clone()
    }
    fn peer(&self, fingerprint: &str) -> Option<Peer> {
        self.peers.lock().unwrap().iter().find(|p| p.fingerprint == fingerprint).cloned()
    }
    fn paired(&self, peer: Peer) {
        self.peers.lock().unwrap().push(peer);
    }
    fn progress(&self, _from: &Peer, _update: ProgressUpdate) {}
    fn watching(&self, _from: &Peer, _item: Option<&str>) {}
    fn ask_pair(&self, _name: String, _code: String) -> Pin<Box<dyn Future<Output = bool> + Send>> {
        Box::pin(async { true }) // Allow
    }
}

struct Device {
    id: Arc<Identity>,
    host: Arc<Dev>,
    net: Arc<Net>,
    _dir: tempfile::TempDir,
}

async fn device(name: &'static str, snapshot: Snapshot, server: &str) -> Device {
    let dir = tempfile::tempdir().unwrap();
    let id = Arc::new(Identity::load_or_create(dir.path()).unwrap());
    let host = Arc::new(Dev { name, snapshot: Arc::new(snapshot), peers: Mutex::default() });
    let net = Net::start_on(
        id.clone(),
        server.parse().unwrap(),
        Server::new(id.clone(), host.clone()),
        "127.0.0.1:0".parse().unwrap(),
    )
    .unwrap();
    let mut status = net.status();
    tokio::time::timeout(Duration::from_secs(10), status.wait_for(|s| *s == Status::Online))
        .await
        .expect("connected to the server in time")
        .unwrap();
    Device { id, host, net, _dir: dir }
}

const ALL: Shared = Shared { movies: true, series: true, videos: true };

#[tokio::test]
async fn pair_by_code_then_watch_over_quic() {
    let data_dir = tempfile::tempdir().unwrap();
    let opts = kinora_connect::server::Options {
        listen: "127.0.0.1:0".parse().unwrap(),
        data: data_dir.path().to_path_buf(),
        max: 100,
    };
    let rendezvous = kinora_connect::server::start(&opts).await.unwrap();
    let server = format!("127.0.0.1:{}#{}", rendezvous.addr.port(), rendezvous.fingerprint);

    let files = tempfile::tempdir().unwrap();
    let movie = files.path().join("Film.2020.mkv");
    let data: Vec<u8> = (0..512 * 1024).map(|i| (i % 251) as u8).collect();
    std::fs::write(&movie, &data).unwrap();
    let item = Item { path: movie.to_str().unwrap().into(), ..Default::default() };
    let films = Snapshot::new(
        &[Title::new(Kind::Movie, "Film".into(), Some(2020), vec![item])],
        ALL,
        files.path().to_path_buf(),
    );
    let empty = || Snapshot::new(&[], ALL, files.path().to_path_buf());

    let pc = device("PC", films, &server).await;
    let laptop = device("Laptop", empty(), &server).await;

    // The PC gives a code; the laptop finds the PC with it.
    let code = pc.net.offer("PC").await.unwrap();
    assert_eq!(code.len(), 9, "{code}");
    let (conn, fp, name) = laptop.net.connect_code(&code.to_lowercase()).await.unwrap();
    assert_eq!((fp.as_str(), name.as_str()), (pc.id.fingerprint.as_str(), "PC"));
    // Not paired yet: a stranger, allowed a few streams at once from the handshake on.
    let mut open = Vec::new();
    for _ in 0..kinora_core::share::server::STRANGER_STREAMS {
        open.push(conn.open_bi().await.unwrap());
    }
    assert!(tokio::time::timeout(Duration::from_millis(300), conn.open_bi()).await.is_err());
    drop(open);

    // The LAN pairing, over the internet connection.
    let shown = Mutex::new(String::new());
    let peer = Client::for_pairing_net(laptop.id.clone(), laptop.net.clone(), fp.clone())
        .pair("Laptop", |c| {
            *shown.lock().unwrap() = c;
            async { true } // "Codes match"
        })
        .await
        .unwrap();
    assert_eq!(shown.lock().unwrap().len(), 6);
    assert_eq!(peer.fingerprint, pc.id.fingerprint);
    assert_eq!(pc.host.peers.lock().unwrap()[0].fingerprint, laptop.id.fingerprint);
    laptop.host.paired(peer.clone());

    // A code works once.
    let err = laptop.net.connect_code(&code).await.unwrap_err().to_string();
    assert_eq!(err, "That code is not valid. Ask for a new one.");

    // Library and a byte range over QUIC.
    let c = Client::remote(laptop.id.clone(), laptop.net.clone(), fp.clone()).named("PC");
    let lib = c.library(0, Duration::ZERO).await.unwrap().unwrap();
    assert_eq!(lib.titles.len(), 1);
    // Paired on the connection it came in on: no longer held to a stranger's few streams.
    tokio::time::sleep(Duration::from_millis(100)).await;
    let mut open = Vec::new();
    for _ in 0..10 {
        let s = tokio::time::timeout(Duration::from_secs(2), conn.open_bi()).await;
        open.push(s.expect("more streams once paired").unwrap());
    }
    drop(open);
    let id = lib.titles[0].items[0].id.clone();
    let res = c.file(&id, None, Some(HeaderValue::from_static("bytes=1000-200999"))).await.unwrap();
    assert_eq!(res.status(), 206);
    assert_eq!(res.into_body().collect().await.unwrap().to_bytes(), data[1000..201000]);

    // A new connection by fingerprint: the PC accepts its paired laptop.
    laptop.net.live(&fp).unwrap().close(0u32.into(), b"");
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert!(laptop.net.live(&fp).is_none());
    assert!(c.library(0, Duration::ZERO).await.unwrap().is_some());
    // A LAN address that does not answer falls back to the internet.
    let dead = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
    let both = Client::new(laptop.id.clone(), dead, fp.clone()).or_net(laptop.net.clone());
    assert!(both.library(0, Duration::ZERO).await.unwrap().is_some());

    // A stranger who knows the PC's fingerprint is refused (it never learns the PC's address).
    let stranger = device("Stranger", empty(), &server).await;
    let err = Client::remote(stranger.id.clone(), stranger.net.clone(), fp.clone())
        .library(0, Duration::ZERO)
        .await
        .unwrap_err();
    assert!(matches!(err, kinora_core::Error::Offline), "{err}");

    // A withdrawn code is gone.
    let code = pc.net.offer("PC").await.unwrap();
    pc.net.withdraw().await;
    tokio::time::sleep(Duration::from_millis(100)).await;
    let err = laptop.net.connect_code(&code).await.unwrap_err().to_string();
    assert_eq!(err, "That code is not valid. Ask for a new one.");

    // Wrong codes: five per IP address (all devices here are 127.0.0.1, which has used two
    // above), then a minute's wait.
    for _ in 0..3 {
        let err = stranger.net.connect_code("AAAA-AAAA").await.unwrap_err().to_string();
        assert_eq!(err, "That code is not valid. Ask for a new one.");
    }
    let err = stranger.net.connect_code("AAAA-AAAA").await.unwrap_err().to_string();
    assert_eq!(err, "Too many tries. Wait a minute.");

    // Stopped (internet sharing turned off): the PC cannot be reached any more.
    pc.net.stop();
    tokio::time::sleep(Duration::from_millis(300)).await;
    let err = c.library(0, Duration::ZERO).await.unwrap_err();
    assert!(matches!(err, kinora_core::Error::Offline), "{err}");

    // A server with another key is refused.
    let other = format!("127.0.0.1:{}#{}", rendezvous.addr.port(), "00".repeat(32));
    let dir = tempfile::tempdir().unwrap();
    let id = Arc::new(Identity::load_or_create(dir.path()).unwrap());
    let host = Arc::new(Dev { name: "X", snapshot: Arc::new(empty()), peers: Mutex::default() });
    let net = Net::start_on(id.clone(), other.parse().unwrap(), Server::new(id, host), "127.0.0.1:0".parse().unwrap()).unwrap();
    let mut status = net.status();
    let s = tokio::time::timeout(Duration::from_secs(10), status.wait_for(|s| matches!(s, Status::Failed(_))))
        .await
        .unwrap()
        .unwrap()
        .clone();
    assert_eq!(s, Status::Failed(kinora_core::share::net::SERVER_CHANGED.into()));
}
