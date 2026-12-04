//! The HTTPS server other devices talk to: mutual TLS 1.3, every route except pairing needs a
//! paired client certificate (authorized by fingerprint through `Host::peer`).
use crate::share::export::WireLibrary;
use crate::share::identity::{self, Identity};
use crate::share::pairing;
use crate::share::peers::Peer;
use crate::share::progress::ProgressUpdate;
use crate::share::tls;
use bytes::Bytes;
use http_body_util::{BodyExt, Full, Limited, channel::Channel};
use hyper::body::Incoming;
use hyper::header::{self, HeaderValue};
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::{TokioIo, TokioTimer};
use serde::Deserialize;
use std::future::Future;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncSeekExt};

pub type Body = http_body_util::combinators::BoxBody<Bytes, std::io::Error>;

/// How long the user has to answer, and how long a started pairing waits for its finish.
const PAIR_TIMEOUT: Duration = Duration::from_secs(60);
/// No new pairing request this long after a Deny.
const DENY_COOLDOWN: Duration = Duration::from_secs(10);
const CHUNK: usize = 256 * 1024;
/// Largest request body (pairing, progress).
const MAX_BODY: usize = 64 * 1024;

/// What the server needs from the app.
pub trait Host: Send + Sync + 'static {
    fn sharing(&self) -> bool;
    fn name(&self) -> String;
    fn library(&self) -> WireLibrary;
    fn file(&self, item: &str) -> Option<PathBuf>;
    fn subtitle(&self, item: &str, n: usize) -> Option<PathBuf>;
    fn image(&self, name: &str) -> Option<PathBuf>;
    fn peer(&self, fingerprint: &str) -> Option<Peer>;
    fn paired(&self, peer: Peer);
    fn progress(&self, from: &Peer, update: ProgressUpdate);
    fn watching(&self, from: &Peer, item: Option<&str>);
    /// Ask the user; resolves true on Allow. At most one call at a time.
    fn ask_pair(&self, name: String, code: String) -> Pin<Box<dyn Future<Output = bool> + Send>>;
}

/// A started pairing (`/v1/pair/start`) that waits for its `/v1/pair/finish`.
struct Pending {
    fingerprint: String,
    name: String,
    commit: String,
    nonce: String,
    created: Instant,
}

#[derive(Default)]
struct PairState {
    pending: Option<Pending>,
    /// The user is being asked (one dialog at a time).
    asking: bool,
    denied_at: Option<Instant>,
}

struct Ctx {
    id: Arc<Identity>,
    host: Arc<dyn Host>,
    pair: Mutex<PairState>,
}

/// Accepts connections until the task is dropped.
pub async fn serve(listener: tokio::net::TcpListener, id: Arc<Identity>, host: Arc<dyn Host>) {
    let acceptor = tokio_rustls::TlsAcceptor::from(tls::server_config(&id));
    let ctx = Arc::new(Ctx {
        id,
        host,
        pair: Mutex::default(),
    });
    loop {
        let Ok((tcp, _)) = listener.accept().await else {
            tokio::time::sleep(Duration::from_millis(100)).await; // e.g. too many open files
            continue;
        };
        let (acceptor, ctx) = (acceptor.clone(), ctx.clone());
        tokio::spawn(async move {
            let Ok(Ok(tls)) =
                tokio::time::timeout(Duration::from_secs(10), acceptor.accept(tcp)).await
            else {
                return;
            };
            let Some(fp) = tls::peer_fingerprint(tls.get_ref().1.peer_certificates()) else {
                return;
            };
            let service = hyper::service::service_fn(move |req| {
                let (ctx, fp) = (ctx.clone(), fp.clone());
                async move { Ok::<_, std::convert::Infallible>(handle(ctx, &fp, req).await) }
            });
            let _ = hyper::server::conn::http1::Builder::new()
                .timer(TokioTimer::new())
                .serve_connection(TokioIo::new(tls), service)
                .await;
        });
    }
}

