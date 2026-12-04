//! Two devices in one process on 127.0.0.1: pair, list, stream a byte range through the relay,
//! send progress. No window opens and no video plays.
use bytes::Bytes;
use http_body_util::{BodyExt, Empty};
use kinora_core::library::models::{Item, Kind, Title};
use kinora_core::share::client::Client;
use kinora_core::share::export::{self, Shared, WireLibrary};
use kinora_core::share::identity::Identity;
use kinora_core::share::peers::{Peer, Peers};
use kinora_core::share::progress::ProgressUpdate;
use kinora_core::share::relay::{Relay, Resolve};
use kinora_core::share::server::{self, Host};
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::{Arc, Mutex};

/// Device B: shares movies and series (not videos) and allows every pairing request.
struct HostB {
    sharing: Mutex<bool>,
    titles: Vec<Title>,
    peers: Mutex<Vec<Peer>>,
    progress: Mutex<Vec<ProgressUpdate>>,
}

const SHARED: Shared = Shared {
    movies: true,
    series: true,
    videos: false,
};

impl Host for HostB {
    fn sharing(&self) -> bool {
        *self.sharing.lock().unwrap()
    }
    fn name(&self) -> String {
        "PC".into()
    }
    fn library(&self) -> WireLibrary {
        export::library(&self.titles, SHARED)
    }
    fn file(&self, item: &str) -> Option<PathBuf> {
        export::file_for(&self.titles, SHARED, item)
    }
    fn subtitle(&self, item: &str, n: usize) -> Option<PathBuf> {
        export::subtitle_for(&self.titles, SHARED, item, n)
    }
    fn image(&self, _name: &str) -> Option<PathBuf> {
        None
    }
    fn peer(&self, fingerprint: &str) -> Option<Peer> {
        self.peers
            .lock()
            .unwrap()
            .iter()
            .find(|p| p.fingerprint == fingerprint)
            .cloned()
    }
    fn paired(&self, peer: Peer) {
        self.peers.lock().unwrap().push(peer);
    }
    fn progress(&self, _from: &Peer, update: ProgressUpdate) {
        self.progress.lock().unwrap().push(update);
    }
    fn watching(&self, _from: &Peer, _item: Option<&str>) {}
    fn ask_pair(&self, _name: String, _code: String) -> Pin<Box<dyn Future<Output = bool> + Send>> {
        Box::pin(async { true })
    }
}

async fn get(url: &str, range: &str) -> (u16, Vec<u8>) {
    let uri: hyper::Uri = url.parse().unwrap();
    let tcp = tokio::net::TcpStream::connect((uri.host().unwrap(), uri.port_u16().unwrap()))
        .await
        .unwrap();
    let (mut send, conn) = hyper::client::conn::http1::handshake(hyper_util::rt::TokioIo::new(tcp))
        .await
        .unwrap();
    tokio::spawn(conn);
    let req = hyper::Request::builder()
        .uri(uri.path())
        .header("host", "127.0.0.1")
        .header("range", range)
        .body(Empty::<Bytes>::new())
        .unwrap();
    let res = send.send_request(req).await.unwrap();
    let status = res.status().as_u16();
    (
        status,
        res.into_body().collect().await.unwrap().to_bytes().to_vec(),
    )
}

#[tokio::test]
async fn pair_list_stream_and_progress() {
    let (da, db, files) = (
        tempfile::tempdir().unwrap(),
        tempfile::tempdir().unwrap(),
        tempfile::tempdir().unwrap(),
    );
    let a = Arc::new(Identity::load_or_create(da.path()).unwrap());
    let b = Arc::new(Identity::load_or_create(db.path()).unwrap());

    let movie = files.path().join("Film.2020.mkv");
    let data: Vec<u8> = (0..1024 * 1024).map(|i| (i % 251) as u8).collect();
    std::fs::write(&movie, &data).unwrap();
    let clip = files.path().join("clip.mp4");
    std::fs::write(&clip, b"clip").unwrap();
    let (movie, clip) = (
        movie.to_str().unwrap().to_string(),
        clip.to_str().unwrap().to_string(),
    );
    let item = |path: &str| Item {
        path: path.into(),
        ..Default::default()
    };
    let host = Arc::new(HostB {
        sharing: Mutex::new(true),
        titles: vec![
            Title::new(Kind::Movie, "Film".into(), Some(2020), vec![item(&movie)]),
            Title::new(Kind::Video, "Clip".into(), None, vec![item(&clip)]),
        ],
        peers: Mutex::default(),
        progress: Mutex::default(),
    });
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(server::serve(listener, b.clone(), host.clone()));

    // A pairs with B and remembers it.
    let code = Mutex::new(String::new());
    let peer = Client::new(a.clone(), addr, None)
        .pair("Laptop", |c| *code.lock().unwrap() = c)
        .await
        .unwrap();
    assert_eq!(code.lock().unwrap().len(), 6);
    assert_eq!(
        (peer.id.as_str(), peer.fingerprint.as_str()),
        (b.device_id.as_str(), b.fingerprint.as_str())
    );
    let mut peers = Peers::load(da.path().join("peers.json"));
    peers.add(peer.clone());
    assert_eq!(host.peers.lock().unwrap()[0].fingerprint, a.fingerprint);

    // The library: only the movie, by ID.
    let client = Client::new(a.clone(), addr, Some(peer.fingerprint.clone())).named(&peer.name);
    let lib = client.library(0).await.unwrap().unwrap();
    assert_eq!(lib.titles.len(), 1);
    let id = lib.titles[0].items[0].id.clone();
    assert_eq!(id, export::item_id(&movie));

    // A byte range through the relay.
    let peers = Arc::new(Mutex::new(peers));
    let (me, p) = (a.clone(), peers.clone());
    let resolve: Resolve = Arc::new(move |peer_id: &str| {
        let fp = p.lock().unwrap().get(peer_id)?.fingerprint.clone();
        Some(Client::new(me.clone(), addr, Some(fp)))
    });
    let relay = Relay::start(resolve).await.unwrap();
    let (status, body) = get(&relay.url(&peer.id, &id), "bytes=1000-1999").await;
    assert_eq!(status, 206);
    assert_eq!(body, data[1000..2000]);

    // An item of a category B does not share.
    assert_eq!(
        get(&relay.url(&peer.id, &export::item_id(&clip)), "bytes=0-1")
            .await
            .0,
        404
    );

    // Progress reaches B with the same time.
    let at = chrono::Utc::now();
    let u = ProgressUpdate {
        item: id.clone(),
        position: 600.0,
        duration: 6000.0,
        watched: None,
        at,
    };
    client.progress(&u).await.unwrap();
    assert_eq!(host.progress.lock().unwrap()[0].at, at);

    // Sharing off on B.
    *host.sharing.lock().unwrap() = false;
    let err = client.library(0).await.unwrap_err();
    assert_eq!(err.to_string(), "Sharing is off on that device.");
}
