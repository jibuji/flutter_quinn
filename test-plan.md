# Comprehensive Test Plan for rust_quinn

## Premise Confirmation

**Premise 1:** rust_quinn has zero test coverage
- **VERIFIED:** No test files exist in repository (`tests/` directory empty)

**Premise 2:** Every public API needs test coverage
- **VERIFIED:** 25+ public functions in `src/api/mod.rs` exposed via FRB

**Premise 3:** Integration tests are critical for this library
- **VERIFIED:** QUIC protocol requires end-to-end testing (server + client)

---

## Problem Statement

The rust_quinn library provides Flutter-Rust Bridge (FRB) bindings for Quinn (QUIC protocol). Currently:
- No unit tests exist
- No integration tests exist
- No test utilities/helpers exist

This is a critical security/correctness library (TLS, encryption, network). Users deserve confidence that the bindings work correctly.

## Current State

**Test Infrastructure:**
- `tests/` directory: EMPTY
- `src/api/mod.rs`: 25+ FRB-exposed functions
- No test utilities for generating certs, managing connections

**Public APIs to Test:**
| Category | Functions |
|----------|-----------|
| Server Config | `create_quinn_server_config`, `generate_self_signed_cert` |
| Server Endpoint | `create_quinn_server_endpoint`, `accept_connection`, `create_connection_stream` |
| Client Endpoint | `create_quinn_client_endpoint`, `connect_to_server`, `connect_to_server_insecure` |
| Stream Ops | `open_bidirectional_stream`, `open_unidirectional_stream`, `accept_bidirectional_stream`, `accept_unidirectional_stream` |
| Stream I/O | `write_to_stream`, `write_all_and_finish`, `finish_stream`, `read_from_stream`, `read_stream_to_end` |
| Connection Info | `get_remote_address`, `get_connection_id`, `close_connection`, `is_connection_alive` |
| Datagrams | `send_datagram`, `read_datagram`, `get_max_datagram_size` |

---

## Test Architecture

### Test Categories

```
┌─────────────────────────────────────────────────────────────────┐
│                    rust_quinn Test Suite                        │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐  │
│  │  Unit Tests     │  │ Integration     │  │  Property       │  │
│  │  (src/api/)     │  │ Tests           │  │  Tests          │  │
│  │                 │  │ (tests/)        │  │                 │  │
│  │  - generate_    │  │ - server+client │  │  - stream       │  │
│  │    self_signed  │  │   e2e           │  │    invariants   │  │
│  │  - create_quinn │  │ - connection    │  │  - data         │  │
│  │    _server_     │  │   lifecycle     │  │    integrity    │  │
│  │    config       │  │ - stream read/  │  │                 │  │
│  │                 │  │   write         │  │                 │  │
│  └─────────────────┘  └─────────────────┘  └─────────────────┘  │
│                                                                  │
│  ┌─────────────────┐  ┌─────────────────┐                       │
│  │  Fuzz Tests     │  │  Performance    │                       │
│  │                 │  │  Benchmarks     │                       │
│  │  - malformed    │  │                 │                       │
│  │    packets      │  │  - throughput   │                       │
│  │  - stream       │  │  - latency      │                       │
│  │    fuzzing      │  │  - memory       │                       │
│  └─────────────────┘  └─────────────────┘                       │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

### Test Utilities (New)

```rust
// tests/utils/mod.rs

/// Test certificate generator
pub fn test_cert() -> (Vec<u8>, Vec<u8>) {
    // Generate fresh cert for each test
    generate_self_signed_cert("test.example.com".to_string()).unwrap()
}

/// Test server setup helper
pub async fn create_test_server(addr: &str) -> Result<QuinnEndpoint> {
    let (cert, key) = test_cert();
    let config = create_quinn_server_config(cert, key).await?;
    create_quinn_server_endpoint(addr.to_string(), config).await
}

/// Test client setup helper
pub async fn create_test_client() -> Result<QuinnEndpoint> {
    create_quinn_client_endpoint().await
}

