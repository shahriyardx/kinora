# LAN Sharing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Watch the library of another computer running Kinora on the same home network, without copying files.

**Architecture:** A new Qt-free core module `crates/kinora-core/src/share/` (identity, pairing, peers, export, TLS, HTTPS server, client, localhost relay, merge, progress outbox, mDNS discovery), unit- and integration-tested in-process. The app crate adds a `Share` bridge, Settings → Sharing, pairing dialogs, the merged library, playback through the relay, a tray icon and autostart.

**Tech Stack:** Rust 2024, tokio, hyper 1 + hyper-util + http-body-util, rustls 0.23 (aws-lc-rs) + tokio-rustls 0.26, rcgen (self-signed certs), mdns-sd, sha2; Qt 6.12 Quick via cxx-qt 0.10 (app side).

**Spec:** `docs/lan-sharing-design.md`

## Global Constraints

- Port 47821 by default, a free port when taken; mDNS service `_kinora._tcp.local.`; protocol version 1.
- Mutual TLS 1.3 only; device identity = self-signed cert; fingerprint = lowercase hex SHA-256 of the cert DER; device ID = first 16 hex chars of the fingerprint.
- Pairing code (commit-then-reveal): `POST /v1/pair/start {name, commit}` → `{nonce}`, then `POST /v1/pair/finish {nonce}`; nonces are 32 bytes from a CSPRNG (hex), `commit` = hex SHA-256 of the client nonce; code = SHA-256 over `x|y|<client nonce>|<server nonce>` (x, y = both fingerprints sorted), big-endian u64 of the first 8 hash bytes, modulo 1 000 000, zero-padded to 6 digits (`pairing::code(a, b, client_nonce, server_nonce)`).
- Files are served only by item ID (16 hex chars of SHA-256 of the full path) from shared categories; no request carries a path; exported JSON never contains a path.
- mDNS TXT carries only `id`, `name`, `v`. Library counts only after pairing.
- Relay binds 127.0.0.1 only, random port, random 128-bit secret in the URL, only while needed.
- One pairing slot, owned by the device that started it (others get 409 and change nothing); a start without finish expires after 15 s; the user has 60 s to answer; 10 s cooldown after a Deny per device; at most 5 starts per rolling 60 s from all devices together, every start counts (429); refused while sharing is off.
- Remote item path in the merged library: `kinora://<peer id>/<item id>`.
- Watch progress: owner applies an update only when its `at` is newer than the item's `last_played`.
- All new user-facing text in plain, short sentences (ASD-STE100 style), no exclamation marks.
- Tests never open windows or play video on the developer's desktop.
- Sharing is off by default; "start at login" is off by default.

## Review Focus

1. Range headers at the edges (`bytes=-500`, start past the end, end past the end, bad syntax) → clamped or 416, never a panic. Pinned in Task 5 (`parse_range` tests).
2. A paired device whose certificate changed (reinstalled) → the client fails with "This device's identity changed. Pair it again." Pinned in Task 4.
3. Item ID of a file in an unshared category, or no longer in the library → 404. Pinned in Task 3 (`file_for` tests) and Task 11.
4. A second pairing request while one is pending, or within 10 s of a Deny → 409 / 429, the first dialog is unaffected. Pinned in Task 5.
5. The peer becomes unreachable while the relay streams → the relay answers 502 within 6 s instead of hanging mpv. Pinned in Task 7.

---

## Part 1: core engine (`crates/kinora-core/src/share/`)

### Task 1: dependencies, module skeleton, identity

**Files:**
- Modify: `crates/kinora-core/Cargo.toml`, `crates/kinora-core/src/lib.rs`
- Create: `crates/kinora-core/src/share/mod.rs`, `crates/kinora-core/src/share/identity.rs`

**Interfaces — Produces:**
- `share::PORT: u16 = 47821`, `share::PROTOCOL: u32 = 1`, `share::dir() -> PathBuf` (= `paths::data_dir().join("share")`)
- `identity::fingerprint(cert_der: &[u8]) -> String`
- `identity::device_id(fingerprint: &str) -> String`
- `pub struct Identity { pub cert_der: Vec<u8>, pub key_der: Vec<u8>, pub fingerprint: String, pub device_id: String }`
- `Identity::load_or_create(dir: &Path) -> Result<Identity>` (files `identity.crt` and `identity.key`, DER; key file mode 0600 on Unix)

- [ ] **Step 1: add dependencies** to `[dependencies]` of `crates/kinora-core/Cargo.toml` (check the latest compatible versions with `cargo add`; keep rustls on 0.23 and the aws-lc-rs provider the workspace already uses):

```toml
bytes = "1"
http-body-util = { version = "0.1", features = ["channel"] }
hyper = { version = "1", features = ["http1", "server", "client"] }
hyper-util = { version = "0.1", features = ["tokio"] }
mdns-sd = "0.13"
rcgen = { version = "0.13", default-features = false, features = ["crypto", "aws_lc_rs", "pem"] }
rustls = { version = "0.23", default-features = false, features = ["aws_lc_rs", "std", "tls12"] }
tokio = { workspace = true, features = ["net", "fs", "io-util", "sync", "time", "rt", "macros"] }
tokio-rustls = { version = "0.26", default-features = false, features = ["aws_lc_rs"] }
```

