//! Internet sharing (docs/internet-sharing-design.md): one UDP socket (a quinn endpoint) for the
//! connection server and for other devices. The server introduces two devices; they then connect
//! straight to each other (UDP hole punching) and speak the LAN protocol over QUIC streams.
use crate::share::identity::Identity;
use crate::share::server::Server;
use crate::share::tls;
use crate::{Error, Result, msg};
use kinora_connect::{ALPN, Down, PEER_ALPN, Reason, To, Up};
pub use kinora_connect::{CODE_SECS, ServerAddr};
use quinn::crypto::rustls::{QuicClientConfig, QuicServerConfig};
use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, oneshot, watch};

/// Keeps routers' UDP mappings open (they often drop them after 30 s of silence).
const KEEP_ALIVE: Duration = Duration::from_secs(15);
const IDLE: Duration = Duration::from_secs(60);
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);
/// A server answer (a Meet waits for the other device's Answer, up to 10 s on the server).
const ANSWER_TIMEOUT: Duration = Duration::from_secs(15);
/// After accepting a Ring, connections from that address are accepted this long.
const EXPECT: Duration = Duration::from_secs(30);
/// Punch packets: this many, this far apart.
const PUNCHES: u32 = 25;
const PUNCH_EVERY: Duration = Duration::from_millis(120);
const RETRY_MAX: Duration = Duration::from_secs(60);
/// A device the server said is not connected is not dialled again for this long (the server
/// allows a household 60 dials a minute, and every paired device that is off is asked every 10 s).
const OFFLINE_FOR: Duration = Duration::from_secs(30);

pub const SERVER_CHANGED: &str = "The connection server's identity changed. Paste its address again.";
pub const NOT_DIRECT: &str = "Could not connect to that device directly. Its network or this one blocks it.";

/// The connection to the connection server, for the Settings status line.
#[derive(Clone, Debug, PartialEq)]
pub enum Status {
    Connecting,
    Online,
    /// What went wrong; it is retried with growing pauses.
    Failed(String),
}

/// Ids of requests waiting for the server's answer. 0 is the open code's.
const CODE_ID: u32 = 0;

pub struct Net {
    id: Arc<Identity>,
    endpoint: quinn::Endpoint,
    /// The endpoint's own socket (a duplicate), for punch packets.
    socket: std::net::UdpSocket,
    server: Server,
    addr: ServerAddr,
    status: watch::Sender<Status>,
    /// The way to the server while connected.
    session: Mutex<Option<mpsc::Sender<Up>>>,
    waiting: Mutex<HashMap<u32, oneshot::Sender<Down>>>,
    next: AtomicU32,
    /// This device has an open code: the one Ring that uses it is accepted.
    offering: AtomicBool,
    /// Addresses accepted in a Ring, until when. QUIC connections from anywhere else are ignored.
    expected: Mutex<HashMap<IpAddr, Instant>>,
    /// Live connections to devices, by fingerprint.
    conns: Mutex<HashMap<String, quinn::Connection>>,
    /// One dial at a time per device (two requests for it must not make two connections), by
    /// fingerprint; one slow device does not hold up the others.
    dialing: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
    /// Devices the server last said are not connected, and when.
    offline: Mutex<HashMap<String, Instant>>,
    tasks: Mutex<Vec<tokio::task::AbortHandle>>,
}

impl Drop for Net {
    fn drop(&mut self) {
        self.stop();
    }
}

/// `streams`: how many streams the other side may open at once. A device only opens streams on
/// connections it made, so its outgoing connections allow none; incoming ones start with what a
/// stranger gets (`Server::serve_quic` raises it for a paired device). This must hold from the
/// handshake on: a limit lowered later does not take back streams already allowed.
fn transport(streams: u32) -> Arc<quinn::TransportConfig> {
    let mut t = quinn::TransportConfig::default();
    t.keep_alive_interval(Some(KEEP_ALIVE))
        .max_idle_timeout(Some(IDLE.try_into().expect("idle timeout")))
        .max_concurrent_bidi_streams(streams.into())
        .max_concurrent_uni_streams(0u32.into())
        .datagram_receive_buffer_size(None);
    Arc::new(t)
}

fn client_config(id: &Identity, pin: String, alpn: &[u8]) -> Result<quinn::ClientConfig> {
    let mut tls = (*tls::client_config(id, Some(pin))?).clone();
    tls.alpn_protocols = vec![alpn.to_vec()];
    let crypto = QuicClientConfig::try_from(tls).map_err(|e| msg(format!("Could not set up a secure connection: {e}")))?;
    let mut c = quinn::ClientConfig::new(Arc::new(crypto));
    c.transport_config(transport(0));
    Ok(c)
}

