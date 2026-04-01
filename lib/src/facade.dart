import 'dart:async';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'generated/api.dart' as low;
import 'generated/frb_generated.dart' as frb;

enum QuicTlsMode { insecure, pinned, system }

final class QuicAcceptTimeoutException extends TimeoutException {
  QuicAcceptTimeoutException({required Duration timeout})
    : super('No incoming connection was accepted before timeout.', timeout);
}

final class QuicReadOverflowException implements Exception {
  final int maxLen;

  QuicReadOverflowException({required this.maxLen});

  @override
  String toString() {
    return 'QuicReadOverflowException: receive stream exceeded maxLen '
        'before EOF (maxLen: $maxLen).';
  }
}

final class QuicUnsupportedTlsException implements Exception {
  final QuicTlsMode mode;

  QuicUnsupportedTlsException({required this.mode});

  @override
  String toString() {
    return 'QuicUnsupportedTlsException: TLS mode $mode is not supported by '
        'the current Rust layer.';
  }
}

final class QuicConnectionClosedException implements Exception {
  final String operation;

  QuicConnectionClosedException({required this.operation});

  @override
  String toString() {
    return 'QuicConnectionClosedException: cannot $operation because the '
        'connection is already closed.';
  }
}

final class QuicSendStreamStateException implements Exception {
  final String state;
  final String operation;

  QuicSendStreamStateException({required this.state, required this.operation});

  @override
  String toString() {
    return 'QuicSendStreamStateException: cannot $operation because the send '
        'stream is already $state.';
  }
}

enum QuicConnectionLossKind {
  versionMismatch,
  transportError,
  connectionClosed,
  applicationClosed,
  reset,
  timedOut,
  locallyClosed,
  cidsExhausted,
  unknown,
}

final class QuicConnectionLostException implements Exception {
  final String operation;
  final QuicConnectionLossKind kind;
  final String detail;

  QuicConnectionLostException({
    required this.operation,
    required this.kind,
    required this.detail,
  });

  @override
  String toString() {
    return 'QuicConnectionLostException: $operation failed because the '
        'connection was lost ($kind, $detail).';
  }
}

final class QuicRecvResetException implements Exception {
  final int errorCode;

  QuicRecvResetException({required this.errorCode});

  @override
  String toString() {
    return 'QuicRecvResetException: receive stream was reset by peer '
        '(errorCode: $errorCode).';
  }
}

final class QuicRecvStreamStateException implements Exception {
  final String state;
  final String operation;

  QuicRecvStreamStateException({required this.state, required this.operation});

  @override
  String toString() {
    return 'QuicRecvStreamStateException: cannot $operation because the '
        'receive stream is already $state.';
  }
}

final class QuicTlsConfig {
  final Uint8List? pinnedCertDer;
  final bool verifyCertificates;
  final QuicTlsMode mode;

  const QuicTlsConfig.insecure()
    : pinnedCertDer = null,
      verifyCertificates = false,
      mode = QuicTlsMode.insecure;

  factory QuicTlsConfig.pinned(Uint8List pinnedCertDer) {
    return QuicTlsConfig._(
      pinnedCertDer: Uint8List.fromList(pinnedCertDer),
      verifyCertificates: true,
      mode: QuicTlsMode.pinned,
    );
  }

  const QuicTlsConfig.system()
    : pinnedCertDer = null,
      verifyCertificates = true,
      mode = QuicTlsMode.system;

  const QuicTlsConfig._({
    required this.pinnedCertDer,
    required this.verifyCertificates,
    required this.mode,
  });
}

abstract final class RustQuinnFacade {
  static bool _initialized = false;

  static Future<void> init() async {
    await _ensureInitialized();
  }

  @visibleForTesting
  static void initMock({required Object api}) {
    frb.RustLib.initMock(api: api as frb.RustLibApi);
    _initialized = true;
  }

  static void dispose() {
    if (!_initialized) {
      return;
    }
    frb.RustLib.dispose();
    _initialized = false;
  }

  static Future<({Uint8List certDer, Uint8List keyDer})>
  generateSelfSignedCert({required String commonName}) async {
    await _ensureInitialized();
    final (certDer, keyDer) = await low.generateSelfSignedCert(
      commonName: commonName,
    );
    return (certDer: certDer, keyDer: keyDer);
  }