If a newer major of `rcgen`/`mdns-sd` is current, use it and adapt the calls below (rcgen 0.14 renames `key_pair` to `signing_key`; mdns-sd ≥ 0.14 wraps resolved services in `ResolvedService`).

- [ ] **Step 2: failing test** in `identity.rs`:

```rust
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn creates_once_then_loads_the_same_identity() {
        let dir = tempfile::tempdir().unwrap();
        let a = Identity::load_or_create(dir.path()).unwrap();
        let b = Identity::load_or_create(dir.path()).unwrap();
        assert_eq!(a.fingerprint, b.fingerprint);
        assert_eq!(a.fingerprint.len(), 64);
        assert_eq!(a.device_id, a.fingerprint[..16]);
        assert_eq!(fingerprint(&a.cert_der), a.fingerprint);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(dir.path().join("identity.key")).unwrap().permissions().mode();
            assert_eq!(mode & 0o077, 0, "key readable by others");
        }
    }
}
```

- [ ] **Step 3:** `cargo test -p kinora-core identity` → fails (module missing).
- [ ] **Step 4: implement.** `share/mod.rs`:

```rust
//! LAN sharing (docs/lan-sharing-design.md): watch another computer's library on the home network.
pub mod client;
pub mod discovery;
pub mod export;
pub mod identity;
pub mod merge;
pub mod pairing;
pub mod peers;
pub mod progress;
pub mod relay;
pub mod server;
pub mod tls;

use std::path::PathBuf;

pub const PORT: u16 = 47821;
pub const PROTOCOL: u32 = 1;

pub fn dir() -> PathBuf {
    crate::paths::data_dir().join("share")
}
```

(While a module is not written yet, keep its `pub mod` line commented out so each task compiles.)

`identity.rs`:

```rust
//! This device's identity for LAN sharing: a self-signed certificate made on first use.
use crate::{Result, msg};
use sha2::{Digest, Sha256};
use std::path::Path;

pub struct Identity {
    pub cert_der: Vec<u8>,
    pub key_der: Vec<u8>,
    pub fingerprint: String,
    pub device_id: String,
}

pub fn fingerprint(cert_der: &[u8]) -> String {
    Sha256::digest(cert_der).iter().map(|b| format!("{b:02x}")).collect()
}

pub fn device_id(fingerprint: &str) -> String {
    fingerprint.chars().take(16).collect()
}

impl Identity {
    pub fn load_or_create(dir: &Path) -> Result<Identity> {
        let (crt, key) = (dir.join("identity.crt"), dir.join("identity.key"));
        let (cert_der, key_der) = match (std::fs::read(&crt), std::fs::read(&key)) {
            (Ok(c), Ok(k)) => (c, k),
            _ => {
                let ck = rcgen::generate_simple_self_signed(vec!["kinora.local".to_string()])
                    .map_err(|e| msg(format!("Could not create this device's identity: {e}")))?;
                let (c, k) = (ck.cert.der().to_vec(), ck.key_pair.serialize_der());
                std::fs::create_dir_all(dir)?;
                write_private(&key, &k)?;
                std::fs::write(&crt, &c)?;
                (c, k)
            }
        };
        let fingerprint = fingerprint(&cert_der);
        Ok(Identity { device_id: device_id(&fingerprint), cert_der, key_der, fingerprint })
    }
}

fn write_private(path: &Path, data: &[u8]) -> Result<()> {
    #[cfg(unix)]
    {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let mut f = std::fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(path)?;
        f.write_all(data)?;
        Ok(())
    }
    #[cfg(not(unix))]
    {
        std::fs::write(path, data)?;
        Ok(())
    }
}
```

Add `pub mod share;` to `lib.rs`.

- [ ] **Step 5:** `cargo test -p kinora-core identity` → passes. `cargo clippy -p kinora-core --all-targets` → no warnings.
- [ ] **Step 6: commit** `git add crates/kinora-core/Cargo.toml Cargo.lock crates/kinora-core/src/lib.rs crates/kinora-core/src/share && git commit -m "share: device identity (self-signed certificate)"`

### Task 2: pairing code and the peers store

**Files:** Create `share/pairing.rs`, `share/peers.rs`.

**Interfaces — Produces:**
- `pairing::code(a: &str, b: &str) -> String` (6 digits)
- `pub struct Peer { pub id: String, pub name: String, pub fingerprint: String, pub added: DateTime<Utc> }` (serde camelCase, Clone, Debug, PartialEq)
- `pub struct Peers` with `load(file: PathBuf) -> Self`, `all(&self) -> &[Peer]`, `by_fingerprint(&self, fp: &str) -> Option<&Peer>`, `get(&self, id: &str) -> Option<&Peer>`, `add(&mut self, p: Peer)` (replaces the same id), `remove(&mut self, id: &str) -> Option<Peer>`; every change saves `peers.json`.

- [ ] **Step 1: failing tests**

