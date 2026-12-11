//! The HTTPS server other devices talk to: mutual TLS 1.3, every route except pairing needs a
//! paired client certificate (authorized by fingerprint through `Host::peer`).
use crate::share::export::Snapshot;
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
use std::collections::{HashMap, VecDeque};
use std::future::Future;
use std::net::IpAddr;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncSeekExt};

pub type Body = http_body_util::combinators::BoxBody<Bytes, std::io::Error>;

/// How long the user has to answer.
const PAIR_TIMEOUT: Duration = Duration::from_secs(60);
/// A start with no finish frees the slot after this (a real client finishes at once).
const START_TIMEOUT: Duration = Duration::from_secs(15);
/// No new pairing request from the same device this long after a Deny.
const DENY_COOLDOWN: Duration = Duration::from_secs(10);
/// At most this many starts per source (see `source`) in `START_WINDOW`, and `MAX_STARTS_ALL`
/// from all sources together (they bound a device in the middle that retries until the codes match).
const MAX_STARTS: usize = 5;
const MAX_STARTS_ALL: usize = 10;
const START_WINDOW: Duration = Duration::from_secs(60);
/// Started pairings waiting for their finish; when full, the oldest goes.
const MAX_PENDING: usize = 8;
const CHUNK: usize = 256 * 1024;
/// Largest request body (pairing, progress).
const MAX_BODY: usize = 64 * 1024;
/// Streams a stranger's QUIC connection may have open at once (each carries one request).
pub const STRANGER_STREAMS: u32 = 4;
/// The longest a `GET /v1/library?wait=<seconds>` may wait for a change.
pub const MAX_LIBRARY_WAIT: Duration = Duration::from_secs(30);

/// Wakes waiting library requests (`GET /v1/library?wait=`).
static LIBRARY_CHANGED: tokio::sync::Notify = tokio::sync::Notify::const_new();

/// Call whenever the library to serve, the shared categories or sharing itself may have changed:
/// waiting library requests look again and answer at once if the library is new.
pub fn library_changed() {
    LIBRARY_CHANGED.notify_waiters();
}

/// The host's current snapshot, built on a blocking thread.
async fn snapshot(ctx: &Ctx) -> Option<Arc<Snapshot>> {
    let host = ctx.host.clone();
    tokio::task::spawn_blocking(move || host.snapshot()).await.ok()
}

/// What the server needs from the app.
pub trait Host: Send + Sync + 'static {
    fn sharing(&self) -> bool;
    fn name(&self) -> String;
    /// The current library to serve. Build it with `Snapshot::new` when the titles or the shared
    /// categories change and hand out the same `Arc` until then (the server calls this for every
    /// request, on a blocking thread, so a lazy rebuild here does not stall other connections).
    fn snapshot(&self) -> Arc<Snapshot>;
    fn peer(&self, fingerprint: &str) -> Option<Peer>;
    fn paired(&self, peer: Peer);
    fn progress(&self, from: &Peer, update: ProgressUpdate);
    /// `Some(item)` when `from` starts streaming a video (or switches to another one), `None` when
    /// its last open stream ends. The server counts the streams; the host needs no counter.
    fn watching(&self, from: &Peer, item: Option<&str>);
    /// Ask the user; resolves true on Allow. Dropping the future means the request was cancelled
    /// (the client hung up or the 60 s ran out): the dialog must close then. The server calls this
    /// again only after the previous future has been dropped, so there is one dialog at a time.
    fn ask_pair(&self, name: String, code: String) -> Pin<Box<dyn Future<Output = bool> + Send>>;
    /// Paired device `from` sent a request: it is on. `lan`: the address it called from on the
    /// home network, where it can be reached; None when it came over the internet. Called for
    /// every request, so keep it cheap.
    fn seen(&self, _from: &Peer, _lan: Option<IpAddr>) {}
}

/// A started pairing (`/v1/pair/start`) that waits for its `/v1/pair/finish`.
struct Pending {
    name: String,
    commit: String,
    nonce: String,
    created: Instant,
}

/// Started pairings by client fingerprint (one device cannot finish or clear another's), and the
/// one dialog: a valid finish while it is open gets 409.
#[derive(Default)]
struct PairState {
    pending: HashMap<String, Pending>,
    /// The device whose request the user is being asked about (one dialog at a time).
    asking: Option<String>,
    /// Deny time per device fingerprint.
    denied: HashMap<String, Instant>,
    /// Starts in the last `START_WINDOW`, per source and from all sources.
    starts: HashMap<IpAddr, VecDeque<Instant>>,
    all_starts: VecDeque<Instant>,
}

/// Drops the times older than `START_WINDOW`; true when `max` remain.
fn full(times: &mut VecDeque<Instant>, max: usize, now: Instant) -> bool {
    while times
        .front()
        .is_some_and(|t| now.duration_since(*t) >= START_WINDOW)
    {
        times.pop_front();
    }
    times.len() >= max
}

struct Ctx {
    id: Arc<Identity>,
    host: Arc<dyn Host>,
    pair: Mutex<PairState>,
    limits: Limits,
    /// Per peer id: open video streams and the item of the latest (for `Host::watching`).
    streams: Mutex<HashMap<String, (usize, String)>>,
}

/// Connection limits against devices that only tie up the server. A certificate costs nothing to
/// make, so nothing here is keyed on an unpaired fingerprint. A full strangers pool closes its
/// oldest idle connection for a newcomer, so no one can hold it forever.
#[derive(Clone, Copy)]
pub(crate) struct Limits {
    /// For the TLS handshake, then for each request head, and for each request body.
    pub handshake: Duration,
    /// "Strangers" (in the handshake, or unpaired after it) per source (see `source`).
    pub per_address: usize,
    /// Strangers from all addresses together.
    pub strangers: usize,
    /// Connections of paired devices (their own pool, so strangers cannot use it up).
    pub paired: usize,
    /// For each chunk of a stream to be taken by the client; then the stream ends.
    pub send: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Limits {
            handshake: Duration::from_secs(10),
            per_address: 4,
            strangers: 16,
            paired: 48,
            send: Duration::from_secs(30),
        }
    }
}

/// Accepts connections until the task is dropped. Fails at once only when TLS cannot be set up
/// with `id`.
pub async fn serve(
    listener: tokio::net::TcpListener,
    id: Arc<Identity>,
    host: Arc<dyn Host>,
) -> crate::Result<()> {
    Server::new(id, host).serve_tcp(listener).await
}

/// The per-source key: an IPv4 address, or the /64 prefix of an IPv6 address (one device can
/// hold many addresses in its /64); an IPv4-mapped IPv6 address counts as its IPv4 address.
fn source(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V4(_) => ip,
        IpAddr::V6(v6) => match v6.to_ipv4_mapped() {
            Some(v4) => IpAddr::V4(v4),
            None => {
                let mut seg = v6.segments();
                seg[4..].fill(0);
                IpAddr::V6(seg.into())
            }
        },
    }
}

