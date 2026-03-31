// API module for Flutter Rust Bridge
// All public functions here will be exposed to Dart

use anyhow::{Context, Result, bail};
use flutter_rust_bridge::frb;
use crate::frb_generated::StreamSink;
use quinn::{
    Connection, Endpoint, RecvStream, SendStream,
    VarInt,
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
    #[frb(ignore)]
    pub(crate) backpressure_receiver: Option<Arc<Mutex<Option<mpsc::Receiver<String>>>>>,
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
pub async fn create_quinn_server_config(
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

    Ok(QuinnServerConfig { inner: Arc::new(server_config) })
}

// ============================================================================
// Server Endpoint
// ============================================================================

/// Create a QUIC server endpoint that can accept connections
#[frb]
pub async fn create_quinn_server_endpoint(
    addr: String,
    config: QuinnServerConfig,
) -> Result<QuinnEndpoint> {
    let socket_addr: SocketAddr = addr.parse()
        .context("Invalid server address")?;

    let server_config = quinn::ServerConfig::with_crypto(config.inner);
    let endpoint = Endpoint::server(server_config, socket_addr)
        .context("Failed to create server endpoint")?;

    // Use bounded channel with capacity 32 to prevent OOM under connection flood
    let (tx, rx) = mpsc::channel::<Connection>(32);
    let accept_receiver = Arc::new(Mutex::new(rx));

    // Create a separate channel to emit backpressure errors to stream consumers
    let (backpressure_tx, mut backpressure_rx) = mpsc::channel::<String>(32);

    let accept_endpoint = endpoint.clone();
    tokio::spawn(async move {
        loop {
            match accept_endpoint.accept().await {
                Some(conn) => {
                    match conn.await {
                        Ok(new_conn) => {
                            // Use try_send to avoid blocking the accept loop
                            // If channel is full, we emit a backpressure error instead of silent drop
                            match tx.try_send(new_conn) {
                                Ok(_) => {}
                                Err(mpsc::error::TrySendError::Full(_)) => {
                                    // Emit backpressure error so stream consumers know a connection was dropped
                                    let _ = backpressure_tx.send("Connection dropped due to backpressure (channel full)".to_string()).await;
                                    tracing::warn!("Accept queue full (32 connections pending), emitting backpressure error");
                                }
                                Err(mpsc::error::TrySendError::Closed(_)) => {
                                    tracing::debug!("Accept channel closed");
                                    break;
                                }
                            }
                        }
                        Err(e) => {
                            tracing::debug!("Connection error: {}", e);
                        }
                    }
                }
                None => {
                    tracing::debug!("Endpoint closed");
                    break;
                }
            }
        }
    });

    // Store backpressure receiver in endpoint for use by create_connection_stream
    let backpressure_receiver = Arc::new(Mutex::new(Some(backpressure_rx)));

    Ok(QuinnEndpoint {
        inner: endpoint,
        accept_receiver: Some(accept_receiver),
        backpressure_receiver: Some(backpressure_receiver),
    })
}

/// Accept an incoming connection (SERVER SIDE)
/// Returns (endpoint, connection) tuple - endpoint returned for reuse
/// Returns error on timeout or if no connection available
#[frb]
pub async fn accept_connection(
    endpoint: QuinnEndpoint,
    timeout_ms: u64,
) -> Result<(QuinnEndpoint, QuinnConnection)> {
    let receiver_opt = endpoint.accept_receiver.clone();

    match receiver_opt {
        Some(receiver) => {
            let mut rx = receiver.lock().await;
            let result = tokio::time::timeout(
                std::time::Duration::from_millis(timeout_ms),
                rx.recv()
            ).await;

            match result {
                Ok(Some(conn)) => Ok((endpoint, QuinnConnection { inner: conn })),
                Ok(None) => bail!("Accept channel closed"),
                Err(_) => bail!("Accept timeout after {}ms", timeout_ms),
            }
        }
        None => {
            bail!("No accept channel configured for this endpoint (client endpoints don't accept connections)");
        }
    }
}

/// Create a Stream that emits incoming connections
/// This provides a reactive alternative to polling with accept_connection()
///
/// The stream will:
/// - Emit each new connection as it's accepted
/// - Emit an error when a connection is dropped due to backpressure (channel full)
/// - Complete when the endpoint is closed
#[frb]
pub fn create_connection_stream(
    endpoint: QuinnEndpoint,
    sink: StreamSink<QuinnConnection>,
) -> Result<()> {
    let receiver_opt = endpoint.accept_receiver.clone();
    let backpressure_opt = endpoint.backpressure_receiver.clone();

    match (receiver_opt, backpressure_opt) {
        (Some(receiver), Some(backpressure)) => {
            tokio::spawn(async move {
                let mut rx = receiver.lock().await;
                let mut backpressure_guard = backpressure.lock().await;
                let mut backpressure_rx = backpressure_guard.take();
                let sink = sink;

                // Use tokio::select! in a loop to handle both connections and backpressure
                loop {
                    tokio::select! {
                        // Primary: forward connections to stream
                        conn = rx.recv() => {
                            match conn {
                                Some(new_conn) => {
                                    if let Err(e) = sink.add(QuinnConnection { inner: new_conn }) {
                                        tracing::debug!("Stream consumer dropped: {}", e);
                                        break;
                                    }
                                }
                                None => {
                                    // Channel closed, end the stream
                                    break;
                                }
                            }
                        }
                        // Secondary: emit backpressure errors (non-blocking)
                        Some(error_msg) = async {
                            if let Some(ref mut rx) = backpressure_rx {
                                rx.recv().await
                            } else {
                                None
                            }
                        } => {
                            // Emit error for dropped connection (but continue processing)
                            let _ = sink.add_error(anyhow::anyhow!("{}", error_msg));
                        }
                    }
                }
            });
            Ok(())
        }
        _ => {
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
            let result = tokio::time::timeout(
                std::time::Duration::from_millis(timeout_ms),
                rx.recv()
            ).await;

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
pub async fn create_quinn_client_endpoint() -> Result<QuinnEndpoint> {
    let endpoint = Endpoint::client("0.0.0.0:0".parse().unwrap())
        .context("Failed to create client endpoint")?;

    Ok(QuinnEndpoint {
        inner: endpoint,
        accept_receiver: None,
        backpressure_receiver: None,
    })
}

/// Connect to a server with optional certificate verification
#[frb]
pub async fn connect_to_server(
    endpoint: QuinnEndpoint,
    addr: String,
    server_name: String,
    verify_certificates: bool,
    pinned_cert_der: Option<Vec<u8>>,
) -> Result<QuinnConnection> {
    // Ensure crypto provider is installed (required for rustls 0.23+)
    let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();

    let socket_addr: SocketAddr = addr.parse()
        .context("Invalid server address")?;

    let tls_config = if verify_certificates {
        if let Some(pinned_cert) = pinned_cert_der {
            let verifier = crate::PinnedCertVerifier::new(pinned_cert);
            rustls::ClientConfig::builder()
                .dangerous()
                .with_custom_certificate_verifier(Arc::new(verifier))
                .with_no_client_auth()
        } else {
            let root_cert_store = rustls::RootCertStore::empty();
            rustls::ClientConfig::builder()
                .with_root_certificates(root_cert_store)
                .with_no_client_auth()
        }
    } else {
        rustls::ClientConfig::builder()
            .dangerous()
            .with_custom_certificate_verifier(Arc::new(crate::InsecureVerifier))
            .with_no_client_auth()
    };

    let client_config = quinn::crypto::rustls::QuicClientConfig::try_from(tls_config)
        .context("Failed to create QUIC client config")?;

    let connection = endpoint.inner
        .connect_with(quinn::ClientConfig::new(Arc::new(client_config)), socket_addr, &server_name)
        .context("Failed to initiate connection")?
        .await
        .context("Connection failed")?;

    Ok(QuinnConnection { inner: connection })
}

/// Connect to a server (legacy API with insecure defaults)
#[frb]
pub async fn connect_to_server_insecure(
    endpoint: QuinnEndpoint,
    addr: String,
    server_name: String,
) -> Result<QuinnConnection> {
    connect_to_server(endpoint, addr, server_name, false, None).await
}

// ============================================================================
// Stream Operations
// ============================================================================

/// Open a bidirectional stream
#[frb]
pub async fn open_bidirectional_stream(
    connection: QuinnConnection,
) -> Result<(QuinnConnection, QuinnSendStream, QuinnRecvStream)> {
    let (send, recv) = connection.inner.open_bi().await
        .context("Failed to open bidirectional stream")?;

    Ok((
        connection,
        QuinnSendStream { inner: send },
        QuinnRecvStream { inner: recv },
    ))
}

/// Open a unidirectional stream
#[frb]
pub async fn open_unidirectional_stream(
    connection: QuinnConnection,
) -> Result<(QuinnConnection, QuinnSendStream)> {
    let send = connection.inner.open_uni().await
        .context("Failed to open unidirectional stream")?;

    Ok((connection, QuinnSendStream { inner: send }))
}

/// Accept a bidirectional stream (SERVER SIDE)
/// Returns Ok(Some(...)) if stream accepted, Ok(None) on timeout, Err on failures
/// This distinguishes timeout from actual errors so caller can handle appropriately
#[frb]
pub async fn accept_bidirectional_stream(
    connection: QuinnConnection,
    timeout_ms: u64,
) -> Result<Option<(QuinnConnection, QuinnSendStream, QuinnRecvStream)>> {
    let result = tokio::time::timeout(
        std::time::Duration::from_millis(timeout_ms),
        connection.inner.accept_bi()
    ).await;

    match result {
        Ok(Ok((send, recv))) => Ok(Some((
            connection,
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
    connection: QuinnConnection,
    timeout_ms: u64,
) -> Result<Option<(QuinnConnection, QuinnRecvStream)>> {
    let result = tokio::time::timeout(
        std::time::Duration::from_millis(timeout_ms),
        connection.inner.accept_uni()
    ).await;

    match result {
        Ok(Ok(recv)) => Ok(Some((
            connection,
            QuinnRecvStream { inner: recv },
        ))),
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
    stream.inner.write_all(&data).await
        .context("Failed to write to stream")?;
    Ok(stream)
}

/// Write all data and finish the stream
#[frb]
pub async fn write_all_and_finish(
    mut stream: QuinnSendStream,
    data: Vec<u8>,
) -> Result<()> {
    stream.inner.write_all(&data).await
        .context("Failed to write to stream")?;
    stream.inner.finish()
        .context("Failed to finish stream")?;
    Ok(())
}

/// Finish a send stream (half-close)
#[frb]
pub async fn finish_stream(mut stream: QuinnSendStream) -> Result<()> {
    stream.inner.finish()
        .context("Failed to finish stream")?;
    Ok(())
}

/// Read data from a receive stream
/// Returns (stream, Option<data>) - None indicates stream ended cleanly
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
        Err(e) => {
            // Propagate actual error - don't swallow connection failures
            Err(e).context("Failed to read from stream")
        }
    }
}

/// Read all data from a stream until end
#[frb]
pub async fn read_stream_to_end(
    mut stream: QuinnRecvStream,
    max_len: u64,
) -> Result<(QuinnRecvStream, Vec<u8>)> {
    let data = stream.inner.read_to_end(max_len as usize).await
        .context("Failed to read stream to end")?;
    Ok((stream, data))
}

// ============================================================================
// Connection Info
// ============================================================================

/// Get the remote address of a connection
#[frb]
pub async fn get_remote_address(connection: QuinnConnection) -> Result<String> {
    Ok(connection.inner.remote_address().to_string())
}

/// Get the stable ID of a connection
#[frb]
pub async fn get_connection_id(connection: QuinnConnection) -> Result<u64> {
    Ok(connection.inner.stable_id() as u64)
}

/// Close a connection
#[frb]
pub async fn close_connection(
    connection: QuinnConnection,
    error_code: u32,
    reason: String,
) -> Result<()> {
    connection.inner.close(VarInt::from_u32(error_code), reason.as_bytes());
    Ok(())
}

/// Check if connection is still alive
#[frb]
pub async fn is_connection_alive(connection: QuinnConnection) -> Result<bool> {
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
pub async fn send_datagram(
    connection: QuinnConnection,
    data: Vec<u8>,
) -> Result<QuinnConnection> {
    use bytes::Bytes;
    connection.inner.send_datagram(Bytes::from(data))
        .context("Failed to send datagram")?;
    Ok(connection)
}

/// Read an unreliable datagram
/// Returns (connection, Option<data>) - connection returned for reuse
#[frb]
pub async fn read_datagram(
    connection: QuinnConnection,
) -> Result<(QuinnConnection, Option<Vec<u8>>)> {
    match connection.inner.read_datagram().await {
        Ok(data) => Ok((connection, Some(data.to_vec()))),
        Err(e) => {
            // Check if this is a "no datagram available" vs actual error
            if e.to_string().contains("no datagram") {
                Ok((connection, None))
            } else {
                bail!("Failed to read datagram: {}", e);
            }
        }
    }
}

/// Get maximum datagram size
#[frb]
pub async fn get_max_datagram_size(connection: QuinnConnection) -> Result<Option<u64>> {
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
    let cert = params.self_signed(&key_pair)
        .context("Failed to generate certificate")?;

    let cert_der = cert.der().to_vec();
    let key_der = key_pair.serialize_der();

    Ok((cert_der, key_der))
}