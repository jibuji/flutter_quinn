<!-- /autoplan restore point: /home/buji/.gstack/projects/rust_quinn/main-autoplan-restore-20260331-120221.md -->

# Plan: Complete E2E Tests for rust_quinn

## Problem Statement

The rust_quinn library provides Flutter-Rust Bridge bindings for Quinn (QUIC protocol). It currently has 22 tests but lacks end-to-end coverage for critical paths:
- Stream I/O operations (write, read, finish)
- Server-side stream acceptance (accept_bidirectional_stream)
- Unidirectional streams
- Datagram operations
- Connection close lifecycle

## Current State

**Existing tests (22 total in src/lib.rs):**
- Certificate generation (4 tests)
- Server config creation (3 tests)
- Server endpoint creation (3 tests)
- Client endpoint creation (1 test)
- Connection establishment (4 tests)
- Multi-accept regression test (1 test)
- Stream opening (1 test - open_bidirectional_stream only)
- Error handling (3 tests)

**Missing coverage:**
- Stream I/O: write_to_stream, read_from_stream, write_all_and_finish, read_stream_to_end, finish_stream
- Server stream accept: accept_bidirectional_stream, accept_unidirectional_stream
- Unidirectional streams: open_unidirectional_stream
- Datagram operations: send_datagram, read_datagram, get_max_datagram_size
- Connection lifecycle: close_connection, is_connection_alive after close

## Premises

1. **Premise:** E2E tests for QUIC require server + client running together
   - **Valid:** QUIC protocol is connection-oriented; testing requires both sides

2. **Premise:** Stream I/O is the critical path for this library
   - **Valid:** Users will primarily use streams for data transfer

3. **Premise:** Datagram tests are secondary priority
   - **Valid:** QUIC datagrams are unreliable and optional feature; streams are primary

## Implementation Plan

### Phase 1: Stream I/O Tests (highest priority)

1. **test_stream_write_read_roundtrip**
   - Setup server, client connects
   - Client opens bidirectional stream
   - Server accepts stream
   - Client writes data, server reads
   - Server writes response, client reads
   - Verify data integrity

2. **test_stream_write_all_and_finish**
   - Test write_all_and_finish API
   - Verify stream properly closes after write
   - Server reads to end and gets EOF

3. **test_stream_read_to_end**
   - Write large data (1KB+)
   - Use read_stream_to_end to get all data
   - Verify complete data received

4. **test_stream_finish_half_close**
   - Client finishes stream (half-close)
   - Server can still read but stream is closed for writing

### Phase 2: Server Stream Accept Tests

5. **test_server_accept_bidirectional_stream**
   - Server accepts incoming bidirectional stream
   - Verify both directions work

6. **test_server_accept_unidirectional_stream**
   - Client opens unidirectional stream
   - Server accepts and reads

### Phase 3: Unidirectional Stream Tests

7. **test_unidirectional_stream_send_only**
   - Client opens uni stream, writes data
   - Server accepts and reads
   - Verify client cannot read (uni direction)

### Phase 4: Connection Lifecycle Tests

8. **test_connection_close_lifecycle**
   - Establish connection
   - Close from one side
   - Verify is_connection_alive returns false
   - Verify other side detects close

### Phase 5: Datagram Tests (lower priority)

9. **test_datagram_send_receive**
   - Send datagram from client
   - Server reads datagram
   - Verify data matches

10. **test_datagram_max_size**
    - Get max datagram size
    - Verify size is reasonable (>0)