  static Future<QuicServerConfigHandle> createServerConfig({
    required Uint8List certDer,
    required Uint8List keyDer,
  }) async {
    await _ensureInitialized();
    final inner = await low.createServerConfig(
      certDer: certDer,
      keyDer: keyDer,
    );
    return QuicServerConfigHandle._(inner);
  }

  static Future<QuicEndpointHandle> createServerEndpoint({
    required String addr,
    required QuicServerConfigHandle config,
  }) async {
    await _ensureInitialized();
    final inner = await low.createServerEndpoint(
      addr: addr,
      config: config._requireServerConfig(),
    );
    return QuicEndpointHandle._(inner);
  }

  static Future<QuicEndpointHandle> createClientEndpoint() async {
    await _ensureInitialized();
    final inner = await low.createClientEndpoint();
    return QuicEndpointHandle._(inner);
  }

  static Future<void> _ensureInitialized() async {
    if (_initialized) {
      return;
    }
    await frb.RustLib.init();
    _initialized = true;
  }
}

final class QuicServerConfigHandle {
  low.QuinnServerConfig? _inner;

  QuicServerConfigHandle._(this._inner);

  bool get isDisposed => _inner == null;

  void dispose() {
    final inner = _inner;
    if (inner == null) {
      return;
    }
    inner.dispose();
    _inner = null;
  }

  low.QuinnServerConfig _requireServerConfig() {
    final inner = _inner;
    if (inner == null) {
      throw StateError('Cannot use a disposed server config.');
    }
    return inner;
  }
}

final class QuicEndpointHandle {
  low.QuinnEndpoint? _inner;

  QuicEndpointHandle._(this._inner);

  bool get isDisposed => _inner == null;

  void dispose() {
    final inner = _inner;
    if (inner == null) {
      return;
    }
    inner.dispose();
    _inner = null;
  }

  Future<QuicConnectionHandle> acceptConnection({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await RustQuinnFacade._ensureInitialized();
    final accepted = await low.acceptConnection(
      endpoint: _requireEndpoint(),
      timeoutMs: _timeoutToBigInt(timeout),
    );
    if (accepted == null) {
      throw QuicAcceptTimeoutException(timeout: timeout);
    }
    return _connectionFromAccepted(accepted);
  }

  Future<QuicConnectionHandle?> acceptConnectionOrNull({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await RustQuinnFacade._ensureInitialized();
    final accepted = await low.acceptConnection(
      endpoint: _requireEndpoint(),
      timeoutMs: _timeoutToBigInt(timeout),
    );
    if (accepted == null) {
      return null;
    }
    return _connectionFromAccepted(accepted);
  }

  Future<QuicConnectionHandle> connect({
    required String addr,
    required String serverName,
    required QuicTlsConfig tls,
  }) async {
    await RustQuinnFacade._ensureInitialized();
    final inner = _requireEndpoint();
    final (connection, remoteAddress, connectionId) = await low.connectToServer(
      endpoint: inner,
      addr: addr,
      serverName: serverName,
      verifyCertificates: tls.verifyCertificates,
      pinnedCertDer: tls.pinnedCertDer,
    );
    return QuicConnectionHandle._(
      connection,
      remoteAddress: remoteAddress,
      connectionId: connectionId.toInt(),
    );
  }

  Future<QuicConnectionHandle> connectInsecure({
    required String addr,
    required String serverName,
  }) {
    return connect(
      addr: addr,
      serverName: serverName,
      tls: const QuicTlsConfig.insecure(),
    );
  }

  Future<QuicConnectionHandle> connectPinned({
    required String addr,
    required String serverName,
    required Uint8List pinnedCertDer,
  }) {
    return connect(
      addr: addr,
      serverName: serverName,
      tls: QuicTlsConfig.pinned(pinnedCertDer),
    );
  }

  low.QuinnEndpoint _requireEndpoint() {
    final inner = _inner;
    if (inner == null) {
      throw StateError('Cannot use a disposed endpoint.');
    }
    return inner;
  }

  QuicConnectionHandle _connectionFromAccepted(
    (low.QuinnConnection, String, BigInt) accepted,
  ) {
    final (connection, remoteAddress, connectionId) = accepted;
    return QuicConnectionHandle._(
      connection,
      remoteAddress: remoteAddress,
      connectionId: connectionId.toInt(),
    );
  }
}

final class QuicConnectionHandle {
  low.QuinnConnection? _inner;
  final String _remoteAddress;
  final int _connectionId;
  bool _locallyClosed = false;
  bool _disposed = false;

  QuicConnectionHandle._(
    this._inner, {
    required String remoteAddress,
    required int connectionId,
  }) : _remoteAddress = remoteAddress,
       _connectionId = connectionId;

  /// The remote address of this connection (synchronous access).
  String get remoteAddress => _remoteAddress;

  /// The stable connection identifier (synchronous access).
  int get connectionId => _connectionId;

  /// Returns the remote address (legacy async API, prefer [remoteAddress] property).
  @Deprecated('Use remoteAddress property instead')
  Future<String> getRemoteAddress() async => _remoteAddress;

  /// Returns the connection ID (legacy async API, prefer [connectionId] property).
  @Deprecated('Use connectionId property instead')
  Future<int> getConnectionId() async => _connectionId;

  Future<bool> isAlive() async {
    await RustQuinnFacade._ensureInitialized();
    if (_locallyClosed || _disposed) {
      return false;
    }
    return low.isConnectionAlive(connection: _requireConnection());
  }

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) {
      return;
    }
    final inner = _inner;
    if (inner != null) {
      inner.dispose();
      _inner = null;
    }
    _disposed = true;
    _locallyClosed = true;
  }