/// A connection in the strangers pool.
struct Entry {
    source: IpAddr,
    /// Closes the connection when it is evicted.
    kick: Option<tokio::sync::oneshot::Sender<()>>,
    /// Serving its one request (for example a pairing that waits for the user): not evicted.
    busy: bool,
}

#[derive(Default)]
struct Counts {
    per_source: HashMap<IpAddr, usize>,
    /// By age: the oldest has the lowest number.
    strangers: std::collections::BTreeMap<u64, Entry>,
    next: u64,
    paired: usize,
}

impl Counts {
    fn forget(&mut self, seq: u64) -> Option<Entry> {
        let e = self.strangers.remove(&seq)?;
        if let Some(n) = self.per_source.get_mut(&e.source) {
            *n -= 1;
            if *n == 0 {
                self.per_source.remove(&e.source);
            }
        }
        Some(e)
    }
}

struct Pools {
    limits: Limits,
    counts: Mutex<Counts>,
}

/// A place in the strangers pool, given back on drop.
struct Stranger(Arc<Pools>, u64);

/// A place in the paired pool, given back on drop.
struct Paired(Arc<Pools>);

impl Pools {
    /// A place for a new connection from `ip`. Over the per-source limit: None. With the pool full,
    /// the oldest connection that is not serving a request is closed to make room.
    fn stranger(
        self: &Arc<Self>,
        ip: IpAddr,
    ) -> Option<(Stranger, tokio::sync::oneshot::Receiver<()>)> {
        let mut c = self.counts.lock().expect("pools");
        let key = source(ip);
        if c.per_source.get(&key).copied().unwrap_or(0) >= self.limits.per_address {
            return None;
        }
        if c.strangers.len() >= self.limits.strangers {
            let oldest = c
                .strangers
                .iter()
                .find(|(_, e)| !e.busy)
                .map(|(seq, _)| *seq)?;
            if let Some(kick) = c.forget(oldest).and_then(|e| e.kick) {
                let _ = kick.send(());
            }
        }
        let (tx, rx) = tokio::sync::oneshot::channel();
        let seq = c.next;
        c.next += 1;
        c.strangers.insert(
            seq,
            Entry {
                source: key,
                kick: Some(tx),
                busy: false,
            },
        );
        *c.per_source.entry(key).or_default() += 1;
        Some((Stranger(self.clone(), seq), rx))
    }

    fn busy(&self, seq: u64) {
        if let Some(e) = self.counts.lock().expect("pools").strangers.get_mut(&seq) {
            e.busy = true;
        }
    }

    fn paired(self: &Arc<Self>) -> Option<Paired> {
        let mut c = self.counts.lock().expect("pools");
        if c.paired >= self.limits.paired {
            return None;
        }
        c.paired += 1;
        Some(Paired(self.clone()))
    }
}

impl Drop for Stranger {
    fn drop(&mut self) {
        self.0.counts.lock().expect("pools").forget(self.1);
    }
}

impl Drop for Paired {
    fn drop(&mut self) {
        self.0.counts.lock().expect("pools").paired -= 1;
    }
}

#[cfg(test)]
pub(crate) async fn serve_with(
    listener: tokio::net::TcpListener,
    id: Arc<Identity>,
    host: Arc<dyn Host>,
    limits: Limits,
) -> crate::Result<()> {
    Server::with_limits(id, host, limits).serve_tcp(listener).await
}

/// The routes, pairing state and connection limits of this device, served on LAN connections
/// (`serve_tcp`) and on QUIC connections from the internet (`serve_quic`) alike.
#[derive(Clone)]
pub struct Server {
    ctx: Arc<Ctx>,
    pools: Arc<Pools>,
}

/// Where a connection is counted (see `Pools`); given back on drop.
type Place = (Option<Stranger>, Option<Paired>);

impl Server {
    pub fn new(id: Arc<Identity>, host: Arc<dyn Host>) -> Server {
        Server::with_limits(id, host, Limits::default())
    }

    pub(crate) fn with_limits(id: Arc<Identity>, host: Arc<dyn Host>, limits: Limits) -> Server {
        let ctx = Arc::new(Ctx {
            id,
            host,
            pair: Mutex::default(),
            limits,
            streams: Mutex::default(),
        });
        let pools = Arc::new(Pools {
            limits,
            counts: Mutex::default(),
        });
        Server { ctx, pools }
    }

    pub fn host(&self) -> &Arc<dyn Host> {
        &self.ctx.host
    }

    /// Accepts TLS connections until the task is dropped. Fails at once only when TLS cannot be
    /// set up with this device's identity.
    pub async fn serve_tcp(&self, listener: tokio::net::TcpListener) -> crate::Result<()> {
        let acceptor = tokio_rustls::TlsAcceptor::from(tls::server_config(&self.ctx.id)?);
        let wait = self.ctx.limits.handshake;
        loop {
            let Ok((tcp, from)) = listener.accept().await else {
                tokio::time::sleep(Duration::from_millis(100)).await; // e.g. too many open files
                continue;
            };
            let Some((stranger, kick)) = self.pools.stranger(from.ip()) else {
                continue; // over the per-source limit: drop the new connection
            };
            let (acceptor, server) = (acceptor.clone(), self.clone());
            let work = async move {
                let Ok(Ok(tls)) = tokio::time::timeout(wait, acceptor.accept(tcp)).await else {
                    return;
                };
                let Some(fp) = tls::peer_fingerprint(tls.get_ref().1.peer_certificates()) else {
                    return;
                };
                let Some((seq, _place)) = server.place(&fp, stranger) else {
                    return;
                };
                server.http(TokioIo::new(tls), fp, from.ip(), Some(from.ip()), seq).await;
            };
            tokio::spawn(async move {
                // Evicted: the kick arrives. Left the pool (paired): the sender is gone, keep going.
                let kicked = async {
                    if kick.await.is_err() {
                        std::future::pending::<()>().await
                    }
                };
                tokio::select! {
                    _ = kicked => {}
                    _ = work => {}
                }
            });
        }
    }

