import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_quinn/rust_quinn.dart';
import 'package:rust_quinn/src/generated/api.dart' as raw;
import 'package:rust_quinn/src/generated/frb_generated.dart' as frb;
// Note: These imports will work after FFI generation
// import 'package:rust_quinn/rust_quinn.dart';

/// rust_quinn Plugin Tests
///
/// These tests verify the critical APIs that flutter_quic 1.0.0 lacks:
/// - accept_connection() - Accept incoming connections
/// - accept_bidirectional_stream() - Accept bidirectional streams
/// - accept_unidirectional_stream() - Accept unidirectional streams
///
/// Run: flutter test test/rust_quinn_test.dart
///
/// Prerequisites:
/// 1. Run `flutter_rust_bridge_codegen generate` to generate FFI bindings
/// 2. Build Rust library: cargo build --release
/// 3. Platform-specific native library must be available

void main() {
  group('Facade API', () {
    final api = _MockRustLibApi();

    setUpAll(() {
      RustQuinnFacade.initMock(api: api);
    });

    setUp(() {
      api.reset();
    });

    test('generateSelfSignedCert returns native certificate bytes', () async {
      api.generateSelfSignedCertResult = (
        Uint8List.fromList([0x30, 0x01]),
        Uint8List.fromList([0x30, 0x02]),
      );

      final (:certDer, :keyDer) = await RustQuinnFacade.generateSelfSignedCert(
        commonName: 'test-device',
      );

      expect(certDer, [0x30, 0x01]);
      expect(keyDer, [0x30, 0x02]);
    });

    test('connectInsecure forwards insecure TLS config', () async {
      api.createClientEndpointResult = api.endpoint1;
      api.connectToServerResult = (
        api.connection1,
        '127.0.0.1:57620',
        BigInt.one,
      );

      final endpoint = await RustQuinnFacade.createClientEndpoint();
      await endpoint.connectInsecure(
        addr: '127.0.0.1:57620',
        serverName: 'test-server',
      );

      expect(api.lastConnectVerifyCertificates, isFalse);
      expect(api.lastConnectPinnedCertDer, isNull);
      expect(api.lastConnectAddr, '127.0.0.1:57620');
      expect(api.lastConnectServerName, 'test-server');
    });

    test('connectPinned uses copied pinned certificate bytes', () async {
      api.createClientEndpointResult = api.endpoint1;
      api.connectToServerResult = (
        api.connection1,
        '127.0.0.1:57620',
        BigInt.one,
      );
      final pinned = Uint8List.fromList([1, 2, 3]);

      final endpoint = await RustQuinnFacade.createClientEndpoint();
      await endpoint.connectPinned(
        addr: '127.0.0.1:57620',
        serverName: 'test-server',
        pinnedCertDer: pinned,
      );
      pinned[0] = 9;

      expect(api.lastConnectVerifyCertificates, isTrue);
      expect(api.lastConnectPinnedCertDer, isNotNull);
      expect(api.lastConnectPinnedCertDer, [1, 2, 3]);
    });

    test('connect forwards system TLS config to native layer', () async {
      api.createClientEndpointResult = api.endpoint1;
      api.connectToServerResult = (
        api.connection1,
        '127.0.0.1:57620',
        BigInt.one,
      );
      final endpoint = await RustQuinnFacade.createClientEndpoint();

      await endpoint.connect(
        addr: '127.0.0.1:57620',
        serverName: 'test-server',
        tls: const QuicTlsConfig.system(),
      );

      expect(api.lastConnectVerifyCertificates, isTrue);
      expect(api.lastConnectPinnedCertDer, isNull);
      expect(api.lastConnectAddr, '127.0.0.1:57620');
      expect(api.lastConnectServerName, 'test-server');
    });

    test('system TLS config keeps verify flag enabled without pin copy', () {
      const tls = QuicTlsConfig.system();

      expect(tls.mode, QuicTlsMode.system);
      expect(tls.verifyCertificates, isTrue);
      expect(tls.pinnedCertDer, isNull);
    });

    test('connect exposes remote address and connection id', () async {
      api.createClientEndpointResult = api.endpoint1;
      api.connectToServerResult = (
        api.connection1,
        '127.0.0.1:57620',
        BigInt.from(7),
      );
      final endpoint = await RustQuinnFacade.createClientEndpoint();

      final connection = await endpoint.connectInsecure(
        addr: '127.0.0.1:57620',
        serverName: 'test-server',
      );

      expect(connection.remoteAddress, '127.0.0.1:57620');
      expect(connection.connectionId, 7);
    });

    test('getMaxDatagramSize converts native BigInt into int', () async {
      api.createClientEndpointResult = api.endpoint1;
      api.connectToServerResult = (
        api.connection1,
        '127.0.0.1:57620',
        BigInt.one,
      );
      api.getMaxDatagramSizeResult = BigInt.from(1350);
      final endpoint = await RustQuinnFacade.createClientEndpoint();
      final connection = await endpoint.connectInsecure(
        addr: '127.0.0.1:57620',
        serverName: 'test-server',
      );

      expect(await connection.getMaxDatagramSize(), 1350);

      api.getMaxDatagramSizeResult = null;
      expect(await connection.getMaxDatagramSize(), isNull);
    });

    group('Endpoint lifecycle', () {
      test('acceptConnectionOrNull converts timeout into null', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.acceptConnectionTimedOut = true;
        final endpoint = await RustQuinnFacade.createClientEndpoint();

        final connection = await endpoint.acceptConnectionOrNull(
          timeout: const Duration(milliseconds: 5),
        );

        expect(connection, isNull);
      });

      test('acceptConnection throws TimeoutException on timeout', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.acceptConnectionTimedOut = true;
        final endpoint = await RustQuinnFacade.createClientEndpoint();

        await expectLater(
          endpoint.acceptConnection(timeout: const Duration(milliseconds: 5)),
          throwsA(
            isA<QuicAcceptTimeoutException>().having(
              (error) => error.duration,
              'duration',
              const Duration(milliseconds: 5),
            ),
          ),
        );
      });

      test('acceptConnection rejects negative timeout', () async {
        api.createClientEndpointResult = api.endpoint1;
        final endpoint = await RustQuinnFacade.createClientEndpoint();

        await expectLater(
          endpoint.acceptConnection(timeout: const Duration(milliseconds: -1)),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.name,
              'name',
              'timeout',
            ),
          ),
        );
      });

      test('acceptConnectionOrNull throws after endpoint dispose', () async {
        api.createClientEndpointResult = api.endpoint1;
        final endpoint = await RustQuinnFacade.createClientEndpoint();

        endpoint.dispose();

        await expectLater(
          endpoint.acceptConnectionOrNull(
            timeout: const Duration(milliseconds: 5),
          ),
          throwsA(isA<StateError>()),
        );
      });

      test('acceptConnection throws after server endpoint dispose', () async {
        api.createServerConfigResult = api.serverConfig1;
        api.createServerEndpointResult = api.endpoint2;
        final config = await RustQuinnFacade.createServerConfig(
          certDer: Uint8List.fromList([1]),
          keyDer: Uint8List.fromList([2]),
        );
        final endpoint = await RustQuinnFacade.createServerEndpoint(
          addr: '127.0.0.1:57620',
          config: config,
        );

        endpoint.dispose();

        await expectLater(
          endpoint.acceptConnectionOrNull(
            timeout: const Duration(milliseconds: 5),
          ),
          throwsA(isA<StateError>()),
        );
      });

      test(
        'acceptConnectionOrNull throws after server endpoint dispose',
        () async {
          api.createServerConfigResult = api.serverConfig1;
          api.createServerEndpointResult = api.endpoint2;
          final config = await RustQuinnFacade.createServerConfig(
            certDer: Uint8List.fromList([1]),
            keyDer: Uint8List.fromList([2]),
          );
          final endpoint = await RustQuinnFacade.createServerEndpoint(
            addr: '127.0.0.1:57620',
            config: config,
          );

          endpoint.dispose();

          await expectLater(
            endpoint.acceptConnectionOrNull(
              timeout: const Duration(milliseconds: 5),
            ),
            throwsA(isA<StateError>()),
          );
        },
      );

      test(
        'acceptConnection keeps endpoint handle stable for next accept',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.acceptConnectionResults.add((
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          ));
          api.acceptConnectionResults.add((
            api.connection2,
            '127.0.0.1:57621',
            BigInt.two,
          ));
          final endpoint = await RustQuinnFacade.createClientEndpoint();

          await endpoint.acceptConnection();
          await endpoint.acceptConnection();

          expect(api.acceptConnectionEndpoints, [api.endpoint1, api.endpoint1]);
        },
      );

      test(
        'endpoint dispose is idempotent and prevents later operations',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          final endpoint = await RustQuinnFacade.createClientEndpoint();

          endpoint.dispose();
          endpoint.dispose();

          expect(endpoint.isDisposed, isTrue);
          expect(api.endpoint1.disposeCount, 1);
          expect(
            endpoint.connectInsecure(
              addr: '127.0.0.1:57620',
              serverName: 'test-server',
            ),
            throwsA(isA<StateError>()),
          );
        },
      );

      test('server config dispose prevents endpoint creation', () async {
        api.createServerConfigResult = api.serverConfig1;
        final config = await RustQuinnFacade.createServerConfig(
          certDer: Uint8List.fromList([1]),
          keyDer: Uint8List.fromList([2]),
        );

        config.dispose();
        config.dispose();

        expect(config.isDisposed, isTrue);
        expect(api.serverConfig1.disposeCount, 1);
        expect(
          RustQuinnFacade.createServerEndpoint(
            addr: '127.0.0.1:57620',
            config: config,
          ),
          throwsA(isA<StateError>()),
        );
      });
    });

    group('Connection lifecycle', () {
      test(
        'close is idempotent and prevents later connection operations',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );

          await connection.close(errorCode: 0, reason: 'done');
          await connection.close(errorCode: 0, reason: 'done');

          expect(api.closeConnectionCallCount, 1);
          expect(await connection.isAlive(), isFalse);
          expect(
            connection.openBidirectionalStream(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'open bidirectional stream',
              ),
            ),
          );
        },
      );

      test(
        'connection dispose is idempotent and prevents later operations',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );

          connection.dispose();
          connection.dispose();

          expect(connection.isDisposed, isTrue);
          expect(api.connection1.disposeCount, 1);
          expect(await connection.isAlive(), isFalse);
          expect(api.closeConnectionCallCount, 0);
          expect(
            connection.openBidirectionalStream(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'open bidirectional stream',
              ),
            ),
          );
        },
      );

      test('close after connection dispose stays a no-op', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );

        connection.dispose();
        await connection.close(errorCode: 7, reason: 'ignored');

        expect(api.closeConnectionCallCount, 0);
        expect(api.connection1.disposeCount, 1);
      });

      test('close prevents later datagram operations', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );

        await connection.close(errorCode: 0, reason: 'done');

        expect(
          connection.sendDatagram(Uint8List.fromList([1])),
          throwsA(
            isA<QuicConnectionClosedException>().having(
              (error) => error.operation,
              'operation',
              'send datagram',
            ),
          ),
        );
        expect(
          connection.readDatagram(),
          throwsA(
            isA<QuicConnectionClosedException>().having(
              (error) => error.operation,
              'operation',
              'read datagram',
            ),
          ),
        );
      });

      test('close prevents later stream open and accept operations', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );

        await connection.close(errorCode: 0, reason: 'done');

        expect(
          connection.openUnidirectionalStream(),
          throwsA(
            isA<QuicConnectionClosedException>().having(
              (error) => error.operation,
              'operation',
              'open unidirectional stream',
            ),
          ),
        );
        expect(
          connection.acceptBidirectionalStream(),
          throwsA(
            isA<QuicConnectionClosedException>().having(
              (error) => error.operation,
              'operation',
              'accept bidirectional stream',
            ),
          ),
        );
        expect(
          connection.acceptUnidirectionalStream(),
          throwsA(
            isA<QuicConnectionClosedException>().having(
              (error) => error.operation,
              'operation',
              'accept unidirectional stream',
            ),
          ),
        );
      });
    });

    group('Send lifecycle', () {
      test('finish prevents later send writes', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openUnidirectionalStreamResult = api.send1;
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final send = await connection.openUnidirectionalStream();

        await send.finish();

        expect(
          send.write(Uint8List.fromList([1])),
          throwsA(
            isA<QuicSendStreamStateException>()
                .having((error) => error.state, 'state', 'finished')
                .having((error) => error.operation, 'operation', 'write'),
          ),
        );
      });

      test(
        'send stream dispose is idempotent and blocks later writes',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openUnidirectionalStreamResult = api.send1;
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final send = await connection.openUnidirectionalStream();

          send.dispose();
          send.dispose();

          expect(send.isDisposed, isTrue);
          expect(api.send1.disposeCount, 1);
          expect(
            send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicSendStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'write'),
            ),
          );
        },
      );

      test('dispose after finish marks send stream disposed locally', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openUnidirectionalStreamResult = api.send1;
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final send = await connection.openUnidirectionalStream();

        await send.finish();
        send.dispose();
        send.dispose();

        expect(send.isDisposed, isTrue);
        expect(api.send1.disposeCount, 0);
        expect(
          send.write(Uint8List.fromList([1])),
          throwsA(
            isA<QuicSendStreamStateException>()
                .having((error) => error.state, 'state', 'disposed')
                .having((error) => error.operation, 'operation', 'write'),
          ),
        );
      });

      test(
        'finish after connection close still marks send stream finished locally',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openUnidirectionalStreamResult = api.send1;
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final send = await connection.openUnidirectionalStream();

          await connection.close(errorCode: 0, reason: 'done');
          await send.finish();

          expect(
            send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicSendStreamStateException>()
                  .having((error) => error.state, 'state', 'finished')
                  .having((error) => error.operation, 'operation', 'write'),
            ),
          );
        },
      );

      test(
        'existing send stream write after connection close maps local close into connection loss',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openUnidirectionalStreamResult = api.send1;
          api.writeToStreamError = Exception(
            'quic_connection_lost:locally_closed:locally closed',
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final send = await connection.openUnidirectionalStream();

          await connection.close(errorCode: 0, reason: 'done');

          await expectLater(
            send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicConnectionLostException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    QuicConnectionLossKind.locallyClosed,
                  )
                  .having(
                    (error) => error.operation,
                    'operation',
                    'write to stream',
                  ),
            ),
          );
        },
      );

      test(
        'reset forwards error code and prevents later send writes',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openUnidirectionalStreamResult = api.send1;
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final send = await connection.openUnidirectionalStream();

          await send.reset(errorCode: 42);

          expect(api.resetSendStreamCallCount, 1);
          expect(api.lastResetSendStreamErrorCode, 42);
          expect(
            send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicSendStreamStateException>()
                  .having((error) => error.state, 'state', 'reset')
                  .having((error) => error.operation, 'operation', 'write'),
            ),
          );
        },
      );

      test('dispose after reset marks send stream disposed locally', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openUnidirectionalStreamResult = api.send1;
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final send = await connection.openUnidirectionalStream();

        await send.reset(errorCode: 42);
        send.dispose();
        send.dispose();

        expect(send.isDisposed, isTrue);
        expect(api.send1.disposeCount, 0);
        expect(api.resetSendStreamCallCount, 1);
        expect(
          send.write(Uint8List.fromList([1])),
          throwsA(
            isA<QuicSendStreamStateException>()
                .having((error) => error.state, 'state', 'disposed')
                .having((error) => error.operation, 'operation', 'write'),
          ),
        );
      });

      test(
        'reset after connection close still marks send stream reset locally',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openUnidirectionalStreamResult = api.send1;
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final send = await connection.openUnidirectionalStream();

          await connection.close(errorCode: 0, reason: 'done');
          await send.reset(errorCode: 42);

          expect(api.resetSendStreamCallCount, 1);
          expect(
            send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicSendStreamStateException>()
                  .having((error) => error.state, 'state', 'reset')
                  .having((error) => error.operation, 'operation', 'write'),
            ),
          );
        },
      );

      test(
        'close rejects out-of-range error codes before hitting low-level',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );

          await expectLater(
            connection.close(errorCode: -1),
            throwsA(
              isA<ArgumentError>().having(
                (error) => error.name,
                'name',
                'errorCode',
              ),
            ),
          );
          await expectLater(
            connection.close(errorCode: 0x1_0000_0000),
            throwsA(
              isA<ArgumentError>().having(
                (error) => error.name,
                'name',
                'errorCode',
              ),
            ),
          );
          expect(api.closeConnectionCallCount, 0);
        },
      );

      test(
        'reset rejects out-of-range error codes before hitting low-level',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openUnidirectionalStreamResult = api.send1;
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final send = await connection.openUnidirectionalStream();

          await expectLater(
            send.reset(errorCode: -1),
            throwsA(
              isA<ArgumentError>().having(
                (error) => error.name,
                'name',
                'errorCode',
              ),
            ),
          );
          await expectLater(
            send.reset(errorCode: 0x1_0000_0000),
            throwsA(
              isA<ArgumentError>().having(
                (error) => error.name,
                'name',
                'errorCode',
              ),
            ),
          );
          expect(api.resetSendStreamCallCount, 0);
        },
      );
    });

    group('Recv lifecycle', () {
      test('readToEnd caches EOF and avoids second low-level call', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        api.readFromStreamResults.add((
          api.recv2,
          Uint8List.fromList([1, 2, 3]),
        ));
        api.readFromStreamResults.add((api.recv2, null));
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        final first = await stream.recv.readToEnd(maxLen: 16);
        final second = await stream.recv.readToEnd(maxLen: 16);

        expect(first, [1, 2, 3]);
        expect(second, isEmpty);
        expect(api.readFromStreamCallCount, 2);
      });

      test(
        'dispose after EOF readToEnd blocks later reads immediately',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamResults.add((
            api.recv2,
            Uint8List.fromList([1, 2, 3]),
          ));
          api.readFromStreamResults.add((api.recv2, null));
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          expect(await stream.recv.readToEnd(maxLen: 16), [1, 2, 3]);

          stream.recv.dispose();
          stream.recv.dispose();

          expect(stream.recv.isDisposed, isTrue);
          expect(api.recv2.disposeCount, 1);
          expect(
            stream.recv.read(maxLen: 1),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
      );

      test('read rejects non-positive maxLen', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        await expectLater(
          stream.recv.read(maxLen: 0),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.name,
              'name',
              'maxLen',
            ),
          ),
        );
        expect(api.readFromStreamCallCount, 0);
      });

      test('read maps peer reset into QuicRecvResetException', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        api.readFromStreamError = Exception('quic_recv_reset:42');
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        await expectLater(
          stream.recv.read(maxLen: 8),
          throwsA(
            isA<QuicRecvResetException>().having(
              (error) => error.errorCode,
              'errorCode',
              42,
            ),
          ),
        );
      });

      test(
        'read maps closed recv stream into QuicRecvStreamStateException',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamError = Exception('quic_recv_closed_stream');
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await expectLater(
            stream.recv.read(maxLen: 8),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'closed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
      );

      test(
        'read maps legacy peer-close text into QuicConnectionLostException',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamError = Exception(
            'Failed to read from stream\n\nCaused by:\n    closed by peer: peer close (code 0)',
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await expectLater(
            stream.recv.read(maxLen: 8),
            throwsA(
              isA<QuicConnectionLostException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    QuicConnectionLossKind.applicationClosed,
                  )
                  .having(
                    (error) => error.operation,
                    'operation',
                    'read from stream',
                  ),
            ),
          );
        },
      );

      test('readToEnd rejects non-positive maxLen', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        await expectLater(
          stream.recv.readToEnd(maxLen: 0),
          throwsA(
            isA<ArgumentError>().having(
              (error) => error.name,
              'name',
              'maxLen',
            ),
          ),
        );
        expect(api.readFromStreamCallCount, 0);
      });

      test(
        'readDatagram maps connection loss into QuicConnectionLostException',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.readDatagramError = Exception(
            'quic_connection_lost:application_closed:closed by peer: error 0',
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );

          await expectLater(
            connection.readDatagram(),
            throwsA(
              isA<QuicConnectionLostException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    QuicConnectionLossKind.applicationClosed,
                  )
                  .having(
                    (error) => error.operation,
                    'operation',
                    'read datagram',
                  ),
            ),
          );
        },
      );

      test(
        'readDatagram maps legacy connection loss text into QuicConnectionLostException',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.readDatagramError = Exception(
            'Failed to read datagram\n\nCaused by:\n    closed by peer: peer close (code 0)',
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );

          await expectLater(
            connection.readDatagram(),
            throwsA(
              isA<QuicConnectionLostException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    QuicConnectionLossKind.applicationClosed,
                  )
                  .having(
                    (error) => error.operation,
                    'operation',
                    'read datagram',
                  ),
            ),
          );
        },
      );

      test('readToEnd allows payload exactly at maxLen', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        api.readFromStreamResults.add((
          api.recv2,
          Uint8List.fromList([1, 2, 3]),
        ));
        api.readFromStreamResults.add((api.recv2, null));
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        final data = await stream.recv.readToEnd(maxLen: 3);

        expect(data, [1, 2, 3]);
        expect(api.readFromStreamCallCount, 2);
      });

      test(
        'readToEnd throws when payload exceeds maxLen and preserves overflow',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamResults.add((
            api.recv2,
            Uint8List.fromList([1, 2, 3]),
          ));
          api.readFromStreamResults.add((api.recv2, Uint8List.fromList([4])));
          api.readFromStreamResults.add((api.recv2, null));
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await expectLater(
            stream.recv.readToEnd(maxLen: 3),
            throwsA(
              isA<QuicReadOverflowException>().having(
                (error) => error.maxLen,
                'maxLen',
                3,
              ),
            ),
          );
          expect(await stream.recv.read(maxLen: 4), [4]);
          expect(await stream.recv.read(maxLen: 4), isNull);
          expect(api.readFromStreamCallCount, 3);
        },
      );

      test(
        'dispose after readToEnd overflow clears buffered overflow and blocks later reads',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamResults.add((
            api.recv2,
            Uint8List.fromList([1, 2, 3]),
          ));
          api.readFromStreamResults.add((api.recv2, Uint8List.fromList([4])));
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await expectLater(
            stream.recv.readToEnd(maxLen: 3),
            throwsA(isA<QuicReadOverflowException>()),
          );

          stream.recv.dispose();
          stream.recv.dispose();

          expect(stream.recv.isDisposed, isTrue);
          expect(api.recv2.disposeCount, 1);
          expect(
            stream.recv.read(maxLen: 4),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
      );

      test(
        'recv stream dispose is idempotent and blocks later reads',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          stream.recv.dispose();
          stream.recv.dispose();

          expect(stream.recv.isDisposed, isTrue);
          expect(api.recv1.disposeCount, 1);
          expect(
            stream.recv.read(maxLen: 1),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
      );

      test(
        'existing recv stream read after connection close maps local close into connection loss',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamError = Exception(
            'quic_connection_lost:locally_closed:locally closed',
          );
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await connection.close(errorCode: 0, reason: 'done');

          await expectLater(
            stream.recv.read(maxLen: 1),
            throwsA(
              isA<QuicConnectionLostException>()
                  .having(
                    (error) => error.kind,
                    'kind',
                    QuicConnectionLossKind.locallyClosed,
                  )
                  .having(
                    (error) => error.operation,
                    'operation',
                    'read from stream',
                  ),
            ),
          );
        },
      );

      test(
        'dispose after connection close makes existing recv stream report disposed locally',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await connection.close(errorCode: 0, reason: 'done');
          stream.recv.dispose();
          stream.recv.dispose();

          expect(stream.recv.isDisposed, isTrue);
          expect(api.recv1.disposeCount, 1);
          expect(
            stream.recv.read(maxLen: 1),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
      );

      test(
        'close after readToEnd overflow keeps buffered overflow readable until dispose',
        () async {
          api.createClientEndpointResult = api.endpoint1;
          api.connectToServerResult = (
            api.connection1,
            '127.0.0.1:57620',
            BigInt.one,
          );
          api.openBidirectionalStreamResult = (api.send1, api.recv1);
          api.readFromStreamResults.add((
            api.recv2,
            Uint8List.fromList([1, 2, 3]),
          ));
          api.readFromStreamResults.add((api.recv2, Uint8List.fromList([4])));
          final endpoint = await RustQuinnFacade.createClientEndpoint();
          final connection = await endpoint.connectInsecure(
            addr: '127.0.0.1:57620',
            serverName: 'test-server',
          );
          final stream = await connection.openBidirectionalStream();

          await expectLater(
            stream.recv.readToEnd(maxLen: 3),
            throwsA(isA<QuicReadOverflowException>()),
          );

          await connection.close(errorCode: 0, reason: 'done');

          expect(await stream.recv.read(maxLen: 4), [4]);
        },
      );

      test('recv stream dispose also blocks readToEnd', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        stream.recv.dispose();

        await expectLater(
          stream.recv.readToEnd(maxLen: 1),
          throwsA(
            isA<QuicRecvStreamStateException>()
                .having((error) => error.state, 'state', 'disposed')
                .having((error) => error.operation, 'operation', 'read'),
          ),
        );
      });

      test('bidirectional stream dispose releases both halves', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        stream.dispose();

        expect(stream.isDisposed, isTrue);
        expect(api.send1.disposeCount, 1);
        expect(api.recv1.disposeCount, 1);
      });

      test('bidirectional stream dispose is idempotent', () async {
        api.createClientEndpointResult = api.endpoint1;
        api.connectToServerResult = (
          api.connection1,
          '127.0.0.1:57620',
          BigInt.one,
        );
        api.openBidirectionalStreamResult = (api.send1, api.recv1);
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        final connection = await endpoint.connectInsecure(
          addr: '127.0.0.1:57620',
          serverName: 'test-server',
        );
        final stream = await connection.openBidirectionalStream();

        stream.dispose();
        stream.dispose();

        expect(api.send1.disposeCount, 1);
        expect(api.recv1.disposeCount, 1);
      });
    });
  });
}

