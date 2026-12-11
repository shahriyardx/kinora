//! Talks to another device's server: pairing (`Client::for_pairing`, unpinned) and, after pairing,
//! `Client::new` with its pinned certificate. Every call opens its own connection on the home
//! network, or its own stream on the QUIC connection over the internet (`share::net`).
use crate::share::export::WireLibrary;
use crate::share::identity::{self, Identity};
use crate::share::net::Net;
use crate::share::pairing;
use crate::share::peers::Peer;
use crate::share::progress::ProgressUpdate;
use crate::share::tls;
use crate::{Error, Result, msg};
use bytes::Bytes;
use http_body_util::{BodyExt, Full, Limited};
use hyper::body::Incoming;
use hyper::client::conn::http1::SendRequest;
use hyper::header::{self, HeaderValue};
use hyper::{Method, Request, Response, StatusCode};
use hyper_util::rt::TokioIo;
use rustls::pki_types::ServerName;
use serde::Deserialize;
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

const CONNECT_TIMEOUT: Duration = Duration::from_secs(5);
/// With the internet as the other way, the home network is given this long.
const LAN_FIRST_TIMEOUT: Duration = Duration::from_secs(2);
/// Library, image and progress calls; a file waits this long for its response head only.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(30);
/// The other side's user has 60 s to answer.
const PAIR_ANSWER_TIMEOUT: Duration = Duration::from_secs(70);
const MAX_BODY: usize = 64 * 1024 * 1024;

/// A paired device, reached only with its pinned certificate.
#[derive(Clone)]
pub struct Client {
    id: Arc<Identity>,
    /// On the home network.
    addr: Option<SocketAddr>,
    /// Over the internet: the device with this fingerprint, through `Net`.
    net: Option<(Arc<Net>, String)>,
    /// None only inside `Pairing`.
    pin: Option<String>,
    /// The other device's name in error texts.
    name: String,
    /// The last connection was made on the home network (`via_lan`).
    lan_used: Arc<std::sync::atomic::AtomicBool>,
}

#[derive(Deserialize)]
struct Started {
    nonce: String,
}

#[derive(Deserialize)]
struct Allowed {
    name: String,
}

/// A device found nearby, not paired yet: it can only be asked to pair.
pub struct Pairing(Client);

impl Pairing {
    /// The other device's name for error texts ("<name> did not allow this device.").
    pub fn named(self, name: &str) -> Self {
        Pairing(self.0.named(name))
    }

    /// Connects unpinned (start), then pinned to that certificate (finish). After sending the
    /// finish it calls `confirm` with the 6-digit code ("Does <name> show this code?") and waits
    /// for both answers at once: this user's (`confirm`) and the other device's (up to 70 s).
    /// Ok only when both allow. When this user says No, the connection is closed (the other side
    /// sees a hang-up, a Deny) and the result is "Pairing cancelled.". When the other side answers
    /// No first, `confirm`'s future is dropped: the caller then closes its dialog.
    pub async fn pair<F, Fut>(&self, my_name: &str, confirm: F) -> Result<Peer>
    where
        F: FnOnce(String) -> Fut + Send,
        Fut: Future<Output = bool> + Send,
    {
        let c = &self.0;
        let (mut send, fp, _) = c.connect().await?;
        let fp = fp.ok_or_else(|| msg("The other device sent no certificate."))?;
        let mine = pairing::nonce();
        let start = serde_json::json!({ "name": my_name, "commit": pairing::commit(&mine) });
        let res = timed(
            REQUEST_TIMEOUT,
            send.send_request(post("/v1/pair/start", &start)?),
        )
        .await?;
        c.check_pair(res.status())?;
        let started: Started = serde_json::from_slice(&body(res).await?)?;
        let code = pairing::code(&c.id.fingerprint, &fp, &mine, &started.nonce);
        // The server answers unpaired devices once per connection: finish on a new one, pinned
        // to the certificate seen at start.
        let pinned = Client {
            pin: Some(fp.clone()),
            ..c.clone()
        };
        let (mut send, _, conn) = pinned.connect().await?;
        let finish = serde_json::json!({ "nonce": mine });
        let answer = timed(
            PAIR_ANSWER_TIMEOUT,
            send.send_request(post("/v1/pair/finish", &finish)?),
        );
        let confirm = confirm(code);
        tokio::pin!(answer, confirm);
        let (mut theirs, mut ours) = (None, false);
        let res = loop {
            tokio::select! {
                res = &mut answer, if theirs.is_none() => {
                    let res = res?;
                    c.check_pair(res.status())?;
                    theirs = Some(res);
                }
                ok = &mut confirm, if !ours => {
                    if !ok {
                        conn.abort(); // closes the connection: the other side's dialog closes
                        return Err(msg("Pairing cancelled."));
                    }
                    ours = true;
                }
            }
            if ours && let Some(res) = theirs.take() {
                break res;
            }
        };
        let allowed: Allowed = serde_json::from_slice(&body(res).await?)?;
        Ok(Peer {
            id: identity::device_id(&fp),
            name: allowed.name,
            fingerprint: fp,
            added: chrono::Utc::now(),
        })
    }
}