    /// Serves an accepted QUIC connection (internet sharing, `share::net`) until it closes: one
    /// HTTP/1.1 exchange per stream, with the same routes and limits as a LAN connection. A
    /// stranger gets a few streams at a time and one request on each.
    pub async fn serve_quic(&self, conn: quinn::Connection) {
        let ip = conn.remote_address().ip();
        let Some(fp) = tls::quic_fingerprint(&conn) else {
            return;
        };
        let Some((stranger, kick)) = self.pools.stranger(ip) else {
            return conn.close(0u32.into(), b"busy");
        };
        let Some((mut seq, mut _place)) = self.place(&fp, stranger) else {
            return conn.close(0u32.into(), b"busy");
        };
        // Paired: as many requests at once as its own pool allows LAN connections. A stranger
        // keeps the endpoint's `STRANGER_STREAMS`, set before the handshake.
        let paired_streams = (self.ctx.limits.paired as u32).into();
        if seq.is_none() {
            conn.set_max_concurrent_bi_streams(paired_streams);
        }
        let kicked = async {
            if kick.await.is_err() {
                std::future::pending::<()>().await
            }
        };
        tokio::pin!(kicked);
        loop {
            let (send, recv) = tokio::select! {
                _ = &mut kicked => break,
                s = conn.accept_bi() => match s {
                    Ok(s) => s,
                    Err(_) => break,
                },
            };
            // Paired on this connection meanwhile (a code from far away keeps the connection it
            // paired on): it moves to the paired pool, as a new connection would.
            if seq.is_some()
                && self.ctx.host.peer(&fp).is_some()
                && let Some(p) = self.pools.paired()
            {
                (seq, _place) = (None, (None, Some(p)));
                conn.set_max_concurrent_bi_streams(paired_streams);
            }
            let (server, fp) = (self.clone(), fp.clone());
            tokio::spawn(async move {
                let io = TokioIo::new(tokio::io::join(recv, send));
                server.http(io, fp, ip, None, seq).await;
            });
        }
        conn.close(0u32.into(), b"");
    }

    /// A paired device leaves the strangers pool for its own (and can no longer be evicted).
    /// Returns the stranger's place number (None: paired) and the place; None when the paired
    /// pool is full.
    fn place(&self, fp: &str, stranger: Stranger) -> Option<(Option<u64>, Place)> {
        if self.ctx.host.peer(fp).is_some() {
            drop(stranger);
            return Some((None, (None, Some(self.pools.paired()?))));
        }
        Some((Some(stranger.1), (Some(stranger), None)))
    }

    /// HTTP/1.1 on one connection (LAN) or stream (QUIC). `lan`: the address the request came
    /// from on the home network, None over the internet. `stranger`: the place number of an
    /// unpaired device (marked busy while it is served, so it is not evicted), None when paired.
    async fn http<I>(&self, io: I, fp: String, ip: IpAddr, lan: Option<IpAddr>, stranger: Option<u64>)
    where
        I: hyper::rt::Read + hyper::rt::Write + Unpin + Send + 'static,
    {
        let (ctx, pools, src) = (self.ctx.clone(), self.pools.clone(), source(ip));
        let service = hyper::service::service_fn(move |req| {
            if let Some(seq) = stranger {
                pools.busy(seq);
            }
            let (ctx, fp) = (ctx.clone(), fp.clone());
            async move { Ok::<_, std::convert::Infallible>(handle(ctx, &fp, src, lan, req).await) }
        });
        // Unpaired devices get one request per connection (pairing opens one per step).
        let _ = hyper::server::conn::http1::Builder::new()
            .timer(TokioTimer::new())
            .header_read_timeout(self.ctx.limits.handshake)
            .keep_alive(stranger.is_none())
            .serve_connection(io, service)
            .await;
    }
}

/// What a `Range` header asks for.
#[derive(Debug, PartialEq)]
pub enum Range {
    /// No usable range (other units, several ranges, invalid): serve the whole file, 200.
    Full,
    /// Inclusive (start, end), clamped to the length: 206.
    Part(u64, u64),
    /// A single byte range outside the file: 416.
    Unsatisfiable,
}

/// `Range: bytes=…` for a file of `len` bytes (RFC 9110: what is not understood is ignored).
pub fn parse_range(header: &str, len: u64) -> Range {
    let Some(spec) = header.trim().strip_prefix("bytes=") else {
        return Range::Full;
    };
    let Some((a, b)) = spec.split_once('-').filter(|_| !spec.contains(',')) else {
        return Range::Full;
    };
    let (a, b) = (a.trim(), b.trim());
    if a.is_empty() {
        return match b.parse::<u64>() {
            Ok(n) if n > 0 && len > 0 => Range::Part(len.saturating_sub(n), len - 1),
            Ok(_) => Range::Unsatisfiable,
            Err(_) => Range::Full,
        };
    }
    let Ok(start) = a.parse::<u64>() else {
        return Range::Full;
    };
    let end = match b {
        "" => u64::MAX,
        b => match b.parse::<u64>() {
            Ok(end) if end >= start => end,
            _ => return Range::Full,
        },
    };
    if start >= len {
        return Range::Unsatisfiable;
    }
    Range::Part(start, end.min(len - 1))
}

/// A percent-decoded path segment; None when it is not valid (or not UTF-8).
fn decode(seg: &str) -> Option<String> {
    let mut out = Vec::with_capacity(seg.len());
    let mut bytes = seg.bytes();
    while let Some(b) = bytes.next() {
        if b == b'%' {
            let hex = [bytes.next()?, bytes.next()?];
            out.push(u8::from_str_radix(std::str::from_utf8(&hex).ok()?, 16).ok()?);
        } else {
            out.push(b);
        }
    }
    String::from_utf8(out).ok()
}