  Future<void> close({int errorCode = 0, String reason = ''}) async {
    await RustQuinnFacade._ensureInitialized();
    _validateUint32(errorCode, 'errorCode');
    if (_locallyClosed || _disposed) {
      return;
    }
    await low.closeConnection(
      connection: _requireConnection(),
      errorCode: errorCode,
      reason: reason,
    );
    _locallyClosed = true;
  }

  Future<QuicBidirectionalStream> openBidirectionalStream() async {
    await RustQuinnFacade._ensureInitialized();
    _ensureConnectionUsable(operation: 'open bidirectional stream');
    final (send, recv) = await low.openBidirectionalStream(
      connection: _requireConnection(),
    );
    return QuicBidirectionalStream(
      send: QuicSendStreamHandle._(send),
      recv: QuicRecvStreamHandle._(recv),
    );
  }

  Future<QuicSendStreamHandle> openUnidirectionalStream() async {
    await RustQuinnFacade._ensureInitialized();
    _ensureConnectionUsable(operation: 'open unidirectional stream');
    final send = await low.openUnidirectionalStream(
      connection: _requireConnection(),
    );
    return QuicSendStreamHandle._(send);
  }

  Future<QuicBidirectionalStream?> acceptBidirectionalStream({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await RustQuinnFacade._ensureInitialized();
    _ensureConnectionUsable(operation: 'accept bidirectional stream');
    final accepted = await low.acceptBidirectionalStream(
      connection: _requireConnection(),
      timeoutMs: _timeoutToBigInt(timeout),
    );
    if (accepted == null) {
      return null;
    }
    final (send, recv) = accepted;
    return QuicBidirectionalStream(
      send: QuicSendStreamHandle._(send),
      recv: QuicRecvStreamHandle._(recv),
    );
  }

  Future<QuicRecvStreamHandle?> acceptUnidirectionalStream({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await RustQuinnFacade._ensureInitialized();
    _ensureConnectionUsable(operation: 'accept unidirectional stream');
    final recv = await low.acceptUnidirectionalStream(
      connection: _requireConnection(),
      timeoutMs: _timeoutToBigInt(timeout),
    );
    if (recv == null) {
      return null;
    }
    return QuicRecvStreamHandle._(recv);
  }

  Future<void> sendDatagram(Uint8List data) async {
    await RustQuinnFacade._ensureInitialized();
    _ensureConnectionUsable(operation: 'send datagram');
    await low.sendDatagram(connection: _requireConnection(), data: data);
  }

  /// Reads the next unreliable datagram from the connection (blocking).
  ///
  /// This method blocks until a datagram arrives or the connection is lost.
  /// Use it when you expect data. For timeout-based patterns, wrap the call
  /// with `Future.timeout()` or use connection aliveness checks first.
  ///
  /// Throws `QuicConnectionLostException` if the connection is lost while waiting.
  Future<Uint8List> readDatagram() async {
    await RustQuinnFacade._ensureInitialized();
    _ensureConnectionUsable(operation: 'read datagram');
    try {
      return await low.readDatagram(connection: _requireConnection());
    } catch (error) {
      throw _mapConnectionLossError(error, operation: 'read datagram');
    }
  }

  Future<int?> getMaxDatagramSize() async {
    await RustQuinnFacade._ensureInitialized();
    final size = await low.getMaxDatagramSize(connection: _requireConnection());
    return size?.toInt();
  }

  low.QuinnConnection _requireConnection() {
    final inner = _inner;
    if (inner == null) {
      throw StateError('Connection handle has been disposed.');
    }
    return inner;
  }

  void _ensureConnectionUsable({required String operation}) {
    if (_locallyClosed || _disposed) {
      throw QuicConnectionClosedException(operation: operation);
    }
  }
}

final class QuicBidirectionalStream {
  final QuicSendStreamHandle send;
  final QuicRecvStreamHandle recv;

  const QuicBidirectionalStream({required this.send, required this.recv});

  bool get isDisposed => send.isDisposed && recv.isDisposed;

  void dispose() {
    send.dispose();
    recv.dispose();
  }
}

final class QuicSendStreamHandle {
  low.QuinnSendStream? _inner;
  String? _terminalState;
  bool _disposed = false;

  QuicSendStreamHandle._(this._inner);

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) {
      return;
    }
    final inner = _inner;
    if (inner != null) {
      inner.dispose();
      _inner = null;
    }
    _disposed = true;
  }

