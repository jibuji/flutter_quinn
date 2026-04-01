# rust_quinn

Custom QUIC plugin for Flutter using the Quinn Rust library with **full server support**.

## Why This Exists

flutter_quic 1.0.0 lacks critical server-side APIs:
- No `acceptConnection()` - cannot receive incoming connections
- No `acceptBidirectionalStream()` - cannot receive incoming streams
- No `acceptUnidirectionalStream()` - cannot receive data streams

This plugin provides the complete QUIC API that flutter_quic is missing.

## Features

- ✅ Full server support with connection acceptance
- ✅ Bidirectional and unidirectional stream acceptance
- ✅ TLS 1.3 encryption built-in
- ✅ Self-signed certificate generation
- ✅ Certificate pinning for TOFU (Trust On First Use)
- ✅ Cross-platform: Android, iOS, macOS, Windows, Linux

## Quick Start

### 1. Generate FFI Bindings

```bash
cd rust_quinn
flutter_rust_bridge_codegen generate
```

### 2. Build Rust Library

```bash
# For the current platform
cargo build --release

# For Android (requires NDK)
cargo build --release --target aarch64-linux-android
cargo build --release --target armv7-linux-androideabi
cargo build --release --target x86_64-linux-android

# For iOS
cargo build --release --target aarch64-apple-ios
cargo build --release --target aarch64-apple-ios-sim

# For macOS
cargo build --release --target aarch64-apple-darwin
cargo build --release --target x86_64-apple-darwin

# For Windows
cargo build --release --target x86_64-pc-windows-msvc

# For Linux
cargo build --release --target x86_64-unknown-linux-gnu
```

### 3. Run Tests

```bash
# Rust unit tests
cargo test

# Dart integration tests
flutter test test/rust_quinn_test.dart
```

## Usage

### API Layers

Application code should use the façade layer only:

| Layer | Purpose | Current shape |
|-------|---------|---------------|
| Façade layer | Default Flutter-facing API | stable-handle wrapper API such as `RustQuinnFacade.createClientEndpoint()`, `endpoint.connect()`, `connection.openBidirectionalStream()` |
| Generated FRB layer | Compatibility / maintenance layer | top-level Dart functions used by the façade implementation |

The default package entrypoint now exports the façade layer only:

```dart
import 'package:rust_quinn/rust_quinn.dart';
```

The generated FRB layer remains available only as a compatibility surface for maintenance, migration, or debugging. Normal Flutter code should not depend on it directly.

Façade calls auto-initialize the FRB runtime on first use. You may still call `RustQuinnFacade.init()` explicitly if you want to warm up the library during app startup, but normal application code does not need to do so before calling the public API.

### API Contracts

- `acceptConnection(timeout: ...)` throws `QuicAcceptTimeoutException`, which is also a `TimeoutException`, when no incoming connection is accepted before the timeout expires.
- `acceptConnectionOrNull(timeout: ...)` returns `null` for that same timeout case and is the preferred polling-style API for server loops.
- A client endpoint handle remains reusable across multiple `connect*()` calls.
- `readToEnd(maxLen: ...)` treats `maxLen` as the total allowed payload size for the whole read, not a per-chunk size.
- `readToEnd(maxLen: ...)` throws `QuicReadOverflowException` if the peer sends more than `maxLen` bytes before EOF.
- `read(maxLen: ...)` / `readToEnd(maxLen: ...)` surface peer stream resets as `QuicRecvResetException`.
- `read(maxLen: ...)` can surface recv stream state issues such as closed streams as `QuicRecvStreamStateException`.
- `readDatagram()` blocks until a datagram arrives or the connection is lost — it never returns "no data available".
- `connection.remoteAddress` and `connection.connectionId` are synchronous properties (cached at connection creation).
- `connect(..., tls: const QuicTlsConfig.system())` now attempts certificate verification against system root certificates in the Rust layer.
- `QuicTlsConfig.system()` is expected to reject self-signed or otherwise untrusted certificates unless the platform trust store already trusts them.
- System root loading currently depends on what the target platform exposes to `rustls-native-certs`; if no usable roots are available, connect fails from the native layer instead of being pre-rejected by the façade.
- `read(maxLen: ...)` and `readToEnd(maxLen: ...)` require `maxLen > 0`.
- `close(errorCode: ...)` and `reset(errorCode: ...)` require an unsigned 32-bit value.
- `QuicServerConfigHandle`, `QuicEndpointHandle`, `QuicConnectionHandle`, `QuicSendStreamHandle`, `QuicRecvStreamHandle`, and `QuicBidirectionalStream` now all provide explicit `dispose()`.
- All façade handles now provide `isDisposed` so callers can check whether the local handle has already been explicitly released.
- Using a closed connection now throws `QuicConnectionClosedException`.
- `connection.close()` performs a protocol-level close, while `connection.dispose()` releases only the local handle and does not add graceful-close semantics.
- Writing to a send stream after `finish()` or `reset()` throws `QuicSendStreamStateException`.
- `finish()` / `reset()` may still be used on an already-open send handle after `connection.close()` to mark the local send handle terminal state.
- Writing to a disposed send stream throws `QuicSendStreamStateException(state: 'disposed', ...)`.
- Writing to an existing send stream after connection loss or local connection close now surfaces `QuicConnectionLostException`.
- Reading from a disposed receive stream throws `QuicRecvStreamStateException(state: 'disposed', ...)`.
- Receive-side connection loss, including peer close surfaced through reads or datagram reads, is normalized to `QuicConnectionLostException`.
- `QuicConnectionLostException` is the intentionally shared umbrella type for stream/datagram/peer-close connection-loss scenarios; callers should branch on `kind` instead of expecting many narrower subclasses.

