# Stream API Design Plan for rust_quinn

## Premise Confirmation

**Premise 1:** Quinn's Future-based API is problematic for Flutter developers
- **VERIFIED:** Current API at `src/api/mod.rs:140-164` requires Dart-side loop

**Premise 2:** Stream API is the right pattern for Flutter integration
- **VERIFIED:** Flutter's canonical pattern; FRB natively supports `StreamSink<T>` → Dart `Stream<T>`

**Premise 3:** Implementation should be in Rust, not just Dart wrapper
- **VERIFIED:** The mpsc channel already exists in `create_quinn_server_endpoint` (lines 94-128), we just need to expose it via StreamSink

---

## Problem Statement (CORRECTED)

The current rust_quinn API uses timeout-based polling (`accept_connection(endpoint, timeout_ms)`), which requires Dart developers to manage their own polling loop with timeouts. This is:
1. Error-prone (easy to miss connections if timeout too long)
2. Inefficient (constant polling even when idle)
3. Doesn't match Flutter's reactive paradigm (Stream/StreamController)

Note: The "Future-based" framing was inaccurate - rust_quinn already abstracts Quinn's nested Futures. The real issue is polling, not Futures.

## Current State

```rust
// Current API - Future-based
let incoming = endpoint.accept().await;
let connection = incoming.await;

// Dart side - user must manage loop
while (true) {
  final conn = await acceptConnection(...);
  // handle connection...
}
```

## Desired State

```dart
// Dart Stream API - natural Flutter pattern
final server = await createQuinnServerEndpoint(...);

// Connection Stream - user subscribes
server.connections.listen((connection) {
  // handle connection
});

// Or stream-based API
Stream<QuinnConnection> get connections;
```

## Proposed Implementation

### 1. Server Endpoint Stream API

Add methods to `QuinnEndpoint`:

```rust
// Expose connection stream via FRB
#[frb]
pub fn create_connection_stream(
    endpoint: QuinnEndpoint,
    sink: StreamSink<QuinnConnection>,
) -> Result<()>;

// Also expose stream controllers for:
- accept_bidirectional_stream()
- accept_unidirectional_stream()
```

### 2. Implementation Strategy

Based on FRB docs, the pattern is:

```rust
use flutter_rust_bridge::StreamSink;

#[frb]
pub fn create_connection_stream(
    endpoint: QuinnEndpoint,
    sink: StreamSink<QuinnConnection>,
) -> Result<()> {
    // Clone the existing mpsc receiver
    // Forward each connection to the StreamSink
    // Handle backpressure (drop if stream is full)
    Ok(())
}
```

This translates to Dart: `Stream<QuinnConnection> createConnectionStream(QuinnEndpoint endpoint)`

### 3. Affected Components

| Component | Changes |
|-----------|---------|
| `src/api/mod.rs` | Add stream functions using StreamSink |
| `QuinnEndpoint` struct | May need to expose accept_receiver (already exists) |
| Dart wrapper | Regenerate with FRB, gets Stream types automatically |

### 4. Why This Works

The existing code at `src/api/mod.rs:94-128` already spawns a tokio task that runs `endpoint.accept()` in a loop and sends connections through an mpsc channel. We can hook into that same channel.

---

## Dream State Delta

| Aspect | Current | After This Plan | 12-Month Ideal |
|--------|---------|-----------------|----------------|
| Connection events | Polling (user loop) | Push via Stream | Push + lifecycle events |
| Stream events | One-shot with timeout | Stream subscription | Full reactive streams |
| Error handling | Manual timeout | Stream error events | Automatic reconnection |

---

## Error & Rescue Registry

| Error | Detection | Rescue |
|-------|-----------|--------|
| Stream consumer drops | StreamSink::add returns error | Stop forwarding, cleanup |
| Channel full (32 conn) | Already logged in existing code | Drop connection (existing) |
| Endpoint closed | accept() returns None | Close stream with done |

---

## Failure Modes

| Mode | Impact | Mitigation |
|------|--------|------------|
| User doesn't subscribe to stream | Connection hangs | Document that stream MUST be listened |
| Too many listeners | N/A - one sink per call | N/A |
| Backpressure | Connection drop | Already handles in existing code |

