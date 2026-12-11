//! TLS 1.3 with self-signed device certificates on both sides. The server accepts any client
//! certificate (the server then authorizes by fingerprint); the client pins the server's fingerprint.
use crate::share::identity::{self, Identity};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, WebPkiSupportedAlgorithms, aws_lc_rs};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{DigitallySignedStruct, DistinguishedName, SignatureScheme};
use std::sync::Arc;

/// The client's error when the pinned device presents another certificate.
pub const IDENTITY_CHANGED: &str = "This device's identity changed. Pair it again.";

fn provider() -> Arc<CryptoProvider> {
    Arc::new(aws_lc_rs::default_provider())
}

fn chain(id: &Identity) -> (Vec<CertificateDer<'static>>, PrivateKeyDer<'static>) {
    (
        vec![CertificateDer::from(id.cert_der.clone())],
        PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(id.key_der.clone())),
    )
}

fn tls_error(e: rustls::Error) -> crate::Error {
    crate::msg(format!("Could not set up a secure connection: {e}"))
}

/// TLS 1.3, presents `id`, requires a client certificate and accepts any (with a valid handshake signature).
pub fn server_config(id: &Identity) -> crate::Result<Arc<rustls::ServerConfig>> {
    let p = provider();
    let algs = p.signature_verification_algorithms;
    let (certs, key) = chain(id);
    let config = rustls::ServerConfig::builder_with_provider(p)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(tls_error)?
        .with_client_cert_verifier(Arc::new(AnyClient(algs)))
        .with_single_cert(certs, key)
        .map_err(tls_error)?;
    Ok(Arc::new(config))
}

/// TLS 1.3, presents `id`. `Some(fp)`: only a server with that certificate fingerprint;
/// `None` (pairing only): any server.
pub fn client_config(
    id: &Identity,
    pin: Option<String>,
) -> crate::Result<Arc<rustls::ClientConfig>> {
    let p = provider();
    let algs = p.signature_verification_algorithms;
    let (certs, key) = chain(id);
    let config = rustls::ClientConfig::builder_with_provider(p)
        .with_protocol_versions(&[&rustls::version::TLS13])
        .map_err(tls_error)?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(Pinned { pin, algs }))
        .with_client_auth_cert(certs, key)
        .map_err(tls_error)?;
    Ok(Arc::new(config))
}

/// Fingerprint of the end-entity certificate the other side presented.
pub fn peer_fingerprint(certs: Option<&[CertificateDer<'_>]>) -> Option<String> {
    certs?.first().map(|c| identity::fingerprint(c))
}

/// Fingerprint of the certificate the other side of a QUIC connection presented.
pub fn quic_fingerprint(conn: &quinn::Connection) -> Option<String> {
    let certs = conn.peer_identity()?.downcast::<Vec<CertificateDer<'static>>>().ok()?;
    peer_fingerprint(Some(&certs))
}

#[derive(Debug)]
struct AnyClient(WebPkiSupportedAlgorithms);

impl ClientCertVerifier for AnyClient {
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
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(message, cert, dss, &self.0)
    }
    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &self.0)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.0.supported_schemes()
    }
}

#[derive(Debug)]
struct Pinned {
    pin: Option<String>,
    algs: WebPkiSupportedAlgorithms,
}

impl ServerCertVerifier for Pinned {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        match &self.pin {
            Some(fp) if *fp != identity::fingerprint(end_entity) => {
                Err(rustls::Error::General(IDENTITY_CHANGED.into()))
            }
            _ => Ok(ServerCertVerified::assertion()),
        }
    }
    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(message, cert, dss, &self.algs)
    }
    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &self.algs)
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.algs.supported_schemes()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::share::identity::Identity;
    use rustls::pki_types::ServerName;
    async fn handshake(
        server: &Identity,
        client: &Identity,
        pin: Option<String>,
    ) -> Result<(String, String), String> {
        let (c, s) = tokio::io::duplex(64 * 1024);
        let acceptor = tokio_rustls::TlsAcceptor::from(server_config(server).unwrap());
        let connector = tokio_rustls::TlsConnector::from(client_config(client, pin).unwrap());
        let name = ServerName::try_from("kinora.local").unwrap();
        let (sr, cr) = tokio::join!(acceptor.accept(s), connector.connect(name, c));
        // The client's error first: on a pin mismatch the server only sees the client's alert.
        let c = cr.map_err(|e| e.to_string())?;
        let s = sr.map_err(|e| e.to_string())?;
        Ok((
            peer_fingerprint(s.get_ref().1.peer_certificates()).unwrap(),
            peer_fingerprint(c.get_ref().1.peer_certificates()).unwrap(),
        ))
    }
    #[tokio::test]
    async fn mutual_tls_with_pinning() {
        let (da, db) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let (a, b) = (
            Identity::load_or_create(da.path()).unwrap(),
            Identity::load_or_create(db.path()).unwrap(),
        );
        let (seen_by_server, seen_by_client) = handshake(&a, &b, Some(a.fingerprint.clone()))
            .await
            .unwrap();
        assert_eq!(
            (seen_by_server, seen_by_client),
            (b.fingerprint.clone(), a.fingerprint.clone())
        );
        assert!(handshake(&a, &b, None).await.is_ok());
        let err = handshake(&a, &b, Some("00".repeat(32))).await.unwrap_err();
        assert!(err.contains("Pair it again"), "{err}");
    }
}