/// `Range: bytes=…` → inclusive (start, end) clamped to `len`; None when unsatisfiable or not a
/// single byte range.
pub fn parse_range(header: &str, len: u64) -> Option<(u64, u64)> {
    let spec = header.trim().strip_prefix("bytes=")?;
    if len == 0 || spec.contains(',') {
        return None;
    }
    let (a, b) = spec.split_once('-')?;
    let (a, b) = (a.trim(), b.trim());
    if a.is_empty() {
        let n: u64 = b.parse().ok()?;
        return (n > 0).then(|| (len.saturating_sub(n), len - 1));
    }
    let start: u64 = a.parse().ok()?;
    let end = if b.is_empty() {
        len - 1
    } else {
        b.parse::<u64>().ok()?.min(len - 1)
    };
    (start < len && start <= end).then_some((start, end))
}

fn status(code: StatusCode) -> Response<Body> {
    let mut r = Response::new(empty());
    *r.status_mut() = code;
    r
}

fn empty() -> Body {
    Full::new(Bytes::new()).map_err(|e| match e {}).boxed()
}

fn json(value: &impl serde::Serialize) -> Response<Body> {
    let data = serde_json::to_vec(value).unwrap_or_default();
    let mut r = Response::new(Full::new(Bytes::from(data)).map_err(|e| match e {}).boxed());
    r.headers_mut().insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("application/json"),
    );
    r
}

async fn read_json<T: serde::de::DeserializeOwned>(req: Request<Incoming>) -> Option<T> {
    let body = Limited::new(req.into_body(), MAX_BODY)
        .collect()
        .await
        .ok()?;
    serde_json::from_slice(&body.to_bytes()).ok()
}

async fn handle(ctx: Arc<Ctx>, fp: &str, req: Request<Incoming>) -> Response<Body> {
    let path = req.uri().path().to_string();
    match (req.method(), path.as_str()) {
        (&Method::POST, "/v1/pair/start") => return pair_start(&ctx, fp, req).await,
        (&Method::POST, "/v1/pair/finish") => return pair_finish(&ctx, fp, req).await,
        _ => {}
    }
    let Some(peer) = ctx.host.peer(fp) else {
        return status(StatusCode::FORBIDDEN);
    };
    if !ctx.host.sharing() {
        return status(StatusCode::SERVICE_UNAVAILABLE);
    }
    let parts: Vec<&str> = path.trim_start_matches('/').split('/').collect();
    let range = req.headers().get(header::RANGE).cloned();
    match (req.method(), parts.as_slice()) {
        (&Method::GET, ["v1", "library"]) => {
            let since = req.uri().query().and_then(|q| {
                q.split('&')
                    .find_map(|kv| kv.strip_prefix("since=")?.parse::<u64>().ok())
            });
            let lib = ctx.host.library();
            if since == Some(lib.version) {
                status(StatusCode::NO_CONTENT)
            } else {
                json(&lib)
            }
        }
        (&Method::GET, ["v1", "image", name]) => match ctx.host.image(name) {
            Some(p) => match tokio::fs::read(p).await {
                Ok(data) => {
                    Response::new(Full::new(Bytes::from(data)).map_err(|e| match e {}).boxed())
                }
                Err(_) => status(StatusCode::NOT_FOUND),
            },
            None => status(StatusCode::NOT_FOUND),
        },
        (&Method::GET, ["v1", "file", item]) => {
            let file = ctx.host.file(item);
            send_file(&ctx, peer, fp, file, range, Some(item.to_string())).await
        }
        (&Method::GET, ["v1", "file", item, "sub", n]) => {
            let file = n.parse().ok().and_then(|n| ctx.host.subtitle(item, n));
            send_file(&ctx, peer, fp, file, range, None).await
        }
        (&Method::POST, ["v1", "progress"]) => match read_json::<ProgressUpdate>(req).await {
            Some(u) => {
                ctx.host.progress(&peer, u);
                status(StatusCode::NO_CONTENT)
            }
            None => status(StatusCode::BAD_REQUEST),
        },
        _ => status(StatusCode::NOT_FOUND),
    }
}