class _MockRustLibApi implements frb.RustLibApi {
  final endpoint1 = _FakeQuinnEndpoint('endpoint1');
  final endpoint2 = _FakeQuinnEndpoint('endpoint2');
  final endpoint3 = _FakeQuinnEndpoint('endpoint3');
  final serverConfig1 = _FakeQuinnServerConfig('serverConfig1');
  final connection1 = _FakeQuinnConnection('connection1');
  final connection2 = _FakeQuinnConnection('connection2');
  final send1 = _FakeQuinnSendStream('send1');
  final recv1 = _FakeQuinnRecvStream('recv1');
  final recv2 = _FakeQuinnRecvStream('recv2');

  raw.QuinnEndpoint? createClientEndpointResult;
  raw.QuinnServerConfig? createServerConfigResult;
  raw.QuinnEndpoint? createServerEndpointResult;
  (raw.QuinnConnection, String, BigInt)? connectToServerResult;
  bool acceptConnectionTimedOut = false;
  final List<(raw.QuinnConnection, String, BigInt)> acceptConnectionResults =
      [];
  raw.QuinnSendStream? openUnidirectionalStreamResult;
  (raw.QuinnSendStream, raw.QuinnRecvStream)? openBidirectionalStreamResult;
  (Uint8List, Uint8List)? generateSelfSignedCertResult;
  BigInt? getMaxDatagramSizeResult;
  final List<(raw.QuinnRecvStream, Uint8List?)> readFromStreamResults = [];
  Object? readFromStreamError;
  Object? writeToStreamError;
  Uint8List? readDatagramResult;
  Object? readDatagramError;

