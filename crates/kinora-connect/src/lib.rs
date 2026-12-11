//! kinora-connect introduces Kinora devices to each other over the internet; it never carries their
//! traffic (docs/internet-sharing-design.md). This crate holds the wire messages the app and the
//! server share and, with the `server` feature, the server itself.
//!
//! A device opens one QUIC connection (ALPN [`ALPN`]) with its own certificate, opens one stream,
//! sends [`Up::Hello`], then [`Up`] messages; the server answers with [`Down`] messages. Each message
//! is a 2-byte big-endian length, then that many bytes of JSON (at most [`MAX_MSG`]).
use serde::{Deserialize, Serialize};
use std::net::SocketAddr;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

#[cfg(feature = "server")]
pub mod server;

/// ALPN between a device and the server.
pub const ALPN: &[u8] = b"kinora-connect/1";
/// ALPN between two devices (HTTP/1.1 on each QUIC stream).
pub const PEER_ALPN: &[u8] = b"kinora/1";
/// The server's default UDP port.
pub const PORT: u16 = 47823;
/// The largest message, in bytes of JSON.
pub const MAX_MSG: usize = 4096;
/// How long a code from [`Up::Offer`] stays valid.
pub const CODE_SECS: u64 = 600;

/// Device → server.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum Up {
    /// First message: the device is ready for [`Down::Ring`].
    Hello,
    /// A new code for this device (replaces its open one); `name` is shown to whoever uses it.
    Offer { name: String },
    /// Closes this device's open code.
    Withdraw,
    /// Asks to meet a device; answered with [`Down::Meet`] or [`Down::Failed`] with the same `id`.
    Dial { id: u32, to: To },
    /// This device's answer to a [`Down::Ring`].
    Answer { ring: u64, accept: bool },
}

/// Whom a [`Up::Dial`] is for.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum To {
    /// A device by its certificate fingerprint (lowercase hex SHA-256).
    Device(String),
    /// The device that holds this code.
    Code(String),
}

/// Server → device.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum Down {
    /// This device's new code, valid `secs` seconds, for one use.
    Code { code: String, secs: u64 },
    /// Device `from` (fingerprint), at public address `addr`, wants to connect; `code` when it used
    /// this device's code. Answer with [`Up::Answer`] within 10 s.
    Ring { ring: u64, from: String, addr: SocketAddr, code: bool },
    /// The device accepted: connect to it at `addr` now (it opens its router towards you meanwhile).
    /// `name` is the name given with its code ("" when dialled by fingerprint).
    Meet { id: u32, fingerprint: String, addr: SocketAddr, name: String },
    Failed { id: u32, reason: Reason },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Reason {
    /// Not connected to the server, or it did not answer in time.
    Offline,
    /// It said no.
    Refused,
    /// No such code, or it ran out or was used.
    BadCode,
    /// Too many dials or wrong codes: wait a minute.
    Limit,
}

/// Reads one message; `None` when the stream ended cleanly before it.
pub async fn read<T: serde::de::DeserializeOwned>(
    r: &mut (impl AsyncRead + Unpin),
) -> std::io::Result<Option<T>> {
    let mut len = [0u8; 2];
    match r.read_exact(&mut len).await {
        Ok(_) => {}
        Err(e) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(e),
    }
    let len = u16::from_be_bytes(len) as usize;
    if len > MAX_MSG {
        return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, "message too large"));
    }
    let mut buf = vec![0; len];
    r.read_exact(&mut buf).await?;
    serde_json::from_slice(&buf).map(Some).map_err(std::io::Error::other)
}

pub async fn write<T: Serialize>(w: &mut (impl AsyncWrite + Unpin), msg: &T) -> std::io::Result<()> {
    let json = serde_json::to_vec(msg).map_err(std::io::Error::other)?;
    if json.len() > MAX_MSG {
        return Err(std::io::Error::new(std::io::ErrorKind::InvalidInput, "message too large"));
    }
    let mut buf = (json.len() as u16).to_be_bytes().to_vec();
    buf.extend(json);
    w.write_all(&buf).await?;
    w.flush().await
}

/// Code letters (Crockford's base 32: no I, L, O, U).
pub const CODE_ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

/// A code as typed: case, spaces and dashes do not matter, O reads as 0, I and L as 1.
pub fn normalize_code(typed: &str) -> String {
    typed
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-')
        .map(|c| match c.to_ascii_uppercase() {
            'O' => '0',
            'I' | 'L' => '1',
            c => c,
        })
        .collect()
}

/// `K7PQ4XMC` → `K7PQ-4XMC`.
pub fn show_code(code: &str) -> String {
    if code.len() == 8 && code.is_ascii() {
        format!("{}-{}", &code[..4], &code[4..])
    } else {
        code.to_string()
    }
}