```rust
// pairing.rs
#[cfg(test)]
mod tests {
    use super::code;
    #[test]
    fn same_code_on_both_sides_and_six_digits() {
        let (a, b) = ("aa".repeat(32), "bb".repeat(32));
        assert_eq!(code(&a, &b), code(&b, &a));
        assert_eq!(code(&a, &b).len(), 6);
        assert!(code(&a, &b).chars().all(|c| c.is_ascii_digit()));
        assert_ne!(code(&a, &b), code(&a, &"cc".repeat(32)));
    }
}
// peers.rs
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn add_replace_remove_and_persist() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("peers.json");
        let mut p = Peers::load(file.clone());
        let peer = |name: &str| Peer { id: "abc".into(), name: name.into(), fingerprint: "f1".into(), added: chrono::Utc::now() };
        p.add(peer("Old name"));
        p.add(peer("PC"));
        assert_eq!(Peers::load(file.clone()).all().len(), 1);
        assert_eq!(Peers::load(file.clone()).by_fingerprint("f1").unwrap().name, "PC");
        assert!(p.remove("abc").is_some());
        assert!(Peers::load(file).all().is_empty());
    }
}
```

- [ ] **Step 2:** run, see them fail.
- [ ] **Step 3: implement**

```rust
// pairing.rs
//! The 6-digit code both devices show while pairing: made from both certificates, so a device in
//! the middle (with its own certificate) makes the two screens show different codes.
use sha2::{Digest, Sha256};

pub fn code(a: &str, b: &str) -> String {
    let (x, y) = if a <= b { (a, b) } else { (b, a) };
    let h = Sha256::digest(format!("{x}|{y}").as_bytes());
    let n = u64::from_be_bytes(h[..8].try_into().expect("8 bytes"));
    format!("{:06}", n % 1_000_000)
}
```

```rust
// peers.rs
//! Devices allowed to watch this library, and devices this one may watch (`peers.json`).
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Peer {
    pub id: String,
    pub name: String,
    pub fingerprint: String,
    pub added: DateTime<Utc>,
}

pub struct Peers {
    list: Vec<Peer>,
    file: PathBuf,
}

impl Peers {
    pub fn load(file: PathBuf) -> Self {
        Peers { list: crate::load_json(&file), file }
    }
    pub fn all(&self) -> &[Peer] {
        &self.list
    }
    pub fn get(&self, id: &str) -> Option<&Peer> {
        self.list.iter().find(|p| p.id == id)
    }
    pub fn by_fingerprint(&self, fp: &str) -> Option<&Peer> {
        self.list.iter().find(|p| p.fingerprint == fp)
    }
    pub fn add(&mut self, p: Peer) {
        self.list.retain(|q| q.id != p.id);
        self.list.push(p);
        crate::log_err(crate::save_json(&self.file, &self.list));
    }
    pub fn remove(&mut self, id: &str) -> Option<Peer> {
        let i = self.list.iter().position(|p| p.id == id)?;
        let p = self.list.remove(i);
        crate::log_err(crate::save_json(&self.file, &self.list));
        Some(p)
    }
}
```

- [ ] **Step 4:** tests pass, clippy clean. **Step 5: commit** `share: pairing code and peers store`.

### Task 3: exporting the library (no paths, item IDs)

**Files:** Create `share/export.rs`.