  Future<void> write(Uint8List data) async {
    await RustQuinnFacade._ensureInitialized();
    _ensureWritable(operation: 'write');
    try {
      _inner = await low.writeToStream(
        stream: _requireSendStream(operation: 'write'),
        data: data,
      );
    } catch (error) {
      throw _mapSendWriteError(error, operation: 'write');
    }
  }

  Future<void> writeAllAndFinish(Uint8List data) async {
    await RustQuinnFacade._ensureInitialized();
    _ensureWritable(operation: 'write and finish');
    try {
      _inner = await low.writeToStream(
        stream: _requireSendStream(operation: 'write and finish'),
        data: data,
      );
    } catch (error) {
      throw _mapSendWriteError(error, operation: 'write and finish');
    }
    await low.finishStream(
      stream: _requireSendStream(operation: 'finish'),
    );
    _markTerminal('finished');
  }

  Future<void> finish() async {
    await RustQuinnFacade._ensureInitialized();
    _ensureWritable(operation: 'finish');
    await low.finishStream(
      stream: _requireSendStream(operation: 'finish'),
    );
    _markTerminal('finished');
  }

  Future<void> reset({int errorCode = 0}) async {
    await RustQuinnFacade._ensureInitialized();
    _validateUint32(errorCode, 'errorCode');
    _ensureWritable(operation: 'reset');
    await low.resetSendStream(
      stream: _requireSendStream(operation: 'reset'),
      errorCode: errorCode,
    );
    _markTerminal('reset');
  }

  void _ensureWritable({required String operation}) {
    if (_disposed) {
      throw QuicSendStreamStateException(
        state: 'disposed',
        operation: operation,
      );
    }
    final terminalState = _terminalState;
    if (terminalState != null) {
      throw QuicSendStreamStateException(
        state: terminalState,
        operation: operation,
      );
    }
  }

  low.QuinnSendStream _requireSendStream({required String operation}) {
    if (_disposed) {
      throw QuicSendStreamStateException(
        state: 'disposed',
        operation: operation,
      );
    }
    final terminalState = _terminalState;
    if (terminalState != null) {
      throw QuicSendStreamStateException(
        state: terminalState,
        operation: operation,
      );
    }
    final inner = _inner;
    if (inner == null) {
      throw StateError('Send stream handle has no inner reference.');
    }
    return inner;
  }

