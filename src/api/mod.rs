// API module for Flutter Rust Bridge
// All public functions here will be exposed to Dart

use anyhow::{bail, Context, Result};
use flutter_rust_bridge::frb;
use quinn::{
    Connection, ConnectionError, Endpoint, ReadError, RecvStream, SendStream, VarInt, WriteError,
};
use std::net::SocketAddr;
use std::sync::Arc;
use tokio::sync::{mpsc, Mutex};

// Opaque types - using private inner field with Deref for convenience
#[frb(opaque)]
pub struct QuinnEndpoint {
    #[frb(ignore)]
    pub(crate) inner: Endpoint,
    #[frb(ignore)]
    pub(crate) accept_receiver: Option<Arc<Mutex<mpsc::Receiver<Connection>>>>,
}

#[frb(opaque)]
pub struct QuinnConnection {
    #[frb(ignore)]
    pub(crate) inner: Connection,
}

#[frb(opaque)]
pub struct QuinnSendStream {
    #[frb(ignore)]
    pub(crate) inner: SendStream,
}

#[frb(opaque)]
pub struct QuinnRecvStream {
    #[frb(ignore)]
    pub(crate) inner: RecvStream,
}

#[frb(opaque)]
pub struct QuinnServerConfig {
    #[frb(ignore)]
    pub(crate) inner: Arc<quinn::crypto::rustls::QuicServerConfig>,
}

// ============================================================================
// Server Configuration
// ============================================================================

/// Create server config with TLS certificate (DER format)
#[frb]
pub async fn create_server_config(
    cert_der: Vec<u8>,
    key_der: Vec<u8>,
) -> Result<QuinnServerConfig> {
    // Ensure crypto provider is installed (required for rustls 0.23+)
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();

    use rustls::pki_types::{CertificateDer, PrivateKeyDer};

    let cert = CertificateDer::from(cert_der);
    let private_key = PrivateKeyDer::try_from(key_der)
        .map_err(|e| anyhow::anyhow!("Failed to parse private key: {}", e))?;

    let tls_config = rustls::ServerConfig::builder()
        .with_no_client_auth()
        .with_single_cert(vec![cert], private_key)
        .context("Failed to create TLS config")?;

    let server_config = quinn::crypto::rustls::QuicServerConfig::try_from(tls_config)
        .context("Failed to create QUIC server config")?;

    Ok(QuinnServerConfig {
        inner: Arc::new(server_config),
    })
}

// ============================================================================
// Server Endpoint
// ============================================================================

/// Create a QUIC server endpoint that can accept connections
#[frb]
pub async fn create_server_endpoint(
    addr: String,
    config: QuinnServerConfig,
) -> Result<QuinnEndpoint> {
    let socket_addr: SocketAddr = addr.parse().context("Invalid server address")?;

    let server_config = quinn::ServerConfig::with_crypto(config.inner);
    let endpoint =
        Endpoint::server(server_config, socket_addr).context("Failed to create server endpoint")?;

    // Use bounded channel with capacity 32 to prevent OOM under connection flood
    let (tx, rx) = mpsc::channel::<Connection>(32);
    let accept_receiver = Arc::new(Mutex::new(rx));

    let accept_endpoint = endpoint.clone();
    tokio::spawn(async move {
        loop {
            match accept_endpoint.accept().await {
                Some(conn) => {
                    let tx_clone = tx.clone();

                    tokio::spawn(async move {
                        match conn.await {
                            Ok(new_conn) => match tx_clone.try_send(new_conn) {
                                Ok(_) => {}
                                Err(mpsc::error::TrySendError::Full(_)) => {
                                    tracing::warn!("Accept queue full (32 connections pending), dropping connection");
                                }
                                Err(mpsc::error::TrySendError::Closed(_)) => {
                                    tracing::debug!("Accept channel closed");
                                }
                            },
                            Err(e) => {
                                tracing::debug!("Connection error: {}", e);
                            }
                        }
                    });
                }
                None => {
                    tracing::debug!("Endpoint closed");
                    break;
                }
            }
        }
    });

    Ok(QuinnEndpoint {
        inner: endpoint,
        accept_receiver: Some(accept_receiver),
    })
}

