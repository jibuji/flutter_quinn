# Changelog

All notable changes to this project will be documented in this file.

## [0.2.1.0] - 2026-03-31

### Added
- Comprehensive test suite with 42 tests covering:
  - Certificate generation and configuration (4 tests)
  - Server endpoint creation and binding (3 tests)
  - Client endpoint creation (1 test)
  - Connection establishment and lifecycle (5 tests)
  - Stream operations: bidirectional/unidirectional, read/write/finish (12 tests)
  - Server-side stream acceptance (3 tests)
  - Datagram operations (3 tests)
  - Error handling and edge cases (5 tests)
  - Data integrity verification (write → read roundtrip tests)
  - Empty data and 64KB large data edge cases
- E2E test infrastructure with `E2ETestSetup` helper and spawn+channel pattern for server-side stream coordination
- Test timeout constants for maintainability (TEST_TIMEOUT_MS, SHORT_TIMEOUT_MS, CLOSE_WAIT_MS)
- Security documentation for InsecureVerifier with explicit warning comments
- E2E tests plan document with coverage matrix and decision audit trail

### Fixed
- TLS 1.2/1.3 signature verification in PinnedCertVerifier now uses crypto provider instead of bypassing
- StreamSink import path corrected to use `crate::frb_generated::StreamSink`
- `sink.error()` changed to `sink.add_error()` for FRB 2.x compatibility
- Removed invalid `sink.close()` call - stream closes automatically on drop
- Fixed mutable borrow issue in `create_connection_stream` backpressure handling
- Fixed Cargo.toml version format (4-digit version not supported by Cargo)

### Changed
- `accept_bidirectional_stream` and `accept_unidirectional_stream` now distinguish timeout (Ok(None)) from actual errors (Err)
- `read_from_stream` now propagates errors instead of swallowing them, allowing callers to distinguish EOF from failures

### Removed
- N/A

## [0.2.0.0] - 2026-03-31

### Added
- Stream API for connection events: `create_connection_stream()` provides reactive alternative to polling with `accept_connection()`
- Uses FRB's native StreamSink pattern to emit connections as Dart Stream

### Changed
- N/A

### Fixed
- N/A

### Removed
- N/A