## Test Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    E2E Test Flow                                 │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  Setup:                                                          │
│  ─────                                                           │
│  [generate_self_signed_cert]                                     │
│           │                                                      │
│           ▼                                                      │
│  [create_quinn_server_config]                                    │
│           │                                                      │
│           ▼                                                      │
│  [create_quinn_server_endpoint] (127.0.0.1:0)                    │
│           │                                                      │
│           ▼                                                      │
│  [create_quinn_client_endpoint]                                  │
│           │                                                      │
│           ▼                                                      │
│  [connect_to_server] (insecure mode with pinned cert)            │
│           │                                                      │
│           ▼                                                      │
│  [accept_connection_internal] (server side)                      │
│                                                                  │
│  Test Operations:                                                │
│  ───────────────                                                 │
│  [open_bidirectional_stream] ──► [accept_bidirectional_stream]   │
│           │                              │                       │
│           ▼                              ▼                       │
│  [write_to_stream] ───────────► [read_from_stream]              │
│           │                              │                       │
│           ▼                              ▼                       │
│  [finish_stream] ──────────────► [read_stream_to_end]           │
│                                                                  │
│  Cleanup:                                                        │
│  ────────                                                        │
│  [close_connection] ──► verify [is_connection_alive = false]     │
│                                                                  │
└─────────────────────────────────────────────────────────────────┘
```

## NOT in Scope

- Performance/benchmark tests (separate effort)
- Fuzz testing (requires separate harness)
- Flutter/Dart-side tests (different repository)
- TLS certificate verification edge cases (covered by existing tests)

## What Already Exists

| Sub-problem | Existing Code |
|-------------|---------------|
| Test cert generation | `generate_self_signed_cert()` at `mod.rs:562-579` |
| Test server setup pattern | Tests in `lib.rs:325-356` |
| Connection test pattern | Tests in `lib.rs:396-412` |
| Internal accept helper | `accept_connection_internal()` at `mod.rs:243-266` |
| Multi-accept pattern | `test_multi_connection_accept` at `lib.rs:198-240` |

---

## Dual Voice Reviews

### CEO Review Findings (Claude subagent)

| Finding | Severity | Action |
|---------|----------|--------|
| Test count correct (22 tests) | ✓ Verified | No change needed |
| Testing internal helper instead of public API | **Critical** | Add test for `accept_connection` public API |
| Implicit premise about Rust tests being sufficient | High | Document rationale |
| `close_connection` lifecycle not tested | High | Add close + is_alive verification |
| Flutter repository assumption | Low | Document premise |

### Eng Review Findings (Claude subagent)

| Finding | Severity | Action |
|---------|----------|--------|
| Tests embedded in lib.rs | Medium | Keep in lib.rs for FRB compatibility (auto-decision: P3 pragmatic) |
| No test fixture abstraction | Low | Create helper macro to reduce boilerplate |
| Empty data write/read not tested | **High** | Add `test_stream_write_empty_data` |
| Stream read after finish (EOF) | **High** | Add explicit EOF assertion in stream tests |
| Concurrent streams not tested | Medium | Add `test_multiple_streams_same_connection` |
| Connection close during active stream | **Critical** | Add `test_connection_close_during_stream_io` |
| `read_from_stream` swallows errors | High | API issue - document but defer (out of scope) |
| Ownership pattern not tested | Medium | Include in multi-stream test |
| Datagram error matching fragile | Medium | Document issue, defer fix |
| Missing negative stream tests | Medium | Add timeout + closed-connection tests |

### Consensus Table

| Dimension | CEO | Eng | Consensus |
|-----------|-----|-----|-----------|
| Premises valid? | 2 flagged | N/A | ACCEPT with documentation |
| Right problem to solve? | Yes | Yes | CONFIRMED |
| Critical path identified? | Stream I/O ✓ | Stream I/O ✓ | CONFIRMED |
| Missing critical tests? | `accept_connection` API | Connection close mid-stream | FLAGGED |
| Test architecture? | N/A | Keep in lib.rs | CONFIRMED |
| Hidden complexity? | FFI boundary | Ownership pattern, error swallowing | FLAGGED |

---

## Decision Audit Trail

| # | Phase | Decision | Classification | Principle | Rationale |
|---|-------|----------|-----------|-----------|-----------|
| 1 | Eng | Keep tests in lib.rs | Auto-decide | P3 (Pragmatic) | FRB requires #[cfg(test)] functions in same crate; separate module is optional |
| 2 | Eng | Create test helper macro | Auto-decide | P1 (Completeness) | Reduces boilerplate, easier maintenance |
| 3 | CEO | Add `accept_connection` public API test | Auto-decide | P1 (Completeness) | Critical - users call this, not internal helper |
| 4 | Eng | Add connection close during stream test | Auto-decide | P1 (Completeness) | Critical - classic failure mode |
| 5 | Eng | Add empty data test | Auto-decide | P1 (Completeness) | Edge case that breaks at 2am |
| 6 | Eng | Add EOF assertion in stream tests | Auto-decide | P1 (Completeness) | Verify half-close behavior |
| 7 | Eng | Add multi-stream ownership test | Auto-decide | P1 (Completeness) | Exercises ownership pattern |
| 8 | Eng | Defer API error handling fix | Auto-decide | P3 (Pragmatic) | Out of scope - tests focus, not API redesign |
| 9 | CEO | Document Rust-only test rationale | Auto-decide | P5 (Explicit) | Premise should be stated |

---

## Updated Implementation Plan

### Phase 1: Test Infrastructure (NEW)

1. Create `test_setup!` macro to reduce boilerplate:
```rust
macro_rules! test_setup {
    ($server:expr, $addr:expr, $cert:expr) => {
        let _ = rustls::crypto::aws_lc_rs::default_provider().install_default();
        let (cert, key) = api::generate_self_signed_cert("test-server".to_string()).unwrap();
        let config = api::create_quinn_server_config(cert.clone(), key).await.unwrap();
        let server = api::create_quinn_server_endpoint("127.0.0.1:0".to_string(), config).await.unwrap();
        let addr = server.inner.local_addr().unwrap().to_string();
        let client = api::create_quinn_client_endpoint().await.unwrap();
        let client_conn = api::connect_to_server(client, addr.clone(), "test-server".to_string(), false, Some(cert.clone())).await.unwrap();
        let server_conn = api::accept_connection_internal(&server, 5000).await.unwrap().unwrap();
    };
}
```

### Phase 2: Stream I/O Tests (UPDATED)

2. **test_stream_write_read_roundtrip** - Full bidirectional data exchange
3. **test_stream_write_empty_data** - Empty array handling (NEW)
4. **test_stream_write_all_and_finish** - Write + finish + EOF verification
5. **test_stream_read_to_end** - Large data + max_len handling
6. **test_stream_finish_half_close** - Half-close + read returns None (UPDATED)
7. **test_stream_read_after_finish** - Explicit EOF assertion (NEW)

### Phase 3: Server Stream Accept Tests

8. **test_accept_connection_public_api** - Test `accept_connection`, not internal helper (NEW - Critical)
9. **test_server_accept_bidirectional_stream** - Server accepts incoming stream
10. **test_server_accept_unidirectional_stream** - Server accepts uni stream

### Phase 4: Connection Lifecycle Tests

11. **test_connection_close_lifecycle** - Close + verify alive = false
12. **test_connection_close_during_stream_io** - Close mid-transfer (NEW - Critical)
13. **test_multiple_streams_same_connection** - Ownership pattern + concurrent (NEW)

### Phase 5: Datagram Tests

14. **test_datagram_send_receive** - Basic datagram roundtrip
15. **test_datagram_max_size** - Verify max size > 0

### Phase 6: Negative/Error Tests

16. **test_stream_accept_timeout** - Timeout waiting for stream
17. **test_write_after_connection_close** - Error handling

---

## Updated Timeline

- Infrastructure: 5 min (test helper macro)
- Stream I/O tests: 15 min (7 tests)
- Server accept tests: 10 min (3 tests)
- Connection lifecycle: 15 min (3 tests - critical ones)
- Datagram tests: 10 min (2 tests)
- Negative tests: 10 min (2 tests)
- **Total: ~65 min** (CC: ~30 min)

## Updated Success Criteria

| Metric | Target |
|--------|--------|
| New tests | 17 tests |
| Critical gaps addressed | `accept_connection`, connection close mid-stream |
| All tests passing | cargo test succeeds |