  final List<raw.QuinnEndpoint> acceptConnectionEndpoints = [];
  bool? lastConnectVerifyCertificates;
  Uint8List? lastConnectPinnedCertDer;
  String? lastConnectAddr;
  String? lastConnectServerName;
  int closeConnectionCallCount = 0;
  int readFromStreamCallCount = 0;
  int resetSendStreamCallCount = 0;
  int? lastResetSendStreamErrorCode;

  void reset() {
    createClientEndpointResult = null;
    createServerConfigResult = null;
    createServerEndpointResult = null;
    connectToServerResult = null;
    acceptConnectionTimedOut = false;
    acceptConnectionResults.clear();
    openUnidirectionalStreamResult = null;
    openBidirectionalStreamResult = null;
    generateSelfSignedCertResult = null;
    getMaxDatagramSizeResult = null;
    readFromStreamResults.clear();
    readFromStreamError = null;
    writeToStreamError = null;
    readDatagramResult = null;
    readDatagramError = null;
    acceptConnectionEndpoints.clear();
    lastConnectVerifyCertificates = null;
    lastConnectPinnedCertDer = null;
    lastConnectAddr = null;
    lastConnectServerName = null;
    closeConnectionCallCount = 0;
    readFromStreamCallCount = 0;
    resetSendStreamCallCount = 0;
    lastResetSendStreamErrorCode = null;
    endpoint1.reset();
    endpoint2.reset();
    endpoint3.reset();
    serverConfig1.reset();
    connection1.reset();
    connection2.reset();
    send1.reset();
    recv1.reset();
    recv2.reset();
  }