fn server_config(id: &Identity) -> Result<quinn::ServerConfig> {
    let mut tls = (*tls::server_config(id)?).clone();
    tls.alpn_protocols = vec![PEER_ALPN.to_vec()];
    let crypto = QuicServerConfig::try_from(tls).map_err(|e| msg(format!("Could not set up a secure connection: {e}")))?;
    let mut c = quinn::ServerConfig::with_crypto(Arc::new(crypto));
    c.transport_config(transport(crate::share::server::STRANGER_STREAMS));
    Ok(c)
}

/// A device's answer to a dial (fingerprint, address, the name given with its code).
type Meet = (String, SocketAddr, String);

impl Net {
    /// Binds a UDP socket on all IPv4 addresses and starts talking to the server at `addr` (in the
    /// background, reconnecting as needed). Incoming connections are served by `server`.
    pub fn start(id: Arc<Identity>, addr: ServerAddr, server: Server) -> Result<Arc<Net>> {
        Net::start_on(id, addr, server, "0.0.0.0:0".parse().expect("address"))
    }

    /// As `start`, on a given local address (tests use 127.0.0.1).
    pub fn start_on(id: Arc<Identity>, addr: ServerAddr, server: Server, local: SocketAddr) -> Result<Arc<Net>> {
        let socket = std::net::UdpSocket::bind(local)?;
        let punch = socket.try_clone()?;
        let endpoint = quinn::Endpoint::new(
            quinn::EndpointConfig::default(),
            Some(server_config(&id)?),
            socket,
            Arc::new(quinn::TokioRuntime),
        )?;
        let net = Arc::new(Net {
            id,
            endpoint,
            socket: punch,
            server,
            addr,
            status: watch::channel(Status::Connecting).0,
            session: Mutex::default(),
            waiting: Mutex::default(),
            next: AtomicU32::new(CODE_ID + 1),
            offering: AtomicBool::new(false),
            expected: Mutex::default(),
            conns: Mutex::default(),
            dialing: Mutex::default(),
            offline: Mutex::default(),
            tasks: Mutex::default(),
        });
        // The tasks hold only a weak reference: dropping the last `Arc<Net>` stops everything.
        let weak = Arc::downgrade(&net);
        let session = tokio::spawn(run_session(weak.clone()));
        let accept = tokio::spawn(accept_loop(weak, net.endpoint.clone()));
        net.tasks.lock().expect("tasks").extend([session.abort_handle(), accept.abort_handle()]);
        Ok(net)
    }

    /// Stops at once: the session with the server, every connection and the socket. Needed when
    /// internet sharing is turned off: the session task holds the `Net` while it is connected.
    pub fn stop(&self) {
        for t in self.tasks.lock().expect("tasks").drain(..) {
            t.abort();
        }
        self.session.lock().expect("session").take();
        self.conns.lock().expect("conns").clear();
        self.endpoint.close(0u32.into(), b"");
    }

    pub fn status(&self) -> watch::Receiver<Status> {
        self.status.subscribe()
    }

    /// The address this device listens on (its local side; the server sees the public one).
    pub fn local_addr(&self) -> Option<SocketAddr> {
        self.endpoint.local_addr().ok()
    }

    /// A live connection to the device with this fingerprint, if there is one.
    pub fn live(&self, fp: &str) -> Option<quinn::Connection> {
        let mut conns = self.conns.lock().expect("conns");
        conns.retain(|_, c| c.close_reason().is_none());
        conns.get(fp).cloned()
    }

    /// A connection to the device with this fingerprint: the live one, or a new one made through
    /// the server. `Error::Offline` when it is not connected to the server or does not answer.
    pub async fn connection(&self, fp: &str) -> Result<quinn::Connection> {
        if let Some(c) = self.live(fp) {
            return Ok(c);
        }
        let lock = self.dialing.lock().expect("dialing").entry(fp.to_string()).or_default().clone();
        let _one = lock.lock().await;
        if let Some(c) = self.live(fp) {
            return Ok(c);
        }
        if self.offline.lock().expect("offline").get(fp).is_some_and(|t| t.elapsed() < OFFLINE_FOR) {
            return Err(Error::Offline);
        }
        let (found, addr, _) = self.dial(To::Device(fp.to_string())).await.map_err(|reason| match reason {
            Some(Reason::Limit) => msg("Too many tries. Wait a minute."),
            Some(Reason::Offline) => {
                self.offline.lock().expect("offline").insert(fp.to_string(), Instant::now());
                Error::Offline
            }
            _ => Error::Offline,
        })?;
        self.offline.lock().expect("offline").remove(fp);
        // Only the address comes from the server: the connection is pinned to the device asked for.
        if found != fp {
            return Err(Error::Offline);
        }
        self.connect(fp, addr).await
    }