  void _markTerminal(String state) {
    _terminalState = state;
    // Clear _inner to prevent double-dispose issues - the stream is no longer usable
    // for writes after reaching terminal state, so no need to keep the reference
    _inner = null;
  }
}

final class QuicRecvStreamHandle {
  low.QuinnRecvStream? _inner;
  Uint8List? _bufferedData;
  bool _eof = false;
  bool _disposed = false;

  QuicRecvStreamHandle._(this._inner);

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) {
      return;
    }
    final inner = _inner;
    if (inner != null) {
      inner.dispose();
      _inner = null;
    }
    _bufferedData = null;
    _disposed = true;
  }

  Future<Uint8List?> read({required int maxLen}) async {
    await RustQuinnFacade._ensureInitialized();
    _validatePositiveInt(maxLen, 'maxLen');
    _ensureReadable(operation: 'read');
    final bufferedData = _bufferedData;
    if (bufferedData != null) {
      if (bufferedData.length <= maxLen) {
        _bufferedData = null;
        return bufferedData;
      }
      _bufferedData = Uint8List.sublistView(bufferedData, maxLen);
      return Uint8List.sublistView(bufferedData, 0, maxLen);
    }
    if (_eof) {
      return null;
    }
    late final (low.QuinnRecvStream, Uint8List?) result;
    try {
      result = await low.readFromStream(
        stream: _requireRecvStream(),
        maxLen: BigInt.from(maxLen),
      );
    } catch (error) {
      throw _mapRecvReadError(error);
    }
    final (stream, data) = result;
    _inner = stream;
    _eof = data == null;
    return data;
  }

  Future<Uint8List> readToEnd({required int maxLen}) async {
    await RustQuinnFacade._ensureInitialized();
    _validatePositiveInt(maxLen, 'maxLen');
    _ensureReadable(operation: 'read');
    if (_eof && _bufferedData == null) {
      return Uint8List(0);
    }
    final builder = BytesBuilder(copy: false);
    var remaining = maxLen;

    while (true) {
      if (remaining == 0) {
        final overflowChunk = await read(maxLen: 1);
        if (overflowChunk == null) {
          return builder.takeBytes();
        }
        _prependBufferedData(overflowChunk);
        throw QuicReadOverflowException(maxLen: maxLen);
      }
      final chunk = await read(maxLen: remaining);
      if (chunk == null) {
        return builder.takeBytes();
      }
      builder.add(chunk);
      remaining -= chunk.length;
    }
  }

  low.QuinnRecvStream _requireRecvStream() {
    final inner = _inner;
    if (inner == null) {
      throw StateError('Receive stream handle has been disposed.');
    }
    return inner;
  }

  void _ensureReadable({required String operation}) {
    if (_disposed) {
      throw QuicRecvStreamStateException(
        state: 'disposed',
        operation: operation,
      );
    }
  }

  void _prependBufferedData(Uint8List data) {
    final bufferedData = _bufferedData;
    if (bufferedData == null || bufferedData.isEmpty) {
      _bufferedData = data;
      return;
    }
    final builder = BytesBuilder(copy: false);
    builder.add(data);
    builder.add(bufferedData);
    _bufferedData = builder.takeBytes();
  }
}

BigInt _timeoutToBigInt(Duration timeout) {
  if (timeout.isNegative) {
    throw ArgumentError.value(timeout, 'timeout', 'must not be negative');
  }
  return BigInt.from(timeout.inMilliseconds);
}

void _validatePositiveInt(int value, String name) {
  if (value <= 0) {
    throw ArgumentError.value(value, name, 'must be greater than zero');
  }
}

void _validateUint32(int value, String name) {
  if (value < 0 || value > 0xFFFFFFFF) {
    throw ArgumentError.value(value, name, 'must fit in unsigned 32-bit range');
  }
}