/// Streams `file` (or the requested range) in 256 KiB chunks. Stops at once when the peer is
/// removed or sharing is turned off (the short body closes the connection).
async fn send_file(
    ctx: &Arc<Ctx>,
    peer: Peer,
    fp: &str,
    file: Option<PathBuf>,
    range: Option<HeaderValue>,
    watching: Option<String>,
) -> Response<Body> {
    let Some(path) = file else {
        return status(StatusCode::NOT_FOUND);
    };
    let Ok(mut f) = tokio::fs::File::open(&path).await else {
        return status(StatusCode::NOT_FOUND);
    };
    let Ok(len) = f.metadata().await.map(|m| m.len()) else {
        return status(StatusCode::NOT_FOUND);
    };
    let (code, start, count) = match range {
        None => (StatusCode::OK, 0, len),
        Some(h) => match h.to_str().ok().and_then(|h| parse_range(h, len)) {
            Some((a, b)) => (StatusCode::PARTIAL_CONTENT, a, b - a + 1),
            None => {
                let mut r = status(StatusCode::RANGE_NOT_SATISFIABLE);
                r.headers_mut()
                    .insert(header::CONTENT_RANGE, hv(&format!("bytes */{len}")));
                return r;
            }
        },
    };
    if start > 0 && f.seek(std::io::SeekFrom::Start(start)).await.is_err() {
        return status(StatusCode::INTERNAL_SERVER_ERROR);
    }
    let (mut tx, body) = Channel::<Bytes, std::io::Error>::new(2);
    let (host, fp) = (ctx.host.clone(), fp.to_string());
    tokio::spawn(async move {
        if let Some(item) = &watching {
            host.watching(&peer, Some(item));
        }
        let mut left = count;
        let mut buf = vec![0u8; CHUNK];
        while left > 0 && host.sharing() && host.peer(&fp).is_some() {
            let want = buf.len().min(usize::try_from(left).unwrap_or(usize::MAX));
            let n = match f.read(&mut buf[..want]).await {
                Ok(0) | Err(_) => break,
                Ok(n) => n,
            };
            if tx
                .send_data(Bytes::copy_from_slice(&buf[..n]))
                .await
                .is_err()
            {
                break;
            }
            left -= n as u64;
        }
        if left > 0 {
            tx.abort(std::io::Error::other("stopped"));
        }
        if watching.is_some() {
            host.watching(&peer, None);
        }
    });
    let mut r = Response::new(body.boxed());
    *r.status_mut() = code;
    let h = r.headers_mut();
    h.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    h.insert(header::CONTENT_LENGTH, HeaderValue::from(count));
    if code == StatusCode::PARTIAL_CONTENT {
        h.insert(
            header::CONTENT_RANGE,
            hv(&format!("bytes {start}-{}/{len}", start + count - 1)),
        );
    }
    r
}

fn hv(s: &str) -> HeaderValue {
    HeaderValue::from_str(s).expect("ASCII header")
}

#[derive(Deserialize)]
struct StartRequest {
    name: String,
    commit: String,
}

#[derive(Deserialize)]
struct FinishRequest {
    nonce: String,
}

impl PairState {
    fn drop_expired(&mut self) {
        if self
            .pending
            .as_ref()
            .is_some_and(|p| p.created.elapsed() > PAIR_TIMEOUT)
        {
            self.pending = None;
        }
    }
}