impl Client {
    /// A paired device at `addr`, accepted only with the certificate fingerprint `pin`.
    pub fn new(id: Arc<Identity>, addr: SocketAddr, pin: String) -> Self {
        Client {
            id,
            addr: Some(addr),
            net: None,
            pin: Some(pin),
            name: "That device".into(),
            lan_used: Arc::default(),
        }
    }

    /// A paired device reached only over the internet (no address on the home network known).
    pub fn remote(id: Arc<Identity>, net: Arc<Net>, pin: String) -> Self {
        Client {
            id,
            addr: None,
            net: Some((net, pin.clone())),
            pin: Some(pin),
            name: "That device".into(),
            lan_used: Arc::default(),
        }
    }

    /// Also tries the internet when the home network does not answer (and first, while a
    /// connection over the internet is open).
    pub fn or_net(mut self, net: Arc<Net>) -> Self {
        if let Some(pin) = &self.pin {
            self.net = Some((net, pin.clone()));
        }
        self
    }

    /// A device to pair with (any certificate; it can only be asked to pair).
    pub fn for_pairing(id: Arc<Identity>, addr: SocketAddr) -> Pairing {
        Pairing(Client {
            id,
            addr: Some(addr),
            net: None,
            pin: None,
            name: "That device".into(),
            lan_used: Arc::default(),
        })
    }

    /// The device found by a code (`Net::connect_code`), to pair with over the internet.
    pub fn for_pairing_net(id: Arc<Identity>, net: Arc<Net>, fingerprint: String) -> Pairing {
        Pairing(Client {
            id,
            addr: None,
            net: Some((net, fingerprint)),
            pin: None,
            name: "That device".into(),
            lan_used: Arc::default(),
        })
    }