Object _mapRecvReadError(Object error) {
  final message = error.toString();
  final resetMatch = RegExp(r'quic_recv_reset:(\d+)').firstMatch(message);
  if (resetMatch != null) {
    final errorCode = int.parse(resetMatch.group(1)!);
    return QuicRecvResetException(errorCode: errorCode);
  }
  final legacyResetMatch = RegExp(
    r'stream reset by peer: error (\d+)',
  ).firstMatch(message);
  if (legacyResetMatch != null) {
    final errorCode = int.parse(legacyResetMatch.group(1)!);
    return QuicRecvResetException(errorCode: errorCode);
  }
  if (message.contains('quic_recv_closed_stream')) {
    return QuicRecvStreamStateException(state: 'closed', operation: 'read');
  }
  if (message.contains('closed stream')) {
    return QuicRecvStreamStateException(state: 'closed', operation: 'read');
  }
  return _mapConnectionLossError(error, operation: 'read from stream');
}

Object _mapSendWriteError(Object error, {required String operation}) {
  final message = error.toString();
  final stoppedMatch = RegExp(r'quic_send_stopped:(\d+)').firstMatch(message);
  if (stoppedMatch != null) {
    return QuicSendStreamStateException(
      state: 'stopped:${stoppedMatch.group(1)!}',
      operation: operation,
    );
  }
  if (message.contains('quic_send_closed_stream')) {
    return QuicSendStreamStateException(state: 'closed', operation: operation);
  }
  if (message.contains('closed stream')) {
    return QuicSendStreamStateException(state: 'closed', operation: operation);
  }
  if (message.contains('quic_send_zero_rtt_rejected')) {
    return QuicSendStreamStateException(
      state: 'zero_rtt_rejected',
      operation: operation,
    );
  }
  return _mapConnectionLossError(error, operation: '$operation to stream');
}

Object _mapConnectionLossError(Object error, {required String operation}) {
  final message = error.toString();
  final prefix = 'quic_connection_lost:';
  final start = message.indexOf(prefix);
  if (start != -1) {
    final payload = message.substring(start + prefix.length);
    final separatorIndex = payload.indexOf(':');
    if (separatorIndex == -1) {
      return QuicConnectionLostException(
        operation: operation,
        kind: QuicConnectionLossKind.unknown,
        detail: payload,
      );
    }
    final kindText = payload.substring(0, separatorIndex);
    final detail = payload.substring(separatorIndex + 1);
    return QuicConnectionLostException(
      operation: operation,
      kind: _parseConnectionLossKind(kindText),
      detail: detail,
    );
  }

  final legacyKind = _inferLegacyConnectionLossKind(message);
  if (legacyKind != null) {
    return QuicConnectionLostException(
      operation: operation,
      kind: legacyKind,
      detail: message,
    );
  }
  return error;
}

QuicConnectionLossKind _parseConnectionLossKind(String kind) {
  switch (kind) {
    case 'version_mismatch':
      return QuicConnectionLossKind.versionMismatch;
    case 'transport_error':
      return QuicConnectionLossKind.transportError;
    case 'connection_closed':
      return QuicConnectionLossKind.connectionClosed;
    case 'application_closed':
      return QuicConnectionLossKind.applicationClosed;
    case 'reset':
      return QuicConnectionLossKind.reset;
    case 'timed_out':
      return QuicConnectionLossKind.timedOut;
    case 'locally_closed':
      return QuicConnectionLossKind.locallyClosed;
    case 'cids_exhausted':
      return QuicConnectionLossKind.cidsExhausted;
    default:
      return QuicConnectionLossKind.unknown;
  }
}

QuicConnectionLossKind? _inferLegacyConnectionLossKind(String message) {
  if (message.contains('closed by peer:')) {
    return QuicConnectionLossKind.applicationClosed;
  }
  if (message.contains('aborted by peer:')) {
    return QuicConnectionLossKind.connectionClosed;
  }
  if (message.contains('reset by peer')) {
    return QuicConnectionLossKind.reset;
  }
  if (message.contains('timed out')) {
    return QuicConnectionLossKind.timedOut;
  }
  if (message.contains('connection lost')) {
    return QuicConnectionLossKind.transportError;
  }
  if (message.contains('closed')) {
    return QuicConnectionLossKind.locallyClosed;
  }
  return null;
}