**Interfaces — Produces:**
- `#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)] pub struct Shared { pub movies: bool, pub series: bool, pub videos: bool }` with `Shared::ALL` and `fn includes(self, k: Kind) -> bool`
- `export::item_id(path: &str) -> String` (16 hex of SHA-256)
- `WireItem { id: String, season: Option<i32>, episode: Option<i32>, name: Option<String>, overview: Option<String>, still_file: Option<String>, position: f64, duration: f64, last_played: Option<DateTime<Utc>>, watched: bool, subs: Vec<String> }`
- `WireTitle { id: Uuid, kind: Kind, name: String, year: Option<i32>, tmdb_id: Option<i64> (serde rename "tmdbID"), overview: String, rating: Option<f64>, genres: Vec<String>, cast: Vec<String>, poster_file: Option<String>, backdrop_file: Option<String>, items: Vec<WireItem>, added: Option<DateTime<Utc>> }`
- `WireLibrary { version: u64, titles: Vec<WireTitle> }`
- `export::library(titles: &[Title], shared: Shared) -> WireLibrary`
- `export::file_for(titles: &[Title], shared: Shared, item_id: &str) -> Option<PathBuf>`
- `export::subtitle_for(titles: &[Title], shared: Shared, item_id: &str, n: usize) -> Option<PathBuf>`
- `export::image_allowed(lib: &WireLibrary, name: &str) -> bool`
- `export::subtitles_next_to(video: &Path) -> Vec<PathBuf>` (siblings whose name starts with the video's stem and ends in srt/ass/ssa/vtt/sub, sorted)
All serde structs: `#[serde(rename_all = "camelCase")]`, Clone, Debug, PartialEq.

- [ ] **Step 1: failing tests** (build titles with `Title::new`):

```rust
#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::models::{Item, Kind, Title};
    fn item(path: &str) -> Item { Item { path: path.into(), ..Default::default() } }
    fn lib() -> Vec<Title> {
        vec![
            Title::new(Kind::Movie, "Film".into(), Some(2020), vec![item("/home/me/Films/Film.mkv")]),
            Title::new(Kind::Video, "Clip".into(), None, vec![item("/home/me/Clips/clip.mp4")]),
        ]
    }
    #[test]
    fn exported_json_has_ids_but_no_paths() {
        let l = library(&lib(), Shared::ALL);
        let json = serde_json::to_string(&l).unwrap();
        assert!(!json.contains("/home/me"), "{json}");
        assert_eq!(l.titles[0].items[0].id, item_id("/home/me/Films/Film.mkv"));
    }
    #[test]
    fn unshared_categories_are_hidden_and_not_served() {
        let shared = Shared { movies: true, series: true, videos: false };
        let l = library(&lib(), shared);
        assert_eq!(l.titles.len(), 1);
        let clip = item_id("/home/me/Clips/clip.mp4");
        assert_eq!(file_for(&lib(), shared, &clip), None);
        assert_eq!(file_for(&lib(), shared, "0123456789abcdef"), None);
        assert_eq!(file_for(&lib(), Shared::ALL, &clip), Some("/home/me/Clips/clip.mp4".into()));
    }
    #[test]
    fn version_changes_with_content() {
        let a = library(&lib(), Shared::ALL);
        let mut t = lib();
        t[0].items[0].position = 99.0;
        assert_eq!(a.version, library(&lib(), Shared::ALL).version);
        assert_ne!(a.version, library(&t, Shared::ALL).version);
    }
    #[test]
    fn images_only_from_the_library() {
        let mut t = lib();
        t[0].poster_file = Some("w500_abc.jpg".into());
        let l = library(&t, Shared::ALL);
        assert!(image_allowed(&l, "w500_abc.jpg"));
        assert!(!image_allowed(&l, "../../etc/passwd"));
        assert!(!image_allowed(&l, "other.jpg"));
    }
}
```

- [ ] **Step 2:** fails. **Step 3: implement** — `item_id`: first 16 hex of SHA-256 of the path bytes. `library`: filter titles by `shared.includes(kind)`, map fields 1:1 (item `subs` = file names of `subtitles_next_to(path)`), `version` = first 8 bytes (big-endian u64) of SHA-256 of `serde_json::to_vec(&titles)`. `file_for` / `subtitle_for`: search shared titles' items for `item_id(&i.path) == id`. `image_allowed`: true only if `name` equals some title's poster/backdrop or item's still file.
- [ ] **Step 4:** tests pass, clippy clean. **Step 5: commit** `share: export the library without paths`.

### Task 4: TLS configurations (mutual TLS, pinning)

**Files:** Create `share/tls.rs`.

**Interfaces — Produces:**
- `tls::server_config(id: &Identity) -> Arc<rustls::ServerConfig>` — TLS 1.3, presents `id`, requires a client certificate, accepts any (authorization by fingerprint happens in the server), verifies handshake signatures.
- `tls::client_config(id: &Identity, pin: Option<String>) -> Arc<rustls::ClientConfig>` — presents `id`; with `Some(fp)` refuses any server certificate whose fingerprint differs (error text `"This device's identity changed. Pair it again."`); with `None` (pairing only) accepts any.
- `tls::peer_fingerprint(certs: Option<&[CertificateDer<'_>]>) -> Option<String>`

- [ ] **Step 1: failing test** — in-process handshake over `tokio::io::duplex` between `TlsAcceptor::from(server_config(&a))` and `TlsConnector::from(client_config(&b, Some(a.fingerprint.clone())))`; assert both sides see each other's fingerprints; a second connect with `Some("00".repeat(32))` must fail.

```rust
#[cfg(test)]
mod tests {
    use super::*;
    use crate::share::identity::Identity;
    use rustls::pki_types::ServerName;
    async fn handshake(server: &Identity, client: &Identity, pin: Option<String>) -> Result<(String, String), String> {
        let (c, s) = tokio::io::duplex(64 * 1024);
        let acceptor = tokio_rustls::TlsAcceptor::from(server_config(server));
        let connector = tokio_rustls::TlsConnector::from(client_config(client, pin));
        let name = ServerName::try_from("kinora.local").unwrap();
        let (sr, cr) = tokio::join!(acceptor.accept(s), connector.connect(name, c));
        let (s, c) = (sr.map_err(|e| e.to_string())?, cr.map_err(|e| e.to_string())?);
        Ok((peer_fingerprint(s.get_ref().1.peer_certificates()).unwrap(), peer_fingerprint(c.get_ref().1.peer_certificates()).unwrap()))
    }
    #[tokio::test]
    async fn mutual_tls_with_pinning() {
        let (da, db) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let (a, b) = (Identity::load_or_create(da.path()).unwrap(), Identity::load_or_create(db.path()).unwrap());
        let (seen_by_server, seen_by_client) = handshake(&a, &b, Some(a.fingerprint.clone())).await.unwrap();
        assert_eq!((seen_by_server, seen_by_client), (b.fingerprint.clone(), a.fingerprint.clone()));
        assert!(handshake(&a, &b, None).await.is_ok());
        let err = handshake(&a, &b, Some("00".repeat(32))).await.unwrap_err();
        assert!(err.contains("Pair it again"), "{err}");
    }
}
```

- [ ] **Step 2:** fails. **Step 3: implement** with `rustls::crypto::aws_lc_rs::default_provider()`, `ServerConfig::builder_with_provider(p).with_protocol_versions(&[&rustls::version::TLS13])`, a `ClientCertVerifier` that returns `ClientCertVerified::assertion()` for any end-entity cert, `client_auth_mandatory() -> true`, `root_hint_subjects() -> &[]`, and delegates `verify_tls12_signature`/`verify_tls13_signature`/`supported_verify_schemes` to `rustls::crypto::{verify_tls12_signature, verify_tls13_signature}` with `provider.signature_verification_algorithms`. The client side uses a `ServerCertVerifier` that compares `identity::fingerprint(end_entity)` with the pin and otherwise returns `rustls::Error::General("This device's identity changed. Pair it again.".into())`, and `.with_client_auth_cert(vec![CertificateDer::from(id.cert_der.clone())], PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(id.key_der.clone())))`. `tokio` needs the `io-util` feature for `duplex`.
- [ ] **Step 4:** passes, clippy clean. **Step 5: commit** `share: mutual TLS with pinned fingerprints`.

### Task 5: the HTTPS server

**Files:** Create `share/server.rs`, `share/progress.rs` (only the `ProgressUpdate` type in this task).

**Interfaces — Consumes:** Tasks 1–4. **Produces:**

```rust
// progress.rs
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressUpdate { pub item: String, pub position: f64, pub duration: f64, #[serde(default)] pub watched: Option<bool>, pub at: DateTime<Utc> }

// server.rs
pub type Body = http_body_util::combinators::BoxBody<bytes::Bytes, std::io::Error>;
pub trait Host: Send + Sync + 'static {
    fn sharing(&self) -> bool;
    fn name(&self) -> String;
    fn library(&self) -> export::WireLibrary;
    fn file(&self, item: &str) -> Option<PathBuf>;
    fn subtitle(&self, item: &str, n: usize) -> Option<PathBuf>;
    fn image(&self, name: &str) -> Option<PathBuf>;
    fn peer(&self, fingerprint: &str) -> Option<Peer>;
    fn paired(&self, peer: Peer);
    fn progress(&self, from: &Peer, update: ProgressUpdate);
    fn watching(&self, from: &Peer, item: Option<&str>);
    /// Ask the user; resolves true on Allow. At most one call at a time.
    fn ask_pair(&self, name: String, code: String) -> std::pin::Pin<Box<dyn std::future::Future<Output = bool> + Send>>;
}
pub async fn serve(listener: tokio::net::TcpListener, id: Arc<Identity>, host: Arc<dyn Host>);
pub fn parse_range(header: &str, len: u64) -> Option<(u64, u64)>;  // inclusive (start, end)
```

Routes (HTTP/1.1):
- `POST /v1/pair` body `{"name": "..."}` → 503 if `!host.sharing()`; 409 if a pairing is in progress; 429 within 10 s of a Deny; else `code = pairing::code(own fp, peer fp)`, `host.ask_pair(name, code)` with a 60 s timeout (timeout = Deny). Allow → `host.paired(Peer{ id: device_id(peer fp), name, fingerprint: peer fp, added: now })`, 200 `{"id": own device id, "name": host.name()}`. Deny → 403.
- Everything else needs `host.peer(peer fp)` (else 403) and `host.sharing()` (else 503).
- `GET /v1/library?since=<u64>` → 204 when `since == version`, else 200 JSON `WireLibrary`.
- `GET /v1/image/<name>` → 200 bytes or 404 (`host.image`).
- `GET /v1/file/<item>` and `GET /v1/file/<item>/sub/<n>` → file with `Accept-Ranges: bytes`; with `Range` → 206 + `Content-Range: bytes a-b/len`, unsatisfiable → 416 with `Content-Range: bytes */len`; streamed in 256 KiB chunks through an `http_body_util::channel::Channel`. While a `/v1/file/<item>` body streams call `host.watching(peer, Some(item))`, and `host.watching(peer, None)` when it ends.
- `POST /v1/progress` body `ProgressUpdate` → `host.progress(peer, u)`, 204.
- Unknown → 404.

- [ ] **Step 1: failing tests** for `parse_range`:

```rust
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
}
```

and a server test with a fake `Host` (Mutex state, `ask_pair` answering from a field) driving requests through a pinned client built from Task 4 configs over a real `TcpListener::bind("127.0.0.1:0")`: unpaired library → 403; pairing allowed → 200 and `paired` called; library → 200 then `since=version` → 204; file with `Range: bytes=0-9` → 206, 10 bytes; second `/v1/pair` while the first waits on an unresolved oneshot → 409; after a Deny, another `/v1/pair` → 429; sharing off → 503.

- [ ] **Step 2:** fails. **Step 3: implement** `serve` with `tokio_rustls::TlsAcceptor`, `hyper::server::conn::http1::Builder::serve_connection(hyper_util::rt::TokioIo::new(tls), service_fn(...))`, peer fingerprint from `tls.get_ref().1.peer_certificates()`, pairing state in a `std::sync::Mutex<PairState { busy: bool, denied_at: Option<Instant> }>`.
- [ ] **Step 4:** passes, clippy clean. **Step 5: commit** `share: HTTPS server`.

### Task 6: the client

**Files:** Create `share/client.rs`.

**Interfaces — Produces:**

```rust
pub struct Client { id: Arc<Identity>, addr: SocketAddr, pin: Option<String> }
impl Client {
    pub fn new(id: Arc<Identity>, addr: SocketAddr, pin: Option<String>) -> Self;
    /// Connects unpinned, calls `on_code` with the 6-digit code as soon as the TLS handshake is done,
    /// then waits (up to 70 s) for the other side's Allow. Returns the other device as a Peer.
    pub async fn pair(&self, my_name: &str, on_code: impl FnOnce(String) + Send) -> Result<Peer>;
    pub async fn library(&self, since: u64) -> Result<Option<WireLibrary>>;   // None on 204
    pub async fn image(&self, name: &str) -> Result<Vec<u8>>;
    pub async fn file(&self, item: &str, sub: Option<usize>, range: Option<HeaderValue>) -> Result<Response<Incoming>>;
    pub async fn progress(&self, u: &ProgressUpdate) -> Result<()>;
}
```

Connection: `tokio::time::timeout(5 s, TcpStream::connect)`, `TlsConnector::from(tls::client_config(&id, pin))` with server name `kinora.local`, `hyper::client::conn::http1::handshake(TokioIo::new(tls))`, spawn the connection task, always send `Host: kinora.local`. Map connect errors and timeouts to `Error::Offline`; 403 → `"<name> does not allow this device. Pair it again."`; 503 → `"Sharing is off on that device."`; 409 → `"That device is already answering another request. Try again in a minute."`; 429 → `"Wait a few seconds before you try again."`.

- [ ] **Step 1: failing test:** against `server::serve` with the Task 5 fake host: `pair` (allow) returns the server's Peer and the `on_code` code equals `pairing::code(a.fp, b.fp)`; then a pinned client gets the library, an image, a ranged file (status 206, 10 bytes), posts progress (host sees it); a client pinned to a wrong fingerprint fails with "Pair it again".
- [ ] **Step 2–4:** fail, implement, pass + clippy. **Step 5: commit** `share: client`.

### Task 7: the localhost relay for mpv

**Files:** Create `share/relay.rs`.

**Interfaces — Produces:**

```rust
pub type Resolve = Arc<dyn Fn(&str) -> Option<Client> + Send + Sync>;   // peer id → client
pub struct Relay { port: u16, secret: String, task: tokio::task::JoinHandle<()> }
impl Relay {
    pub async fn start(resolve: Resolve) -> Result<Relay>;     // binds 127.0.0.1:0
    pub fn url(&self, peer: &str, item: &str) -> String;       // http://127.0.0.1:<port>/<secret>/<peer>/<item>
    pub fn sub_url(&self, peer: &str, item: &str, n: usize) -> String;
}
impl Drop for Relay { fn drop(&mut self) { self.task.abort() } }
```

Secret: two `uuid::Uuid::new_v4().simple()` strings concatenated (≥128 random bits). A GET on `/<secret>/<peer>/<item>[/sub/<n>]` forwards `Range` to `Client::file` and returns its status and the headers `Content-Length`, `Content-Range`, `Accept-Ranges`, `Content-Type` with the body streamed through (`Incoming` boxed). Wrong secret or unknown peer → 404. Client error → 502 (`Error::Offline` arrives within the 5 s connect timeout).

- [ ] **Step 1: failing tests:** (a) through a running server + relay, a plain hyper HTTP/1 client GETs `relay.url(peer, item)` with `Range: bytes=0-9` → 206 + 10 bytes; (b) wrong secret → 404; (c) a resolver returning a client for `127.0.0.1:<closed port>` → 502 in under 6 s.
- [ ] **Step 2–4.** **Step 5: commit** `share: localhost relay for mpv`.

### Task 8: merging libraries

**Files:** Create `share/merge.rs`.

**Interfaces — Produces:**

```rust
/// Where a merged item's file is: None = this device.
pub struct Merged { pub title: Title, pub item_devices: Vec<Option<String>>, pub devices: Vec<Option<String>> }
pub fn remote_path(peer: &str, item: &str) -> String;                 // "kinora://<peer>/<item>"
pub fn parse_remote(path: &str) -> Option<(&str, &str)>;              // inverse
pub fn merge(local: &[Title], peers: &[(String, WireLibrary)]) -> Vec<Merged>;
```

Rules: local titles first, in order. A remote title joins an existing one when both have the same `kind` (not `Video`) and the same `Some(tmdb_id)`; otherwise it is appended as a new title (keeping its UUID). Joined movies: remote items are dropped when the existing title has any item (local copy wins; a movie present on two peers keeps the first peer's). Joined series: a remote episode is added only if no existing item has the same `(season, episode)`. Remote items become `Item { path: remote_path(peer, wire.id), season, episode, name, overview, still_file, position, duration, last_played, watched }`. `item_devices[i]` is `Some(peer)` for remote items; `devices` = the distinct values of `item_devices` (local first).

- [ ] **Step 1: failing tests:** same movie (tmdb 1) local + remote → one title, one local item, devices `[None]`; remote-only movie → appended, devices `[Some(pc)]`, item path `kinora://pc/<id>`; series tmdb 2 with S1E1 local and S1E1+S2E1 remote → items S1E1 (local) and S2E1 (remote), devices `[None, Some(pc)]`; remote title with `tmdb_id: None` → separate even if the name matches; `parse_remote(remote_path("pc","ab"))` == `Some(("pc","ab"))` and `parse_remote("/home/x.mkv")` == None.
- [ ] **Step 2–4.** **Step 5: commit** `share: merge local and remote libraries`.

### Task 9: progress outbox and applying remote progress

**Files:** Modify `share/progress.rs`; modify `crates/kinora-core/src/library/mod.rs` (new method).

**Interfaces — Produces:**

```rust
// progress.rs
pub struct Outbox { pending: BTreeMap<String, Vec<ProgressUpdate>>, file: PathBuf }
impl Outbox {
    pub fn load(file: PathBuf) -> Self;
    pub fn push(&mut self, peer: &str, u: ProgressUpdate);   // keeps only the newest per item
    pub fn take(&mut self, peer: &str) -> Vec<ProgressUpdate>;
}
// library/mod.rs
impl Library {
    /// Watch progress from another device. Applied only when newer than this item's last_played.
    pub fn apply_remote_progress(&mut self, path: &str, u: &ProgressUpdate) -> bool;
}
```

`apply_remote_progress`: find the item; if `last_played >= u.at` → false. With `watched: Some(w)`: set `watched = w`, `position = 0` when `w`; else the same thresholds as `update_progress` (> 92 % → watched, position 0; > 30 s → not watched). Set `last_played = Some(u.at)`, save, true.

- [ ] **Step 1: failing tests:** outbox keeps the newest update per item and persists across `load`; `take` empties it. `apply_remote_progress`: newer applies, older ignored, `watched: Some(true)` marks watched with position 0.
- [ ] **Step 2–4.** **Step 5: commit** `share: progress outbox and remote progress`.

### Task 10: discovery (mDNS)

**Files:** Create `share/discovery.rs`.

**Interfaces — Produces:**

```rust
pub const SERVICE: &str = "_kinora._tcp.local.";
#[derive(Clone, Debug, PartialEq)] pub struct Found { pub id: String, pub name: String, pub addr: SocketAddr, pub protocol: u32 }
pub struct Discovery { daemon: mdns_sd::ServiceDaemon }
impl Discovery {
    pub fn new() -> Result<Discovery>;
    pub fn announce(&self, id: &str, name: &str, port: u16) -> Result<()>;   // TXT: id, name, v
    pub fn withdraw(&self, id: &str);
    /// Calls `on` with Some(found) for each resolved device (IPv4 preferred) and None+id when it leaves.
    pub fn browse(&self, on: impl Fn(DiscoveryEvent) + Send + 'static) -> Result<()>;
}
pub enum DiscoveryEvent { Found(Found), Lost(String /* id */) }
```

Instance name = device id (unique, no personal data); host name `kinora-<id>.local.`; ignore our own id and protocol versions other than `PROTOCOL`.

- [ ] **Step 1:** a unit test for TXT parsing (`fn found_from(info) -> Option<Found>` as a pure helper over id/name/v/addresses/port) and an `#[ignore]` loopback test (multicast may be blocked) that announces and browses on the same machine.
- [ ] **Step 2–4.** **Step 5: commit** `share: mDNS discovery`.

### Task 11: end-to-end test

**Files:** Create `crates/kinora-core/tests/share_e2e.rs`.

- [ ] **Step 1:** two identities in temp dirs; host B (sharing on, library with one movie file of 1 MiB written to the temp dir, auto-Allow) serves on `127.0.0.1:0`; device A pairs with `Client::pair`, stores B as a peer, fetches the library (one title, item id = `export::item_id(path)`), starts a `Relay` resolving B, GETs `relay.url(b.id, item)` with `Range: bytes=1000-1999` and compares the 1000 bytes with the file; posts progress and asserts host B received it with the same `at`; an item id of a non-shared category → relay 404; turning sharing off on B → library request fails with "Sharing is off on that device."
- [ ] **Step 2:** `cargo test -p kinora-core --test share_e2e` passes. **Step 3: commit** `share: end-to-end test`.

---

## Part 2: the app (`crates/kinora`)

### Task 12: `Share` bridge and service lifecycle

**Files:** Create `crates/kinora/src/bridge/share.rs`; register it where the other bridges are listed (`crates/kinora/build.rs`, `crates/kinora/src/main.rs` module list); modify `crates/kinora-core/src/prefs.rs` (new settings).

Settings (in `Settings`, serde defaults): `share_enabled: bool = false`, `share_name: String = <hostname or "Kinora">`, `share_movies/share_series/share_videos: bool = true`, `share_at_login: bool = false`.

`Share` QObject singleton (cxx-qt, `#[qml_singleton]`, pattern of `bridge/settings.rs`):
- properties: `enabled: bool`, `nearby: QString` (JSON `[{id,name,paired}]`), `peers: QString` (JSON `[{id,name,online,watching}]`), `pairing: QString` (JSON of the open pairing dialog, see Task 13), `error: QString`
- invokables: `setEnabled(bool)`, `connectTo(id)`, `cancelPairing()`, `answerPairing(allow: bool)`, `removePeer(id)`, `refresh()`
- signals: `libraryChanged()` (remote libraries changed; Library re-merges)
- owns (on the tokio runtime `crate::RT`): the `Identity` (`share::dir()`), `Peers`, the `Discovery` (announce while enabled; browse while the app runs), the server task (bind `0.0.0.0:47821`, else `0.0.0.0:0`; restart on toggle), the `Relay` (started on first remote play, kept), per-peer poll loop every 10 s (`Client::library(since)`, cache to `share::dir()/peers/<id>/library.json`, images to `.../images/`), and the `Outbox` flush when a peer comes back.
- `Host` implementation reads the Library store through the existing library bridge accessors (add a `pub fn shared_snapshot(shared) -> WireLibrary` on the library bridge that runs on the Qt thread via `qt_thread().queue` and a oneshot) and applies remote progress with `apply_remote_progress`.

Test: `cargo build -p kinora` and the existing app tests; a Rust unit test for the JSON shaping helpers (`nearby_json`, `peers_json`) as pure functions.

### Task 13: Settings → Sharing page and pairing dialogs

**Files:** Modify `crates/kinora/qml/SettingsPage.qml` (new "Sharing" tab), `crates/kinora/qml/Sidebar.qml` (tab list), `crates/kinora/qml/Main.qml` (pairing dialogs over everything); create `crates/kinora/qml/PairDialog.qml`.

Texts (exact):
- Section "Share this library": toggle "Let my devices watch this library"; footer off: "Off: other devices cannot see or play anything here."; on: "Visible on this network. A device can only watch after you allow it with a code."; "Name on the network" field; "What to share": Movies / Series / Videos toggles; toggle "Start Kinora in the background when I log in".
- Section "Allowed devices": rows "<name>" + "● Watching <title>" (green) when watching + Remove button; empty: "None yet"; footer "Remove a device to stop it at once. It must ask for a new code to come back."
- Section "Devices nearby": rows with name + Connect (or "Connected" for paired); empty: "Looking…"; after 15 s with none: "No devices found. Both devices must be on the same network with sharing turned on. If a firewall is on, allow Kinora or TCP port 47821."
- Connect dialog (watcher): "Connect to <name>", "Check that <name> shows the same code, then press Allow there.", code as "482 913", "Waiting for <name>…", Cancel. Errors from `Share.error` replace the waiting line.
- Allow dialog (sharer): "<name> wants to watch your library", "Allow it only if <name> shows this code too.", code, Deny / Allow.

Test: `cargo build -p kinora`; QML compiles (cxx-qt qmlcachegen runs in the build).

### Task 14: merged library, device labels and chips

**Files:** Modify `crates/kinora/src/bridge/library.rs` (publish merged titles: `title_json` gains `devices: [names]` and per-item `device`), `crates/kinora/qml/components/PosterCard.qml` (device label with the `monitor`/`laptop` icon when all files are remote), `crates/kinora/qml/GridPage.qml` and `HomePage.qml` (chips "All" / "This <device>" / "<peer name>" when any peer is paired; filter), `crates/kinora/qml/TitlePage.qml` (per-episode device label; Fix Match / Remove replaced by "Change this on <name>" for remote titles), `crates/kinora/qml/Sidebar.qml` (foot rows per paired peer: green dot or "off").

Offline peers: their cached titles stay, greyed (opacity 0.35) and not playable; tooltip "<name> is off".

Test: a Rust unit test for the JSON shaping of merged titles (devices, greyed flag) as a pure function; `cargo build -p kinora`.

### Task 15: playing remote items and shared progress

**Files:** Modify `crates/kinora/src/bridge/player.rs` (targets starting with `kinora://` resolve to `Relay::url`; external subs of a remote item are added via `sub-add` with `Relay::sub_url`), progress saving path (`update_progress` for a remote target → `Outbox::push` + immediate `Client::progress` attempt, every 5 s and on stop), `crates/kinora/qml/PlayerView.qml` (pill "Streaming from <name>" top-right while a remote item plays), `crates/kinora/qml/Main.qml` (dialog "<name> is no longer reachable" / "Playback stopped at <time>. Kinora keeps your place and resumes when <name> is back." / Back to library, Try again — shown when mpv ends a remote file with an error).

Test: unit test for target resolution (`kinora://pc/ab` → relay URL; local paths unchanged) as a pure function; `cargo build -p kinora`.

### Task 16: tray, background start, autostart, keep awake

**Files:** Modify `crates/kinora/Cargo.toml`/`build.rs` (link Qt Widgets: `.qt_module("Widgets")`), `crates/kinora/src/main.rs` (`QApplication` instead of `QGuiApplication` — via a small C++ helper if cxx-qt-lib has no `QApplication`; `--background` starts without showing the window), create `crates/kinora/cpp/tray.h/.cpp` (QSystemTrayIcon with the menu Open Kinora / Sharing On|Off / "<device> is watching <title>" / Quit Kinora; `kinora_tray_available()`), modify `crates/kinora/qml/Main.qml` (on close: if `Share.enabled` and tray available → hide; if enabled and no tray → minimize; else quit), create `crates/kinora/src/platform/autostart.rs` (Linux `~/.config/autostart/kinora.desktop` with `Exec=<exe> --background`; Windows `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` value `Kinora` via `reg.exe add/delete`; macOS a LaunchAgent plist `~/Library/LaunchAgents/app.kinora.plist` with `RunAtLoad`), keep-awake while any peer streams (reuse `platform::keep_awake`), packaging: make sure Qt6Widgets ships (Linux `build-tarball.sh` ldd pass picks it up; Windows `windeployqt` does; macOS `build.sh` macdeployqt does).

Test: unit test for the autostart file contents (Linux desktop entry, macOS plist) as pure functions; `cargo build -p kinora`; `cargo test --workspace`.

### Task 17: docs and changelog

**Files:** `README.md` (one "Good to know" line: share your library with your other computers in Settings → Sharing), `docs/architecture.md` (a short "LAN sharing" section pointing to the design), `CHANGELOG.md` (an "Unreleased" entry).

Test: none (docs). Commit.

## Final verification

- `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets` (no warnings), `cargo test --workspace`.
- `cargo build --release -p kinora`.
- Manual (owner, two real devices): turn sharing on on device A, connect from B, compare codes, Allow, see A's titles on B, play one, seek, stop; check progress on A; remove B on A while it plays; turn the PC off and see the titles grey out.