    /// Whether the last connection (of this client or a clone) was made on the home network,
    /// with the pinned identity: the address answered.
    pub fn via_lan(&self) -> bool {
        self.lan_used.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// The other device's name for error texts ("<name> does not allow this device…").
    pub fn named(mut self, name: &str) -> Self {
        self.name = name.to_string();
        self
    }

    /// The other library; None when it is still at version `since`. With a `wait`, the other
    /// device answers as soon as its library changes, or with None when the wait ends; versions
    /// before 0.1.0 answer at once.
    pub async fn library(&self, since: u64, wait: Duration) -> Result<Option<WireLibrary>> {
        let path = format!("/v1/library?since={since}&wait={}", wait.as_secs());
        let res = self.get(&path, None, REQUEST_TIMEOUT + wait).await?;
        self.check(res.status())?;
        if res.status() == StatusCode::NO_CONTENT {
            return Ok(None);
        }
        Ok(Some(serde_json::from_slice(&body(res).await?)?))
    }

    /// `name` comes from the other device's library: anything but a plain image name
    /// (`safe_image_name`) is refused before asking.
    pub async fn image(&self, name: &str) -> Result<Vec<u8>> {
        if !safe_image_name(name) {
            return Err(msg("That image name is not valid."));
        }
        let res = self
            .get(
                &format!("/v1/image/{}", segment(name)),
                None,
                REQUEST_TIMEOUT,
            )
            .await?;
        self.check(res.status())?;
        Ok(body(res).await?.to_vec())
    }

    /// The video (or its subtitle `sub`), streamed. 200/206/404/416 come back as responses.
    pub async fn file(
        &self,
        item: &str,
        sub: Option<usize>,
        range: Option<HeaderValue>,
    ) -> Result<Response<Incoming>> {
        let item = segment(item);
        let path = match sub {
            Some(n) => format!("/v1/file/{item}/sub/{n}"),
            None => format!("/v1/file/{item}"),
        };
        let res = self.get(&path, range, REQUEST_TIMEOUT).await?;
        match res.status() {
            StatusCode::NOT_FOUND | StatusCode::RANGE_NOT_SATISFIABLE => Ok(res),
            s => self.check(s).map(|_| res),
        }
    }

    /// Saves item `item` (or its subtitle `sub`) as `dest`. It is written to "<dest>.part" first
    /// and renamed when complete, and a ".part" left by an earlier try is continued, not started
    /// again. `progress(done, total)` follows the bytes (total None while unknown).
    pub async fn download(
        &self,
        item: &str,
        sub: Option<usize>,
        dest: &std::path::Path,
        mut progress: impl FnMut(u64, Option<u64>),
    ) -> Result<()> {
        use tokio::io::AsyncWriteExt;
        let part = std::path::PathBuf::from(format!("{}.part", dest.display()));
        let mut have = tokio::fs::metadata(&part).await.map_or(0, |m| m.len());
        let range = (have > 0)
            .then(|| HeaderValue::from_str(&format!("bytes={have}-")).ok())
            .flatten();
        let res = self.file(item, sub, range).await?;
        let total = match res.status() {
            StatusCode::NOT_FOUND => {
                return Err(msg(format!("The file is no longer on {}.", self.name)));
            }
            // The ".part" already holds all of it.
            StatusCode::RANGE_NOT_SATISFIABLE => {
                tokio::fs::rename(&part, dest).await?;
                return Ok(());
            }
            StatusCode::PARTIAL_CONTENT => res
                .headers()
                .get(header::CONTENT_RANGE)
                .and_then(|v| v.to_str().ok()?.rsplit('/').next()?.parse().ok()),
            _ => {
                have = 0; // the whole file: start over
                res.headers()
                    .get(header::CONTENT_LENGTH)
                    .and_then(|v| v.to_str().ok()?.parse().ok())
            }
        };
        let mut out = tokio::fs::OpenOptions::new()
            .create(true)
            .write(true)
            .append(have > 0)
            .truncate(have == 0)
            .open(&part)
            .await?;
        progress(have, total);
        let mut body = res.into_body();
        loop {
            let frame = tokio::time::timeout(REQUEST_TIMEOUT, body.frame())
                .await
                .map_err(|_| Error::Offline)?;
            let Some(frame) = frame else { break };
            let frame = frame.map_err(|_| Error::Offline)?;
            if let Ok(data) = frame.into_data() {
                out.write_all(&data).await?;
                have += data.len() as u64;
                progress(have, total);
            }
        }
        out.flush().await?;
        drop(out);
        if total.is_some_and(|t| have < t) {
            return Err(Error::Offline); // cut off: the ".part" is continued next time
        }
        tokio::fs::rename(&part, dest).await?;
        Ok(())
    }

    pub async fn progress(&self, u: &ProgressUpdate) -> Result<()> {
        let (mut send, ..) = self.connect().await?;
        let res = timed(REQUEST_TIMEOUT, send.send_request(post("/v1/progress", u)?)).await?;
        self.check(res.status())
    }

    async fn get(
        &self,
        path: &str,
        range: Option<HeaderValue>,
        wait: Duration,
    ) -> Result<Response<Incoming>> {
        let (mut send, ..) = self.connect().await?;
        let mut req = request(Method::GET, path, Bytes::new())?;
        if let Some(r) = range {
            req.headers_mut().insert(header::RANGE, r);
        }
        timed(wait, send.send_request(req)).await
    }

    /// A new connection (LAN) or stream (internet); also returns the fingerprint the server
    /// presented and the task that drives it (aborting it closes the connection or stream). The
    /// open internet connection comes first, then the home network, then a new internet connection.
    async fn connect(&self) -> Result<Connected> {
        if let Some((net, fp)) = &self.net
            && let Some(conn) = net.live(fp)
        {
            return self.stream(conn).await;
        }
        if let Some(addr) = self.addr {
            let wait = if self.net.is_some() { LAN_FIRST_TIMEOUT } else { CONNECT_TIMEOUT };
            match self.tcp(addr, wait).await {
                Err(_) if self.net.is_some() => {}
                r => {
                    self.lan_used.store(r.is_ok(), std::sync::atomic::Ordering::SeqCst);
                    return r;
                }
            }
        }
        let Some((net, fp)) = &self.net else {
            return Err(Error::Offline);
        };
        let conn = net.connection(fp).await?;
        self.stream(conn).await
    }

    /// HTTP/1.1 on a new stream of a QUIC connection to the device.
    async fn stream(&self, conn: quinn::Connection) -> Result<Connected> {
        self.lan_used.store(false, std::sync::atomic::Ordering::SeqCst);
        let (send, recv) = tokio::time::timeout(CONNECT_TIMEOUT, conn.open_bi())
            .await
            .map_err(|_| Error::Offline)?
            .map_err(|_| Error::Offline)?;
        let fp = tls::quic_fingerprint(&conn);
        if let Some(pin) = &self.pin
            && fp.as_ref() != Some(pin)
        {
            return Err(msg(tls::IDENTITY_CHANGED));
        }
        let io = TokioIo::new(tokio::io::join(recv, send));
        let (send, conn) = hyper::client::conn::http1::handshake(io)
            .await
            .map_err(|_| Error::Offline)?;
        let conn = tokio::spawn(async move {
            let _ = conn.await;
        });
        Ok((send, fp, conn))
    }

    async fn tcp(&self, addr: SocketAddr, wait: Duration) -> Result<Connected> {
        let tcp = tokio::time::timeout(wait, tokio::net::TcpStream::connect(addr))
            .await
            .map_err(|_| Error::Offline)?
            .map_err(|_| Error::Offline)?;
        let connector =
            tokio_rustls::TlsConnector::from(tls::client_config(&self.id, self.pin.clone())?);
        let name = ServerName::try_from("kinora.local").expect("server name");
        let tls = tokio::time::timeout(CONNECT_TIMEOUT, connector.connect(name, tcp))
            .await
            .map_err(|_| Error::Offline)?
            .map_err(|e| {
                if e.to_string().contains(tls::IDENTITY_CHANGED) {
                    msg(tls::IDENTITY_CHANGED)
                } else {
                    Error::Offline
                }
            })?;
        let fp = tls::peer_fingerprint(tls.get_ref().1.peer_certificates());
        let (send, conn) = hyper::client::conn::http1::handshake(TokioIo::new(tls))
            .await
            .map_err(|_| Error::Offline)?;
        let conn = tokio::spawn(async move {
            let _ = conn.await;
        });
        Ok((send, fp, conn))
    }

    fn check(&self, s: StatusCode) -> Result<()> {
        match s.as_u16() {
            200..=299 => Ok(()),
            403 => Err(msg(format!(
                "{} does not allow this device. Pair it again.",
                self.name
            ))),
            _ => Err(common(s)),
        }
    }

    fn check_pair(&self, s: StatusCode) -> Result<()> {
        match s.as_u16() {
            200..=299 => Ok(()),
            403 => Err(msg(format!("{} did not allow this device.", self.name))),
            _ => Err(common(s)),
        }
    }
}

/// A request sender, the fingerprint the other side presented, and the task driving the connection.
type Connected = (
    SendRequest<Full<Bytes>>,
    Option<String>,
    tokio::task::JoinHandle<()>,
);

fn common(s: StatusCode) -> Error {
    match s.as_u16() {
        503 => msg("Sharing is off on that device."),
        409 => msg("That device is already answering another request. Try again in a minute."),
        429 => msg("Wait a few seconds before you try again."),
        404 => msg("That title is no longer on the other device."),
        n => msg(format!("The other device answered with error {n}.")),
    }
}

/// Percent-encodes everything but the unreserved characters (RFC 3986), so a name from the other
/// device stays one path segment.
/// An image name from another device that is safe to join to a folder and to put in a URL: not
/// empty, not hidden, only ASCII letters, digits and `._-` (as `w500_abc.jpg` or `frame_….jpg`).
pub fn safe_image_name(name: &str) -> bool {
    !name.is_empty() && !name.starts_with('.') && name.bytes().all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
}

fn segment(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                (b as char).to_string()
            }
            b => format!("%{b:02X}"),
        })
        .collect()
}