/// Step 1: the client commits to its nonce; the server answers with its own.
async fn pair_start(ctx: &Ctx, fp: &str, req: Request<Incoming>) -> Response<Body> {
    if !ctx.host.sharing() {
        return status(StatusCode::SERVICE_UNAVAILABLE);
    }
    let Some(r) = read_json::<StartRequest>(req).await else {
        return status(StatusCode::BAD_REQUEST);
    };
    let mut st = ctx.pair.lock().expect("pair state");
    st.drop_expired();
    // The same device may start again (it cancelled); anyone else waits for the open one.
    if st.asking || st.pending.as_ref().is_some_and(|p| p.fingerprint != fp) {
        return status(StatusCode::CONFLICT);
    }
    if st.denied_at.is_some_and(|t| t.elapsed() < DENY_COOLDOWN) {
        return status(StatusCode::TOO_MANY_REQUESTS);
    }
    let nonce = pairing::nonce();
    st.pending = Some(Pending {
        fingerprint: fp.to_string(),
        name: r.name.trim().chars().take(64).collect(),
        commit: r.commit,
        nonce: nonce.clone(),
        created: Instant::now(),
    });
    json(&serde_json::json!({ "nonce": nonce }))
}

/// Clears `asking` when the request ends, also when the client hangs up while the dialog is open.
struct Asking<'a> {
    ctx: &'a Ctx,
    denied: bool,
}

impl Drop for Asking<'_> {
    fn drop(&mut self) {
        let mut st = self.ctx.pair.lock().expect("pair state");
        st.asking = false;
        if self.denied {
            st.denied_at = Some(Instant::now());
        }
    }
}

/// Step 2: the client reveals its nonce; the user compares the codes and answers.
async fn pair_finish(ctx: &Ctx, fp: &str, req: Request<Incoming>) -> Response<Body> {
    if !ctx.host.sharing() {
        return status(StatusCode::SERVICE_UNAVAILABLE);
    }
    let Some(r) = read_json::<FinishRequest>(req).await else {
        return status(StatusCode::BAD_REQUEST);
    };
    let (name, code) = {
        let mut st = ctx.pair.lock().expect("pair state");
        st.drop_expired();
        if st.asking {
            return status(StatusCode::CONFLICT);
        }
        let Some(p) = st.pending.take() else {
            return status(StatusCode::FORBIDDEN);
        };
        if p.fingerprint != fp || pairing::commit(&r.nonce) != p.commit {
            return status(StatusCode::FORBIDDEN);
        }
        st.asking = true;
        (
            p.name,
            pairing::code(&ctx.id.fingerprint, fp, &r.nonce, &p.nonce),
        )
    };
    let mut asking = Asking { ctx, denied: true };
    let allow = tokio::time::timeout(PAIR_TIMEOUT, ctx.host.ask_pair(name.clone(), code))
        .await
        .unwrap_or(false);
    asking.denied = !allow;
    drop(asking);
    if !allow {
        return status(StatusCode::FORBIDDEN);
    }
    ctx.host.paired(Peer {
        id: identity::device_id(fp),
        name,
        fingerprint: fp.to_string(),
        added: chrono::Utc::now(),
    });
    json(&serde_json::json!({ "id": ctx.id.device_id, "name": ctx.host.name() }))
}

/// A fake `Host` for the tests of the server, the client and the relay.
#[cfg(test)]
pub(crate) mod fake {
    use super::*;
    use crate::library::models::{Item, Kind, Title};
    use crate::share::export::{self, Shared};
    use std::collections::VecDeque;
    use std::sync::Mutex;

    pub enum Answer {
        Allow,
        Wait(tokio::sync::oneshot::Receiver<bool>),
    }

    #[derive(Default)]
    pub struct State {
        pub sharing: bool,
        pub peers: Vec<Peer>,
        pub titles: Vec<Title>,
        pub answers: VecDeque<Answer>,
        pub asked: Vec<(String, String)>,
        pub progress: Vec<(String, ProgressUpdate)>,
        pub watching: Vec<Option<String>>,
    }

    pub struct Fake {
        pub state: Mutex<State>,
        pub dir: tempfile::TempDir,
    }

