//! mDNS / DNS-SD: announce this device while sharing is on, and find others. The TXT record
//! carries only `id`, `name` and `v` (protocol version).
use crate::share::PROTOCOL;
use crate::{Result, msg};
use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo};
use std::net::{IpAddr, SocketAddr};
use std::sync::{Arc, Mutex};

pub const SERVICE: &str = "_kinora._tcp.local.";

#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    pub id: String,
    pub name: String,
    pub addr: SocketAddr,
    pub protocol: u32,
}

pub enum DiscoveryEvent {
    Found(Found),
    /// The device id.
    Lost(String),
}

pub struct Discovery {
    daemon: ServiceDaemon,
    /// This device's id, so browsing skips it (also while sharing is off: another copy of this
    /// library with the same identity may be announcing).
    own: Arc<Mutex<Option<String>>>,
}

fn err(e: mdns_sd::Error) -> crate::Error {
    msg(format!("Could not look for devices on the network: {e}"))
}

impl Discovery {
    pub fn new(own: &str) -> Result<Discovery> {
        Ok(Discovery {
            daemon: ServiceDaemon::new().map_err(err)?,
            own: Arc::new(Mutex::new(Some(own.to_string()))),
        })
    }

    /// Instance name = device id (no personal data); host `kinora-<id>.local.`.
    pub fn announce(&self, id: &str, name: &str, port: u16) -> Result<()> {
        *self.own.lock().expect("own id") = Some(id.to_string());
        let v = PROTOCOL.to_string();
        let txt = [("id", id), ("name", name), ("v", v.as_str())];
        let host = format!("kinora-{id}.local.");
        let info = ServiceInfo::new(SERVICE, id, &host, "", port, &txt[..])
            .map_err(err)?
            .enable_addr_auto();
        self.daemon.register(info).map_err(err)
    }

    pub fn withdraw(&self, id: &str) {
        let _ = self.daemon.unregister(&format!("{id}.{SERVICE}"));
    }

    /// Calls `on` with `Found` for each resolved device (IPv4 preferred) and `Lost` with the id
    /// when it leaves. Runs on its own thread until the daemon stops.
    pub fn browse(&self, on: impl Fn(DiscoveryEvent) + Send + 'static) -> Result<()> {
        let rx = self.daemon.browse(SERVICE).map_err(err)?;
        let own = self.own.clone();
        std::thread::Builder::new()
            .name("kinora-discovery".into())
            .spawn(move || {
                while let Ok(event) = rx.recv() {
                    let event = match event {
                        ServiceEvent::ServiceResolved(s) => {
                            let mut addrs: Vec<IpAddr> =
                                s.addresses.iter().map(|a| a.to_ip_addr()).collect();
                            addrs.sort();
                            let txt = |k| s.get_property_val_str(k);
                            found_from(txt("id"), txt("name"), txt("v"), &addrs, s.port)
                                .map(DiscoveryEvent::Found)
                        }
                        ServiceEvent::ServiceRemoved(_, fullname) => {
                            id_of(&fullname).map(DiscoveryEvent::Lost)
                        }
                        _ => None,
                    };
                    let id = match &event {
                        Some(DiscoveryEvent::Found(f)) => &f.id,
                        Some(DiscoveryEvent::Lost(id)) => id,
                        None => continue,
                    };
                    if own.lock().expect("own id").as_deref() == Some(id.as_str()) {
                        continue;
                    }
                    on(event.expect("event"));
                }
            })?;
        Ok(())
    }
}

impl Drop for Discovery {
    fn drop(&mut self) {
        let _ = self.daemon.shutdown();
    }
}

/// A device from its TXT values and addresses; None for other protocol versions or missing data.
fn found_from(
    id: Option<&str>,
    name: Option<&str>,
    v: Option<&str>,
    addresses: &[IpAddr],
    port: u16,
) -> Option<Found> {
    let id = id.filter(|i| !i.is_empty())?;
    let protocol: u32 = v?.parse().ok()?;
    if protocol != PROTOCOL {
        return None;
    }
    let ip = addresses
        .iter()
        .find(|a| a.is_ipv4())
        .or(addresses.first())?;
    let name = name.filter(|n| !n.trim().is_empty()).unwrap_or(id);
    Some(Found {
        id: id.to_string(),
        name: name.trim().chars().take(64).collect(),
        addr: SocketAddr::new(*ip, port),
        protocol,
    })
}

/// "<id>._kinora._tcp.local." → id.
fn id_of(fullname: &str) -> Option<String> {
    fullname
        .strip_suffix(SERVICE)?
        .strip_suffix('.')
        .map(String::from)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

    #[test]
    fn found_from_txt() {
        let v6: IpAddr = Ipv6Addr::LOCALHOST.into();
        let v4: IpAddr = Ipv4Addr::new(192, 168, 1, 5).into();
        let f = found_from(Some("abcd"), Some("PC"), Some("1"), &[v6, v4], 47821).unwrap();
        assert_eq!(
            f,
            Found {
                id: "abcd".into(),
                name: "PC".into(),
                addr: SocketAddr::new(v4, 47821),
                protocol: 1
            }
        );
        assert_eq!(
            found_from(Some("abcd"), Some("PC"), Some("1"), &[v6], 1)
                .unwrap()
                .addr
                .ip(),
            v6
        );
        assert!(
            found_from(Some("abcd"), Some("PC"), Some("2"), &[v4], 1).is_none(),
            "other protocol"
        );
        assert!(found_from(None, Some("PC"), Some("1"), &[v4], 1).is_none());
        assert!(found_from(Some("abcd"), Some("PC"), Some("1"), &[], 1).is_none());
        assert_eq!(
            found_from(Some("abcd"), None, Some("1"), &[v4], 1)
                .unwrap()
                .name,
            "abcd"
        );
        assert_eq!(id_of(&format!("abcd.{SERVICE}")), Some("abcd".to_string()));
    }

    /// Needs multicast on the loopback/LAN interface, which CI and sandboxes often block.
    #[test]
    #[ignore]
    fn announce_and_browse_on_this_machine() {
        let (a, b) = (
            Discovery::new("feedfacecafebeef").unwrap(),
            Discovery::new("0000000000000001").unwrap(),
        );
        a.announce("feedfacecafebeef", "Test PC", 47999).unwrap();
        let (tx, rx) = std::sync::mpsc::channel();
        b.browse(move |e| {
            if let DiscoveryEvent::Found(f) = e {
                let _ = tx.send(f);
            }
        })
        .unwrap();
        let f = rx.recv_timeout(std::time::Duration::from_secs(10)).unwrap();
        assert_eq!(
            (f.id.as_str(), f.name.as_str(), f.addr.port()),
            ("feedfacecafebeef", "Test PC", 47999)
        );
        a.withdraw("feedfacecafebeef");
    }
}
