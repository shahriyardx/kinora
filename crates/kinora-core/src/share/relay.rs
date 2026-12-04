//! A plain HTTP server on 127.0.0.1 for mpv: `http://127.0.0.1:<port>/<secret>/<peer>/<item>`
//! forwards GET (with Range) to the peer over its pinned TLS connection.
use crate::Result;
use crate::share::client::Client;
use crate::share::server::Body;
use bytes::Bytes;
use http_body_util::{BodyExt, Full};
use hyper::body::Incoming;
use hyper::header;
use hyper::{Request, Response, StatusCode};
use hyper_util::rt::{TokioIo, TokioTimer};
use std::sync::Arc;

/// Peer id → a client for it (None: not a paired device).
pub type Resolve = Arc<dyn Fn(&str) -> Option<Client> + Send + Sync>;

pub struct Relay {
    port: u16,
    secret: String,
    task: tokio::task::JoinHandle<()>,
}

impl Relay {
    /// Binds 127.0.0.1 on a random port with a new random secret.
    pub async fn start(resolve: Resolve) -> Result<Relay> {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
        let port = listener.local_addr()?.port();
        let secret = format!(
            "{}{}",
            uuid::Uuid::new_v4().simple(),
            uuid::Uuid::new_v4().simple()
        );
        let s = secret.clone();
        let task = tokio::spawn(async move {
            // Dropping the set (when the relay is dropped) stops every open connection too.
            let mut conns = tokio::task::JoinSet::new();
            loop {
                while conns.try_join_next().is_some() {}
                let Ok((tcp, _)) = listener.accept().await else {
                    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
                    continue;
                };
                let (resolve, secret) = (resolve.clone(), s.clone());
                conns.spawn(async move {
                    let service = hyper::service::service_fn(move |req| {
                        let (resolve, secret) = (resolve.clone(), secret.clone());
                        async move {
                            Ok::<_, std::convert::Infallible>(forward(&resolve, &secret, req).await)
                        }
                    });
                    let _ = hyper::server::conn::http1::Builder::new()
                        .timer(TokioTimer::new())
                        .serve_connection(TokioIo::new(tcp), service)
                        .await;
                });
            }
        });
        Ok(Relay { port, secret, task })
    }

    pub fn url(&self, peer: &str, item: &str) -> String {
        format!(
            "http://127.0.0.1:{}/{}/{peer}/{item}",
            self.port, self.secret
        )
    }

    pub fn sub_url(&self, peer: &str, item: &str, n: usize) -> String {
        format!("{}/sub/{n}", self.url(peer, item))
    }
}

impl Drop for Relay {
    fn drop(&mut self) {
        self.task.abort()
    }
}

fn status(code: StatusCode) -> Response<Body> {
    let mut r = Response::new(Full::new(Bytes::new()).map_err(|e| match e {}).boxed());
    *r.status_mut() = code;
    r
}

/// Compares without an early exit, so the time taken does not reveal the secret.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0, |d, (x, y)| d | (x ^ y)) == 0
}

async fn forward(resolve: &Resolve, secret: &str, req: Request<Incoming>) -> Response<Body> {
    let parts: Vec<&str> = req
        .uri()
        .path()
        .trim_start_matches('/')
        .split('/')
        .collect();
    let (s, peer, item, sub) = match parts.as_slice() {
        [s, peer, item] => (*s, *peer, *item, None),
        [s, peer, item, "sub", n] => match n.parse() {
            Ok(n) => (*s, *peer, *item, Some(n)),
            Err(_) => return status(StatusCode::NOT_FOUND),
        },
        _ => return status(StatusCode::NOT_FOUND),
    };
    if req.method() != hyper::Method::GET || !same(s, secret) {
        return status(StatusCode::NOT_FOUND);
    }
    let Some(client) = resolve(peer) else {
        return status(StatusCode::NOT_FOUND);
    };
    let range = req.headers().get(header::RANGE).cloned();
    let Ok(res) = client.file(item, sub, range).await else {
        return status(StatusCode::BAD_GATEWAY);
    };
    let mut out = Response::new(Full::new(Bytes::new()).map_err(|e| match e {}).boxed());
    *out.status_mut() = res.status();
    for h in [
        header::CONTENT_LENGTH,
        header::CONTENT_RANGE,
        header::ACCEPT_RANGES,
        header::CONTENT_TYPE,
    ] {
        if let Some(v) = res.headers().get(&h) {
            out.headers_mut().insert(h, v.clone());
        }
    }
    *out.body_mut() = res.into_body().map_err(std::io::Error::other).boxed();
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::share::peers::Peer;
    use crate::share::server::Host;
    use crate::share::server::fake::*;
    use http_body_util::{BodyExt, Empty};

    async fn get(url: &str, range: Option<&str>) -> (u16, Vec<u8>) {
        let uri: hyper::Uri = url.parse().unwrap();
        let tcp = tokio::net::TcpStream::connect((uri.host().unwrap(), uri.port_u16().unwrap()))
            .await
            .unwrap();
        let (mut send, conn) = hyper::client::conn::http1::handshake(TokioIo::new(tcp))
            .await
            .unwrap();
        tokio::spawn(conn);
        let mut req = Request::builder()
            .uri(uri.path())
            .header("host", "127.0.0.1");
        if let Some(r) = range {
            req = req.header("range", r);
        }
        let res = send
            .send_request(req.body(Empty::<Bytes>::new()).unwrap())
            .await
            .unwrap();
        let status = res.status().as_u16();
        (
            status,
            res.into_body().collect().await.unwrap().to_bytes().to_vec(),
        )
    }

    #[tokio::test]
    async fn forwards_ranges_refuses_wrong_secret_and_reports_offline() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let host = Fake::new();
        host.paired(Peer {
            id: b.device_id.clone(),
            name: "Laptop".into(),
            fingerprint: b.fingerprint.clone(),
            added: chrono::Utc::now(),
        });
        let addr = start(a.clone(), host.clone()).await;
        let (pin, me) = (a.fingerprint.clone(), b.clone());
        let pc = a.device_id.clone();
        let resolve: Resolve = Arc::new(move |peer: &str| {
            (peer == pc).then(|| Client::new(me.clone(), addr, pin.clone()))
        });
        let relay = Relay::start(resolve).await.unwrap();

        let url = relay.url(&a.device_id, &host.item());
        assert!(url.starts_with("http://127.0.0.1:"));
        let (s, body) = get(&url, Some("bytes=0-9")).await;
        assert_eq!((s, body), (206, (0..10u8).collect::<Vec<_>>()));
        assert_eq!(
            get(&url.replace(&relay.secret, &"0".repeat(64)), None)
                .await
                .0,
            404
        );
        assert_eq!(get(&relay.url("someone", &host.item()), None).await.0, 404);
        assert_eq!(
            get(&relay.url(&a.device_id, "0123456789abcdef"), None)
                .await
                .0,
            404
        );

        let closed = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .unwrap()
            .local_addr()
            .unwrap();
        let me = b.clone();
        let resolve: Resolve =
            Arc::new(move |_: &str| Some(Client::new(me.clone(), closed, "00".repeat(32))));
        let relay = Relay::start(resolve).await.unwrap();
        let t = std::time::Instant::now();
        assert_eq!(get(&relay.url("pc", "ab"), None).await.0, 502);
        assert!(t.elapsed() < std::time::Duration::from_secs(6));
    }
}
