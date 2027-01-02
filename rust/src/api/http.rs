//! Shared HTTP TLS configuration. Keep the bundled WebPKI roots and ring
//! provider used before reqwest 0.13, including on Android background threads.

use std::sync::{Arc, Once, OnceLock};

/// Makes ring the process-wide rustls provider. It is the only one compiled in,
/// but a dependency that enables rustls' default features would add aws-lc-rs;
/// with two providers, `rustls::ClientConfig::builder()` (used by
/// tokio-tungstenite for the WebSocket) panics unless one is installed. Call
/// before any WebSocket connects. Safe to call repeatedly and from any runtime.
pub(crate) fn install_crypto_provider() {
    static INSTALL: Once = Once::new();
    INSTALL.call_once(|| {
        // Err only means another provider was installed first; keep it.
        let _ = rustls::crypto::ring::default_provider().install_default();
    });
}

pub(crate) fn client_builder() -> reqwest::ClientBuilder {
    static TLS: OnceLock<rustls::ClientConfig> = OnceLock::new();

    let tls = TLS.get_or_init(|| {
        let roots = rustls::RootCertStore {
            roots: webpki_roots::TLS_SERVER_ROOTS.to_vec(),
        };

        rustls::ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::ring::default_provider(),
        ))
        .with_safe_default_protocol_versions()
        .expect("ring supports the default TLS versions")
        .with_root_certificates(roots)
        .with_no_client_auth()
    });

    reqwest::Client::builder().tls_backend_preconfigured(tls.clone())
}

/// A failed request as text that is safe to log or store. reqwest puts the
/// full URL into an error's text, and several URLs carry a secret in their
/// path: media download tokens, backup tokens and IDs, signed links.
pub(crate) fn describe_error(error: reqwest::Error) -> String {
    error.without_url().to_string()
}

/// [`describe_error`] as the app's error type.
pub(crate) fn request_error(error: reqwest::Error) -> crate::error::TwonlyError {
    crate::error::TwonlyError::Generic(describe_error(error))
}

/// Credentials for uploads from either Flutter or an OS-owned runtime.
pub(crate) async fn authentication_headers(
    ctx: &crate::context::Context,
) -> crate::error::Result<std::collections::HashMap<String, String>> {
    crate::api::runtime::reregistration::ensure_login_accepted()?;
    let user = crate::user_config::UserConfig::load_required_from(ctx)?;
    let mut headers = std::collections::HashMap::new();
    // The login token is the only credential left, as on the websocket.
    let login_token = ctx.key_manager.lock().await.main_key.get_login_token();
    headers.insert("x-twonly-user-id".into(), format!("{:016X}", user.user_id));
    headers.insert("x-twonly-login-token".into(), hex::encode(login_token));
    Ok(headers)
}

#[cfg(test)]
mod tests {
    use std::io::{BufRead, BufReader, Read, Write};
    use std::time::Duration;

    #[test]
    fn builds_without_a_global_crypto_provider_or_platform_initialization() {
        super::client_builder().build().unwrap();
    }

    #[tokio::test]
    async fn a_failed_request_is_described_without_its_url() {
        // A port that was just free refuses the connection.
        let address = std::net::TcpListener::bind("127.0.0.1:0")
            .unwrap()
            .local_addr()
            .unwrap();
        let error = super::client_builder()
            .build()
            .unwrap()
            .get(format!("http://{address}/backup/archive/secret-token"))
            .send()
            .await
            .unwrap_err();
        assert!(error.to_string().contains("secret-token"));

        let described = super::describe_error(error);

        assert!(!described.contains("secret-token"), "{described}");
        assert!(!described.is_empty());
    }

    #[tokio::test]
    async fn configured_client_sends_binary_bodies_and_preserves_error_responses() {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let server = std::thread::spawn(move || {
            let (socket, _) = listener.accept().unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut stream = BufReader::new(socket);
            let mut request = String::new();
            stream.read_line(&mut request).unwrap();
            assert_eq!(request, "POST /protobuf HTTP/1.1\r\n");

            loop {
                let mut header = String::new();
                assert_ne!(stream.read_line(&mut header).unwrap(), 0);
                if header == "\r\n" {
                    break;
                }
            }

            let mut body = [0_u8; 4];
            stream.read_exact(&mut body).unwrap();
            assert_eq!(body, [0, 128, 255, 1]);
            stream.get_mut().write_all(
                b"HTTP/1.1 409 Conflict\r\nContent-Length: 8\r\nConnection: close\r\n\r\nconflict",
            ).unwrap();
        });

        let response = super::client_builder()
            .timeout(Duration::from_secs(5))
            .build()
            .unwrap()
            .post(format!("http://{address}/protobuf"))
            .body(vec![0, 128, 255, 1])
            .send()
            .await
            .unwrap();

        assert_eq!(response.status(), reqwest::StatusCode::CONFLICT);
        assert_eq!(response.bytes().await.unwrap().as_ref(), b"conflict");
        server.join().unwrap();
    }

    /// tokio-tungstenite builds its TLS config with `ClientConfig::builder()`,
    /// which would panic if a dependency compiled in aws-lc-rs next to ring and
    /// no process default was installed.
    #[test]
    fn websocket_tls_config_builds_after_provider_install() {
        super::install_crypto_provider();
        super::install_crypto_provider();
        let provider = rustls::crypto::CryptoProvider::get_default().expect("installed");
        // aws-lc-rs would add the post-quantum X25519MLKEM768 group.
        let names = |p: &rustls::crypto::CryptoProvider| format!("{:?}", p.kx_groups);
        assert_eq!(
            names(provider),
            names(&rustls::crypto::ring::default_provider())
        );
        let _ = rustls::ClientConfig::builder();
    }
}