    /// Finds the device that shows `code` and connects to it. Returns the connection, its
    /// fingerprint and the name it gave with the code.
    pub async fn connect_code(&self, code: &str) -> Result<(quinn::Connection, String, String)> {
        let (fp, addr, name) = self.dial(To::Code(code.to_string())).await.map_err(|reason| {
            msg(match reason {
                Some(Reason::BadCode) => "That code is not valid. Ask for a new one.",
                Some(Reason::Limit) => "Too many tries. Wait a minute.",
                Some(Reason::Refused) => "That device did not accept the connection.",
                _ if self.session.lock().expect("session").is_none() => "Not connected to the connection server.",
                _ => "That device is not connected right now.",
            })
        })?;
        let conn = self.connect(&fp, addr).await?;
        Ok((conn, fp, name))
    }

    /// A new code that lets one device find this one (valid 10 minutes, shown as `K7PQ-4XMC`).
    pub async fn offer(&self, name: &str) -> Result<String> {
        let (tx, rx) = oneshot::channel();
        self.waiting.lock().expect("waiting").insert(CODE_ID, tx);
        self.offering.store(true, Ordering::SeqCst);
        if !self.send(Up::Offer { name: name.to_string() }).await {
            self.offering.store(false, Ordering::SeqCst);
            return Err(msg("Not connected to the connection server."));
        }
        match tokio::time::timeout(ANSWER_TIMEOUT, rx).await {
            Ok(Ok(Down::Code { code, .. })) => Ok(kinora_connect::show_code(&code)),
            _ => {
                self.offering.store(false, Ordering::SeqCst);
                Err(msg("The connection server did not answer."))
            }
        }
    }

    /// Whether this device's code is open (not used, withdrawn or lost with the server).
    pub fn offering(&self) -> bool {
        self.offering.load(Ordering::SeqCst)
    }

    /// Closes this device's open code.
    pub async fn withdraw(&self) {
        if self.offering.swap(false, Ordering::SeqCst) {
            self.send(Up::Withdraw).await;
        }
    }

    async fn send(&self, m: Up) -> bool {
        let tx = self.session.lock().expect("session").clone();
        match tx {
            Some(tx) => tx.send(m).await.is_ok(),
            None => false,
        }
    }

    /// Asks the server to meet a device. Err(None): no answer (not connected, or it timed out).
    async fn dial(&self, to: To) -> std::result::Result<Meet, Option<Reason>> {
        let id = self.next.fetch_add(1, Ordering::SeqCst).max(CODE_ID + 1);
        let (tx, rx) = oneshot::channel();
        self.waiting.lock().expect("waiting").insert(id, tx);
        let answer = async {
            if !self.send(Up::Dial { id, to }).await {
                return Err(None);
            }
            match tokio::time::timeout(ANSWER_TIMEOUT, rx).await {
                Ok(Ok(Down::Meet { fingerprint, addr, name, .. })) => Ok((fingerprint, addr, name)),
                Ok(Ok(Down::Failed { reason, .. })) => Err(Some(reason)),
                _ => Err(None),
            }
        };
        let r = answer.await;
        self.waiting.lock().expect("waiting").remove(&id);
        r
    }

    /// Connects to device `fp` at `addr` (it punches towards this device meanwhile).
    async fn connect(&self, fp: &str, addr: SocketAddr) -> Result<quinn::Connection> {
        // Opens this side's router towards it before the QUIC handshake starts.
        let _ = self.socket.send_to(&[0], addr);
        let connecting = self
            .endpoint
            .connect_with(client_config(&self.id, fp.to_string(), PEER_ALPN)?, addr, "kinora.local")
            .map_err(|e| msg(format!("Could not connect: {e}")))?;
        let conn = match tokio::time::timeout(CONNECT_TIMEOUT, connecting).await {
            Ok(Ok(c)) => c,
            Ok(Err(e)) if e.to_string().contains(tls::IDENTITY_CHANGED) => return Err(msg(tls::IDENTITY_CHANGED)),
            _ => return Err(msg(NOT_DIRECT)),
        };
        self.conns.lock().expect("conns").insert(fp.to_string(), conn.clone());
        Ok(conn)
    }

    fn on_down(self: &Arc<Self>, m: Down) {
        let id = match &m {
            Down::Code { .. } => CODE_ID,
            Down::Meet { id, .. } | Down::Failed { id, .. } => *id,
            Down::Ring { ring, from, addr, code } => {
                // A paired device, or whoever has this device's open code (once).
                let accept = if *code {
                    self.offering.swap(false, Ordering::SeqCst)
                } else {
                    self.server.host().peer(from).is_some()
                };
                if accept {
                    self.expected.lock().expect("expected").insert(addr.ip(), Instant::now() + EXPECT);
                    self.punch(*addr);
                }
                let (net, ring) = (self.clone(), *ring);
                tokio::spawn(async move { net.send(Up::Answer { ring, accept }).await });
                return;
            }
        };
        if let Some(tx) = self.waiting.lock().expect("waiting").remove(&id) {
            let _ = tx.send(m);
        }
    }