  @override
  Future<(raw.QuinnConnection, String, BigInt)?> crateApiAcceptConnection({
    required raw.QuinnEndpoint endpoint,
    required BigInt timeoutMs,
  }) async {
    acceptConnectionEndpoints.add(endpoint);
    if (acceptConnectionTimedOut) {
      return null;
    }
    return acceptConnectionResults.removeAt(0);
  }

  @override
  Future<void> crateApiCloseConnection({
    required raw.QuinnConnection connection,
    required int errorCode,
    required String reason,
  }) async {
    closeConnectionCallCount += 1;
  }

  @override
  Future<(raw.QuinnConnection, String, BigInt)> crateApiConnectToServer({
    required raw.QuinnEndpoint endpoint,
    required String addr,
    required String serverName,
    required bool verifyCertificates,
    Uint8List? pinnedCertDer,
  }) async {
    lastConnectAddr = addr;
    lastConnectServerName = serverName;
    lastConnectVerifyCertificates = verifyCertificates;
    lastConnectPinnedCertDer = pinnedCertDer == null
        ? null
        : Uint8List.fromList(pinnedCertDer);
    return connectToServerResult ?? (connection1, addr, BigInt.one);
  }

  @override
  Future<raw.QuinnEndpoint> crateApiCreateClientEndpoint() async {
    return createClientEndpointResult ?? endpoint1;
  }