/// Where a device finds the server, as pasted in Settings: `host[:port]#fingerprint`.
#[derive(Clone, Debug, PartialEq)]
pub struct ServerAddr {
    pub host: String,
    pub port: u16,
    /// Lowercase hex SHA-256 of the server's certificate.
    pub fingerprint: String,
}

impl std::str::FromStr for ServerAddr {
    type Err = String;
    fn from_str(s: &str) -> Result<Self, String> {
        let bad = || "Paste the address the connection server printed, like connect.example.com:47823#ab12….".to_string();
        let (place, fp) = s.trim().split_once('#').ok_or_else(bad)?;
        let fp = fp.trim().to_ascii_lowercase();
        if fp.len() != 64 || !fp.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(bad());
        }
        let place = place.trim();
        // host, host:port, [v6]:port
        let (host, port) = match place.rsplit_once(':') {
            Some((h, p)) if !h.contains(':') || h.ends_with(']') => (h, p.parse().map_err(|_| bad())?),
            _ => (place, PORT),
        };
        let host = host.trim_start_matches('[').trim_end_matches(']');
        if host.is_empty() || host.contains(char::is_whitespace) {
            return Err(bad());
        }
        Ok(ServerAddr { host: host.to_string(), port, fingerprint: fp })
    }
}

impl std::fmt::Display for ServerAddr {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        if self.host.contains(':') {
            write!(f, "[{}]:{}#{}", self.host, self.port, self.fingerprint)
        } else {
            write!(f, "{}:{}#{}", self.host, self.port, self.fingerprint)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn messages_round_trip_and_size_is_limited() {
        let msgs = [
            Up::Hello,
            Up::Offer { name: "PC".into() },
            Up::Dial { id: 7, to: To::Code("K7PQ4XMC".into()) },
            Up::Answer { ring: 3, accept: true },
        ];
        let mut buf = Vec::new();
        for m in &msgs {
            write(&mut buf, m).await.unwrap();
        }
        let mut r = buf.as_slice();
        for m in &msgs {
            assert_eq!(read::<Up>(&mut r).await.unwrap().as_ref(), Some(m));
        }
        assert_eq!(read::<Up>(&mut r).await.unwrap(), None, "clean end");

        let big = Up::Offer { name: "x".repeat(MAX_MSG) };
        assert!(write(&mut Vec::new(), &big).await.is_err());
        let mut huge = ((MAX_MSG + 1) as u16).to_be_bytes().to_vec();
        huge.resize(MAX_MSG + 3, b' ');
        assert!(read::<Up>(&mut huge.as_slice()).await.is_err());
        // Cut off inside a message: an error, not a clean end.
        let mut cut = Vec::new();
        write(&mut cut, &Up::Hello).await.unwrap();
        cut.pop();
        assert!(read::<Up>(&mut cut.as_slice()).await.is_err());
    }

    #[test]
    fn wire_names_are_stable() {
        let m = Down::Ring { ring: 1, from: "ab".into(), addr: "1.2.3.4:5".parse().unwrap(), code: false };
        assert_eq!(
            serde_json::to_string(&m).unwrap(),
            r#"{"t":"ring","ring":1,"from":"ab","addr":"1.2.3.4:5","code":false}"#
        );
        let d = Up::Dial { id: 1, to: To::Device("ab".into()) };
        assert_eq!(serde_json::to_string(&d).unwrap(), r#"{"t":"dial","id":1,"to":{"device":"ab"}}"#);
    }

    #[test]
    fn codes_as_typed() {
        assert_eq!(normalize_code(" k7pq-4xmc "), "K7PQ4XMC");
        assert_eq!(normalize_code("oil0"), "0110");
        assert_eq!(show_code("K7PQ4XMC"), "K7PQ-4XMC");
    }

    #[test]
    fn server_addresses() {
        let fp = "AB".repeat(32);
        let a: ServerAddr = format!("connect.example.com:5000#{fp}").parse().unwrap();
        assert_eq!((a.host.as_str(), a.port), ("connect.example.com", 5000));
        assert_eq!(a.fingerprint, fp.to_lowercase());
        assert_eq!(a.to_string(), format!("connect.example.com:5000#{}", fp.to_lowercase()));
        let b: ServerAddr = format!(" 1.2.3.4 # {fp}").parse().unwrap();
        assert_eq!((b.host.as_str(), b.port), ("1.2.3.4", PORT));
        let c: ServerAddr = format!("[2001:db8::1]:9#{fp}").parse().unwrap();
        assert_eq!((c.host.as_str(), c.port), ("2001:db8::1", 9));
        assert_eq!(c.to_string().parse::<ServerAddr>().unwrap(), c);
        for bad in ["", "host", "host#abc", &format!("#{fp}"), &format!("h:x#{fp}"), &format!("a b#{fp}")] {
            assert!(bad.parse::<ServerAddr>().is_err(), "{bad:?}");
        }
    }
}
