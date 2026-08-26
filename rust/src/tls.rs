use anyhow::{Context, Result};
use rcgen::{BasicConstraints, CertificateParams, IsCa, KeyPair, KeyUsagePurpose};
use std::path::Path;
use std::sync::Arc;

const CERT_FILE: &str = "fastswap_cert.der";
const KEY_FILE: &str = "fastswap_key.der";

/// Same as the desktop `fastswap::tls`, but the cert directory is
/// configurable — on Android the host app passes its private storage path
/// (bundled assets from the Dart app cannot be read as files).
pub struct TlsConfig {
    pub server_config: Arc<rustls::ServerConfig>,
}

fn cert_der_path(cert_dir: &Path) -> std::path::PathBuf {
    cert_dir.join(CERT_FILE)
}
fn key_der_path(cert_dir: &Path) -> std::path::PathBuf {
    cert_dir.join(KEY_FILE)
}

pub fn get_or_create_tls_config(cert_dir: &Path) -> Result<TlsConfig> {
    let _ = rustls::crypto::ring::default_provider().install_default();

    let (cert_der, key_der) =
        if cert_der_path(cert_dir).exists() && key_der_path(cert_dir).exists() {
            (
                std::fs::read(cert_der_path(cert_dir))?,
                std::fs::read(key_der_path(cert_dir))?,
            )
        } else {
            let mut params = CertificateParams::new(vec!["igris.local".to_string()])
                .context("Failed to create cert params")?;
            params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
            params.key_usages = vec![
                KeyUsagePurpose::KeyEncipherment,
                KeyUsagePurpose::DigitalSignature,
            ];
            let key_pair = KeyPair::generate().context("Failed to generate key pair")?;
            let cert = params
                .self_signed(&key_pair)
                .context("Failed to self-sign certificate")?;

            let cert_bytes = cert.der().to_vec();
            let key_bytes = key_pair.serialize_der();

            std::fs::create_dir_all(cert_dir).context("Failed to create cert directory")?;
            std::fs::write(cert_der_path(cert_dir), &cert_bytes)
                .context("Failed to write certificate")?;
            std::fs::write(key_der_path(cert_dir), &key_bytes)
                .context("Failed to write key")?;

            (cert_bytes, key_bytes)
        };

    let cert = rustls::pki_types::CertificateDer::from(cert_der);
    let key = rustls::pki_types::PrivateKeyDer::Pkcs8(
        rustls::pki_types::PrivatePkcs8KeyDer::from(key_der),
    );

    let server_config = rustls::ServerConfig::builder()
        .with_no_client_auth()
        .with_single_cert(vec![cert], key)
        .context("Failed to build TLS server config")?;

    Ok(TlsConfig {
        server_config: Arc::new(server_config),
    })
}

/// Runs a TLS proxy that accepts TLS connections on `proxy_port` and
/// forwards decrypted bytes to the HTTP server running on `target_port`
/// (localhost). Loops forever; abort the task to stop.
pub async fn start_tls_proxy(
    proxy_port: u16,
    target_port: u16,
    server_config: Arc<rustls::ServerConfig>,
) -> Result<u16> {
    let acceptor = tokio_rustls::TlsAcceptor::from(server_config);

    for try_port in proxy_port..proxy_port + 10 {
        let addr = format!("0.0.0.0:{}", try_port);
        match tokio::net::TcpListener::bind(&addr).await {
            Ok(listener) => {
                tracing::info!(
                    "TLS proxy on port {}, forwarding to localhost:{}",
                    try_port,
                    target_port,
                );
                tokio::spawn(async move {
                    loop {
                        match listener.accept().await {
                            Ok((stream, _)) => {
                                let acceptor = acceptor.clone();
                                tokio::spawn(async move {
                                    let mut tls_stream = match acceptor.accept(stream).await {
                                        Ok(s) => s,
                                        Err(e) => {
                                            tracing::error!("TLS handshake failed: {}", e);
                                            return;
                                        }
                                    };
                                    let mut local = match tokio::net::TcpStream::connect(format!(
                                        "127.0.0.1:{}",
                                        target_port
                                    ))
                                    .await
                                    {
                                        Ok(s) => s,
                                        Err(e) => {
                                            tracing::warn!(
                                                "Cannot connect to HTTP server: {}",
                                                e,
                                            );
                                            return;
                                        }
                                    };
                                    if let Err(e) = tokio::io::copy_bidirectional(
                                        &mut tls_stream,
                                        &mut local,
                                    )
                                    .await
                                    {
                                        tracing::debug!(
                                            "TLS proxy connection closed: {}",
                                            e
                                        );
                                    }
                                });
                            }
                            Err(e) => tracing::error!("Accept error on TLS proxy: {}", e),
                        }
                    }
                });
                return Ok(try_port);
            }
            Err(_) => continue,
        }
    }

    Err(anyhow::anyhow!(
        "Could not bind TLS proxy in range {}-{}",
        proxy_port,
        proxy_port + 9
    ))
}

pub fn get_dangerous_client_config() -> Result<rustls::ClientConfig> {
    let config = rustls::ClientConfig::builder()
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(AcceptAnyCertVerifier))
        .with_no_client_auth();
    Ok(config)
}

#[derive(Debug)]
struct AcceptAnyCertVerifier;

impl rustls::client::danger::ServerCertVerifier for AcceptAnyCertVerifier {
    fn verify_server_cert(
        &self,
        _end_entity: &rustls::pki_types::CertificateDer<'_>,
        _intermediates: &[rustls::pki_types::CertificateDer<'_>],
        _server_name: &rustls::pki_types::ServerName<'_>,
        _ocsp_response: &[u8],
        _now: rustls::pki_types::UnixTime,
    ) -> Result<rustls::client::danger::ServerCertVerified, rustls::Error> {
        Ok(rustls::client::danger::ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _message: &[u8],
        _cert: &rustls::pki_types::CertificateDer<'_>,
        _dss: &rustls::DigitallySignedStruct,
    ) -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        Ok(rustls::client::danger::HandshakeSignatureValid::assertion())
    }

    fn verify_tls13_signature(
        &self,
        _message: &[u8],
        _cert: &rustls::pki_types::CertificateDer<'_>,
        _dss: &rustls::DigitallySignedStruct,
    ) -> Result<rustls::client::danger::HandshakeSignatureValid, rustls::Error> {
        Ok(rustls::client::danger::HandshakeSignatureValid::assertion())
    }

    fn supported_verify_schemes(&self) -> Vec<rustls::SignatureScheme> {
        vec![
            rustls::SignatureScheme::RSA_PSS_SHA256,
            rustls::SignatureScheme::RSA_PSS_SHA384,
            rustls::SignatureScheme::RSA_PKCS1_SHA256,
            rustls::SignatureScheme::ECDSA_NISTP256_SHA256,
            rustls::SignatureScheme::ECDSA_NISTP384_SHA384,
            rustls::SignatureScheme::ED25519,
        ]
    }
}