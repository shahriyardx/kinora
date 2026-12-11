//! The server: keeps one QUIC connection per device, hands out codes and passes Rings and Meets
//! between devices. Nothing is stored but the server's own key.
use crate::{ALPN, CODE_ALPHABET, CODE_SECS, Down, Reason, To, Up, normalize_code, read, write};
use quinn::crypto::rustls::QuicServerConfig;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{DigitallySignedStruct, DistinguishedName, SignatureScheme};
use std::collections::{HashMap, VecDeque};
use std::io;
use std::net::{IpAddr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::mpsc;
use tokio::time::timeout;

/// A device must finish its handshake and say Hello within this.
const HELLO_TIMEOUT: Duration = Duration::from_secs(10);
/// A Ring not answered within this fails the dial as Offline.
const RING_TIMEOUT: Duration = Duration::from_secs(10);
/// Connections per source (see `source`: a household or office behind one address).
const PER_IP: usize = 16;
const DIALS_PER_MINUTE: usize = 60;
const BAD_CODES_PER_MINUTE: usize = 5;
const MINUTE: Duration = Duration::from_secs(60);

pub struct Options {
    pub listen: SocketAddr,
    /// Where the server's key is kept.
    pub data: PathBuf,
    /// Connections in all.
    pub max: usize,
}

/// The server's certificate and PKCS#8 key (DER).
pub struct Key {
    pub cert: Vec<u8>,
    pub key: Vec<u8>,
}

/// Lowercase hex SHA-256 of a certificate (as Kinora pins it).
pub fn fingerprint(der: &[u8]) -> String {
    ring::digest::digest(&ring::digest::SHA256, der)
        .as_ref()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// Reads the key from `dir`, or makes it there on first start. One file without the other is an
/// error: a new key would make every device's pasted address wrong.
pub fn load_or_create_key(dir: &Path) -> io::Result<Key> {
    let (cert, key) = (dir.join("cert.der"), dir.join("key.der"));
    match (std::fs::read(&cert), std::fs::read(&key)) {
        (Ok(cert), Ok(key)) => return Ok(Key { cert, key }),
        (Err(a), Err(b)) if a.kind() == io::ErrorKind::NotFound && b.kind() == io::ErrorKind::NotFound => {}
        (Err(e), _) | (_, Err(e)) => {
            return Err(io::Error::new(e.kind(), format!("could not read the key in {}: {e}", dir.display())));
        }
    }
    let made = rcgen::generate_simple_self_signed(vec!["kinora-connect".to_string()]).map_err(io::Error::other)?;
    let new = Key { cert: made.cert.der().to_vec(), key: made.signing_key.serialize_der() };
    std::fs::create_dir_all(dir)?;
    let mut open = std::fs::OpenOptions::new();
    open.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut open, 0o600);
    io::Write::write_all(&mut open.open(&key)?, &new.key)?;
    std::fs::write(&cert, &new.cert)?;
    Ok(new)
}

/// A running server; dropping it stops it.
pub struct Running {
    pub addr: SocketAddr,
    pub fingerprint: String,
    endpoint: quinn::Endpoint,
    task: tokio::task::JoinHandle<()>,
}

impl Running {
    /// Runs until the endpoint stops (it does not on its own).
    pub async fn wait(mut self) {
        let _ = (&mut self.task).await;
    }
}

impl Drop for Running {
    fn drop(&mut self) {
        self.endpoint.close(0u32.into(), b"");
        self.task.abort();
    }
}

/// Binds `opts.listen` (UDP) and serves until the result is dropped.
pub async fn start(opts: &Options) -> io::Result<Running> {
    let key = load_or_create_key(&opts.data)?;
    let fingerprint = fingerprint(&key.cert);
    let endpoint = quinn::Endpoint::server(server_config(key)?, opts.listen)?;
    let addr = endpoint.local_addr()?;
    let state = Arc::new(State { inner: Mutex::default(), max: opts.max });
    let ep = endpoint.clone();
    let task = tokio::spawn(async move {
        while let Some(incoming) = ep.accept().await {
            // A forged sender address cannot take a place: it must first prove it receives there.
            if !incoming.remote_address_validated() && incoming.may_retry() {
                let _ = incoming.retry();
                continue;
            }
            let Some(slot) = state.slot(incoming.remote_address().ip()) else {
                incoming.refuse();
                continue;
            };
            let state = state.clone();
            tokio::spawn(async move {
                serve(&state, incoming).await;
                drop(slot);
            });
        }
    });
    Ok(Running { addr, fingerprint, endpoint, task })
}

fn server_config(key: Key) -> io::Result<quinn::ServerConfig> {
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let algs = provider.signature_verification_algorithms;
    let mut tls = rustls::ServerConfig::builder_with_provider(provider)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(io::Error::other)?
        .with_client_cert_verifier(Arc::new(AnyCert(algs)))
        .with_single_cert(
            vec![CertificateDer::from(key.cert)],
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key.key)),
        )
        .map_err(io::Error::other)?;
    tls.alpn_protocols = vec![ALPN.to_vec()];
    let crypto = QuicServerConfig::try_from(tls).map_err(io::Error::other)?;
    let mut config = quinn::ServerConfig::with_crypto(Arc::new(crypto));
    // Only small control messages pass here: small windows keep each connection to a few KB.
    let mut t = quinn::TransportConfig::default();
    t.max_concurrent_bidi_streams(1u32.into())
        .max_concurrent_uni_streams(0u32.into())
        .stream_receive_window(16_384u32.into())
        .receive_window(32_768u32.into())
        .send_window(65_536)
        .datagram_receive_buffer_size(None)
        .mtu_discovery_config(None)
        .max_idle_timeout(Some(Duration::from_secs(60).try_into().expect("idle timeout")));
    config.transport_config(Arc::new(t));
    Ok(config)
}

