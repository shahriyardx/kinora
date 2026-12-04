//! Pairing with commit-then-reveal (as Bluetooth numeric comparison / ZRTP): the client commits to
//! its nonce before it sees the server's, so a device in the middle cannot search for certificates
//! or nonces that make both screens show the same code.
//!
//! 1. Client → `POST /v1/pair/start {name, commit}` with `commit = commit(client nonce)`.
//! 2. Server → `{nonce}` (its own random nonce).
//! 3. Client → `POST /v1/pair/finish {nonce}` (reveals its nonce); the server checks the commit.
//! 4. Both show `code(fp_a, fp_b, client nonce, server nonce)`.
use sha2::{Digest, Sha256};

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// 32 random bytes from a CSPRNG, as lowercase hex.
pub fn nonce() -> String {
    let mut buf = [0u8; 32];
    rustls::crypto::aws_lc_rs::default_provider()
        .secure_random
        .fill(&mut buf)
        .expect("system random numbers");
    hex(&buf)
}

/// Hex SHA-256 of the (hex) nonce text.
pub fn commit(nonce: &str) -> String {
    hex(&Sha256::digest(nonce.as_bytes()))
}

/// The 6-digit code: SHA-256 over `x|y|client nonce|server nonce` (x, y = the two fingerprints
/// sorted), big-endian u64 of the first 8 bytes modulo 1 000 000, zero-padded.
pub fn code(a: &str, b: &str, client_nonce: &str, server_nonce: &str) -> String {
    let (x, y) = if a <= b { (a, b) } else { (b, a) };
    let h = Sha256::digest(format!("{x}|{y}|{client_nonce}|{server_nonce}").as_bytes());
    let n = u64::from_be_bytes(h[..8].try_into().expect("8 bytes"));
    format!("{:06}", n % 1_000_000)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn same_code_on_both_sides_and_six_digits() {
        let (a, b) = ("aa".repeat(32), "bb".repeat(32));
        let (cn, sn) = ("11".repeat(32), "22".repeat(32));
        assert_eq!(code(&a, &b, &cn, &sn), code(&b, &a, &cn, &sn));
        assert_eq!(code(&a, &b, &cn, &sn).len(), 6);
        assert!(code(&a, &b, &cn, &sn).chars().all(|c| c.is_ascii_digit()));
        let c = code(&a, &b, &cn, &sn);
        assert_ne!(c, code(&a, &"cc".repeat(32), &cn, &sn));
        assert_ne!(c, code(&a, &b, &"33".repeat(32), &sn));
        assert_ne!(c, code(&a, &b, &cn, &"33".repeat(32)));
        assert_ne!(c, code(&a, &b, &sn, &cn), "nonces are not interchangeable");
    }
    #[test]
    fn nonces_are_random_and_commit_binds_them() {
        let (x, y) = (nonce(), nonce());
        assert_eq!(x.len(), 64);
        assert!(x.chars().all(|c| c.is_ascii_hexdigit()));
        assert_ne!(x, y);
        assert_eq!(commit(&x), commit(&x));
        assert_ne!(commit(&x), commit(&y));
        assert_eq!(commit(&x).len(), 64);
    }
}