/// Accept an incoming connection (SERVER SIDE)
/// Returns Ok(Some(connection)) when a connection is accepted
/// Returns Ok(None) on timeout
/// Returns Err if no connection can ever be accepted on this endpoint
#[frb]
pub async fn accept_connection(
    endpoint: &QuinnEndpoint,
    timeout_ms: u64,
) -> Result<Option<(QuinnConnection, String, u64)>> {
    let receiver_opt = endpoint.accept_receiver.clone();

    match receiver_opt {
        Some(receiver) => {
            let mut rx = receiver.lock().await;
            let result =
                tokio::time::timeout(std::time::Duration::from_millis(timeout_ms), rx.recv()).await;

            match result {
                Ok(Some(conn)) => {
                    let remote_address = conn.remote_address().to_string();
                    let connection_id = conn.stable_id() as u64;
                    Ok(Some((
                        QuinnConnection { inner: conn },
                        remote_address,
                        connection_id,
                    )))
                }
                Ok(None) => bail!("Accept channel closed"),
                Err(_) => Ok(None),
            }
        }
        None => {
            bail!("No accept channel configured for this endpoint (client endpoints don't accept connections)");
        }
    }
}

/// Internal test function to verify multi-accept works (bypasses FRB codec issues)
#[cfg(test)]
pub async fn accept_connection_internal(
    endpoint: &QuinnEndpoint,
    timeout_ms: u64,
) -> Result<Option<QuinnConnection>> {
    match &endpoint.accept_receiver {
        Some(receiver) => {
            let mut rx = receiver.lock().await;
            let result =
                tokio::time::timeout(std::time::Duration::from_millis(timeout_ms), rx.recv()).await;

            match result {
                Ok(Some(conn)) => Ok(Some(QuinnConnection { inner: conn })),
                Ok(None) => Ok(None),
                Err(_) => Ok(None),
            }
        }
        None => {
            bail!("No accept channel configured for this endpoint (client endpoints don't accept connections)");
        }
    }
}

// ============================================================================
// Client Endpoint
// ============================================================================

/// Create a QUIC client endpoint
#[frb]
pub async fn create_client_endpoint() -> Result<QuinnEndpoint> {
    let endpoint = Endpoint::client("0.0.0.0:0".parse().unwrap())
        .context("Failed to create client endpoint")?;

    Ok(QuinnEndpoint {
        inner: endpoint,
        accept_receiver: None,
    })
}

fn create_client_tls_config(
    verify_certificates: bool,
    pinned_cert_der: Option<Vec<u8>>,
) -> Result<rustls::ClientConfig> {
    if verify_certificates {
        if let Some(pinned_cert) = pinned_cert_der {
            let verifier = crate::PinnedCertVerifier::new(pinned_cert);
            return Ok(rustls::ClientConfig::builder()
                .dangerous()
                .with_custom_certificate_verifier(Arc::new(verifier))
                .with_no_client_auth());
        }

        let native_certs = rustls_native_certs::load_native_certs();
        let load_errors = native_certs.errors;
        let native_certs = native_certs.certs;
        let mut root_cert_store = rustls::RootCertStore::empty();
        let (added, ignored) = root_cert_store.add_parsable_certificates(native_certs);

        if added == 0 {
            if !load_errors.is_empty() {
                let joined = load_errors
                    .into_iter()
                    .map(|error| error.to_string())
                    .collect::<Vec<_>>()
                    .join("; ");
                bail!("Failed to load system root certificates: {}", joined);
            }
            if ignored == 0 {
                bail!("No system root certificates were loaded");
            }
            bail!("No valid system root certificates were loaded");
        }

        return Ok(rustls::ClientConfig::builder()
            .with_root_certificates(root_cert_store)
            .with_no_client_auth());
    }

    Ok(rustls::ClientConfig::builder()
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(crate::InsecureVerifier))
        .with_no_client_auth())
}

/// Connect to a server with optional certificate verification
#[frb]
pub async fn connect_to_server(
    endpoint: &QuinnEndpoint,
    addr: String,
    server_name: String,
    verify_certificates: bool,
    pinned_cert_der: Option<Vec<u8>>,
) -> Result<(QuinnConnection, String, u64)> {
    // Ensure crypto provider is installed (required for rustls 0.23+)
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();

    let socket_addr: SocketAddr = addr.parse().context("Invalid server address")?;
    let tls_config = create_client_tls_config(verify_certificates, pinned_cert_der)?;

    let client_config = quinn::crypto::rustls::QuicClientConfig::try_from(tls_config)
        .context("Failed to create QUIC client config")?;

    let connection = endpoint
        .inner
        .connect_with(
            quinn::ClientConfig::new(Arc::new(client_config)),
            socket_addr,
            &server_name,
        )
        .context("Failed to initiate connection")?
        .await
        .context("Connection failed")?;

    let remote_address = connection.remote_address().to_string();
    let connection_id = connection.stable_id() as u64;

    Ok((
        QuinnConnection { inner: connection },
        remote_address,
        connection_id,
    ))
}

