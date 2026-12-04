//! The 6-digit code both devices show while pairing: made from both certificates, so a device in
//! the middle (with its own certificate) makes the two screens show different codes.
use sha2::{Digest, Sha256};

/// First 6 decimal digits of SHA-256 over both fingerprints, sorted and joined by `|`.
pub fn code(a: &str, b: &str) -> String {
    let (x, y) = if a <= b { (a, b) } else { (b, a) };
    let h = Sha256::digest(format!("{x}|{y}").as_bytes());
    let n = u64::from_be_bytes(h[..8].try_into().expect("8 bytes"));
    format!("{:06}", n % 1_000_000)
}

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
