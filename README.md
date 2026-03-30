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

### Server

```dart
import 'package:rust_quinn/rust_quinn.dart';

// Generate or load certificate
final (certDer, keyDer) = await RustQuinn.generateSelfSignedCert('MyDevice');

// Create server config
final config = await RustQuinn.createServerConfig(
  certDer: certDer,
  keyDer: keyDer,
);

// Create and start server
final endpoint = await RustQuinn.createServerEndpoint(
  addr: '0.0.0.0:57620',
  config: config,
);

// Accept incoming connections (the key missing API in flutter_quic!)
while (true) {
  final connection = await RustQuinn.acceptConnection(endpoint, timeoutMs: 5000);
  if (connection != null) {
    // Handle new connection
    _handleConnection(connection);
  }
}
```

### Client

```dart
// Create client
final endpoint = await RustQuinn.createClientEndpoint();

// Connect to server (insecure mode for local development)
final connection = await RustQuinn.connect(
  endpoint: endpoint,
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
  verifyCertificates: false,  // For self-signed certs
  pinnedCertDer: null,
);

// For production with certificate pinning (TOFU)
final connection = await RustQuinn.connect(
  endpoint: endpoint,
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
  verifyCertificates: true,
  pinnedCertDer: expectedCertDer,  // Pin to expected certificate
);

// Open stream and send data
final (send, recv) = await RustQuinn.openBidirectionalStream(connection);
await RustQuinn.writeAllAndFinish(send, [1, 2, 3, 4]);

// Read response
final (_, data) = await RustQuinn.readStreamToEnd(recv, maxLen: 1024 * 1024);
```

## API Reference

### Server APIs (the key missing APIs from flutter_quic!)

| Function | Description |
|----------|-------------|
| `createServerConfig()` | Create TLS config from DER cert/key |
| `createServerEndpoint()` | Create server that accepts connections |
| `acceptConnection()` | **Accept incoming connection** |
| `acceptBidirectionalStream()` | Accept incoming bidirectional stream |
| `acceptUnidirectionalStream()` | Accept incoming unidirectional stream |

### Client APIs

| Function | Description |
|----------|-------------|
| `createClientEndpoint()` | Create client endpoint |
| `connect()` | Connect to server with optional certificate verification |
| `openBidirectionalStream()` | Open bidirectional stream |
| `openUnidirectionalStream()` | Open unidirectional stream |

### Stream I/O

| Function | Description |
|----------|-------------|
| `writeToStream()` | Write data to stream |
| `writeAllAndFinish()` | Write and half-close |
| `finishStream()` | Half-close send stream |
| `readFromStream()` | Read chunk from stream |
| `readStreamToEnd()` | Read all stream data |

### Connection Management

| Function | Description |
|----------|-------------|
| `getRemoteAddress()` | Get remote address string |
| `getConnectionId()` | Get stable connection ID |
| `isConnectionAlive()` | Check if connection is still open |
| `closeConnection()` | Close connection with error code |

## Security

### Certificate Verification

The plugin supports three modes:

1. **Insecure** (`verifyCertificates: false`) - Accepts all certificates. Use only for local development.

2. **Pinned** (`verifyCertificates: true, pinnedCertDer: [...]`) - Verifies the server presents exactly the expected certificate. Use for TOFU (Trust On First Use).

3. **System CA** (`verifyCertificates: true, pinnedCertDer: null`) - Uses system CA certificates (not yet fully implemented for self-signed certs).

### TOFU Flow

```dart
// First connection: accept any self-signed cert and store it
final connection = await RustQuinn.connect(..., verifyCertificates: false, ...);

// Get the server's certificate (you'd implement this)
final serverCert = await getServerCertificate(connection);

// Store for future connections
await storeTrustedCert(deviceId, serverCert);

// Future connections: verify against stored cert
final trustedCert = await loadTrustedCert(deviceId);
final connection = await RustQuinn.connect(
  ...,
  verifyCertificates: true,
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
│  │  - QuinnServerConfig, QuinnEndpoint, QuinnConnection              │  │
│  │  - QuinnSendStream, QuinnRecvStream                               │  │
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