# flutter_quinn

[![CI](https://github.com/jibuji/flutter_quinn/actions/workflows/ci.yml/badge.svg)](https://github.com/jibuji/flutter_quinn/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Custom QUIC plugin for Flutter using the Quinn Rust library with **full server support**.

## Why This Exists

flutter_quic 1.0.0 lacks critical server-side APIs:
- No `acceptConnection()` — cannot receive incoming connections
- No `acceptBidirectionalStream()` — cannot receive incoming streams
- No `acceptUnidirectionalStream()` — cannot receive data streams

This plugin provides the complete QUIC API that flutter_quic is missing.

## Features

- Full server support with connection acceptance
- Bidirectional and unidirectional stream acceptance
- TLS 1.3 encryption built-in (rustls)
- Self-signed certificate generation
- Certificate pinning for TOFU (Trust On First Use)
- System CA certificate verification
- Unreliable datagram support
- Cross-platform: Android, iOS, macOS, Windows, Linux

## Quick Start

### 1. Install Prerequisites

- Rust toolchain (`rustup`)
- Flutter SDK ≥ 3.x
- `flutter_rust_bridge_codegen` (`cargo install flutter_rust_bridge_codegen`)

### 2. Generate FFI Bindings

```bash
cd flutter_quinn
flutter_rust_bridge_codegen generate
```

### 3. Build Rust Library

```bash
# Current platform
cargo build --release

# Cross-compile examples
cargo build --release --target aarch64-linux-android     # Android ARM64
cargo build --release --target aarch64-apple-ios          # iOS
cargo build --release --target x86_64-pc-windows-msvc    # Windows
```

### 4. Run Tests

```bash
# Rust E2E tests
cargo test

# Dart unit tests (mock-based, no native build needed)
flutter test test/rust_quinn_test.dart
```

## Usage

### API Layers

Use the **facade layer** only in application code:

| Layer | Purpose |
|-------|---------|
| **Facade layer** | Default Flutter-facing API (`RustQuinnFacade`, `QuicEndpointHandle`, `QuicConnectionHandle`, etc.) |
| Generated FRB layer | Internal compatibility surface; not for app use |

```dart
import 'package:rust_quinn/rust_quinn.dart';
```

Facade calls auto-initialize the FRB runtime on first use. You may call `RustQuinnFacade.init()` explicitly during startup, but it is not required.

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
  if (connection == null) continue;
  _handleConnection(connection);
}
```

### Client

```dart
final client = await RustQuinnFacade.createClientEndpoint();

// Insecure (development only)
final conn = await client.connectInsecure(
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
);

// Pinned certificate (TOFU)
final pinnedConn = await client.connectPinned(
  addr: '192.168.1.100:57620',
  serverName: 'MyDevice',
  pinnedCertDer: expectedCertDer,
);

// System CA
final systemConn = await client.connect(
  addr: 'example.com:443',
  serverName: 'example.com',
  tls: const QuicTlsConfig.system(),
);

final stream = await conn.openBidirectionalStream();
await stream.send.writeAllAndFinish(Uint8List.fromList([1, 2, 3, 4]));
final data = await stream.recv.readToEnd(maxLen: 1024 * 1024);
```

### Datagrams

```dart
final maxDatagramSize = await conn.getMaxDatagramSize();
if (maxDatagramSize != null) {
  await conn.sendDatagram(Uint8List.fromList([1, 2, 3]));
}

// Blocks until a datagram arrives or connection is lost
final datagram = await conn.readDatagram();
```

## Architecture

```
Flutter App
    │
    ▼
┌─────────────────────────────────────────────────────┐
│  Facade Layer (lib/src/facade.dart)                  │
│  RustQuinnFacade · QuicEndpointHandle               │
│  QuicConnectionHandle · QuicSendStreamHandle         │
│  QuicRecvStreamHandle · QuicBidirectionalStream      │
└────────────────────────┬────────────────────────────┘
                         │ flutter_rust_bridge (FFI)
                         ▼
┌─────────────────────────────────────────────────────┐
│  Rust Core (src/)                                    │
│  ┌─────────────┐  ┌──────────────┐  ┌────────────┐ │
│  │ Server APIs │  │ Client APIs  │  │ Stream I/O │ │
│  │ accept_conn │  │ connect      │  │ read/write │ │
│  │ accept_bi   │  │ open_bi/uni  │  │ finish     │ │
│  └─────────────┘  └──────────────┘  └────────────┘ │
│                       │                              │
│                       ▼                              │
│              ┌─────────────────┐                     │
│              │ Quinn (QUIC)    │                     │
│              │   ┌───────────┐ │                     │
│              │   │ rustls    │ │                     │
│              │   │ (TLS 1.3) │ │                     │
│              │   └───────────┘ │                     │
│              └─────────────────┘                     │
└─────────────────────────────────────────────────────┘
```

See [Architecture Documentation](docs/ARCHITECTURE.md) for full details.

## API Reference

### API Contracts

- `acceptConnection(timeout)` throws `QuicAcceptTimeoutException` on timeout.
- `acceptConnectionOrNull(timeout)` returns `null` on timeout — preferred for server loops.
- `readToEnd(maxLen)` treats `maxLen` as the total allowed payload size, not per-chunk. Throws `QuicReadOverflowException` if exceeded.
- `read(maxLen)` / `readToEnd(maxLen)` surface peer resets as `QuicRecvResetException`.
- `readDatagram()` blocks until a datagram arrives or the connection is lost.
- `connection.remoteAddress` and `connection.connectionId` are synchronous cached properties.
- `close(errorCode)` / `reset(errorCode)` require unsigned 32-bit values.
- All handles provide `dispose()` and `isDisposed`.

### TLS Modes

| Mode | Config | Use Case |
|------|--------|----------|
| Insecure | `QuicTlsConfig.insecure()` | Local development only |
| Pinned | `QuicTlsConfig.pinned(certDer)` | Self-signed certs, TOFU |
| System CA | `QuicTlsConfig.system()` | Production with trusted CAs |

### Exception Hierarchy

| Exception | Trigger |
|-----------|---------|
| `QuicAcceptTimeoutException` | Connection accept timeout |
| `QuicConnectionLostException` | Connection dropped (see `kind` field) |
| `QuicConnectionClosedException` | Operation on closed connection |
| `QuicSendStreamStateException` | Write to finished/reset/disposed stream |
| `QuicRecvStreamStateException` | Read from closed/disposed stream |
| `QuicRecvResetException` | Peer reset receive stream |
| `QuicReadOverflowException` | `readToEnd` exceeded maxLen |

### Connection Loss Kinds

`QuicConnectionLostException.kind` values: `versionMismatch`, `transportError`, `connectionClosed`, `applicationClosed`, `reset`, `timedOut`, `locallyClosed`, `cidsExhausted`, `unknown`.

## Server Behavior

The connection accept queue is bounded to 32 pending connections. When full, new connections are silently dropped with a warning log. This prevents unbounded memory growth under connection floods.

## Platform Support

| Platform | Target | Requirements |
|----------|--------|--------------|
| Android | `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android` | NDK r25+ |
| iOS | `aarch64-apple-ios`, `aarch64-apple-ios-sim` | Xcode 14+ |
| macOS | `aarch64-apple-darwin`, `x86_64-apple-darwin` | Xcode 14+ |
| Windows | `x86_64-pc-windows-msvc` | Visual Studio 2022 |
| Linux | `x86_64-unknown-linux-gnu` | No extra deps (uses rustls) |
| Web | — | Not supported (Quinn requires native networking) |

## Troubleshooting

### FFI bindings not generated

Run `flutter_rust_bridge_codegen generate` in the plugin directory.

### Linker errors on Linux

The Linux build uses rustls (pure Rust TLS) and has no OpenSSL dependency. If you see linker errors, ensure `cargo build --release` completed successfully.

### iOS build fails

Run `pod install` in the `ios` directory.

### Windows build fails

Ensure Visual Studio 2022 with C++ workload is installed and `rustup target add x86_64-pc-windows-msvc`.

## License

MIT