  @override
  Future<raw.QuinnServerConfig> crateApiCreateServerConfig({
    required List<int> certDer,
    required List<int> keyDer,
  }) async {
    return createServerConfigResult ?? serverConfig1;
  }

  @override
  Future<raw.QuinnEndpoint> crateApiCreateServerEndpoint({
    required String addr,
    required raw.QuinnServerConfig config,
  }) async {
    return createServerEndpointResult ?? endpoint2;
  }

  @override
  Future<(Uint8List, Uint8List)> crateApiGenerateSelfSignedCert({
    required String commonName,
  }) async {
    return generateSelfSignedCertResult ??
        (Uint8List.fromList([0x30]), Uint8List.fromList([0x30]));
  }

  @override
  Future<BigInt?> crateApiGetMaxDatagramSize({
    required raw.QuinnConnection connection,
  }) async {
    return getMaxDatagramSizeResult;
  }

  @override
  Future<bool> crateApiIsConnectionAlive({
    required raw.QuinnConnection connection,
  }) async {
    return true;
  }

  @override
  Future<(raw.QuinnSendStream, raw.QuinnRecvStream)>
  crateApiOpenBidirectionalStream({
    required raw.QuinnConnection connection,
  }) async {
    return openBidirectionalStreamResult ?? (send1, recv1);
  }