struct Device {
    session: u64,
    conn: quinn::Connection,
    tx: mpsc::Sender<Down>,
}

struct Code {
    fingerprint: String,
    name: String,
    until: Instant,
}

/// A dial waiting for the target's Answer.
struct Ring {
    dialer: String,
    dialer_session: u64,
    id: u32,
    target: String,
    target_session: u64,
    name: String,
}

#[derive(Default)]
struct Inner {
    /// By certificate fingerprint.
    devices: HashMap<String, Device>,
    conns: usize,
    per_ip: HashMap<IpAddr, usize>,
    codes: HashMap<String, Code>,
    rings: HashMap<u64, Ring>,
    /// Per source (not per connection, which a device can open again): dials and wrong codes.
    dials: HashMap<IpAddr, VecDeque<Instant>>,
    bad_codes: HashMap<IpAddr, VecDeque<Instant>>,
    next: u64,
}

struct State {
    inner: Mutex<Inner>,
    max: usize,
}

/// A place counted against `max` and `PER_IP`, given back on drop.
struct Slot(Arc<State>, IpAddr);

impl Drop for Slot {
    fn drop(&mut self) {
        let mut i = self.0.inner.lock().expect("state");
        i.conns -= 1;
        if let Some(n) = i.per_ip.get_mut(&self.1) {
            *n -= 1;
            if *n == 0 {
                i.per_ip.remove(&self.1);
            }
        }
    }
}

/// The device a message came from.
struct Me<'a> {
    fp: &'a str,
    session: u64,
    conn: &'a quinn::Connection,
    tx: &'a mpsc::Sender<Down>,
}

impl Me<'_> {
    fn send(&self, m: Down) {
        let _ = self.tx.try_send(m);
    }
}

/// The key for limits: an IPv4 address, or the /64 prefix of an IPv6 address (one device can hold
/// many addresses in its /64); an IPv4-mapped IPv6 address counts as its IPv4 address.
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

/// Drops the times older than a minute; true when `max` remain.
fn full(times: &mut VecDeque<Instant>, max: usize, now: Instant) -> bool {
    while times.front().is_some_and(|t| now.duration_since(*t) >= MINUTE) {
        times.pop_front();
    }
    times.len() >= max
}

fn new_code() -> String {
    let mut b = [0u8; 5];
    ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut b).expect("system random numbers");
    let n = b.iter().fold(0u64, |n, x| n << 8 | u64::from(*x));
    (0..8).rev().map(|i| CODE_ALPHABET[(n >> (i * 5) & 31) as usize] as char).collect()
}

impl State {
    fn slot(self: &Arc<Self>, ip: IpAddr) -> Option<Slot> {
        let ip = source(ip);
        let mut i = self.inner.lock().expect("state");
        let n = i.per_ip.get(&ip).copied().unwrap_or(0);
        if i.conns >= self.max || n >= PER_IP {
            return None;
        }
        i.conns += 1;
        i.per_ip.insert(ip, n + 1);
        Some(Slot(self.clone(), ip))
    }