// ============================================================================
// Stream Operations
// ============================================================================

/// Open a bidirectional stream
#[frb]
pub async fn open_bidirectional_stream(
    connection: &QuinnConnection,
) -> Result<(QuinnSendStream, QuinnRecvStream)> {
    let (send, recv) = connection
        .inner
        .open_bi()
        .await
        .context("Failed to open bidirectional stream")?;

    Ok((
        QuinnSendStream { inner: send },
        QuinnRecvStream { inner: recv },
    ))
}

/// Open a unidirectional stream
#[frb]
pub async fn open_unidirectional_stream(connection: &QuinnConnection) -> Result<QuinnSendStream> {
    let send = connection
        .inner
        .open_uni()
        .await
        .context("Failed to open unidirectional stream")?;

    Ok(QuinnSendStream { inner: send })
}

/// Accept a bidirectional stream (SERVER SIDE)
/// Returns Ok(Some(...)) if stream accepted, Ok(None) on timeout, Err on failures
/// This distinguishes timeout from actual errors so caller can handle appropriately
#[frb]
pub async fn accept_bidirectional_stream(
    connection: &QuinnConnection,
    timeout_ms: u64,
) -> Result<Option<(QuinnSendStream, QuinnRecvStream)>> {
    let result = tokio::time::timeout(
        std::time::Duration::from_millis(timeout_ms),
        connection.inner.accept_bi(),
    )
    .await;

    match result {
        Ok(Ok((send, recv))) => Ok(Some((
            QuinnSendStream { inner: send },
            QuinnRecvStream { inner: recv },
        ))),
        Ok(Err(e)) => {
            // Actual stream acceptance error - propagate it
            bail!("Failed to accept bidirectional stream: {}", e)
        }
        Err(_) => Ok(None), // Timeout - no stream available within time window
    }
}

/// Accept a unidirectional stream (SERVER SIDE)
/// Returns Ok(Some(...)) if stream accepted, Ok(None) on timeout, Err on failures
#[frb]
pub async fn accept_unidirectional_stream(
    connection: &QuinnConnection,
    timeout_ms: u64,
) -> Result<Option<QuinnRecvStream>> {
    let result = tokio::time::timeout(
        std::time::Duration::from_millis(timeout_ms),
        connection.inner.accept_uni(),
    )
    .await;

    match result {
        Ok(Ok(recv)) => Ok(Some(QuinnRecvStream { inner: recv })),
        Ok(Err(e)) => {
            // Actual stream acceptance error - propagate it
            bail!("Failed to accept unidirectional stream: {}", e)
        }
        Err(_) => Ok(None), // Timeout - no stream available within time window
    }
}

// ============================================================================
// Stream I/O
// ============================================================================

/// Write data to a send stream
#[frb]
pub async fn write_to_stream(
    mut stream: QuinnSendStream,
    data: Vec<u8>,
) -> Result<QuinnSendStream> {
    match stream.inner.write_all(&data).await {
        Ok(()) => Ok(stream),
        Err(WriteError::Stopped(error_code)) => {
            bail!("quic_send_stopped:{}", error_code.into_inner())
        }
        Err(WriteError::ConnectionLost(error)) => {
            bail!(
                "quic_connection_lost:{}:{}",
                connection_loss_kind(&error),
                error
            )
        }
        Err(WriteError::ClosedStream) => bail!("quic_send_closed_stream"),
        Err(WriteError::ZeroRttRejected) => bail!("quic_send_zero_rtt_rejected"),
    }
}

/// Finish a send stream (half-close)
#[frb]
pub async fn finish_stream(mut stream: QuinnSendStream) -> Result<()> {
    stream.inner.finish().context("Failed to finish stream")?;
    Ok(())
}

/// Reset a send stream immediately
#[frb]
pub async fn reset_send_stream(mut stream: QuinnSendStream, error_code: u32) -> Result<()> {
    stream
        .inner
        .reset(VarInt::from_u32(error_code))
        .context("Failed to reset send stream")?;
    Ok(())
}