/// Connection cleanup helper
pub async fn cleanup_connection(conn: QuinnConnection) {
    let _ = close_connection(conn, 0, "test cleanup".to_string()).await;
}
```

---

## Test Cases by Category

### 1. Certificate & Config Tests

| # | Test | Type | Method |
|---|------|------|--------|
| C1 | Generate self-signed cert with valid CN | Happy | Generate cert, verify DER format |
| C2 | Generate cert with empty CN | Edge | Should succeed with default |
| C3 | Create server config with valid cert | Happy | Verify config object created |
| C4 | Create server config with invalid key | Error | Should return error |
| C5 | Create server config with expired cert | Error | Should return error |

### 2. Server Endpoint Tests

| # | Test | Type | Method |
|---|------|------|--------|
| S1 | Create server endpoint on valid address | Happy | Endpoint created, port bound |
| S2 | Create server endpoint on invalid address | Error | Parse error returned |
| S3 | Create server endpoint on occupied port | Error | Bind error returned |
| S4 | Accept connection after client connects | Integration | Connection received |
| S5 | Accept connection timeout | Edge | Timeout error after N ms |
| S6 | Accept multiple sequential connections | Integration | 10 connections accepted |
| S7 | Accept connection on client endpoint | Error | Appropriate error |
| S8 | Connection stream receives connections | Stream | Stream emits connections |
| S9 | Connection stream ends on close | Stream | sink.done() called |

> **Auto-decision:** S10 removed (tests internal Quinn limit, not public API contract)

### 3. Client Endpoint Tests

| # | Test | Type | Method |
|---|------|------|--------|
| C1 | Create client endpoint | Happy | Endpoint created |
| C2 | Connect to valid server | Integration | Connection established |
| C3 | Connect to invalid address | Error | Connection failed |
| C4 | Connect to server not running | Error | Timeout |
| C5 | Connect with certificate verification | Integration | Works with valid cert |
| C6 | Connect with invalid certificate | Error | Verification failed |
| C7 | Connect with pinned certificate | Integration | Works with match |
| C8 | Connect with wrong pinned certificate | Error | Verification failed |
| C9 | Connect with verify_certificates=false | Integration | Insecure connect works |

### 4. Stream Operations Tests

| # | Test | Type | Method |
|---|------|------|--------|
| ST1 | Open bidirectional stream | Integration | Both directions work |
| ST2 | Open unidirectional stream | Integration | Send only |
| ST3 | Accept bidirectional stream on server | Integration | Server receives stream |
| ST4 | Accept unidirectional stream on server | Integration | Server receives stream |
| ST5 | Open stream on closed connection | Error | Appropriate error |
| ST6 | Accept stream timeout | Edge | None returned |

### 5. Stream I/O Tests

| # | Test | Type | Method |
|---|------|------|--------|
| IO1 | Write and read data | Integration | Data matches |
| IO2 | Write and read large data (1MB) | Edge | Handles chunked |
| IO3 | Write_all_and_finish | Integration | Reader gets EOF |
| IO4 | Finish stream (half-close) | Integration | Other side can read |
| IO5 | Read with max_len limit | Edge | Respects limit |
| IO6 | Read from closed stream | Edge | Returns None |
| IO7 | Read_to_end | Integration | Gets all data |
| IO8 | Read_to_end with limit exceeded | Edge | Returns partial + error |

### 6. Connection Info Tests

| # | Test | Type | Method |
|---|------|------|--------|
| I1 | Get remote address | Integration | Returns valid IP:port |
| I2 | Get connection ID | Integration | Returns stable ID |
| I3 | Close connection | Integration | Connection closes |
| I4 | Is connection alive (before close) | Integration | Returns true |
| I5 | Is connection alive (after close) | Integration | Returns false |

### 7. Datagram Tests

| # | Test | Type | Method |
|---|------|------|--------|
| D1 | Send datagram | Integration | Sent successfully |
| D2 | Receive datagram | Integration | Data matches |
| D3 | Send large datagram (>MTU) | Edge | Error or fragmentation |
| D4 | Read datagram when none available | Edge | Returns None |
| D5 | Get max datagram size | Integration | Returns some value |
| D6 | Datagram on connectionless | Error | Appropriate error |

### 8. Error Handling Tests

| # | Test | Type | Method |
|---|------|------|--------|
| E1 | Server closes during read | Integration | Read returns None |
| E2 | Client disconnects during write | Integration | Write errors |
| E3 | Invalid address format | Error | Parse error |
| E4 | TLS handshake failure | Integration | Appropriate error |
| E5 | Connection timeout | Edge | Timeout error |

---

## Test Execution Matrix

```
┌─────────────────────────────────────────────────────────────────────┐
│                     Test Execution Strategy                          │
├─────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  Platform Coverage:                                                  │
│  ─────────────────                                                  │
│  ✓ Linux (primary)                                                  │
│  - macOS (CI)                                                       │
│  - Windows (CI)                                                     │
│                                                                      │
│  Rust Version:                                                      │
│  ────────────                                                       │
│  - Minimum: 1.70 (MSRV)                                             │
│  - Stable: latest                                                   │
│  - Beta: latest                                                     │
│                                                                      │
│  Test Combinations:                                                 │
│  ──────────────────                                                 │
│  1. Unit tests: cargo test --lib                                   │
│  2. Integration: cargo test --test '*'                             │
│  3. All: cargo test                                                 │
│  4. With features: cargo test --all-features                       │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
```

---

## Test Diagram

```
┌─────────────────────────────────────────────────────────────────────┐
│                    Integration Test Flow                            │
├─────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  Server Setup:                                                      │
│  ─────────────                                                      │
│  [generate_self_signed_cert] ──► [create_quinn_server_config]      │
│                                              │                      │
│                                              ▼                      │
│                                    [create_quinn_server_endpoint]   │
│                                              │                      │
│                                              ▼                      │
│                                    [QuinnEndpoint ready]            │
│                                                                      │
│  Client Connect:                                                    │
│  ─────────────                                                      │
│  [create_quinn_client_endpoint] ──► [connect_to_server]            │
│                                              │                      │
│                                              ▼                      │
│                                    [QuinnConnection established]    │
│                                                                      │
│  Data Transfer:                                                     │
│  ─────────────                                                      │
│  [open_bidirectional_stream] ──► [write_to_stream]                 │
│                                              │                      │
│                                              ▼                      │
│                                    [accept_bidirectional_stream]    │
│                                              │                      │
│                                              ▼                      │
│                                    [read_from_stream] ──► verify   │
│                                                                      │
│  Cleanup:                                                           │
│  ────────                                                           │
│  [close_connection] ──► [is_connection_alive = false]              │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
```

---

## What Already Exists

| Sub-problem | Existing Code |
|-------------|---------------|
| Certificate generation | `generate_self_signed_cert()` at `mod.rs:562-579` |
| Internal test helper | `accept_connection_internal()` at `mod.rs:243-266` |
| TLS crypto provider | `rustls::crypto::aws_lc_rs` at `mod.rs:61,295` |

---

## NOT in Scope

- Fuzz testing (requires separate test harness)
- Performance benchmarks (separate crate)
- Dart-side Flutter tests (different repository)
- Cross-platform UI testing

---

## Implementation Plan

### Phase 1: Infrastructure (1 hour)
- [ ] Create `tests/utils/mod.rs` with helpers
- [ ] Leverage existing `accept_connection_internal()` helper at `mod.rs:243-266`
- [ ] Add test dependencies to Cargo.toml

### Phase 2: Unit Tests (1 hour)
- [ ] Certificate generation tests
- [ ] Config creation tests

### Phase 3: Integration Tests (2 hours)
- [ ] Server-client e2e tests (critical path only)
- [ ] Stream read/write tests
- [ ] Connection lifecycle tests

> **Auto-decision applied:** Advanced tests and datagram tests deferred. Focus on critical path for unproven library.

---

## Timeline

- Infrastructure: 1 hour
- Unit tests: 1 hour
- Integration tests: 2 hours
- **Total: 4 hours** (reduced from 8 per /autoplan review)

> **Auto-decision applied:** Timeline reduced to focus on critical paths only.

---

## Success Criteria

| Metric | Target |
|--------|--------|
| Line coverage | >60% (reduced from 80% - thin FRB bindings) |
| API coverage | Critical paths 100%, others as needed |
| Critical path tests | 100% |
| Edge case tests | Core paths only |

> **Auto-decision applied:** Coverage reduced from 80% to 60% per /autoplan CEO review. Thin FRB wrappers don't warrant high coverage. Focus on critical paths.

---

## Engineering Completion Summary

| Dimension | Status | Notes |
|-----------|--------|-------|
| Architecture sound | ✓ | Test helpers + integration tests |
| Test coverage | ✓ | Full plan defined |
| Performance risks | N/A | Not in scope |
| Security | ✓ | TLS/cert tests included |
| Error paths | ✓ | Error handling tests |
| Deployment risk | N/A | Test-only change |

---

## CEO Completion Summary

| Dimension | Status | Notes |
|-----------|--------|-------|
| Premises valid | ✓ | All 3 verified |
| Right problem | ✓ | Zero test coverage is real issue |
| Scope calibration | ✓ | Integration tests prioritized |
| Alternatives explored | ✓ | Various test patterns considered |
| Competitive risk | N/A | Internal library |
| 6-month trajectory | ✓ | Foundation for confidence |

---

## Decision Audit Trail

| # | Phase | Decision | Classification | Principle | Rationale |
|---|-------|----------|-----------|-----------|-----------|
| 1 | Plan | Include integration tests | Auto-decide | P1 | QUIC requires e2e testing |
| 2 | Plan | Unit + Integration split | Auto-decide | P1 | Different test patterns |
| 3 | Plan | Reduce coverage 80%→60% | Auto-decide | P5 | Thin FRB wrappers don't warrant 80% |
| 4 | Plan | Reduce timeline 8h→4h | Auto-decide | P3 | Pragmatic: focus on critical paths |
| 5 | Plan | Remove S10 backpressure | Auto-decide | P5 | Tests internal Quinn limit, not public API |
| 6 | Plan | Leverage existing helper | Auto-decide | P4 | Don't duplicate what's already there |