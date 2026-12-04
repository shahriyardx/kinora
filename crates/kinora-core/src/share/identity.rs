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
    /// Reads `identity.crt` and `identity.key` (DER) from `dir`. Makes and saves a new pair when
    /// neither exists, or when only one exists or they are not a valid matching pair (logged).
    /// Any other read error is returned: a new identity would unpair every device.
    pub fn load_or_create(dir: &Path) -> Result<Identity> {
        let (crt, key) = (dir.join("identity.crt"), dir.join("identity.key"));
        let read = |p: &Path| match std::fs::read(p) {
            Ok(b) => Ok(Some(b)),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(msg(format!("Could not read this device's identity: {e}"))),
        };
        match (read(&crt)?, read(&key)?) {
            (Some(c), Some(k)) if valid(&c, &k) => {
                make_private(&key);
                return Ok(Identity::from_der(c, k));
            }
            (None, None) => {}
            _ => eprintln!(
                "kinora: this device's identity in {} was incomplete or not valid; made a new one \
                 (paired devices must pair again)",
                dir.display()
            ),
        }
        let ck = rcgen::generate_simple_self_signed(vec!["kinora.local".to_string()])
            .map_err(|e| msg(format!("Could not create this device's identity: {e}")))?;
        let (c, k) = (ck.cert.der().to_vec(), ck.signing_key.serialize_der());
        std::fs::create_dir_all(dir)?;
        // Key first: a cut-off write leaves a pair that does not match, which is made again.
        write_private(&key, &k)?;
        write_private(&crt, &c)?;
        Ok(Identity::from_der(c, k))
    }

    fn from_der(cert_der: Vec<u8>, key_der: Vec<u8>) -> Identity {
        let fingerprint = fingerprint(&cert_der);
        Identity {
            device_id: device_id(&fingerprint),
            cert_der,
            key_der,
            fingerprint,
        }
    }
}

/// True when `key` (PKCS#8) parses and belongs to the certificate `cert`.
fn valid(cert: &[u8], key: &[u8]) -> bool {
    use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
    rustls::sign::CertifiedKey::from_der(
        vec![CertificateDer::from(cert.to_vec())],
        PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key.to_vec())),
        &rustls::crypto::aws_lc_rs::default_provider(),
    )
    .is_ok()
}

/// Mode 0600 on an existing key file (Unix), for files written by older versions or by hand.
fn make_private(path: &Path) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let private = std::fs::Permissions::from_mode(0o600);
        if let Err(e) = std::fs::set_permissions(path, private) {
            eprintln!("kinora: could not make {} private: {e}", path.display());
        }
    }
    #[cfg(not(unix))]
    let _ = path;
}

/// Writes atomically (a temporary file, then rename) a file only the user can read (mode 0600 on
/// Unix, from creation on).
fn write_private(path: &Path, data: &[u8]) -> Result<()> {
    use std::io::Write;
    let tmp = path.with_extension("tmp");
    let _ = std::fs::remove_file(&tmp); // left over from a cut-off write
    let mut open = std::fs::OpenOptions::new();
    open.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut open, 0o600);
    let mut f = open.open(&tmp)?;
    f.write_all(data)?;
    f.sync_all()?;
    std::fs::rename(&tmp, path)?;
    Ok(())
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

    fn files(dir: &Path) -> Vec<String> {
        let mut v: Vec<String> = std::fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        v.sort();
        v
    }

    #[test]
    fn broken_or_half_identity_is_made_again() {
        let dir = tempfile::tempdir().unwrap();
        let a = Identity::load_or_create(dir.path()).unwrap();
        // A key that is not a key.
        std::fs::write(dir.path().join("identity.key"), b"garbage").unwrap();
        let b = Identity::load_or_create(dir.path()).unwrap();
        assert_ne!(a.fingerprint, b.fingerprint);
        assert_eq!(
            Identity::load_or_create(dir.path()).unwrap().fingerprint,
            b.fingerprint
        );
        // The key of another identity (a write cut off between the two files).
        let other = tempfile::tempdir().unwrap();
        Identity::load_or_create(other.path()).unwrap();
        std::fs::copy(
            other.path().join("identity.key"),
            dir.path().join("identity.key"),
        )
        .unwrap();
        let c = Identity::load_or_create(dir.path()).unwrap();
        assert_ne!(c.fingerprint, b.fingerprint);
        crate::share::tls::server_config(&c).unwrap();
        // Only the certificate is left.
        std::fs::remove_file(dir.path().join("identity.key")).unwrap();
        let d = Identity::load_or_create(dir.path()).unwrap();
        assert_ne!(d.fingerprint, c.fingerprint);
        assert_eq!(
            files(dir.path()),
            ["identity.crt", "identity.key"],
            "no temporary files left"
        );
    }

    #[test]
    fn an_unreadable_identity_is_an_error_not_a_new_one() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir(dir.path().join("identity.key")).unwrap();
        let err = Identity::load_or_create(dir.path())
            .err()
            .unwrap()
            .to_string();
        assert!(
            err.starts_with("Could not read this device's identity: "),
            "{err}"
        );
        assert!(dir.path().join("identity.key").is_dir(), "nothing replaced");
    }

    #[cfg(unix)]
    #[test]
    fn an_existing_key_is_made_private() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        Identity::load_or_create(dir.path()).unwrap();
        let key = dir.path().join("identity.key");
        std::fs::set_permissions(&key, std::fs::Permissions::from_mode(0o644)).unwrap();
        Identity::load_or_create(dir.path()).unwrap();
        let mode = std::fs::metadata(&key).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600);
    }
}