    impl Fake {
        /// Sharing on, one movie `Film.mkv` (bytes 0..100) with the poster `w500_p.jpg`.
        pub fn new() -> Arc<Fake> {
            let dir = tempfile::tempdir().unwrap();
            let film = dir.path().join("Film.mkv");
            std::fs::write(&film, (0..100u8).collect::<Vec<_>>()).unwrap();
            std::fs::write(dir.path().join("w500_p.jpg"), b"poster").unwrap();
            let mut t = Title::new(
                Kind::Movie,
                "Film".into(),
                Some(2020),
                vec![Item {
                    path: film.to_str().unwrap().into(),
                    ..Default::default()
                }],
            );
            t.poster_file = Some("w500_p.jpg".into());
            let state = State {
                sharing: true,
                titles: vec![t],
                ..Default::default()
            };
            Arc::new(Fake {
                state: Mutex::new(state),
                dir,
            })
        }
        pub fn item(&self) -> String {
            let s = self.state.lock().unwrap();
            export::item_id(&s.titles[0].items[0].path)
        }
        pub fn answer(&self, a: Answer) {
            self.state.lock().unwrap().answers.push_back(a);
        }
    }

    impl Host for Fake {
        fn sharing(&self) -> bool {
            self.state.lock().unwrap().sharing
        }
        fn name(&self) -> String {
            "PC".into()
        }
        fn library(&self) -> WireLibrary {
            export::library(&self.state.lock().unwrap().titles, Shared::ALL)
        }
        fn file(&self, item: &str) -> Option<PathBuf> {
            export::file_for(&self.state.lock().unwrap().titles, Shared::ALL, item)
        }
        fn subtitle(&self, item: &str, n: usize) -> Option<PathBuf> {
            export::subtitle_for(&self.state.lock().unwrap().titles, Shared::ALL, item, n)
        }
        fn image(&self, name: &str) -> Option<PathBuf> {
            export::image_allowed(&self.library(), name).then(|| self.dir.path().join(name))
        }
        fn peer(&self, fingerprint: &str) -> Option<Peer> {
            let s = self.state.lock().unwrap();
            s.peers
                .iter()
                .find(|p| p.fingerprint == fingerprint)
                .cloned()
        }
        fn paired(&self, peer: Peer) {
            self.state.lock().unwrap().peers.push(peer);
        }
        fn progress(&self, from: &Peer, update: ProgressUpdate) {
            self.state
                .lock()
                .unwrap()
                .progress
                .push((from.id.clone(), update));
        }
        fn watching(&self, _from: &Peer, item: Option<&str>) {
            self.state
                .lock()
                .unwrap()
                .watching
                .push(item.map(String::from));
        }
        fn ask_pair(
            &self,
            name: String,
            code: String,
        ) -> Pin<Box<dyn Future<Output = bool> + Send>> {
            let mut s = self.state.lock().unwrap();
            s.asked.push((name, code));
            match s.answers.pop_front() {
                Some(Answer::Allow) => Box::pin(async { true }),
                Some(Answer::Wait(rx)) => Box::pin(async move { rx.await.unwrap_or(false) }),
                None => Box::pin(async { false }),
            }
        }
    }

    /// Serves `host` as `id` on 127.0.0.1 (random port).
    pub async fn start(id: Arc<Identity>, host: Arc<Fake>) -> std::net::SocketAddr {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(serve(listener, id, host));
        addr
    }

    pub fn identity() -> (Arc<Identity>, tempfile::TempDir) {
        let d = tempfile::tempdir().unwrap();
        (Arc::new(Identity::load_or_create(d.path()).unwrap()), d)
    }
}

#[cfg(test)]
mod tests {
    use super::fake::*;
    use super::*;
    use crate::share::{pairing, tls};
    use http_body_util::{BodyExt, Full};
    use hyper::Request;
    use rustls::pki_types::ServerName;