  @override
  Future<raw.QuinnSendStream> crateApiOpenUnidirectionalStream({
    required raw.QuinnConnection connection,
  }) async {
    return openUnidirectionalStreamResult ?? send1;
  }

  @override
  Future<(raw.QuinnRecvStream, Uint8List?)> crateApiReadFromStream({
    required raw.QuinnRecvStream stream,
    required BigInt maxLen,
  }) async {
    readFromStreamCallCount += 1;
    final error = readFromStreamError;
    if (error != null) {
      throw error;
    }
    return readFromStreamResults.isNotEmpty
        ? readFromStreamResults.removeAt(0)
        : (recv2, null);
  }

  @override
  Future<Uint8List> crateApiReadDatagram({
    required raw.QuinnConnection connection,
  }) async {
    final error = readDatagramError;
    if (error != null) {
      throw error;
    }
    final result = readDatagramResult;
    if (result == null) {
      throw StateError('readDatagramResult not set');
    }
    return result;
  }

  @override
  Future<void> crateApiFinishStream({
    required raw.QuinnSendStream stream,
  }) async {}

  @override
  Future<void> crateApiResetSendStream({
    required raw.QuinnSendStream stream,
    required int errorCode,
  }) async {
    resetSendStreamCallCount += 1;
    lastResetSendStreamErrorCode = errorCode;
  }