fn request(method: Method, path: &str, body: Bytes) -> Result<Request<Full<Bytes>>> {
    let mut req = Request::new(Full::new(body));
    *req.method_mut() = method;
    *req.uri_mut() = path
        .parse()
        .map_err(|_| msg(format!("Not a valid request path: {path}")))?;
    req.headers_mut()
        .insert(header::HOST, HeaderValue::from_static("kinora.local"));
    Ok(req)
}

fn post(path: &str, value: &impl serde::Serialize) -> Result<Request<Full<Bytes>>> {
    let mut req = request(Method::POST, path, Bytes::from(serde_json::to_vec(value)?))?;
    req.headers_mut().insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("application/json"),
    );
    Ok(req)
}

async fn timed<T>(wait: Duration, f: impl Future<Output = hyper::Result<T>>) -> Result<T> {
    tokio::time::timeout(wait, f)
        .await
        .map_err(|_| Error::Offline)?
        .map_err(|_| Error::Offline)
}

async fn body(res: Response<Incoming>) -> Result<Bytes> {
    let collected = tokio::time::timeout(
        REQUEST_TIMEOUT,
        Limited::new(res.into_body(), MAX_BODY).collect(),
    )
    .await
    .map_err(|_| Error::Offline)?
    .map_err(|e| msg(format!("Could not read the answer: {e}")))?;
    Ok(collected.to_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::share::server::fake::*;

    #[tokio::test]
    async fn pair_then_library_image_file_progress() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let host = Fake::new();
        let addr = start(a.clone(), host.clone()).await;

        host.answer(Answer::Allow);
        let shown = std::sync::Mutex::new(String::new());
        let peer = Client::for_pairing(b.clone(), addr)
            .pair("Laptop", |c| {
                *shown.lock().unwrap() = c;
                async { true }
            })
            .await
            .unwrap();
        assert_eq!(
            (peer.id.as_str(), peer.name.as_str()),
            (a.device_id.as_str(), "PC")
        );
        assert_eq!(peer.fingerprint, a.fingerprint);
        let code = shown.lock().unwrap().clone();
        assert_eq!(
            host.state.lock().unwrap().asked,
            vec![("Laptop".to_string(), code)]
        );

        let c = Client::new(b.clone(), addr, peer.fingerprint.clone());
        let lib = c.library(0, Duration::ZERO).await.unwrap().unwrap();
        assert_eq!(lib.titles.len(), 1);
        // A paired device's request tells the host it is on, and from where.
        let localhost: std::net::IpAddr = "127.0.0.1".parse().unwrap();
        assert_eq!(host.state.lock().unwrap().seen, [localhost]);
        assert!(c.library(lib.version, Duration::ZERO).await.unwrap().is_none());

        // A waiting request: "no change" when the wait ends, the new library as soon as it changes.
        let asked = std::time::Instant::now();
        assert!(c.library(lib.version, Duration::from_secs(1)).await.unwrap().is_none());
        assert!(asked.elapsed() >= Duration::from_secs(1));
        let (renamed, asked) = (host.clone(), std::time::Instant::now());
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(300)).await;
            renamed.rename("Film 2");
            crate::share::server::library_changed();
        });
        let new = c.library(lib.version, Duration::from_secs(20)).await.unwrap().unwrap();
        assert_eq!(new.titles[0].name, "Film 2");
        assert!(asked.elapsed() < Duration::from_secs(5));
        assert_eq!(c.image("w500_p.jpg").await.unwrap(), b"poster");
        // Names from the other device never panic and never leave their path segment.
        for bad in ["../w500_p.jpg", "a/b.jpg", "a\\b.jpg", "..", "bad\n.jpg"] {
            assert!(c.image(bad).await.is_err(), "{bad:?}");
        }
        let err = c.image("no_such.jpg").await.unwrap_err().to_string();
        assert_eq!(err, "That title is no longer on the other device.");
        // A download continues a ".part" left by an earlier try, then takes the real name.
        let dir = tempfile::tempdir().unwrap();
        let dest = dir.path().join("Film.mkv");
        std::fs::write(dir.path().join("Film.mkv.part"), (0..40u8).collect::<Vec<_>>()).unwrap();
        let mut seen = vec![];
        c.download(&host.item(), None, &dest, |d, t| seen.push((d, t)))
            .await
            .unwrap();
        assert_eq!(std::fs::read(&dest).unwrap(), (0..100u8).collect::<Vec<_>>());
        assert!(!dir.path().join("Film.mkv.part").exists());
        assert_eq!((seen[0], *seen.last().unwrap()), ((40, Some(100)), (100, Some(100))));
        let sub = dir.path().join("Film.srt");
        c.download(&host.item(), Some(0), &sub, |_, _| {}).await.unwrap();
        assert_eq!(std::fs::read(&sub).unwrap(), b"subtitle");
        let gone = c.download("no-such-item", None, &dir.path().join("x"), |_, _| {}).await;
        assert!(gone.unwrap_err().to_string().contains("no longer on"));

        let res = c.file("x y?#\u{7f}", None, None).await.unwrap();
        assert_eq!(res.status(), 404);
        let res = c
            .file(
                &host.item(),
                None,
                Some(HeaderValue::from_static("bytes=0-9")),
            )
            .await
            .unwrap();
        assert_eq!(res.status(), 206);
        assert_eq!(
            res.into_body().collect().await.unwrap().to_bytes().len(),
            10
        );
        let u = ProgressUpdate {
            item: host.item(),
            position: 1.0,
            duration: 100.0,
            watched: None,
            at: chrono::Utc::now(),
        };
        c.progress(&u).await.unwrap();
        assert_eq!(host.state.lock().unwrap().progress[0].1, u);

        // A device removed while its request waits gets nothing more, even when the library changes.
        let now = host.snapshot.lock().unwrap().library.version;
        let (removed, paired) = (host.clone(), host.state.lock().unwrap().peers.clone());
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(300)).await;
            removed.state.lock().unwrap().peers.clear();
            removed.rename("Film 3");
            crate::share::server::library_changed();
        });
        let err = c.library(now, Duration::from_secs(20)).await.unwrap_err().to_string();
        assert!(err.contains("does not allow this device"), "{err}");
        host.state.lock().unwrap().peers = paired;

        let wrong = Client::new(b.clone(), addr, "00".repeat(32));
        let err = wrong.library(0, Duration::ZERO).await.unwrap_err().to_string();
        assert_eq!(err, "This device's identity changed. Pair it again.");

        let seen = host.state.lock().unwrap().seen.len();
        let (stranger, _ds) = identity();
        let err = Client::new(stranger, addr, a.fingerprint.clone())
            .library(0, Duration::ZERO)
            .await
            .unwrap_err();
        assert_eq!(
            err.to_string(),
            "That device does not allow this device. Pair it again."
        );
        assert_eq!(host.state.lock().unwrap().seen.len(), seen, "a stranger is not seen");

        host.state.lock().unwrap().sharing = false;
        assert_eq!(
            c.library(0, Duration::ZERO).await.unwrap_err().to_string(),
            "Sharing is off on that device."
        );
    }

    /// The laptop's user says No while the PC's dialog is open: the connection closes, the PC's
    /// dialog closes (a hang-up is a Deny) and nothing is saved.
    #[tokio::test]
    async fn cancel_on_this_device_closes_the_other_dialog() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let host = Fake::new();
        let addr = start(a.clone(), host.clone()).await;
        let (mut tx, rx) = tokio::sync::oneshot::channel();
        host.answer(Answer::Wait(rx));
        let err = Client::for_pairing(b.clone(), addr)
            .pair("Laptop", |_| async {
                // No, once the other device shows its dialog.
                while host.state.lock().unwrap().asked.is_empty() {
                    tokio::time::sleep(Duration::from_millis(10)).await;
                }
                false
            })
            .await
            .unwrap_err();
        assert_eq!(err.to_string(), "Pairing cancelled.");
        tokio::time::timeout(Duration::from_secs(2), tx.closed())
            .await
            .expect("the dialog on the other device closes");
        assert!(host.state.lock().unwrap().peers.is_empty());
    }

    /// The other side denies while this side's user has not answered: no waiting for this side.
    #[tokio::test]
    async fn deny_on_the_other_device_ends_pairing_here() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let host = Fake::new();
        let addr = start(a.clone(), host.clone()).await;
        let (tx, rx) = tokio::sync::oneshot::channel();
        host.answer(Answer::Wait(rx));
        tx.send(false).unwrap();
        let err = Client::for_pairing(b.clone(), addr)
            .named("PC")
            .pair("Laptop", |_| std::future::pending::<bool>())
            .await
            .unwrap_err();
        assert_eq!(err.to_string(), "PC did not allow this device.");
    }

    #[test]
    fn only_plain_image_names_are_safe() {
        for bad in ["", ".hidden", "..", "%2e%2e%2fetc", "../x.jpg", "a/b.jpg", "a\\b.jpg", "a b.jpg", "x?y.jpg", "x#y", "a\nb.jpg", "a\u{7f}.jpg", "c:x.jpg", "é.jpg"] {
            assert!(!safe_image_name(bad), "{bad:?}");
        }
        assert!(safe_image_name("w500_abc-1.jpg"));
        assert!(safe_image_name("frame_00ff.jpg"));
    }

    #[test]
    fn path_segments_are_percent_encoded() {
        assert_eq!(segment("w500_a-b.c~d.jpg"), "w500_a-b.c~d.jpg");
        assert_eq!(segment("a b/ü?#%"), "a%20b%2F%C3%BC%3F%23%25");
    }

    #[tokio::test]
    async fn closed_port_is_offline() {
        let (b, _db) = identity();
        let port = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .unwrap()
            .local_addr()
            .unwrap();
        let err = Client::new(b, port, "00".repeat(32))
            .library(0, Duration::ZERO)
            .await
            .unwrap_err();
        assert!(matches!(err, crate::Error::Offline), "{err}");
    }
}