    /// Registers a device; an older connection of the same device is closed.
    fn join(&self, fp: &str, conn: quinn::Connection, tx: mpsc::Sender<Down>) -> u64 {
        let mut i = self.inner.lock().expect("state");
        let session = i.next;
        i.next += 1;
        if let Some(old) = i.devices.insert(fp.to_string(), Device { session, conn, tx }) {
            old.conn.close(0u32.into(), b"replaced");
        }
        session
    }

    fn leave(&self, fp: &str, session: u64) {
        let mut i = self.inner.lock().expect("state");
        if i.devices.get(fp).is_some_and(|d| d.session == session) {
            i.devices.remove(fp);
            i.codes.retain(|_, c| c.fingerprint != fp);
        }
    }

    fn on(self: &Arc<Self>, me: &Me, msg: Up) {
        let now = Instant::now();
        match msg {
            Up::Hello => {}
            Up::Offer { name } => {
                let mut i = self.inner.lock().expect("state");
                i.codes.retain(|_, c| c.fingerprint != me.fp && c.until > now);
                let code = loop {
                    let c = new_code();
                    if !i.codes.contains_key(&c) {
                        break c;
                    }
                };
                let name = name.trim().chars().filter(|c| !c.is_control()).take(64).collect();
                let until = now + Duration::from_secs(CODE_SECS);
                i.codes.insert(code.clone(), Code { fingerprint: me.fp.to_string(), name, until });
                me.send(Down::Code { code, secs: CODE_SECS });
            }
            Up::Withdraw => self.inner.lock().expect("state").codes.retain(|_, c| c.fingerprint != me.fp),
            Up::Dial { id, to } => {
                let fail = |reason| me.send(Down::Failed { id, reason });
                let ip = source(me.conn.remote_address().ip());
                let mut i = self.inner.lock().expect("state");
                let Inner { devices, codes, rings, dials, bad_codes, next, .. } = &mut *i;
                dials.retain(|_, t| t.back().is_some_and(|b| now.duration_since(*b) < MINUTE));
                let mine = dials.entry(ip).or_default();
                if full(mine, DIALS_PER_MINUTE, now) {
                    return fail(Reason::Limit);
                }
                mine.push_back(now);
                let (target, name, by_code) = match to {
                    To::Device(fp) => (fp.to_ascii_lowercase(), String::new(), false),
                    To::Code(typed) => {
                        bad_codes.retain(|_, t| t.back().is_some_and(|b| now.duration_since(*b) < MINUTE));
                        let bad = bad_codes.entry(ip).or_default();
                        if full(bad, BAD_CODES_PER_MINUTE, now) {
                            return fail(Reason::Limit);
                        }
                        codes.retain(|_, c| c.until > now);
                        let typed = normalize_code(&typed);
                        match codes.get(&typed) {
                            Some(c) if c.fingerprint != me.fp => {
                                let c = codes.remove(&typed).expect("code");
                                (c.fingerprint, c.name, true)
                            }
                            _ => {
                                bad.push_back(now);
                                return fail(Reason::BadCode);
                            }
                        }
                    }
                };
                let Some(t) = devices.get(&target).filter(|_| target != me.fp) else {
                    return fail(Reason::Offline);
                };
                let ring = *next;
                *next += 1;
                let addr = me.conn.remote_address();
                if t.tx.try_send(Down::Ring { ring, from: me.fp.to_string(), addr, code: by_code }).is_err() {
                    return fail(Reason::Offline);
                }
                let target_session = t.session;
                let r = Ring { dialer: me.fp.to_string(), dialer_session: me.session, id, target, target_session, name };
                rings.insert(ring, r);
                let state = self.clone();
                tokio::spawn(async move {
                    tokio::time::sleep(RING_TIMEOUT).await;
                    let mut i = state.inner.lock().expect("state");
                    if let Some(r) = i.rings.remove(&ring) {
                        i.tell(&r.dialer, r.dialer_session, Down::Failed { id: r.id, reason: Reason::Offline });
                    }
                });
            }
            Up::Answer { ring, accept } => {
                let mut i = self.inner.lock().expect("state");
                if !i.rings.get(&ring).is_some_and(|r| r.target == me.fp && r.target_session == me.session) {
                    return;
                }
                let r = i.rings.remove(&ring).expect("ring");
                let m = if accept {
                    Down::Meet { id: r.id, fingerprint: me.fp.to_string(), addr: me.conn.remote_address(), name: r.name }
                } else {
                    Down::Failed { id: r.id, reason: Reason::Refused }
                };
                i.tell(&r.dialer, r.dialer_session, m);
            }
        }
    }
}