  @override
  Future<raw.QuinnSendStream> crateApiWriteToStream({
    required raw.QuinnSendStream stream,
    required List<int> data,
  }) async {
    final error = writeToStreamError;
    if (error != null) {
      throw error;
    }
    return stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeQuinnConnection implements raw.QuinnConnection {
  final String id;
  bool _isDisposed = false;
  int disposeCount = 0;

  _FakeQuinnConnection(this.id);

  @override
  bool get isDisposed => _isDisposed;

  @override
  void dispose() {
    disposeCount += 1;
    _isDisposed = true;
  }

  void reset() {
    _isDisposed = false;
    disposeCount = 0;
  }
}

final class _FakeQuinnEndpoint implements raw.QuinnEndpoint {
  final String id;
  bool _isDisposed = false;
  int disposeCount = 0;

  _FakeQuinnEndpoint(this.id);

  @override
  bool get isDisposed => _isDisposed;

  @override
  void dispose() {
    disposeCount += 1;
    _isDisposed = true;
  }

  void reset() {
    _isDisposed = false;
    disposeCount = 0;
  }
}

final class _FakeQuinnRecvStream implements raw.QuinnRecvStream {
  final String id;
  bool _isDisposed = false;
  int disposeCount = 0;

  _FakeQuinnRecvStream(this.id);

  @override
  bool get isDisposed => _isDisposed;

  @override
  void dispose() {
    disposeCount += 1;
    _isDisposed = true;
  }

  void reset() {
    _isDisposed = false;
    disposeCount = 0;
  }
}

final class _FakeQuinnSendStream implements raw.QuinnSendStream {
  final String id;
  bool _isDisposed = false;
  int disposeCount = 0;

  _FakeQuinnSendStream(this.id);

  @override
  bool get isDisposed => _isDisposed;

  @override
  void dispose() {
    disposeCount += 1;
    _isDisposed = true;
  }

  void reset() {
    _isDisposed = false;
    disposeCount = 0;
  }
}

final class _FakeQuinnServerConfig implements raw.QuinnServerConfig {
  final String id;
  bool _isDisposed = false;
  int disposeCount = 0;

  _FakeQuinnServerConfig(this.id);

  @override
  bool get isDisposed => _isDisposed;

  @override
  void dispose() {
    disposeCount += 1;
    _isDisposed = true;
  }

  void reset() {
    _isDisposed = false;
    disposeCount = 0;
  }
}