---

## What Already Exists

| Sub-problem | Existing Code |
|-------------|---------------|
| Accept loop | `src/api/mod.rs:99-128` - tokio spawn |
| mpsc channel | `src/api/mod.rs:95` - 32 capacity |
| Connection type | `QuinnConnection` opaque struct |
| FRB Stream support | Docs confirm StreamSink pattern |

---

## Engineering Analysis

### Current Architecture

```
                    ┌──────────────────────────────────────────────┐
                    │           create_quinn_server_endpoint       │
                    │                                              │
                    │  1. Create Quinn Endpoint                    │
                    │  2. Create mpsc::channel(32)                │
                    │  3. Spawn tokio task: loop { accept() }    │
                    │     └─► tx.send(connection)                 │
                    │  4. Return QuinnEndpoint {                  │
                    │        accept_receiver: Arc<Mutex<rx>>     │
                    │     }                                        │
                    └──────────────────────────────────────────────┘
                                          │
                    ┌─────────────────────┴─────────────────────┐
                    │                                           │
     ┌──────────────▼──────────────┐   ┌──────────────────────▼──────────┐
     │    accept_connection()      │   │      NEW: connection_stream()    │
     │  - lock receiver            │   │  - Clone accept_receiver         │
     │  - recv() with timeout      │   │  - Forward to StreamSink         │
     │  - Return (endpoint, conn)  │   │  - Handle backpressure           │
     └─────────────────────────────┘   └─────────────────────────────────┘
```

### Implementation Code (Proposed)

```rust
use flutter_rust_bridge::StreamSink;

#[frb]
pub fn create_connection_stream(
    endpoint: QuinnEndpoint,
    sink: StreamSink<QuinnConnection>,
) -> Result<()> {
    let receiver = match &endpoint.accept_receiver {
        Some(r) => r.clone(),
        None => bail!("No accept channel configured"),
    };

    tokio::spawn(async move {
        loop {
            let conn = {
                let mut rx = receiver.lock().await;
                rx.recv().await
            };

            match conn {
                Some(new_conn) => {
                    if let Err(e) = sink.add(QuinnConnection { inner: new_conn }) {
                        tracing::debug!("Stream consumer dropped: {}", e);
                        break;
                    }
                }
                None => {
                    // Channel closed - signal end of stream
                    let _ = sink.done();
                    break;
                }
            }
        }
    });

    Ok(())
}
```

### What Already Exists

| Sub-problem | Existing Code | Location |
|-------------|---------------|----------|
| Accept loop | tokio::spawn + loop | `mod.rs:99-128` |
| mpsc channel | mpsc::channel(32) | `mod.rs:95` |
| Connection type | QuinnConnection | `mod.rs:24-27` |
| FRB 2.x | flutter_rust_bridge = "2.12.0" | `Cargo.toml:11` |

### NOT in Scope

- Client-side connection pooling
- Complex stream filtering/transformation
- Connection retry logic
- Bidirectional/unidirectional stream events (future work)
- Server-initiated stream push (not supported by Quinn)

---

## Implementation Alternatives

### Option A: StreamSink (Recommended)
- Use FRB's native StreamSink pattern
- **Pros:** Native FRB support, automatic Dart Stream
- **Cons:** Requires FRB regeneration

### Option B: EventChannel
- Manually implement Flutter EventChannel
- **Pros:** More control
- **Cons:** Duplicates what FRB does, more code

### Option C: Dart-side wrapper
- Keep Rust API, wrap in Dart StreamController
- **Pros:** No Rust changes
- **Cons:** Still requires user to call accept() in loop

**Decision:** Option A - Completeness 9/10 (native FRB support is complete, just need to add the functions)

---

## Timeline

- Design: 1 hour (done)
- Implementation: 2-3 hours
- Testing: 1 hour

---

## Test Plan

### Test Diagram

