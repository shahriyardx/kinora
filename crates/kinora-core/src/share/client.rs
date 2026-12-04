//! Talks to another device's server: pairing (unpinned) and, after pairing, with its pinned
//! certificate. Every call opens its own connection.
use crate::share::export::WireLibrary;
use crate::share::identity::{self, Identity};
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
/// Library, image and progress calls; a file waits this long for its response head only.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(30);
/// The other side's user has 60 s to answer.
const PAIR_ANSWER_TIMEOUT: Duration = Duration::from_secs(70);
const MAX_BODY: usize = 64 * 1024 * 1024;

#[derive(Clone)]
pub struct Client {
    id: Arc<Identity>,
    addr: SocketAddr,
    pin: Option<String>,
    /// The other device's name in error texts.
    name: String,
}

#[derive(Deserialize)]
struct Started {
    nonce: String,
}

#[derive(Deserialize)]
struct Allowed {
    name: String,
}

impl Client {
    pub fn new(id: Arc<Identity>, addr: SocketAddr, pin: Option<String>) -> Self {
        Client {
            id,
            addr,
            pin,
            name: "That device".into(),
        }
    }

    /// The other device's name for error texts ("<name> does not allow this device…").
    pub fn named(mut self, name: &str) -> Self {
        self.name = name.to_string();
        self
    }

    /// Connects unpinned (start), then pinned to that certificate (finish). Calls `on_code` with the
    /// 6-digit code as soon as both nonces are known,
    /// then waits (up to 70 s) for the other side's Allow. Returns the other device as a Peer.
    pub async fn pair(&self, my_name: &str, on_code: impl FnOnce(String) + Send) -> Result<Peer> {
        let (mut send, fp) = self.connect().await?;
        let fp = fp.ok_or_else(|| msg("The other device sent no certificate."))?;
        let mine = pairing::nonce();
        let start = serde_json::json!({ "name": my_name, "commit": pairing::commit(&mine) });
        let res = timed(
            REQUEST_TIMEOUT,
            send.send_request(post("/v1/pair/start", &start)?),
        )
        .await?;
        self.check_pair(res.status())?;
        let started: Started = serde_json::from_slice(&body(res).await?)?;
        on_code(pairing::code(
            &self.id.fingerprint,
            &fp,
            &mine,
            &started.nonce,
        ));
        // The server answers unpaired devices once per connection: finish on a new one, pinned
        // to the certificate seen at start.
        let pinned = Client {
            pin: Some(fp.clone()),
            ..self.clone()
        };
        let (mut send, _) = pinned.connect().await?;
        let finish = serde_json::json!({ "nonce": mine });
        let res = timed(
            PAIR_ANSWER_TIMEOUT,
            send.send_request(post("/v1/pair/finish", &finish)?),
        )
        .await?;
        self.check_pair(res.status())?;
        let allowed: Allowed = serde_json::from_slice(&body(res).await?)?;
        Ok(Peer {
            id: identity::device_id(&fp),
            name: allowed.name,
            fingerprint: fp,
            added: chrono::Utc::now(),
        })
    }

    /// The other library; None when it is still at version `since`.
    pub async fn library(&self, since: u64) -> Result<Option<WireLibrary>> {
        let res = self
            .get(&format!("/v1/library?since={since}"), None, REQUEST_TIMEOUT)
            .await?;
        self.check(res.status())?;
        if res.status() == StatusCode::NO_CONTENT {
            return Ok(None);
        }
        Ok(Some(serde_json::from_slice(&body(res).await?)?))
    }

    /// `name` comes from the other device's library: anything that could leave the images
    /// folder is refused before asking.
    pub async fn image(&self, name: &str) -> Result<Vec<u8>> {
        if name.contains(['/', '\\']) || name.contains("..") || name.chars().any(char::is_control) {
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

    pub async fn progress(&self, u: &ProgressUpdate) -> Result<()> {
        let (mut send, _) = self.connect().await?;
        let res = timed(REQUEST_TIMEOUT, send.send_request(post("/v1/progress", u)?)).await?;
        self.check(res.status())
    }

    async fn get(
        &self,
        path: &str,
        range: Option<HeaderValue>,
        wait: Duration,
    ) -> Result<Response<Incoming>> {
        let (mut send, _) = self.connect().await?;
        let mut req = request(Method::GET, path, Bytes::new())?;
        if let Some(r) = range {
            req.headers_mut().insert(header::RANGE, r);
        }
        timed(wait, send.send_request(req)).await
    }

    /// A new TLS connection; also returns the fingerprint the server presented.
    async fn connect(&self) -> Result<(SendRequest<Full<Bytes>>, Option<String>)> {
        let tcp = tokio::time::timeout(CONNECT_TIMEOUT, tokio::net::TcpStream::connect(self.addr))
            .await
            .map_err(|_| Error::Offline)?
            .map_err(|_| Error::Offline)?;
        let connector =
            tokio_rustls::TlsConnector::from(tls::client_config(&self.id, self.pin.clone()));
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
        tokio::spawn(conn);
        Ok((send, fp))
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
        let peer = Client::new(b.clone(), addr, None)
            .pair("Laptop", |c| *shown.lock().unwrap() = c)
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

        let c = Client::new(b.clone(), addr, Some(peer.fingerprint.clone()));
        let lib = c.library(0).await.unwrap().unwrap();
        assert_eq!(lib.titles.len(), 1);
        assert!(c.library(lib.version).await.unwrap().is_none());
        assert_eq!(c.image("w500_p.jpg").await.unwrap(), b"poster");
        // Names from the other device never panic and never leave their path segment.
        for bad in ["../w500_p.jpg", "a/b.jpg", "a\\b.jpg", "..", "bad\n.jpg"] {
            assert!(c.image(bad).await.is_err(), "{bad:?}");
        }
        let err = c.image("no such.jpg").await.unwrap_err().to_string();
        assert_eq!(err, "That title is no longer on the other device.");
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

        let wrong = Client::new(b.clone(), addr, Some("00".repeat(32)));
        let err = wrong.library(0).await.unwrap_err().to_string();
        assert_eq!(err, "This device's identity changed. Pair it again.");

        let (stranger, _ds) = identity();
        let err = Client::new(stranger, addr, Some(a.fingerprint.clone()))
            .library(0)
            .await
            .unwrap_err();
        assert_eq!(
            err.to_string(),
            "That device does not allow this device. Pair it again."
        );

        host.state.lock().unwrap().sharing = false;
        assert_eq!(
            c.library(0).await.unwrap_err().to_string(),
            "Sharing is off on that device."
        );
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
        let err = Client::new(b, port, None).library(0).await.unwrap_err();
        assert!(matches!(err, crate::Error::Offline), "{err}");
    }
}