    /// Sends small UDP packets to `addr` from this device's socket, so this side's router lets
    /// that device's connection in. The QUIC endpoint drops them on arrival.
    fn punch(&self, addr: SocketAddr) {
        let Ok(socket) = self.socket.try_clone() else { return };
        let task = tokio::spawn(async move {
            for _ in 0..PUNCHES {
                let _ = socket.send_to(&[0], addr);
                tokio::time::sleep(PUNCH_EVERY).await;
            }
        });
        let mut tasks = self.tasks.lock().expect("tasks");
        tasks.retain(|t| !t.is_finished());
        tasks.push(task.abort_handle());
    }

    fn expecting(&self, ip: IpAddr) -> bool {
        let mut e = self.expected.lock().expect("expected");
        let now = Instant::now();
        e.retain(|_, until| *until > now);
        e.contains_key(&ip)
    }

    /// One session with the server, until it ends; returns why.
    async fn session(self: &Arc<Self>) -> String {
        let unreachable = || "Could not reach the connection server.".to_string();
        let addr = match tokio::net::lookup_host((self.addr.host.as_str(), self.addr.port)).await {
            Ok(mut all) => match all.find(SocketAddr::is_ipv4) {
                Some(a) => a,
                None => return format!("{} has no IPv4 address.", self.addr.host),
            },
            Err(_) => return format!("Could not find {}.", self.addr.host),
        };
        let config = match client_config(&self.id, self.addr.fingerprint.clone(), ALPN) {
            Ok(c) => c,
            Err(e) => return e.to_string(),
        };
        let Ok(connecting) = self.endpoint.connect_with(config, addr, "kinora-connect") else {
            return unreachable();
        };
        let conn = match tokio::time::timeout(CONNECT_TIMEOUT, connecting).await {
            Ok(Ok(c)) => c,
            Ok(Err(e)) if e.to_string().contains(tls::IDENTITY_CHANGED) => return SERVER_CHANGED.into(),
            _ => return unreachable(),
        };
        let Ok((mut send, mut recv)) = conn.open_bi().await else { return unreachable() };
        if kinora_connect::write(&mut send, &Up::Hello).await.is_err() {
            return unreachable();
        }
        let (tx, mut rx) = mpsc::channel::<Up>(32);
        *self.session.lock().expect("session") = Some(tx);
        self.status.send_replace(Status::Online);
        let writer = async {
            while let Some(m) = rx.recv().await {
                if kinora_connect::write(&mut send, &m).await.is_err() {
                    break;
                }
            }
        };
        let reader = async {
            while let Ok(Some(m)) = kinora_connect::read::<Down>(&mut recv).await {
                self.on_down(m);
            }
        };
        tokio::select! {
            _ = writer => {}
            _ = reader => {}
        }
        conn.close(0u32.into(), b"");
        "Lost the connection to the connection server.".into()
    }
}

/// Keeps a session with the server open, reconnecting after 1 s, 2 s, 4 s … up to a minute.
async fn run_session(net: std::sync::Weak<Net>) {
    let mut pause = Duration::from_secs(1);
    loop {
        let Some(n) = net.upgrade() else { return };
        let started = Instant::now();
        let why = n.session().await;
        n.session.lock().expect("session").take();
        n.waiting.lock().expect("waiting").clear(); // their requests fail at once
        n.offering.store(false, Ordering::SeqCst); // the server forgets codes with the session
        n.status.send_replace(Status::Failed(why));
        drop(n);
        if started.elapsed() > RETRY_MAX {
            pause = Duration::from_secs(1);
        }
        tokio::time::sleep(pause).await;
        pause = (pause * 2).min(RETRY_MAX);
    }
}

/// Serves connections from devices this one accepted in a Ring; ignores all others (no answer).
async fn accept_loop(net: std::sync::Weak<Net>, endpoint: quinn::Endpoint) {
    while let Some(incoming) = endpoint.accept().await {
        let Some(n) = net.upgrade() else { return };
        if !n.expecting(incoming.remote_address().ip()) {
            incoming.ignore();
            continue;
        }
        let server = n.server.clone();
        drop(n);
        tokio::spawn(async move {
            let Ok(Ok(conn)) = tokio::time::timeout(CONNECT_TIMEOUT, async { incoming.accept()?.await }).await else {
                return;
            };
            server.serve_quic(conn).await;
        });
    }
}