    #[test]
    fn ranges() {
        assert_eq!(parse_range("bytes=0-9", 100), Some((0, 9)));
        assert_eq!(parse_range("bytes=90-", 100), Some((90, 99)));
        assert_eq!(parse_range("bytes=-10", 100), Some((90, 99)));
        assert_eq!(parse_range("bytes=50-500", 100), Some((50, 99)));
        assert_eq!(parse_range("bytes=100-", 100), None);
        assert_eq!(parse_range("bytes=9-0", 100), None);
        assert_eq!(parse_range("bytes=-0", 100), None);
        assert_eq!(parse_range("items=0-1", 100), None);
        assert_eq!(parse_range("bytes=0-1,5-6", 100), None);
        assert_eq!(parse_range("bytes=0-0", 0), None);
        assert_eq!(parse_range("bytes=-500", 100), Some((0, 99)));
        assert_eq!(parse_range("bytes=a-b", 100), None);
        assert_eq!(parse_range("bytes=", 100), None);
    }

    /// One request on a new pinned mutual-TLS connection: (status, headers, body).
    async fn call(
        me: &Identity,
        server: &Identity,
        addr: std::net::SocketAddr,
        method: &str,
        path: &str,
        body: &str,
        range: Option<&str>,
    ) -> (u16, hyper::HeaderMap, Vec<u8>) {
        let tcp = tokio::net::TcpStream::connect(addr).await.unwrap();
        let connector = tokio_rustls::TlsConnector::from(tls::client_config(
            me,
            Some(server.fingerprint.clone()),
        ));
        let tls = connector
            .connect(ServerName::try_from("kinora.local").unwrap(), tcp)
            .await
            .unwrap();
        let (mut send, conn) =
            hyper::client::conn::http1::handshake(hyper_util::rt::TokioIo::new(tls))
                .await
                .unwrap();
        tokio::spawn(conn);
        let mut req = Request::builder()
            .method(method)
            .uri(path)
            .header("host", "kinora.local");
        if let Some(r) = range {
            req = req.header("range", r);
        }
        let res = send
            .send_request(req.body(Full::new(Bytes::from(body.to_string()))).unwrap())
            .await
            .unwrap();
        let (status, headers) = (res.status().as_u16(), res.headers().clone());
        (
            status,
            headers,
            res.into_body().collect().await.unwrap().to_bytes().to_vec(),
        )
    }

