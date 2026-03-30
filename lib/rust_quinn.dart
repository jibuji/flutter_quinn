/// rust_quinn - Custom QUIC plugin using Quinn (Rust) with full server support
///
/// This plugin provides server-side accept APIs that flutter_quic 1.0.0 lacks:
/// - acceptConnection() - Accept incoming connections
/// - acceptBidirectionalStream() - Accept bidirectional streams
/// - acceptUnidirectionalStream() - Accept unidirectional streams
library rust_quinn;

export 'src/generated/api.dart';
export 'src/generated/frb_generated.dart' show RustLib;