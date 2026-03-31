# Changelog

All notable changes to this project will be documented in this file.

## [0.2.1.0] - 2026-03-31

### Added
- Comprehensive test suite with 22 tests covering:
  - Certificate generation and configuration
  - Server endpoint creation and binding
  - Client endpoint creation
  - Connection establishment and lifecycle
  - Stream operations (bidirectional stream opening)
  - Error handling (nonexistent server, timeout, client endpoint accept)
- Test infrastructure leveraging existing `accept_connection_internal()` helper

### Fixed
- StreamSink import path corrected to use `crate::frb_generated::StreamSink`
- `sink.error()` changed to `sink.add_error()` for FRB 2.x compatibility
- Removed invalid `sink.close()` call - stream closes automatically on drop
- Fixed mutable borrow issue in `create_connection_stream` backpressure handling
- Fixed Cargo.toml version format (4-digit version not supported by Cargo)

### Changed
- N/A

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