### Server

```dart
import 'dart:typed_data';
import 'package:rust_quinn/rust_quinn.dart';

final (:certDer, :keyDer) = await RustQuinnFacade.generateSelfSignedCert(
  commonName: 'MyDevice',
);

final config = await RustQuinnFacade.createServerConfig(
  certDer: certDer,
  keyDer: keyDer,
);

final server = await RustQuinnFacade.createServerEndpoint(
  addr: '0.0.0.0:57620',
  config: config,
);

while (true) {
  final connection = await server.acceptConnectionOrNull(
    timeout: const Duration(seconds: 5),
  );
  if (connection == null) {
    continue;
  }
  _handleConnection(connection);
}
```

### Client

```dart
final client = await RustQuinnFacade.createClientEndpoint();

final connection = await client.connectInsecure(
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
);

final pinnedConnection = await client.connectPinned(
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
  pinnedCertDer: expectedCertDer,
);

final stream = await connection.openBidirectionalStream();
await stream.send.writeAllAndFinish(
  Uint8List.fromList([1, 2, 3, 4]),
);

final data = await stream.recv.readToEnd(
  maxLen: 1024 * 1024,
);
```

`readToEnd(maxLen: ...)` treats `maxLen` as the total number of bytes allowed for the full read. If the peer sends more data before EOF, the façade throws an error instead of returning a silently truncated or oversized payload.

For non-blocking-style server accept loops, prefer `acceptConnectionOrNull(...)`. The plain `acceptConnection(...)` method is intended for cases where a timeout should be surfaced as a real error.

### Datagram Notes

```dart
final maxDatagramSize = await connection.getMaxDatagramSize();
if (maxDatagramSize != null) {
  await connection.sendDatagram(Uint8List.fromList([1, 2, 3]));
}
```

**Blocking behavior:** `readDatagram()` blocks until a datagram arrives or the connection is lost. It does not return "no data available" — use it when you expect data or wrap with `Future.timeout()` for timeout-based patterns.

## Server Behavior

### Connection Accept Queue

The server's connection accept queue has a bounded capacity of 32 pending connections. When the queue is full:

- New incoming connections are dropped silently
- A warning log is emitted at the Rust layer (`Accept queue full (32 connections pending), dropping connection`)
- The dropped connection receives no acknowledgment from this server

This design prevents unbounded memory growth under connection flood scenarios. Monitor queue pressure by tracking how quickly `acceptConnectionOrNull()` returns.

## Error Handling

### Connection Loss Kinds

The `QuicConnectionLostException.kind` field indicates why the connection was lost:

| Kind | Meaning |
|------|---------|
| `versionMismatch` | QUIC version negotiation failed |
| `transportError` | Protocol-level transport error |
| `connectionClosed` | Connection closed by peer (local close) |
| `applicationClosed` | Application-level close from peer |
| `reset` | Connection reset abruptly |
| `timedOut` | Connection timed out |
| `locallyClosed` | Locally initiated close |
| `cidsExhausted` | Connection IDs exhausted |
| `unknown` | Unrecognized error type |

### Rust Layer Error Format

Errors from the Rust layer use structured prefixes:

- `quic_connection_lost:<kind>:<detail>` — connection was lost
- `quic_recv_reset:<error_code>` — receive stream reset by peer
- `quic_send_stopped:<error_code>` — send stream stopped by peer
- `quic_send_closed_stream` — writing to closed stream
- `quic_recv_closed_stream` — reading from closed stream

