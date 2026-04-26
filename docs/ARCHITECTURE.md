# Architecture

flutter_quinn is a Flutter plugin that wraps Rust's Quinn QUIC library, exposed to Dart via Flutter Rust Bridge (FRB v2).

## Layer Overview

```
Flutter Application
        │
        ▼
┌───────────────────────────────┐
│      Dart Facade Layer        │  lib/src/facade.dart
│  (Stable public API)          │
└───────────────┬───────────────┘
                │  FRB FFI
                ▼
┌───────────────────────────────┐
│    FRB Generated Layer        │  lib/src/generated/
│  (Auto-generated bindings)    │
└───────────────┬───────────────┘
                │
                ▼
┌───────────────────────────────┐
│      Rust Core                │  src/
│  ┌─────────────────────────┐  │
│  │  api/mod.rs             │  │  FFI-exposed functions
│  │  lib.rs                 │  │  Init, cert verifiers
│  │  frb_generated.rs       │  │  FRB boilerplate
│  └─────────────────────────┘  │
│              │                 │
│              ▼                 │
│  ┌─────────────────────────┐  │
│  │  Quinn 0.11             │  │  QUIC protocol
│  │    └─ rustls 0.23       │  │  TLS 1.3
│  └─────────────────────────┘  │
└───────────────────────────────┘
```

## Rust Layer

### Entry Point (`src/lib.rs`)

- `init()` — Called by FRB during setup. Installs the `aws_lc_rs` crypto provider and configures tracing (per-platform: `tracing-android` on Android, `tracing-subscriber` elsewhere).
- `InsecureVerifier` — Accepts any certificate. Development only.
- `PinnedCertVerifier` — Byte-for-byte cert comparison with proper TLS signature verification via the installed crypto provider.

### API Module (`src/api/mod.rs`)

All functions annotated with `#[frb]` are exposed to Dart. Opaque types wrap Quinn primitives:

| Rust Type | Wraps | Purpose |
|-----------|-------|---------|
| `QuinnEndpoint` | `quinn::Endpoint` | Client or server endpoint |
| `QuinnConnection` | `quinn::Connection` | Established QUIC connection |
| `QuinnSendStream` | `quinn::SendStream` | Unidirectional send half |
| `QuinnRecvStream` | `quinn::RecvStream` | Unidirectional receive half |
| `QuinnServerConfig` | `QuicServerConfig` | TLS config for server endpoints |

Inner fields are `#[frb(ignore)]` to prevent Dart from accessing raw Quinn types.

#### Server API Flow

1. `create_server_config(cert, key)` → `QuinnServerConfig`
2. `create_server_endpoint(addr, config)` → `QuinnEndpoint`
   - Spawns a background tokio task that accepts incoming connections into a bounded `mpsc::channel(32)`
3. `accept_connection(endpoint, timeout_ms)` → `Option<(QuinnConnection, remote_addr, conn_id)>`
4. `accept_bidirectional_stream(conn, timeout_ms)` / `accept_unidirectional_stream(conn, timeout_ms)`

#### Client API Flow

1. `create_client_endpoint()` → `QuinnEndpoint`
2. `connect_to_server(endpoint, addr, server_name, verify, pinned_cert)` → `(QuinnConnection, remote_addr, conn_id)`
   - TLS mode determined by `verify_certificates` + `pinned_cert_der` parameters
   - `verify=false` → InsecureVerifier
   - `verify=true, pinned=some` → PinnedCertVerifier
   - `verify=true, pinned=none` → System CA via `rustls_native_certs`

#### Stream I/O Pattern

Rust stream types are consumed by value and returned:

```rust
fn write_to_stream(stream: QuinnSendStream, data: Vec<u8>) -> Result<QuinnSendStream>
fn read_from_stream(stream: QuinnRecvStream, max_len: u64) -> Result<(QuinnRecvStream, Option<Vec<u8>>)>
```

This is because Quinn's `SendStream::write_all` and `RecvStream::read` take `&mut self`, and FRB needs ownership transfer for proper FFI semantics.