fn status(code: StatusCode) -> Response<Body> {
    let mut r = Response::new(empty());
    *r.status_mut() = code;
    if code == StatusCode::REQUEST_TIMEOUT {
        // The rest of the body may still come: no further requests on this connection.
        r.headers_mut()
            .insert(header::CONNECTION, HeaderValue::from_static("close"));
    }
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

/// The JSON body, at most 64 KiB (else 413), within the handshake timeout (else 408); 400 when
/// it does not parse.
async fn read_json<T: serde::de::DeserializeOwned>(
    ctx: &Ctx,
    req: Request<Incoming>,
) -> Result<T, StatusCode> {
    let read = Limited::new(req.into_body(), MAX_BODY).collect();
    let body = tokio::time::timeout(ctx.limits.handshake, read)
        .await
        .map_err(|_| StatusCode::REQUEST_TIMEOUT)?
        .map_err(|e| {
            if e.is::<http_body_util::LengthLimitError>() {
                StatusCode::PAYLOAD_TOO_LARGE
            } else {
                StatusCode::BAD_REQUEST
            }
        })?;
    serde_json::from_slice(&body.to_bytes()).map_err(|_| StatusCode::BAD_REQUEST)
}

/// The library, or 204 while it is still at version `since`. With a `wait`, an unchanged library
/// is held until it changes (see `library_changed`) or the wait ends, so the other device learns of
/// a change at once without asking every few seconds.
async fn library(
    ctx: &Ctx,
    fp: &str,
    mut snap: Arc<Snapshot>,
    since: Option<u64>,
    wait: Duration,
) -> Response<Body> {
    let deadline = tokio::time::Instant::now() + wait;
    loop {
        if since != Some(snap.library.version) {
            return json(&snap.library);
        }
        if wait.is_zero() {
            return status(StatusCode::NO_CONTENT);
        }
        // Listen first, then look again: a change in between is not missed.
        let changed = LIBRARY_CHANGED.notified();
        tokio::pin!(changed);
        changed.as_mut().enable();
        let Some(now) = snapshot(ctx).await else {
            return status(StatusCode::INTERNAL_SERVER_ERROR);
        };
        if since != Some(now.library.version) {
            return json(&now.library);
        }
        if tokio::time::timeout_at(deadline, changed).await.is_err() {
            return status(StatusCode::NO_CONTENT);
        }
        // Checked again after the wait: the device may have been removed, or sharing turned off.
        if ctx.host.peer(fp).is_none() {
            return status(StatusCode::FORBIDDEN);
        }
        if !ctx.host.sharing() {
            return status(StatusCode::SERVICE_UNAVAILABLE);
        }
        let Some(now) = snapshot(ctx).await else {
            return status(StatusCode::INTERNAL_SERVER_ERROR);
        };
        snap = now;
    }
}

async fn handle(
    ctx: Arc<Ctx>,
    fp: &str,
    src: IpAddr,
    lan: Option<IpAddr>,
    req: Request<Incoming>,
) -> Response<Body> {
    let path = req.uri().path().to_string();
    match (req.method(), path.as_str()) {
        (&Method::POST, "/v1/pair/start") => return pair_start(&ctx, fp, src, req).await,
        (&Method::POST, "/v1/pair/finish") => return pair_finish(&ctx, fp, req).await,
        _ => {}
    }
    let Some(peer) = ctx.host.peer(fp) else {
        return status(StatusCode::FORBIDDEN);
    };
    ctx.host.seen(&peer, lan);
    if !ctx.host.sharing() {
        return status(StatusCode::SERVICE_UNAVAILABLE);
    }
    let Some(snap) = snapshot(&ctx).await else {
        return status(StatusCode::INTERNAL_SERVER_ERROR);
    };
    let Some(parts) = path
        .trim_start_matches('/')
        .split('/')
        .map(decode)
        .collect::<Option<Vec<String>>>()
    else {
        return status(StatusCode::NOT_FOUND);
    };
    let parts: Vec<&str> = parts.iter().map(String::as_str).collect();
    let range = req.headers().get(header::RANGE).cloned();
    match (req.method(), parts.as_slice()) {
        (&Method::GET, ["v1", "library"]) => {
            let query = req.uri().query().unwrap_or("");
            let number = |key: &str| {
                query
                    .split('&')
                    .find_map(|kv| kv.strip_prefix(key)?.parse::<u64>().ok())
            };
            let since = number("since=");
            let wait = Duration::from_secs(number("wait=").unwrap_or(0)).min(MAX_LIBRARY_WAIT);
            library(&ctx, fp, snap, since, wait).await
        }
        (&Method::GET, ["v1", "image", name]) => match snap.image(name) {
            Some(p) => match tokio::fs::read(p).await {
                Ok(data) => {
                    Response::new(Full::new(Bytes::from(data)).map_err(|e| match e {}).boxed())
                }
                Err(_) => status(StatusCode::NOT_FOUND),
            },
            None => status(StatusCode::NOT_FOUND),
        },
        (&Method::GET, ["v1", "file", item]) => {
            let file = snap.file(item).map(PathBuf::from);
            send_file(&ctx, peer, fp, file, range, Some(item.to_string())).await
        }
        (&Method::GET, ["v1", "file", item, "sub", n]) => {
            let file = n.parse().ok().and_then(|n| snap.subtitle(item, n));
            send_file(&ctx, peer, fp, file, range, None).await
        }
        (&Method::POST, ["v1", "progress"]) => match read_json::<ProgressUpdate>(&ctx, req).await {
            Ok(u) => {
                ctx.host.progress(&peer, u);
                status(StatusCode::NO_CONTENT)
            }
            Err(code) => status(code),
        },
        _ => status(StatusCode::NOT_FOUND),
    }
}

impl Ctx {
    /// Tells the host on the first stream of `peer`, or when it switches item. The lock is held
    /// across the call so the host sees the calls in order.
    fn stream_started(&self, peer: &Peer, item: &str) {
        let mut streams = self.streams.lock().expect("streams");
        let e = streams.entry(peer.id.clone()).or_default();
        if e.0 == 0 || e.1 != item {
            self.host.watching(peer, Some(item));
            e.1 = item.to_string();
        }
        e.0 += 1;
    }

    /// Tells the host when the last stream of `peer` ends.
    fn stream_ended(&self, peer: &Peer) {
        let mut streams = self.streams.lock().expect("streams");
        if let Some(e) = streams.get_mut(&peer.id) {
            e.0 -= 1;
            if e.0 == 0 {
                streams.remove(&peer.id);
                self.host.watching(peer, None);
            }
        }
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
        Some(h) => match parse_range(h.to_str().unwrap_or_default(), len) {
            Range::Full => (StatusCode::OK, 0, len),
            Range::Part(a, b) => (StatusCode::PARTIAL_CONTENT, a, b - a + 1),
            Range::Unsatisfiable => {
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
    let (ctx, fp) = (ctx.clone(), fp.to_string());
    tokio::spawn(async move {
        let host = &ctx.host;
        if let Some(item) = &watching {
            ctx.stream_started(&peer, item);
        }
        let mut left = count;
        let mut buf = vec![0u8; CHUNK];
        while left > 0 && host.sharing() && host.peer(&fp).is_some() {
            let want = buf.len().min(usize::try_from(left).unwrap_or(usize::MAX));
            let n = match f.read(&mut buf[..want]).await {
                Ok(0) | Err(_) => break,
                Ok(n) => n,
            };
            let sent = tokio::time::timeout(
                ctx.limits.send,
                tx.send_data(Bytes::copy_from_slice(&buf[..n])),
            );
            if !matches!(sent.await, Ok(Ok(()))) {
                break;
            }
            left -= n as u64;
        }
        if left > 0 {
            tx.abort(std::io::Error::other("stopped"));
        }
        if watching.is_some() {
            ctx.stream_ended(&peer);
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
    fn drop_expired(&mut self, now: Instant) {
        self.pending
            .retain(|_, p| now.duration_since(p.created) <= START_TIMEOUT);
    }

    /// Opens a pairing for `fp` from source `src`; returns the server nonce.
    fn start(
        &mut self,
        fp: &str,
        src: IpAddr,
        name: &str,
        commit: &str,
        now: Instant,
    ) -> Result<String, StatusCode> {
        // Every start within the budget counts, whatever happens to it later: each one gives a
        // fresh server nonce, so this bounds a device in the middle that retries until the codes match.
        self.starts.retain(|_, t| {
            t.back()
                .is_some_and(|b| now.duration_since(*b) < START_WINDOW)
        });
        let mine = self.starts.entry(src).or_default();
        if full(mine, MAX_STARTS, now) || full(&mut self.all_starts, MAX_STARTS_ALL, now) {
            return Err(StatusCode::TOO_MANY_REQUESTS);
        }
        mine.push_back(now);
        self.all_starts.push_back(now);
        self.denied
            .retain(|_, t| now.duration_since(*t) < DENY_COOLDOWN);
        if self.denied.contains_key(fp) {
            return Err(StatusCode::TOO_MANY_REQUESTS);
        }
        self.drop_expired(now);
        if self.pending.len() >= MAX_PENDING && !self.pending.contains_key(fp) {
            let oldest = self
                .pending
                .iter()
                .min_by_key(|(_, p)| p.created)
                .map(|(k, _)| k.clone());
            if let Some(k) = oldest {
                self.pending.remove(&k);
            }
        }
        let nonce = pairing::nonce();
        self.pending.insert(
            fp.to_string(),
            Pending {
                name: name.trim().chars().take(64).collect(),
                commit: commit.to_string(),
                nonce: nonce.clone(),
                created: now,
            },
        );
        Ok(nonce)
    }

    /// Checks the revealed nonce of `fp`'s own pairing; returns (name, server nonce) and opens the
    /// dialog. The pairing is used up either way (a wrong nonce, or 409 while another dialog is open).
    fn finish(
        &mut self,
        fp: &str,
        client_nonce: &str,
        now: Instant,
    ) -> Result<(String, String), StatusCode> {
        self.drop_expired(now);
        let p = self.pending.remove(fp).ok_or(StatusCode::FORBIDDEN)?;
        if pairing::commit(client_nonce) != p.commit {
            return Err(StatusCode::FORBIDDEN);
        }
        if self.asking.is_some() {
            return Err(StatusCode::CONFLICT);
        }
        self.asking = Some(fp.to_string());
        Ok((p.name, p.nonce))
    }

    /// The user answered (or the time ran out, or the client hung up): the dialog is closed.
    fn done(&mut self, fp: &str, denied: bool, now: Instant) {
        self.asking = None;
        if denied {
            self.denied.insert(fp.to_string(), now);
        }
    }
}

/// Step 1: the client commits to its nonce; the server answers with its own. No dialog yet.
async fn pair_start(ctx: &Ctx, fp: &str, src: IpAddr, req: Request<Incoming>) -> Response<Body> {
    if !ctx.host.sharing() {
        return status(StatusCode::SERVICE_UNAVAILABLE);
    }
    let r = match read_json::<StartRequest>(ctx, req).await {
        Ok(r) => r,
        Err(code) => return status(code),
    };
    let started =
        ctx.pair
            .lock()
            .expect("pair state")
            .start(fp, src, &r.name, &r.commit, Instant::now());
    match started {
        Ok(nonce) => json(&serde_json::json!({ "nonce": nonce })),
        Err(code) => status(code),
    }
}

/// The open dialog. When the request ends (answered, timed out, or the client hung up, which
/// counts as a Deny) it first drops the dialog future, which closes the dialog, and only then lets
/// the next pairing ask: the host never has two `ask_pair` futures at once.
struct Asking<'a> {
    ctx: &'a Ctx,
    fp: &'a str,
    denied: bool,
    dialog: Option<Pin<Box<dyn Future<Output = bool> + Send>>>,
}

impl Drop for Asking<'_> {
    fn drop(&mut self) {
        drop(self.dialog.take());
        let mut st = self.ctx.pair.lock().expect("pair state");
        st.done(self.fp, self.denied, Instant::now());
    }
}

/// Step 2: the client reveals its nonce; only then the user sees the dialog with the code.
async fn pair_finish(ctx: &Ctx, fp: &str, req: Request<Incoming>) -> Response<Body> {
    if !ctx.host.sharing() {
        return status(StatusCode::SERVICE_UNAVAILABLE);
    }
    let r = match read_json::<FinishRequest>(ctx, req).await {
        Ok(r) => r,
        Err(code) => return status(code),
    };
    let finished = ctx
        .pair
        .lock()
        .expect("pair state")
        .finish(fp, &r.nonce, Instant::now());
    let (name, server_nonce) = match finished {
        Ok(v) => v,
        Err(code) => return status(code),
    };
    let code = pairing::code(&ctx.id.fingerprint, fp, &r.nonce, &server_nonce);
    let mut asking = Asking {
        ctx,
        fp,
        denied: true,
        dialog: Some(ctx.host.ask_pair(name.clone(), code)),
    };
    let allow = match &mut asking.dialog {
        Some(dialog) => tokio::time::timeout(PAIR_TIMEOUT, dialog)
            .await
            .unwrap_or(false),
        None => false,
    };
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
        /// Paired devices' requests, by sender address (`Host::seen`).
        pub seen: Vec<IpAddr>,
        /// Dialog futures not dropped yet; `overlapped` when a dialog was asked for while one was.
        pub live: Arc<std::sync::atomic::AtomicUsize>,
        pub overlapped: bool,
    }

    pub struct Fake {
        pub state: Mutex<State>,
        pub snapshot: Mutex<Arc<Snapshot>>,
        pub dir: tempfile::TempDir,
    }

    impl Fake {
        /// Sharing on, one movie `Film.mkv` (bytes 0..100) with the poster `w500_p.jpg` and the
        /// subtitle `Film.srt`.
        pub fn new() -> Arc<Fake> {
            let dir = tempfile::tempdir().unwrap();
            let film = dir.path().join("Film.mkv");
            std::fs::write(&film, (0..100u8).collect::<Vec<_>>()).unwrap();
            std::fs::write(dir.path().join("Film.srt"), b"subtitle").unwrap();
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
            let snapshot = Arc::new(Snapshot::new(
                &state.titles,
                Shared::ALL,
                dir.path().to_path_buf(),
            ));
            Arc::new(Fake {
                state: Mutex::new(state),
                snapshot: Mutex::new(snapshot),
                dir,
            })
        }
        pub fn item(&self) -> String {
            let s = self.state.lock().unwrap();
            export::item_id(&s.titles[0].items[0].path)
        }
        /// Renames the movie: a new library version, as after a metadata lookup.
        pub fn rename(&self, name: &str) {
            let mut s = self.state.lock().unwrap();
            s.titles[0].name = name.into();
            *self.snapshot.lock().unwrap() = Arc::new(Snapshot::new(
                &s.titles,
                Shared::ALL,
                self.dir.path().to_path_buf(),
            ));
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
        fn snapshot(&self) -> Arc<Snapshot> {
            self.snapshot.lock().unwrap().clone()
        }
        fn seen(&self, _from: &Peer, lan: Option<IpAddr>) {
            self.state.lock().unwrap().seen.extend(lan);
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
            use std::sync::atomic::Ordering::SeqCst;
            struct Live(Arc<std::sync::atomic::AtomicUsize>);
            impl Drop for Live {
                fn drop(&mut self) {
                    self.0.fetch_sub(1, SeqCst);
                }
            }
            let mut s = self.state.lock().unwrap();
            s.asked.push((name, code));
            s.overlapped |= s.live.fetch_add(1, SeqCst) > 0;
            let live = Live(s.live.clone());
            let answer = s.answers.pop_front();
            Box::pin(async move {
                let _live = live;
                match answer {
                    Some(Answer::Allow) => true,
                    Some(Answer::Wait(rx)) => rx.await.unwrap_or(false),
                    None => false,
                }
            })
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

    fn ip(n: u8) -> IpAddr {
        IpAddr::from([192, 168, 1, n])
    }

    #[test]
    fn pending_pairings_are_per_device_and_one_dialog_at_a_time() {
        let (mut st, t0) = (PairState::default(), Instant::now());
        let (n1, n2) = (pairing::nonce(), pairing::nonce());
        // Two devices start at once; neither blocks the other.
        assert!(
            st.start("A", ip(1), "Laptop", &pairing::commit(&n1), t0)
                .is_ok()
        );
        assert!(st.start("B", ip(2), "X", &pairing::commit(&n2), t0).is_ok());
        // B cannot finish A's pairing with A's nonce (it has only its own).
        assert_eq!(st.finish("B", &n1, t0).err(), Some(StatusCode::FORBIDDEN));
        // That wrong nonce cleared only B's pairing.
        assert_eq!(st.finish("A", &n1, t0).unwrap().0, "Laptop");
        // A's dialog is open: B's valid finish waits for it (409).
        assert!(st.start("B", ip(2), "X", &pairing::commit(&n2), t0).is_ok());
        assert_eq!(st.finish("B", &n2, t0).err(), Some(StatusCode::CONFLICT));
        st.done("A", false, t0);
        assert!(st.start("B", ip(2), "X", &pairing::commit(&n2), t0).is_ok());
        assert_eq!(st.finish("B", &n2, t0).unwrap().0, "X");
    }

    #[test]
    fn unfinished_start_expires_after_15_s() {
        let (mut st, t0) = (PairState::default(), Instant::now());
        let n = pairing::nonce();
        st.start("A", ip(1), "Laptop", &pairing::commit(&n), t0)
            .unwrap();
        let t = t0 + Duration::from_secs(16);
        assert_eq!(st.finish("A", &n, t).err(), Some(StatusCode::FORBIDDEN));
        st.start("A", ip(1), "Laptop", &pairing::commit(&n), t)
            .unwrap();
        assert!(st.finish("A", &n, t + Duration::from_secs(14)).is_ok());
    }

    #[test]
    fn at_most_8_pending_and_the_oldest_goes() {
        let (mut st, t0) = (PairState::default(), Instant::now());
        let n = pairing::nonce();
        for k in 0..9u8 {
            let t = t0 + Duration::from_millis(k as u64);
            st.start(&k.to_string(), ip(k), "X", &pairing::commit(&n), t)
                .unwrap();
        }
        assert_eq!(st.pending.len(), 8);
        assert_eq!(st.finish("0", &n, t0).err(), Some(StatusCode::FORBIDDEN));
        assert!(st.finish("8", &n, t0).is_ok());
    }

    #[test]
    fn deny_cooldown_is_per_device() {
        let (mut st, t0) = (PairState::default(), Instant::now());
        let n = pairing::nonce();
        st.start("A", ip(1), "Laptop", &pairing::commit(&n), t0)
            .unwrap();
        st.finish("A", &n, t0).unwrap();
        st.done("A", true, t0);
        let t = t0 + Duration::from_secs(5);
        let busy = Some(StatusCode::TOO_MANY_REQUESTS);
        assert_eq!(st.start("A", ip(1), "Laptop", "c", t).err(), busy);
        assert!(st.start("B", ip(1), "X", "c", t).is_ok());
        let t = t0 + Duration::from_secs(11);
        assert!(st.start("A", ip(1), "Laptop", "c", t).is_ok());
    }

    #[test]
    fn every_start_counts_five_per_source_and_ten_in_all() {
        let (mut st, t0) = (PairState::default(), Instant::now());
        let busy = Some(StatusCode::TOO_MANY_REQUESTS);
        // Five starts from one source (also refused ones count) → the 6th from it is refused.
        st.start("A", ip(1), "Laptop", "c", t0).unwrap();
        st.finish("A", "wrong", t0).unwrap_err();
        st.done("A", true, t0); // denied: the next starts of A are refused but count
        for _ in 0..4 {
            assert_eq!(st.start("A", ip(1), "Laptop", "c", t0).err(), busy);
        }
        let t = t0 + Duration::from_secs(30);
        assert_eq!(st.start("B", ip(1), "X", "c", t).err(), busy);
        // Another source is not affected.
        assert!(st.start("C", ip(2), "Y", "c", t).is_ok());
        // The window rolls; starts refused by the budget did not extend it.
        assert!(
            st.start("B", ip(1), "X", "c", t0 + Duration::from_secs(60))
                .is_ok()
        );

        // 10 from all sources together: the 11th, from an 11th source, is refused.
        let (mut st, t0) = (PairState::default(), Instant::now());
        for k in 0..10u8 {
            assert!(st.start(&k.to_string(), ip(k), "X", "c", t0).is_ok());
        }
        assert_eq!(st.start("Z", ip(100), "Z", "c", t0).err(), busy);
        assert!(
            st.start("Z", ip(100), "Z", "c", t0 + Duration::from_secs(60))
                .is_ok()
        );
    }

    #[test]
    fn path_segments_are_percent_decoded() {
        assert_eq!(decode("a%20b%2F%C3%BC").as_deref(), Some("a b/ü"));
        assert_eq!(decode("plain.jpg").as_deref(), Some("plain.jpg"));
        assert_eq!(decode("%zz"), None);
        assert_eq!(decode("%2"), None);
        assert_eq!(decode("%FF"), None, "not UTF-8");
    }

    #[test]
    fn ranges() {
        use Range::*;
        assert_eq!(parse_range("bytes=0-9", 100), Part(0, 9));
        assert_eq!(parse_range("bytes=90-", 100), Part(90, 99));
        assert_eq!(parse_range("bytes=-10", 100), Part(90, 99));
        assert_eq!(parse_range("bytes=50-500", 100), Part(50, 99));
        assert_eq!(parse_range("bytes=-500", 100), Part(0, 99));
        // Unsatisfiable single ranges: 416.
        assert_eq!(parse_range("bytes=100-", 100), Unsatisfiable);
        assert_eq!(parse_range("bytes=-0", 100), Unsatisfiable);
        assert_eq!(parse_range("bytes=0-0", 0), Unsatisfiable);
        // Other units, several ranges or an invalid header: ignored, the whole file (RFC 9110).
        assert_eq!(parse_range("items=0-1", 100), Full);
        assert_eq!(parse_range("bytes=0-1,5-6", 100), Full);
        assert_eq!(parse_range("bytes=9-0", 100), Full);
        assert_eq!(parse_range("bytes=a-b", 100), Full);
        assert_eq!(parse_range("bytes=", 100), Full);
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
        let connector = tokio_rustls::TlsConnector::from(
            tls::client_config(me, Some(server.fingerprint.clone())).unwrap(),
        );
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
    async fn oversized_body_is_413() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let addr = start(a.clone(), Fake::new()).await;
        let big = format!(r#"{{"name":"{}","commit":"c"}}"#, "x".repeat(70 * 1024));
        let r = call(&b, &a, addr, "POST", "/v1/pair/start", &big, None).await;
        assert_eq!(r.0, 413);
    }

    async fn serve_limited(
        id: Arc<Identity>,
        host: Arc<Fake>,
        limits: Limits,
    ) -> std::net::SocketAddr {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(serve_with(listener, id, host, limits));
        addr
    }

    /// A TCP connection from `from` that sends nothing.
    async fn stalled(from: &str, to: std::net::SocketAddr) -> tokio::net::TcpStream {
        let sock = tokio::net::TcpSocket::new_v4().unwrap();
        sock.bind(format!("{from}:0").parse().unwrap()).unwrap();
        let tcp = sock.connect(to).await.unwrap();
        tokio::time::sleep(Duration::from_millis(20)).await; // accepted in this order
        tcp
    }

    /// True when the server closed the connection within `wait`.
    async fn closed(tcp: &mut tokio::net::TcpStream, wait: Duration) -> bool {
        use tokio::io::AsyncReadExt;
        let mut buf = [0u8; 16];
        matches!(
            tokio::time::timeout(wait, tcp.read(&mut buf)).await,
            Ok(Ok(0)) | Ok(Err(_))
        )
    }

    /// A finished TLS connection, ready for requests.
    async fn open(
        me: &Identity,
        server: &Identity,
        from: &str,
        addr: std::net::SocketAddr,
    ) -> hyper::client::conn::http1::SendRequest<Full<Bytes>> {
        let sock = tokio::net::TcpSocket::new_v4().unwrap();
        sock.bind(format!("{from}:0").parse().unwrap()).unwrap();
        let tcp = sock.connect(addr).await.unwrap();
        let connector = tokio_rustls::TlsConnector::from(
            tls::client_config(me, Some(server.fingerprint.clone())).unwrap(),
        );
        let tls = connector
            .connect(ServerName::try_from("kinora.local").unwrap(), tcp)
            .await
            .unwrap();
        let (send, conn) = hyper::client::conn::http1::handshake(hyper_util::rt::TokioIo::new(tls))
            .await
            .unwrap();
        tokio::spawn(conn);
        send
    }

    async fn library(
        mut send: hyper::client::conn::http1::SendRequest<Full<Bytes>>,
    ) -> hyper::Result<u16> {
        let req = Request::builder()
            .uri("/v1/library")
            .header("host", "kinora.local")
            .body(Full::new(Bytes::new()))
            .unwrap();
        send.send_request(req).await.map(|r| r.status().as_u16())
    }

    /// A request whose body never arrives: 408 after the handshake timeout, then the connection closes.
    #[tokio::test]
    async fn stalled_body_is_408() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let ((a, _da), (b, _db)) = (identity(), identity());
        let limits = Limits {
            handshake: Duration::from_millis(200),
            ..Limits::default()
        };
        let addr = serve_limited(a.clone(), Fake::new(), limits).await;
        let tcp = tokio::net::TcpStream::connect(addr).await.unwrap();
        let connector = tokio_rustls::TlsConnector::from(
            tls::client_config(&b, Some(a.fingerprint.clone())).unwrap(),
        );
        let mut tls = connector
            .connect(ServerName::try_from("kinora.local").unwrap(), tcp)
            .await
            .unwrap();
        tls.write_all(b"POST /v1/pair/start HTTP/1.1\r\nhost: k\r\ncontent-length: 100\r\n\r\n{")
            .await
            .unwrap();
        let mut got = Vec::new();
        let read = tokio::time::timeout(Duration::from_secs(2), tls.read_to_end(&mut got)).await;
        assert!(read.is_ok(), "the connection stays open");
        assert!(
            got.starts_with(b"HTTP/1.1 408"),
            "{}",
            String::from_utf8_lossy(&got)
        );
    }

    #[tokio::test]
    async fn silent_client_is_dropped_after_the_handshake_timeout() {
        let (a, _da) = identity();
        let limits = Limits {
            handshake: Duration::from_millis(200),
            ..Limits::default()
        };
        let addr = serve_limited(a, Fake::new(), limits).await;
        let mut tcp = stalled("127.0.0.1", addr).await;
        let t = Instant::now();
        assert!(closed(&mut tcp, Duration::from_secs(2)).await);
        assert!(t.elapsed() < Duration::from_secs(1));
    }

    #[tokio::test]
    async fn at_most_four_strangers_per_address() {
        let (a, _da) = identity();
        let limits = Limits {
            handshake: Duration::from_secs(3),
            ..Limits::default()
        };
        let addr = serve_limited(a, Fake::new(), limits).await;
        let mut held = vec![];
        for _ in 0..4 {
            held.push(stalled("127.0.0.1", addr).await);
        }
        let mut fifth = stalled("127.0.0.1", addr).await;
        assert!(
            closed(&mut fifth, Duration::from_millis(500)).await,
            "the 5th is dropped"
        );
        for tcp in &mut held {
            assert!(
                !closed(tcp, Duration::from_millis(50)).await,
                "the first 4 wait"
            );
        }
    }

    #[test]
    fn sources_by_ipv4_address_and_ipv6_slash_64() {
        let ip = |s: &str| s.parse::<IpAddr>().unwrap();
        assert_eq!(source(ip("192.168.1.5")), ip("192.168.1.5"));
        assert_ne!(source(ip("192.168.1.5")), source(ip("192.168.1.6")));
        assert_eq!(source(ip("::ffff:192.168.1.5")), ip("192.168.1.5"));
        assert_eq!(
            source(ip("2001:db8:1:2::1")),
            source(ip("2001:db8:1:2:aaaa:bbbb:cccc:dddd"))
        );
        assert_eq!(source(ip("fe80::1")), source(ip("fe80::2")));
        assert_ne!(source(ip("2001:db8:1:2::1")), source(ip("2001:db8:1:3::1")));
    }

    #[tokio::test]
    async fn a_full_pool_evicts_the_oldest_stranger() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let host = Fake::new();
        host.paired(Peer {
            id: b.device_id.clone(),
            name: "Laptop".into(),
            fingerprint: b.fingerprint.clone(),
            added: chrono::Utc::now(),
        });
        // The global cap made small; per address it is not reached.
        let limits = Limits {
            handshake: Duration::from_secs(3),
            per_address: 100,
            strangers: 2,
            ..Limits::default()
        };
        let addr = serve_limited(a.clone(), host, limits).await;
        let mut first = stalled("127.0.0.1", addr).await;
        let mut second = stalled("127.0.0.1", addr).await;
        let mut third = stalled("127.0.0.1", addr).await;
        assert!(
            closed(&mut first, Duration::from_millis(500)).await,
            "the oldest is closed"
        );
        assert!(!closed(&mut second, Duration::from_millis(50)).await);
        assert!(!closed(&mut third, Duration::from_millis(50)).await);
        // A paired device gets through a pool full of stalled connections.
        assert_eq!(
            library(open(&b, &a, "127.0.0.1", addr).await)
                .await
                .unwrap(),
            200
        );
        assert!(closed(&mut second, Duration::from_millis(500)).await);
    }

    /// Strangers on another address hold their 4 connections after the handshake; a paired
    /// device still gets in. (127.0.0.2 is loopback on Linux.)
    #[cfg(target_os = "linux")]
    #[tokio::test]
    async fn paired_device_gets_in_while_strangers_hold_connections() {
        let ((a, _da), (b, _db), (c, _dc)) = (identity(), identity(), identity());
        let host = Fake::new();
        host.paired(Peer {
            id: b.device_id.clone(),
            name: "Laptop".into(),
            fingerprint: b.fingerprint.clone(),
            added: chrono::Utc::now(),
        });
        let addr = start(a.clone(), host).await;
        let mut held = vec![];
        for _ in 0..4 {
            held.push(open(&c, &a, "127.0.0.2", addr).await);
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
        let mut fifth = stalled("127.0.0.2", addr).await;
        assert!(
            closed(&mut fifth, Duration::from_millis(500)).await,
            "the 5th stranger is dropped"
        );
        assert_eq!(
            library(open(&b, &a, "127.0.0.1", addr).await)
                .await
                .unwrap(),
            200
        );
        drop(held.pop());
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert_eq!(
            library(open(&c, &a, "127.0.0.2", addr).await)
                .await
                .unwrap(),
            403
        );
    }

    #[tokio::test]
    async fn paired_connections_have_their_own_cap() {
        let ((a, _da), (b, _db)) = (identity(), identity());
        let host = Fake::new();
        host.paired(Peer {
            id: b.device_id.clone(),
            name: "Laptop".into(),
            fingerprint: b.fingerprint.clone(),
            added: chrono::Utc::now(),
        });
        let limits = Limits {
            paired: 1,
            ..Limits::default()
        };
        let addr = serve_limited(a.clone(), host, limits).await;
        let first = open(&b, &a, "127.0.0.1", addr).await;
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(
            library(open(&b, &a, "127.0.0.1", addr).await)
                .await
                .is_err()
        );
        drop(first);
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert_eq!(
            library(open(&b, &a, "127.0.0.1", addr).await)
                .await
                .unwrap(),
            200
        );
    }

    /// A paired device `b` and a 64 MiB Film.mkv (so a stream that is not read stays open).
    async fn streaming_setup() -> (
        Arc<Identity>,
        Arc<Identity>,
        Arc<Fake>,
        Vec<tempfile::TempDir>,
    ) {
        let ((a, da), (b, db)) = (identity(), identity());
        let host = Fake::new();
        host.paired(Peer {
            id: b.device_id.clone(),
            name: "Laptop".into(),
            fingerprint: b.fingerprint.clone(),
            added: chrono::Utc::now(),
        });
        let film = std::fs::OpenOptions::new()
            .write(true)
            .open(host.dir.path().join("Film.mkv"))
            .unwrap();
        film.set_len(64 << 20).unwrap();
        (a, b, host, vec![da, db])
    }

    /// The response head of `GET /v1/file/<item>`; the body is left unread.
    async fn stream(
        mut send: hyper::client::conn::http1::SendRequest<Full<Bytes>>,
        item: &str,
    ) -> (
        hyper::client::conn::http1::SendRequest<Full<Bytes>>,
        hyper::Response<hyper::body::Incoming>,
    ) {
        let req = Request::builder()
            .uri(format!("/v1/file/{item}"))
            .header("host", "kinora.local")
            .body(Full::new(Bytes::new()))
            .unwrap();
        let res = send.send_request(req).await.unwrap();
        (send, res)
    }

    async fn wait_for(what: impl Fn() -> bool) {
        for _ in 0..200 {
            if what() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }

    #[tokio::test]
    async fn watching_ends_only_when_the_last_stream_ends() {
        let (a, b, host, _dirs) = streaming_setup().await;
        let addr = start(a.clone(), host.clone()).await;
        let item = host.item();
        let first = stream(open(&b, &a, "127.0.0.1", addr).await, &item).await;
        let second = stream(open(&b, &a, "127.0.0.1", addr).await, &item).await;
        let log = || host.state.lock().unwrap().watching.clone();
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert_eq!(log(), vec![Some(item.clone())]);
        drop(first);
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert_eq!(log(), vec![Some(item.clone())], "the second still plays");
        drop(second);
        wait_for(|| log().len() == 2).await;
        assert_eq!(log(), vec![Some(item.clone()), None]);
    }

    #[tokio::test]
    async fn a_stream_nobody_reads_ends_after_the_send_timeout() {
        let (a, b, host, _dirs) = streaming_setup().await;
        let limits = Limits {
            send: Duration::from_millis(200),
            ..Limits::default()
        };
        let addr = serve_limited(a.clone(), host.clone(), limits).await;
        let _held = stream(open(&b, &a, "127.0.0.1", addr).await, &host.item()).await;
        let ended = || host.state.lock().unwrap().watching.last() == Some(&None);
        wait_for(ended).await;
        assert!(ended());
    }

    /// A client that hangs up while the dialog is open: its dialog future is dropped before the
    /// next pairing can ask (never two dialogs).
    #[tokio::test]
    async fn the_previous_dialog_is_dropped_before_the_next_one() {
        let ((a, _da), (b, _db), (c, _dc)) = (identity(), identity(), identity());
        let host = Fake::new();
        let addr = start(a.clone(), host.clone()).await;
        let (_tx, rx) = tokio::sync::oneshot::channel();
        host.answer(Answer::Wait(rx)); // never answered
        let (c2, a2) = (c.clone(), a.clone());
        let first = tokio::spawn(async move { pair(&c2, &a2, addr).await });
        wait_for(|| host.state.lock().unwrap().asked.len() == 1).await;
        first.abort(); // hangs up
        // Retry until the closed dialog frees the way (409 while it is still open).
        host.answer(Answer::Allow);
        let mut status = 0;
        for _ in 0..4 {
            status = pair(&b, &a, addr).await.0;
            if status == 200 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        assert_eq!(status, 200);
        let s = host.state.lock().unwrap();
        assert!(!s.overlapped);
        assert_eq!(s.live.load(std::sync::atomic::Ordering::SeqCst), 0);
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
        let lib: crate::share::export::WireLibrary = serde_json::from_slice(&body).unwrap();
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
        let (s, _, body) = call(&b, &a, addr, "GET", &file, "", Some("bytes=0-1,5-6")).await;
        assert_eq!((s, body.len()), (200, 100));
        let (s, h, _) = call(&b, &a, addr, "GET", &file, "", Some("bytes=100-")).await;
        assert_eq!(
            (s, h["content-range"].to_str().unwrap()),
            (416, "bytes */100")
        );
        let sub = format!("/v1/file/{}/sub/0", host.item());
        assert_eq!(
            call(&b, &a, addr, "GET", &sub, "", None).await.2,
            b"subtitle"
        );
        let sub = format!("/v1/file/{}/sub/1", host.item());
        assert_eq!(call(&b, &a, addr, "GET", &sub, "", None).await.0, 404);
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
