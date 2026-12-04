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

/// Lowercase hex SHA-256 of the certificate DER.
pub fn fingerprint(cert_der: &[u8]) -> String {
    Sha256::digest(cert_der)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// The first 16 hex characters of the fingerprint.
pub fn device_id(fingerprint: &str) -> String {
    fingerprint.chars().take(16).collect()
}

impl Identity {
    /// Reads `identity.crt` and `identity.key` (DER) from `dir`, or makes and saves a new pair.
    pub fn load_or_create(dir: &Path) -> Result<Identity> {
        let (crt, key) = (dir.join("identity.crt"), dir.join("identity.key"));
        let (cert_der, key_der) = match (std::fs::read(&crt), std::fs::read(&key)) {
            (Ok(c), Ok(k)) => (c, k),
            _ => {
                let ck = rcgen::generate_simple_self_signed(vec!["kinora.local".to_string()])
                    .map_err(|e| msg(format!("Could not create this device's identity: {e}")))?;
                let (c, k) = (ck.cert.der().to_vec(), ck.signing_key.serialize_der());
                std::fs::create_dir_all(dir)?;
                write_private(&key, &k)?;
                std::fs::write(&crt, &c)?;
                (c, k)
            }
        };
        let fingerprint = fingerprint(&cert_der);
        Ok(Identity {
            device_id: device_id(&fingerprint),
            cert_der,
            key_der,
            fingerprint,
        })
    }
}

/// Writes a file only the user can read (mode 0600 on Unix).
fn write_private(path: &Path, data: &[u8]) -> Result<()> {
    #[cfg(unix)]
    {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let mut f = std::fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(path)?;
        f.write_all(data)?;
        Ok(())
    }
    #[cfg(not(unix))]
    {
        std::fs::write(path, data)?;
        Ok(())
    }
}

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
            let mode = std::fs::metadata(dir.path().join("identity.key"))
                .unwrap()
                .permissions()
                .mode();
            assert_eq!(mode & 0o077, 0, "key readable by others");
        }
    }
}