#### Error Format

Rust errors use structured prefixes parsed by the Dart facade:

| Prefix | Meaning |
|--------|---------|
| `quic_connection_lost:<kind>:<detail>` | Connection dropped |
| `quic_recv_reset:<error_code>` | Peer reset receive stream |
| `quic_send_stopped:<error_code>` | Peer stopped send stream |
| `quic_send_closed_stream` | Write to finished stream |
| `quic_recv_closed_stream` | Read from finished stream |

## Dart Facade Layer (`lib/src/facade.dart`)

### Handle Classes

Each Rust opaque type has a corresponding Dart handle that:
- Wraps the generated FRB type
- Tracks disposal state (`isDisposed`)
- Provides idempotent `dispose()`
- Guards operations against disposed/closed state

| Dart Handle | Rust Type | State Tracking |
|-------------|-----------|----------------|
| `QuicServerConfigHandle` | `QuinnServerConfig` | disposed |
| `QuicEndpointHandle` | `QuinnEndpoint` | disposed |
| `QuicConnectionHandle` | `QuinnConnection` | disposed, locallyClosed |
| `QuicSendStreamHandle` | `QuinnSendStream` | disposed, terminalState (finished/reset) |
| `QuicRecvStreamHandle` | `QuinnRecvStream` | disposed, eof, bufferedData |
| `QuicBidirectionalStream` | send + recv | delegates to both halves |

### Auto-Initialization

`RustQuinnFacade._ensureInitialized()` lazily calls `RustLib.init()` on first use. Tests can inject mocks via `initMock(api: ...)`.

### Error Mapping

The facade parses Rust error strings into typed Dart exceptions:

```
Rust error string → _mapConnectionLossError → QuicConnectionLostException
Rust error string → _mapRecvReadError      → QuicRecvResetException / QuicRecvStreamStateException
Rust error string → _mapSendWriteError     → QuicSendStreamStateException / QuicConnectionLostException
```

Legacy error message patterns are also matched for backward compatibility.

### Receive Stream Buffering

`QuicRecvStreamHandle` buffers data from `readFromStream` and supports both chunked reads (`read(maxLen)`) and full reads (`readToEnd(maxLen)`). `readToEnd` checks for overflow by attempting one extra byte read after reaching `maxLen`.

## Platform Layer

Each platform directory (`android/`, `ios/`, etc.) contains minimal plugin registration code. The build system:

1. Compiles the Rust library as a static library (`librust_quinn.a` / `rust_quinn.lib`)
2. Links it with the platform plugin via CMake/Xcode/Gradle
3. Platform code registers the Flutter FFI plugin — no business logic

### Linux (`linux/CMakeLists.txt`)

Links `target/release/librust_quinn.a` with `-ldl -lpthread`. Uses rustls exclusively (no OpenSSL).

### Windows (`windows/CMakeLists.txt`)

Links `target/release/rust_quinn.lib` with standard Windows system libraries.

## Flutter Rust Bridge Configuration (`flutter_rust_bridge.yaml`)

```yaml
rust_input: crate::api    # Functions in src/api/mod.rs
rust_root: .
dart_output: lib/src/generated
c_output: target/rust_quinn.h
```

After modifying `src/api/mod.rs`, regenerate with `flutter_rust_bridge_codegen generate`.

## Key Dependencies

| Crate | Version | Purpose |
|-------|---------|---------|
| `quinn` | 0.11 | QUIC protocol implementation |
| `rustls` | 0.23 | TLS 1.3 (with `aws_lc_rs` crypto) |
| `rustls-native-certs` | 0.8 | System CA certificate loading |
| `tokio` | 1 | Async runtime (multi-thread) |
| `rcgen` | 0.13 | Self-signed cert generation |
| `flutter_rust_bridge` | =2.12.0 | Dart-Rust FFI bridge |
| `time` | =0.3.36 | Pinned for Quinn compatibility |