impl Inner {
    /// Sends to a device if it is still the same connection.
    fn tell(&self, fp: &str, session: u64, m: Down) {
        if let Some(d) = self.devices.get(fp).filter(|d| d.session == session) {
            let _ = d.tx.try_send(m);
        }
    }
}

/// One device's connection, until it closes.
async fn serve(state: &Arc<State>, incoming: quinn::Incoming) {
    let Ok(Ok(conn)) = timeout(HELLO_TIMEOUT, async { incoming.accept()?.await }).await else {
        return;
    };
    let fp = conn
        .peer_identity()
        .and_then(|id| id.downcast::<Vec<CertificateDer<'static>>>().ok())
        .and_then(|certs| certs.first().map(|c| fingerprint(c)));
    let Some(fp) = fp else { return };
    let Ok(Ok((mut send, mut recv))) = timeout(HELLO_TIMEOUT, conn.accept_bi()).await else {
        return;
    };
    let Ok(Ok(Some(Up::Hello))) = timeout(HELLO_TIMEOUT, read::<Up>(&mut recv)).await else {
        return conn.close(1u32.into(), b"hello");
    };
    let (tx, mut rx) = mpsc::channel::<Down>(8);
    let session = state.join(&fp, conn.clone(), tx.clone());
    let writer = tokio::spawn(async move {
        while let Some(m) = rx.recv().await {
            if write(&mut send, &m).await.is_err() {
                break;
            }
        }
    });
    let me = Me { fp: &fp, session, conn: &conn, tx: &tx };
    while let Ok(Some(msg)) = read::<Up>(&mut recv).await {
        state.on(&me, msg);
    }
    state.leave(&fp, session);
    writer.abort();
    conn.close(0u32.into(), b"");
}

/// Any client certificate with a valid handshake signature: devices are known by fingerprint only.
#[derive(Debug)]
struct AnyCert(rustls::crypto::WebPkiSupportedAlgorithms);

impl ClientCertVerifier for AnyCert {
    fn client_auth_mandatory(&self) -> bool {
        true
    }
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }
    fn verify_client_cert(
        &self,
        _end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _now: UnixTime,
    ) -> Result<ClientCertVerified, rustls::Error> {
        Ok(ClientCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(message, cert, dss, &self.0)
    }
    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &self.0)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.0.supported_schemes()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codes_are_eight_code_letters_and_random() {
        let (a, b) = (new_code(), new_code());
        assert_eq!(a.len(), 8);
        assert!(a.bytes().all(|c| CODE_ALPHABET.contains(&c)), "{a}");
        assert_ne!(a, b);
        assert_eq!(normalize_code(&crate::show_code(&a)), a);
    }

    #[test]
    fn the_key_is_made_once_and_kept() {
        let dir = std::env::temp_dir().join(format!("kinora-connect-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let a = load_or_create_key(&dir).unwrap();
        let b = load_or_create_key(&dir).unwrap();
        assert_eq!(fingerprint(&a.cert), fingerprint(&b.cert));
        assert_eq!(fingerprint(&a.cert).len(), 64);
        std::fs::remove_file(dir.join("cert.der")).unwrap();
        assert!(load_or_create_key(&dir).is_err(), "half a key is not replaced");
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn limits_count_per_ipv4_address_and_ipv6_64() {
        let v4: IpAddr = "1.2.3.4".parse().unwrap();
        assert_eq!(source(v4), v4);
        assert_eq!(source("::ffff:1.2.3.4".parse().unwrap()), v4);
        let (a, b): (IpAddr, IpAddr) = ("2001:db8:1:2:aaaa::1".parse().unwrap(), "2001:db8:1:2:bbbb::9".parse().unwrap());
        assert_eq!(source(a), source(b));
        assert_ne!(source(a), source("2001:db8:1:3::1".parse().unwrap()));
    }

    #[test]
    fn limits_per_minute() {
        let now = Instant::now();
        let mut t = VecDeque::new();
        for _ in 0..5 {
            assert!(!full(&mut t, 5, now));
            t.push_back(now);
        }
        assert!(full(&mut t, 5, now));
        assert!(!full(&mut t, 5, now + MINUTE), "a minute later the old ones are gone");
    }
}