The façade layer parses these into typed exceptions (`QuicConnectionLostException`, `QuicRecvResetException`, etc.) with parsed fields.

## Security

### Certificate Verification

The façade exposes three TLS modes conceptually:

1. **Insecure** (`verifyCertificates: false`) - Accepts all certificates. Use only for local development.

2. **Pinned** (`verifyCertificates: true, pinnedCertDer: [...]`) - Verifies the server presents exactly the expected certificate. Use for TOFU (Trust On First Use).

3. **System CA** (`QuicTlsConfig.system()`) - Uses the native Rust client path to load system root certificates and verify the server against them.

For local self-signed servers, prefer `connectPinned(...)` or `connectInsecure(...)`. `QuicTlsConfig.system()` is intended for certificates that chain to a trust anchor already available in the platform trust store.

The examples below use the façade API exported by the default package entrypoint.

### TOFU Flow

```dart
final endpoint = await RustQuinnFacade.createClientEndpoint();

// First connection: accept any self-signed cert and store it
final connection = await endpoint.connectInsecure(
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
);

// Get the server's certificate (you'd implement this)
final serverCert = await getServerCertificate(connection);

// Store for future connections
await storeTrustedCert(deviceId, serverCert);

// Future connections: verify against stored cert
final trustedCert = await loadTrustedCert(deviceId);
final pinnedConnection = await endpoint.connectPinned(
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
  pinnedCertDer: trustedCert,
);
```

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────┐
│                          Flutter App (LocalChat)                        │
│                                    │                                     │
│                                    ▼                                     │
│  ┌───────────────────────────────────────────────────────────────────┐  │
│  │                    rust_quinn.dart (Dart API)                     │  │
│  │  - RustQuinnFacade, QuicEndpointHandle, QuicConnectionHandle      │  │
│  │  - QuicSendStreamHandle, QuicRecvStreamHandle                     │  │
│  └───────────────────────────────────────────────────────────────────┘  │
│                                    │                                     │
│                                    ▼ flutter_rust_bridge (FFI)          │
│  ┌───────────────────────────────────────────────────────────────────┐  │
│  │                    lib.rs (Rust)                                   │  │
│  │  ┌────────────────┐  ┌────────────────┐  ┌────────────────────┐  │  │
│  │  │ Server APIs    │  │ Client APIs    │  │ Stream I/O         │  │  │
│  │  │ - accept_conn  │  │ - connect      │  │ - write            │  │  │
│  │  │ - accept_bi    │  │ - open_bi      │  │ - read             │  │  │
│  │  │ - accept_uni   │  │ - open_uni     │  │ - finish           │  │  │
│  │  └────────────────┘  └────────────────┘  └────────────────────┘  │  │
│  │                                │                                   │  │
│  │                                ▼                                   │  │
│  │  ┌────────────────────────────────────────────────────────────┐   │  │
│  │  │                    Quinn (QUIC)                             │   │  │
│  │  │  ┌──────────────────────────────────────────────────────┐  │   │  │
│  │  │  │                 rustls (TLS 1.3)                      │  │   │  │
│  │  │  │  - InsecureVerifier (development)                      │  │   │  │
│  │  │  │  - PinnedCertVerifier (TOFU)                           │  │   │  │
│  │  │  └──────────────────────────────────────────────────────┘  │   │  │
│  │  └────────────────────────────────────────────────────────────┘   │  │
│  └───────────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────┘
```

## Platform Support

| Platform | Status | Notes |
|----------|--------|-------|
| Android | ✅ Supported | Requires NDK r25+ |
| iOS | ✅ Supported | Requires Xcode 14+ |
| macOS | ✅ Supported | Requires Xcode 14+ |
| Windows | ✅ Supported | Requires Visual Studio 2022 |
| Linux | ✅ Supported | Requires OpenSSL dev packages |
| Web | ❌ Not Supported | Quinn requires native networking |

## Troubleshooting

### FFI bindings not generated

Run `flutter_rust_bridge_codegen generate` in the plugin directory.

### Linker errors on Linux

Install OpenSSL development packages:
```bash
sudo apt-get install libssl-dev pkg-config
```

### iOS build fails

Ensure you have run `pod install` in the `ios` directory.

### Windows build fails

Ensure you have:
1. Visual Studio 2022 with C++ workload
2. Rust target: `rustup target add x86_64-pc-windows-msvc`

## License

MIT