/// Read data from a receive stream
/// Returns Option<data> - None indicates stream ended cleanly
/// Errors are propagated so caller can distinguish EOF from failures
#[frb]
pub async fn read_from_stream(
    mut stream: QuinnRecvStream,
    max_len: u64,
) -> Result<(QuinnRecvStream, Option<Vec<u8>>)> {
    let mut buf = vec![0u8; max_len as usize];

    match stream.inner.read(&mut buf).await {
        Ok(Some(n)) => {
            buf.truncate(n);
            Ok((stream, Some(buf)))
        }
        Ok(None) => Ok((stream, None)), // Clean EOF
        Err(ReadError::Reset(error_code)) => {
            bail!("quic_recv_reset:{}", error_code.into_inner())
        }
        Err(ReadError::ConnectionLost(error)) => {
            bail!(
                "quic_connection_lost:{}:{}",
                connection_loss_kind(&error),
                error
            )
        }
        Err(ReadError::ClosedStream) => bail!("quic_recv_closed_stream"),
        Err(ReadError::IllegalOrderedRead) => bail!("quic_recv_illegal_ordered_read"),
        Err(ReadError::ZeroRttRejected) => bail!("quic_recv_zero_rtt_rejected"),
    }
}

// ============================================================================
// Connection Info
// ============================================================================

/// Close a connection
#[frb]
pub async fn close_connection(
    connection: &QuinnConnection,
    error_code: u32,
    reason: String,
) -> Result<()> {
    connection
        .inner
        .close(VarInt::from_u32(error_code), reason.as_bytes());
    Ok(())
}

/// Check if connection is still alive
#[frb]
pub async fn is_connection_alive(connection: &QuinnConnection) -> Result<bool> {
    match connection.inner.close_reason() {
        Some(_) => Ok(false),
        None => Ok(true),
    }
}

// ============================================================================
// Datagrams
// ============================================================================

/// Send an unreliable datagram
#[frb]
pub async fn send_datagram(connection: &QuinnConnection, data: Vec<u8>) -> Result<()> {
    use bytes::Bytes;
    connection
        .inner
        .send_datagram(Bytes::from(data))
        .context("Failed to send datagram")?;
    Ok(())
}

/// Read an unreliable datagram (BLOCKING)
///
/// This function blocks until a datagram arrives or the connection errors.
/// Use it when you expect data or want to wait for it. For non-blocking
/// polling, check if the connection is alive first or use timeout patterns
/// at the application layer.
///
/// Returns the received datagram data.
/// Errors with `quic_connection_lost:*:*` if the connection is lost.
#[frb]
pub async fn read_datagram(connection: &QuinnConnection) -> Result<Vec<u8>> {
    match connection.inner.read_datagram().await {
        Ok(data) => Ok(data.to_vec()),
        Err(error) => {
            bail!(
                "quic_connection_lost:{}:{}",
                connection_loss_kind(&error),
                error
            )
        }
    }
}

/// Get maximum datagram size
#[frb]
pub async fn get_max_datagram_size(connection: &QuinnConnection) -> Result<Option<u64>> {
    Ok(connection.inner.max_datagram_size().map(|v| v as u64))
}

// ============================================================================
// Certificate Utilities
// ============================================================================

/// Generate a self-signed certificate (for testing)
#[frb]
pub fn generate_self_signed_cert(common_name: String) -> Result<(Vec<u8>, Vec<u8>)> {
    use rcgen::{CertificateParams, DistinguishedName, KeyPair, PKCS_ECDSA_P256_SHA256};

    let mut params = CertificateParams::default();
    let mut dn = DistinguishedName::new();
    dn.push(rcgen::DnType::CommonName, common_name);
    params.distinguished_name = dn;

    let key_pair = KeyPair::generate_for(&PKCS_ECDSA_P256_SHA256)?;
    let cert = params
        .self_signed(&key_pair)
        .context("Failed to generate certificate")?;

    let cert_der = cert.der().to_vec();
    let key_der = key_pair.serialize_der();

    Ok((cert_der, key_der))
}

fn connection_loss_kind(error: &ConnectionError) -> &'static str {
    match error {
        ConnectionError::VersionMismatch => "version_mismatch",
        ConnectionError::TransportError(_) => "transport_error",
        ConnectionError::ConnectionClosed(_) => "connection_closed",
        ConnectionError::ApplicationClosed(_) => "application_closed",
        ConnectionError::Reset => "reset",
        ConnectionError::TimedOut => "timed_out",
        ConnectionError::LocallyClosed => "locally_closed",
        ConnectionError::CidsExhausted => "cids_exhausted",
    }
}