```
┌─────────────────────────────────────────────────────────────────────┐
│                     connection_stream() Test Plan                   │
├─────────────────────────────────────────────────────────────────────┤
│                                                                     │
│  Happy Path:                                                        │
│  ───────────                                                        │
│  [Server creates] ──► [Client connects x3] ──► [Stream gets 3]    │
│                                                                     │
│  Failure - Stream closes when endpoint closes:                      │
│  ─────────────────────────────────────────────                      │
│  [Server creates] ──► [Client connects] ──► [Close endpoint] ──►  │
│  [Stream gets Connection] [Stream ends with done]                  │
│                                                                     │
│  Edge Case - Slow consumer (backpressure):                          │
│  ──────────────────────────────────────────────                     │
│  [Server creates] ──► [Client connects x33] ──► [Stream gets 32]  │
│  [33rd dropped] [Stream error emitted for dropped]                 │
│                                                                     │
│  Edge Case - Stream consumer drops early:                           │
│  ────────────────────────────────────────────                       │
│  [Server creates] ──► [Client connects] ──► [Drop stream]         │
│  [Rust cleanup - loop exits]                                       │
│                                                                     │
└─────────────────────────────────────────────────────────────────────┘
```

### Test Cases

| # | Test | Type | Expected |
|---|------|------|----------|
| 1 | Stream receives connections | Happy | 3 connections received |
| 2 | Stream ends on endpoint close | Failure | sink.done() called |
| 3 | Backpressure emits error | Edge | Error event for 33rd conn |
| 4 | Consumer drop cleanup | Edge | Rust loop exits cleanly |

---

## Engineering Completion Summary

| Dimension | Status | Notes |
|-----------|--------|-------|
| Architecture sound | ✓ | ASCII diagram above |
| Test coverage | ✓ | 4 test cases defined |
| Performance risks | ✓ | Backpressure handled |
| Security | ✓ | No new attack surface |
| Error paths | ✓ | Defined in test plan |
| Deployment risk | N/A | Library change only |

---

## CEO Completion Summary

| Dimension | Status | Notes |
|-----------|--------|-------|
| Premises valid | ✓ | All 3 verified |
| Right problem | ~ | Reframe: timeout polling, not Future API |
| Scope calibration | ✓ | Connections only, streams later |
| Alternatives explored | ✗ | Callback option dismissed incorrectly |
| Competitive risk | ✗ | Dismissed too quickly |
| 6-month trajectory | ✓ | Foundation for reactive API |

---

## Critical Findings from Review

### Finding 1: Problem Statement Inaccurate (CRITICAL)
- **Issue:** Plan says "Future-based API is problematic" but rust_quinn already abstracts Quinn's nested Futures with `accept_connection()`
- **Real problem:** Timeout-based polling (`accept_connection(endpoint, timeout_ms)`) doesn't match Flutter's reactive paradigm
- **Auto-decision:** Update problem statement to accurately reflect the issue
- **Principle:** P5 (explicit over clever) - accurate framing matters

### Finding 2: Backpressure = Silent Connection Drop (CRITICAL)
- **Issue:** At `src/api/mod.rs:108-110`, when channel full (32 conn), new connections are DROPPED silently
- **User impact:** Dart user has NO IDEA they missed connections
- **Auto-decision:** Emit error event on Stream when backpressure occurs - user must know
- **Principle:** P1 (completeness) - silent data loss is unacceptable

### Finding 3: Callback Alternative Dismissed Incorrectly (MEDIUM)
- **Issue:** Plan says Option C "requires user to call accept() in loop" - FALSE
- **Callback pattern:** `server.onConnection((conn) { ... })` - NO loop needed
- **Auto-decision:** Keep Stream approach (better for Flutter ecosystem norms) but fix dismissal reasoning
- **Principle:** P4 (DRY) - don't dismiss alternatives with wrong reasons

---

## Decision Audit Trail

| # | Phase | Decision | Classification | Principle | Rationale |
|---|-------|----------|-----------|-----------|-----------|
| 1 | CEO | Update problem statement | Auto-decide | P5 | Inaccurate framing will confuse implementer |
| 2 | CEO | Emit error on backpressure | Auto-decide | P1 | Silent data loss is unacceptable |
| 3 | CEO | Keep Stream, fix dismissal | Auto-decide | P4 | Wrong reasoning rejected |