    /// Start + finish; returns (finish status, the code the client computes).
    async fn pair(me: &Identity, server: &Identity, addr: std::net::SocketAddr) -> (u16, String) {
        let mine = pairing::nonce();
        let start = format!(
            r#"{{"name":"Laptop","commit":"{}"}}"#,
            pairing::commit(&mine)
        );
        let (s, _, b) = call(me, server, addr, "POST", "/v1/pair/start", &start, None).await;
        if s != 200 {
            return (s, String::new());
        }
        let theirs = serde_json::from_slice::<serde_json::Value>(&b).unwrap()["nonce"]
            .as_str()
            .unwrap()
            .to_string();
        let finish = format!(r#"{{"nonce":"{mine}"}}"#);
        let (s, _, _) = call(me, server, addr, "POST", "/v1/pair/finish", &finish, None).await;
        (
            s,
            pairing::code(&me.fingerprint, &server.fingerprint, &mine, &theirs),
        )
    }

    #[tokio::test]
    async fn pairing_library_files_and_refusals() {
        let ((a, _da), (b, _db), (c, _dc)) = (identity(), identity(), identity());
        let host = Fake::new();
        let addr = start(a.clone(), host.clone()).await;

        // Not paired yet.
        assert_eq!(
            call(&b, &a, addr, "GET", "/v1/library", "", None).await.0,
            403
        );

        // A wrong nonce at finish is refused and clears the pending pairing.
        let start_body = format!(
            r#"{{"name":"Laptop","commit":"{}"}}"#,
            pairing::commit(&pairing::nonce())
        );
        assert_eq!(
            call(&b, &a, addr, "POST", "/v1/pair/start", &start_body, None)
                .await
                .0,
            200
        );
        let wrong = format!(r#"{{"nonce":"{}"}}"#, pairing::nonce());
        assert_eq!(
            call(&b, &a, addr, "POST", "/v1/pair/finish", &wrong, None)
                .await
                .0,
            403
        );

        // Allowed.
        host.answer(Answer::Allow);
        let (status, code) = pair(&b, &a, addr).await;
        assert_eq!(status, 200);
        {
            let s = host.state.lock().unwrap();
            assert_eq!(s.asked, vec![("Laptop".to_string(), code)]);
            assert_eq!(s.peers[0].fingerprint, b.fingerprint);
            assert_eq!(s.peers[0].id, b.device_id);
        }

        // Library, then unchanged.
        let (s, _, body) = call(&b, &a, addr, "GET", "/v1/library", "", None).await;
        assert_eq!(s, 200);
        let lib: WireLibrary = serde_json::from_slice(&body).unwrap();
        let since = format!("/v1/library?since={}", lib.version);
        assert_eq!(call(&b, &a, addr, "GET", &since, "", None).await.0, 204);

        // Image and file ranges.
        assert_eq!(
            call(&b, &a, addr, "GET", "/v1/image/w500_p.jpg", "", None)
                .await
                .2,
            b"poster"
        );
        assert_eq!(
            call(&b, &a, addr, "GET", "/v1/image/other.jpg", "", None)
                .await
                .0,
            404
        );
        let file = format!("/v1/file/{}", host.item());
        let (s, h, body) = call(&b, &a, addr, "GET", &file, "", Some("bytes=0-9")).await;
        assert_eq!((s, body), (206, (0..10u8).collect::<Vec<_>>()));
        assert_eq!(h["content-range"], "bytes 0-9/100");
        let (s, _, body) = call(&b, &a, addr, "GET", &file, "", None).await;
        assert_eq!((s, body.len()), (200, 100));
        let (s, h, _) = call(&b, &a, addr, "GET", &file, "", Some("bytes=100-")).await;
        assert_eq!(
            (s, h["content-range"].to_str().unwrap()),
            (416, "bytes */100")
        );
        assert_eq!(
            call(&b, &a, addr, "GET", "/v1/file/0123456789abcdef", "", None)
                .await
                .0,
            404
        );
        assert_eq!(host.state.lock().unwrap().watching.last(), Some(&None));

        // Progress.
        let at = chrono::Utc::now();
        let u = ProgressUpdate {
            item: host.item(),
            position: 5.0,
            duration: 100.0,
            watched: None,
            at,
        };
        let (s, _, _) = call(
            &b,
            &a,
            addr,
            "POST",
            "/v1/progress",
            &serde_json::to_string(&u).unwrap(),
            None,
        )
        .await;
        assert_eq!(s, 204);
        assert_eq!(
            host.state.lock().unwrap().progress,
            vec![(b.device_id.clone(), u)]
        );
        assert_eq!(
            call(&b, &a, addr, "GET", "/v1/nothing", "", None).await.0,
            404
        );

        // A second pairing while one waits for the user → 409; the first is unaffected.
        let (tx, rx) = tokio::sync::oneshot::channel();
        host.answer(Answer::Wait(rx));
        let (c2, a2) = (c.clone(), a.clone());
        let first = tokio::spawn(async move { pair(&c2, &a2, addr).await });
        while host.state.lock().unwrap().asked.len() < 2 {
            tokio::time::sleep(std::time::Duration::from_millis(10)).await;
        }
        assert_eq!(pair(&b, &a, addr).await.0, 409);
        tx.send(false).unwrap(); // Deny
        assert_eq!(first.await.unwrap().0, 403);

        // Within 10 s of a Deny → 429.
        assert_eq!(pair(&c, &a, addr).await.0, 429);

        // Sharing off → 503.
        host.state.lock().unwrap().sharing = false;
        assert_eq!(
            call(&b, &a, addr, "GET", "/v1/library", "", None).await.0,
            503
        );
        assert_eq!(pair(&c, &a, addr).await.0, 503);
    }
}
