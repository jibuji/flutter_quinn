import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rust_quinn/rust_quinn.dart';

final String? _nativeSkipReason = _detectNativeSkipReason();

void main() {
  group('Facade native integration', () {
    tearDownAll(() {
      if (_nativeSkipReason == null) {
        RustQuinnFacade.dispose();
      }
    });

    test('public API auto-initializes after dispose', () async {
      RustQuinnFacade.dispose();

      final endpoint = await RustQuinnFacade.createClientEndpoint();

      expect(endpoint, isA<QuicEndpointHandle>());
    }, skip: _nativeSkipReason);

    test('certificate generation returns DER data', () async {
      final (:certDer, :keyDer) = await RustQuinnFacade.generateSelfSignedCert(
        commonName: 'native-test-device',
      );

      expect(certDer, isNotEmpty);
      expect(keyDer, isNotEmpty);
      expect(certDer.first, equals(0x30));
      expect(keyDer.first, equals(0x30));
    }, skip: _nativeSkipReason);

    group('Endpoint lifecycle', () {
      test('server config can be created from certificate', () async {
        final (
          :certDer,
          :keyDer,
        ) = await RustQuinnFacade.generateSelfSignedCert(
          commonName: 'native-test-device',
        );

        final config = await RustQuinnFacade.createServerConfig(
          certDer: certDer,
          keyDer: keyDer,
        );

        expect(config, isA<QuicServerConfigHandle>());
      }, skip: _nativeSkipReason);

      test(
        'server config dispose prevents endpoint creation',
        () async {
          final (
            :certDer,
            :keyDer,
          ) = await RustQuinnFacade.generateSelfSignedCert(
            commonName: 'native-test-disposed-server-config',
          );

          final config = await RustQuinnFacade.createServerConfig(
            certDer: certDer,
            keyDer: keyDer,
          );

          config.dispose();
          config.dispose();

          expect(config.isDisposed, isTrue);
          expect(
            RustQuinnFacade.createServerEndpoint(
              addr: '127.0.0.1:58105',
              config: config,
            ),
            throwsA(isA<StateError>()),
          );
        },
        skip: _nativeSkipReason,
      );

      test('client endpoint can be created', () async {
        final endpoint = await RustQuinnFacade.createClientEndpoint();
        expect(endpoint, isA<QuicEndpointHandle>());
      }, skip: _nativeSkipReason);

      test('client endpoint dispose prevents later connect', () async {
        final endpoint = await RustQuinnFacade.createClientEndpoint();

        endpoint.dispose();
        endpoint.dispose();

        expect(endpoint.isDisposed, isTrue);
        expect(
          endpoint.connectInsecure(
            addr: '127.0.0.1:58106',
            serverName: 'native-test-disposed-endpoint',
          ),
          throwsA(isA<StateError>()),
        );
      }, skip: _nativeSkipReason);

      test(
        'client endpoint can be reused for multiple connections',
        () async {
          final fixture = await _createServerFixture(
            port: 58052,
            commonName: 'native-test-reuse-client-endpoint',
          );
          final client = await RustQuinnFacade.createClientEndpoint();

          final acceptFirst = fixture.server.acceptConnection(
            timeout: const Duration(seconds: 2),
          );
          final firstConnection = await client.connectInsecure(
            addr: fixture.addr,
            serverName: fixture.serverName,
          );
          final firstAccepted = await acceptFirst;

          final acceptSecond = fixture.server.acceptConnection(
            timeout: const Duration(seconds: 2),
          );
          final secondConnection = await client.connectInsecure(
            addr: fixture.addr,
            serverName: fixture.serverName,
          );
          final secondAccepted = await acceptSecond;

          expect(await firstConnection.isAlive(), isTrue);
          expect(await secondConnection.isAlive(), isTrue);
          expect(await firstAccepted.isAlive(), isTrue);
          expect(await secondAccepted.isAlive(), isTrue);
        },
        skip: _nativeSkipReason,
      );

      test('server endpoint binds to explicit address', () async {
        final (
          :certDer,
          :keyDer,
        ) = await RustQuinnFacade.generateSelfSignedCert(
          commonName: 'native-test-device',
        );
        final config = await RustQuinnFacade.createServerConfig(
          certDer: certDer,
          keyDer: keyDer,
        );

        final endpoint = await RustQuinnFacade.createServerEndpoint(
          addr: '127.0.0.1:58080',
          config: config,
        );

        expect(endpoint, isA<QuicEndpointHandle>());
      }, skip: _nativeSkipReason);

      test('server endpoint rejects invalid address', () async {
        final (
          :certDer,
          :keyDer,
        ) = await RustQuinnFacade.generateSelfSignedCert(
          commonName: 'native-test-device',
        );
        final config = await RustQuinnFacade.createServerConfig(
          certDer: certDer,
          keyDer: keyDer,
        );

        expect(
          RustQuinnFacade.createServerEndpoint(
            addr: 'invalid:address',
            config: config,
          ),
          throwsA(isA<Exception>()),
        );
      }, skip: _nativeSkipReason);

      test('acceptConnectionOrNull times out cleanly', () async {
        final fixture = await _createServerFixture(
          port: 58081,
          commonName: 'native-test-device-timeout',
        );

        final connection = await fixture.server.acceptConnectionOrNull(
          timeout: const Duration(milliseconds: 50),
        );

        expect(connection, isNull);
      }, skip: _nativeSkipReason);

      test(
        'server endpoint dispose prevents later acceptConnection',
        () async {
          final fixture = await _createServerFixture(
            port: 58109,
            commonName: 'native-test-disposed-server-accept',
          );

          fixture.server.dispose();
          fixture.server.dispose();

          expect(fixture.server.isDisposed, isTrue);
          expect(
            fixture.server.acceptConnection(
              timeout: const Duration(milliseconds: 5),
            ),
            throwsA(isA<StateError>()),
          );
        },
        skip: _nativeSkipReason,
      );

      test(
        'server endpoint dispose prevents later acceptConnectionOrNull',
        () async {
          final fixture = await _createServerFixture(
            port: 58110,
            commonName: 'native-test-disposed-server-accept-or-null',
          );

          fixture.server.dispose();
          fixture.server.dispose();

          expect(fixture.server.isDisposed, isTrue);
          expect(
            fixture.server.acceptConnectionOrNull(
              timeout: const Duration(milliseconds: 5),
            ),
            throwsA(isA<StateError>()),
          );
        },
        skip: _nativeSkipReason,
      );
    });

    test('client connects with insecure TLS', () async {
      final fixture = await _createServerFixture(
        port: 58082,
        commonName: 'native-test-connect-insecure',
      );
      final client = await RustQuinnFacade.createClientEndpoint();

      final connectFuture = client.connectInsecure(
        addr: fixture.addr,
        serverName: fixture.serverName,
      );
      final acceptFuture = fixture.server.acceptConnection(
        timeout: const Duration(seconds: 2),
      );

      final clientConnection = await connectFuture;
      final serverConnection = await acceptFuture;

      expect(clientConnection, isA<QuicConnectionHandle>());
      expect(serverConnection, isA<QuicConnectionHandle>());
      expect(await clientConnection.isAlive(), isTrue);
      expect(await serverConnection.isAlive(), isTrue);
    }, skip: _nativeSkipReason);

    test('acceptConnection accepts incoming connection', () async {
      final fixture = await _createServerFixture(
        port: 58083,
        commonName: 'native-test-accept-connection',
      );
      final client = await RustQuinnFacade.createClientEndpoint();

      final acceptFuture = fixture.server.acceptConnection(
        timeout: const Duration(seconds: 2),
      );
      final clientConnection = await client.connectInsecure(
        addr: fixture.addr,
        serverName: fixture.serverName,
      );

      final accepted = await acceptFuture;
      expect(accepted, isA<QuicConnectionHandle>());
      expect(await clientConnection.isAlive(), isTrue);
      expect(await accepted.isAlive(), isTrue);
    }, skip: _nativeSkipReason);

    test('client opens bidirectional stream', () async {
      final fixture = await _createConnectedPair(
        port: 58084,
        commonName: 'native-test-open-bi',
      );

      final stream = await fixture.clientConnection.openBidirectionalStream();

      expect(stream.send, isA<QuicSendStreamHandle>());
      expect(stream.recv, isA<QuicRecvStreamHandle>());
    }, skip: _nativeSkipReason);

    test('bidirectional communication roundtrip works', () async {
      final fixture = await _createConnectedPair(
        port: 58085,
        commonName: 'native-test-roundtrip',
      );
      final expected = Uint8List.fromList([1, 2, 3, 4, 5]);

      final acceptStreamFuture = fixture.serverConnection
          .acceptBidirectionalStream(timeout: const Duration(seconds: 2));

      final clientStream = await fixture.clientConnection
          .openBidirectionalStream();
      await clientStream.send.writeAllAndFinish(expected);

      final serverStream = await acceptStreamFuture;
      expect(serverStream, isNotNull);

      final actual = await serverStream!.recv.readToEnd(maxLen: 1024);
      expect(actual, expected);
    }, skip: _nativeSkipReason);

    test('client rejects wrong pinned certificate', () async {
      final fixture = await _createServerFixture(
        port: 58086,
        commonName: 'native-test-wrong-pin',
      );
      final (:certDer, :keyDer) = await RustQuinnFacade.generateSelfSignedCert(
        commonName: 'native-test-wrong-pin-other',
      );
      expect(certDer, isNotEmpty);
      expect(keyDer, isNotEmpty);
      final client = await RustQuinnFacade.createClientEndpoint();

      expect(
        client.connectPinned(
          addr: fixture.addr,
          serverName: fixture.serverName,
          pinnedCertDer: certDer,
        ),
        throwsA(isA<Exception>()),
      );
    }, skip: _nativeSkipReason);

    test('client system TLS rejects self-signed server', () async {
      final fixture = await _createServerFixture(
        port: 58103,
        commonName: 'native-test-system-tls-self-signed',
      );
      final client = await RustQuinnFacade.createClientEndpoint();

      try {
        await client.connect(
          addr: fixture.addr,
          serverName: fixture.serverName,
          tls: const QuicTlsConfig.system(),
        );
        fail('Expected system TLS to reject self-signed certificate');
      } catch (error) {
        expect(error, isNot(isA<QuicUnsupportedTlsException>()));
      }
    }, skip: _nativeSkipReason);

    test('client opens unidirectional stream', () async {
      final fixture = await _createConnectedPair(
        port: 58087,
        commonName: 'native-test-open-uni',
      );

      final send = await fixture.clientConnection.openUnidirectionalStream();

      expect(send, isA<QuicSendStreamHandle>());
    }, skip: _nativeSkipReason);

    test('server accepts unidirectional stream', () async {
      final fixture = await _createConnectedPair(
        port: 58088,
        commonName: 'native-test-accept-uni',
      );
      final expected = Uint8List.fromList([9, 8, 7]);

      final acceptFuture = fixture.serverConnection.acceptUnidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final send = await fixture.clientConnection.openUnidirectionalStream();
      await send.writeAllAndFinish(expected);

      final recv = await acceptFuture;
      expect(recv, isNotNull);
      final actual = await recv!.readToEnd(maxLen: 1024);
      expect(actual, expected);
    }, skip: _nativeSkipReason);

    test('stream write and read works', () async {
      final fixture = await _createConnectedPair(
        port: 58089,
        commonName: 'native-test-stream-write-read',
      );
      final expected = Uint8List.fromList([11, 22, 33, 44, 55]);

      final acceptFuture = fixture.serverConnection.acceptBidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final clientStream = await fixture.clientConnection
          .openBidirectionalStream();
      await clientStream.send.write(Uint8List.fromList(expected.sublist(0, 2)));
      await clientStream.send.write(Uint8List.fromList(expected.sublist(2)));
      await clientStream.send.finish();

      final serverStream = await acceptFuture;
      expect(serverStream, isNotNull);
      final firstChunk = await serverStream!.recv.read(maxLen: 2);
      final rest = await serverStream.recv.readToEnd(maxLen: 1024);

      expect(firstChunk, expected.sublist(0, 2));
      expect(rest, expected.sublist(2));
    }, skip: _nativeSkipReason);

    group('Recv lifecycle', () {
      test(
        'existing recv stream read after connection close surfaces local connection loss',
        () async {
          final fixture = await _createConnectedPair(
            port: 58112,
            commonName: 'native-test-stream-read-after-close',
          );
          final stream = await fixture.clientConnection
              .openBidirectionalStream();

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test existing recv stream after close',
          );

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
        skip: _nativeSkipReason,
      );

      test(
        'dispose after connection close makes existing recv stream report disposed locally',
        () async {
          final fixture = await _createConnectedPair(
            port: 58116,
            commonName: 'native-test-recv-dispose-after-close',
          );
          final stream = await fixture.clientConnection
              .openBidirectionalStream();

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test recv dispose after close',
          );
          stream.recv.dispose();
          stream.recv.dispose();

          expect(stream.recv.isDisposed, isTrue);
          expect(
            stream.recv.read(maxLen: 1),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
        skip: _nativeSkipReason,
      );
    });

    test('server accepts bidirectional stream', () async {
      final fixture = await _createConnectedPair(
        port: 58090,
        commonName: 'native-test-accept-bi',
      );

      final acceptFuture = fixture.serverConnection.acceptBidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final clientStream = await fixture.clientConnection
          .openBidirectionalStream();
      await clientStream.send.write(Uint8List.fromList([1]));

      final serverStream = await acceptFuture;
      expect(clientStream.send, isA<QuicSendStreamHandle>());
      expect(serverStream, isNotNull);
      expect(serverStream!.send, isA<QuicSendStreamHandle>());
      expect(serverStream.recv, isA<QuicRecvStreamHandle>());
    }, skip: _nativeSkipReason);

    test('readToEnd returns full payload', () async {
      final fixture = await _createConnectedPair(
        port: 58091,
        commonName: 'native-test-read-to-end',
      );
      final expected = Uint8List.fromList(
        List<int>.generate(256, (index) => index % 251),
      );

      final acceptFuture = fixture.serverConnection.acceptBidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final clientStream = await fixture.clientConnection
          .openBidirectionalStream();
      await clientStream.send.writeAllAndFinish(expected);

      final serverStream = await acceptFuture;
      expect(serverStream, isNotNull);
      final actual = await serverStream!.recv.readToEnd(maxLen: 1024);
      expect(actual, expected);
    }, skip: _nativeSkipReason);

    group('Send lifecycle', () {
      test(
        'existing send stream write after connection close surfaces local connection loss',
        () async {
          final fixture = await _createConnectedPair(
            port: 58111,
            commonName: 'native-test-stream-write-after-close',
          );
          final stream = await fixture.clientConnection
              .openBidirectionalStream();

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test existing send stream after close',
          );

          await expectLater(
            stream.send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicConnectionLostException>().having(
                (error) => error.operation,
                'operation',
                'write to stream',
              ),
            ),
          );
        },
        skip: _nativeSkipReason,
      );

      test('finish half-closes send stream', () async {
        final fixture = await _createConnectedPair(
          port: 58092,
          commonName: 'native-test-finish-half-close',
        );
        final expected = Uint8List.fromList([1, 3, 5, 7]);

        final acceptFuture = fixture.serverConnection.acceptBidirectionalStream(
          timeout: const Duration(seconds: 2),
        );
        final clientStream = await fixture.clientConnection
            .openBidirectionalStream();
        await clientStream.send.write(expected);
        await clientStream.send.finish();

        final serverStream = await acceptFuture;
        expect(serverStream, isNotNull);
        final actual = await serverStream!.recv.readToEnd(maxLen: 1024);
        expect(actual, expected);
        expect(
          clientStream.send.write(Uint8List.fromList([9])),
          throwsA(
            isA<QuicSendStreamStateException>().having(
              (error) => error.state,
              'state',
              'finished',
            ),
          ),
        );
      }, skip: _nativeSkipReason);

      test(
        'dispose after finish marks send stream disposed locally',
        () async {
          final fixture = await _createConnectedPair(
            port: 58113,
            commonName: 'native-test-dispose-after-finish',
          );
          final stream = await fixture.clientConnection
              .openBidirectionalStream();

          await stream.send.finish();
          stream.send.dispose();
          stream.send.dispose();

          expect(stream.send.isDisposed, isTrue);
          expect(
            stream.send.write(Uint8List.fromList([9])),
            throwsA(
              isA<QuicSendStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'write'),
            ),
          );
        },
        skip: _nativeSkipReason,
      );

      test(
        'finish after connection close still marks send stream finished locally',
        () async {
          final fixture = await _createConnectedPair(
            port: 58114,
            commonName: 'native-test-finish-after-close',
          );
          final send = await fixture.clientConnection
              .openUnidirectionalStream();

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test finish after close',
          );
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
        skip: _nativeSkipReason,
      );

      test(
        'reset after connection close still marks send stream reset locally',
        () async {
          final fixture = await _createConnectedPair(
            port: 58115,
            commonName: 'native-test-reset-after-close',
          );
          final send = await fixture.clientConnection
              .openUnidirectionalStream();

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test reset after close',
          );
          await send.reset(errorCode: 42);

          expect(
            send.write(Uint8List.fromList([1])),
            throwsA(
              isA<QuicSendStreamStateException>()
                  .having((error) => error.state, 'state', 'reset')
                  .having((error) => error.operation, 'operation', 'write'),
            ),
          );
        },
        skip: _nativeSkipReason,
      );
    });

    group('Recv lifecycle', () {
      test(
        'dispose after EOF readToEnd blocks later reads immediately',
        () async {
          final fixture = await _createConnectedPair(
            port: 58117,
            commonName: 'native-test-recv-dispose-after-eof',
          );
          final expected = Uint8List.fromList([1, 2, 3, 4]);

          final acceptFuture = fixture.serverConnection
              .acceptBidirectionalStream(timeout: const Duration(seconds: 2));
          final clientStream = await fixture.clientConnection
              .openBidirectionalStream();
          await clientStream.send.writeAllAndFinish(expected);

          final serverStream = await acceptFuture;
          expect(serverStream, isNotNull);
          expect(await serverStream!.recv.readToEnd(maxLen: 1024), expected);

          serverStream.recv.dispose();
          serverStream.recv.dispose();

          expect(serverStream.recv.isDisposed, isTrue);
          expect(
            serverStream.recv.read(maxLen: 1),
            throwsA(
              isA<QuicRecvStreamStateException>()
                  .having((error) => error.state, 'state', 'disposed')
                  .having((error) => error.operation, 'operation', 'read'),
            ),
          );
        },
        skip: _nativeSkipReason,
      );
    });

    test('remote address can be queried', () async {
      final fixture = await _createConnectedPair(
        port: 58093,
        commonName: 'native-test-remote-address',
      );

      final remote = await fixture.serverConnection.getRemoteAddress();
      expect(remote, isNotEmpty);
      expect(remote, contains('127.0.0.1'));
    }, skip: _nativeSkipReason);

    test('connection id can be queried', () async {
      final fixture = await _createConnectedPair(
        port: 58094,
        commonName: 'native-test-connection-id',
      );

      final id = await fixture.serverConnection.getConnectionId();
      expect(id, greaterThan(0));
    }, skip: _nativeSkipReason);

    group('Connection lifecycle', () {
      test('connection alive state reflects close', () async {
        final fixture = await _createConnectedPair(
          port: 58095,
          commonName: 'native-test-alive-reflects-close',
        );

        expect(await fixture.serverConnection.isAlive(), isTrue);
        await fixture.clientConnection.close(reason: 'native test close');
        expect(await fixture.clientConnection.isAlive(), isFalse);

        final remoteClosed = await _waitForConnectionClosed(
          fixture.serverConnection,
        );
        expect(remoteClosed, isTrue);
      }, skip: _nativeSkipReason);

      test('connection closes gracefully', () async {
        final fixture = await _createConnectedPair(
          port: 58096,
          commonName: 'native-test-close-gracefully',
        );

        await fixture.clientConnection.close(
          errorCode: 0,
          reason: 'graceful close',
        );

        expect(await fixture.clientConnection.isAlive(), isFalse);
        expect(
          fixture.clientConnection.openBidirectionalStream(),
          throwsA(
            isA<QuicConnectionClosedException>().having(
              (error) => error.operation,
              'operation',
              'open bidirectional stream',
            ),
          ),
        );
      }, skip: _nativeSkipReason);

      test(
        'connection close prevents later datagram operations',
        () async {
          final fixture = await _createConnectedPair(
            port: 58107,
            commonName: 'native-test-close-datagram-ops',
          );

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test close datagram ops',
          );

          expect(
            fixture.clientConnection.sendDatagram(Uint8List.fromList([1])),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'send datagram',
              ),
            ),
          );
          expect(
            fixture.clientConnection.readDatagram(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'read datagram',
              ),
            ),
          );
        },
        skip: _nativeSkipReason,
      );

      test(
        'connection close prevents later stream open and accept operations',
        () async {
          final fixture = await _createConnectedPair(
            port: 58108,
            commonName: 'native-test-close-stream-ops',
          );

          await fixture.clientConnection.close(
            errorCode: 0,
            reason: 'native test close stream ops',
          );

          expect(
            fixture.clientConnection.openUnidirectionalStream(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'open unidirectional stream',
              ),
            ),
          );
          expect(
            fixture.clientConnection.acceptBidirectionalStream(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'accept bidirectional stream',
              ),
            ),
          );
          expect(
            fixture.clientConnection.acceptUnidirectionalStream(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'accept unidirectional stream',
              ),
            ),
          );
        },
        skip: _nativeSkipReason,
      );

      test(
        'connection dispose releases local handle and blocks later use',
        () async {
          final fixture = await _createConnectedPair(
            port: 58104,
            commonName: 'native-test-connection-dispose',
          );

          fixture.clientConnection.dispose();
          fixture.clientConnection.dispose();

          expect(fixture.clientConnection.isDisposed, isTrue);
          expect(await fixture.clientConnection.isAlive(), isFalse);
          expect(
            fixture.clientConnection.openBidirectionalStream(),
            throwsA(
              isA<QuicConnectionClosedException>().having(
                (error) => error.operation,
                'operation',
                'open bidirectional stream',
              ),
            ),
          );
        },
        skip: _nativeSkipReason,
      );
    });

    test('server accepts multiple sequential connections', () async {
      final fixture = await _createServerFixture(
        port: 58097,
        commonName: 'native-test-multi-accept',
      );

      for (var i = 0; i < 3; i++) {
        final client = await RustQuinnFacade.createClientEndpoint();
        final acceptFuture = fixture.server.acceptConnection(
          timeout: const Duration(seconds: 2),
        );

        final clientConnection = await client.connectInsecure(
          addr: fixture.addr,
          serverName: fixture.serverName,
        );
        final serverConnection = await acceptFuture;

        expect(await clientConnection.isAlive(), isTrue);
        expect(await serverConnection.isAlive(), isTrue);
      }
    }, skip: _nativeSkipReason);

    test('large payload transfer works', () async {
      final fixture = await _createConnectedPair(
        port: 58098,
        commonName: 'native-test-large-payload',
      );
      final expected = Uint8List.fromList(
        List<int>.generate(1024 * 1024, (index) => index % 251),
      );

      final acceptFuture = fixture.serverConnection.acceptBidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final clientStream = await fixture.clientConnection
          .openBidirectionalStream();
      await clientStream.send.writeAllAndFinish(expected);

      final serverStream = await acceptFuture;
      expect(serverStream, isNotNull);
      final actual = await serverStream!.recv.readToEnd(
        maxLen: expected.length * 2,
      );
      expect(actual.length, expected.length);
      expect(actual, expected);
    }, skip: _nativeSkipReason);

    test('datagram send works', () async {
      final fixture = await _createConnectedPair(
        port: 58099,
        commonName: 'native-test-datagram-send',
      );
      final expected = Uint8List.fromList([7, 1, 4, 2]);

      await fixture.clientConnection.sendDatagram(expected);
      final actual = await fixture.serverConnection.readDatagram();

      expect(actual, isNotNull);
      expect(actual, expected);
    }, skip: _nativeSkipReason);

    test('max datagram size is available', () async {
      final fixture = await _createConnectedPair(
        port: 58100,
        commonName: 'native-test-max-datagram-size',
      );

      await fixture.clientConnection.sendDatagram(
        Uint8List.fromList([1, 2, 3]),
      );
      final maxSize = await fixture.clientConnection.getMaxDatagramSize();

      expect(maxSize, isNotNull);
      expect(maxSize, greaterThan(0));
    }, skip: _nativeSkipReason);

    test('server endpoint binds to random port', () async {
      final (:certDer, :keyDer) = await RustQuinnFacade.generateSelfSignedCert(
        commonName: 'native-test-random-port',
      );
      final config = await RustQuinnFacade.createServerConfig(
        certDer: certDer,
        keyDer: keyDer,
      );

      final endpoint = await RustQuinnFacade.createServerEndpoint(
        addr: '127.0.0.1:0',
        config: config,
      );

      expect(endpoint, isA<QuicEndpointHandle>());
    }, skip: _nativeSkipReason);

    test('connect timeout is surfaced cleanly', () async {
      final client = await RustQuinnFacade.createClientEndpoint();

      await expectLater(
        client
            .connectInsecure(
              addr: '127.0.0.1:1',
              serverName: 'native-timeout-test',
            )
            .timeout(const Duration(seconds: 2)),
        throwsA(anyOf(isA<Exception>(), isA<TimeoutException>())),
      );
    }, skip: _nativeSkipReason);

    test('peer close is surfaced cleanly', () async {
      final fixture = await _createConnectedPair(
        port: 58101,
        commonName: 'native-test-peer-close',
      );

      await fixture.serverConnection.close(errorCode: 0, reason: 'peer close');

      final peerObservedClose = await _waitForConnectionClosed(
        fixture.clientConnection,
      );
      expect(peerObservedClose, isTrue);
      expect(
        fixture.clientConnection.readDatagram(),
        throwsA(
          isA<QuicConnectionLostException>().having(
            (error) => error.operation,
            'operation',
            'read datagram',
          ),
        ),
      );
    }, skip: _nativeSkipReason);

    test('stream reset is surfaced cleanly', () async {
      final fixture = await _createConnectedPair(
        port: 58102,
        commonName: 'native-test-stream-reset',
      );

      final acceptFuture = fixture.serverConnection.acceptUnidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final send = await fixture.clientConnection.openUnidirectionalStream();

      await send.reset(errorCode: 42);

      final recv = await acceptFuture;
      expect(recv, isNotNull);
      expect(
        recv!.readToEnd(maxLen: 1024),
        throwsA(
          isA<QuicRecvResetException>().having(
            (error) => error.errorCode,
            'errorCode',
            42,
          ),
        ),
      );
      expect(
        send.write(Uint8List.fromList([1])),
        throwsA(
          isA<QuicSendStreamStateException>().having(
            (error) => error.state,
            'state',
            'reset',
          ),
        ),
      );
      expect(await fixture.clientConnection.isAlive(), isTrue);
      expect(await fixture.serverConnection.isAlive(), isTrue);
    }, skip: _nativeSkipReason);

    test('post-dispose stream edge cases', () async {
      final fixture = await _createConnectedPair(
        port: 58200,
        commonName: 'native-test-post-dispose-stream',
      );

      final acceptFuture = fixture.serverConnection.acceptBidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final stream = await fixture.clientConnection.openBidirectionalStream();
      await acceptFuture;

      stream.dispose();
      stream.dispose(); // duplicate should be safe

      expect(stream.isDisposed, isTrue);
      expect(
        stream.send.write(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<QuicSendStreamStateException>()),
      );
      expect(
        stream.recv.readToEnd(maxLen: 1024),
        throwsA(isA<QuicRecvStreamStateException>()),
      );
    }, skip: _nativeSkipReason);

    test('repeated accept calls timeout cleanly', () async {
      final fixture = await _createServerFixture(
        port: 58201,
        commonName: 'native-test-repeated-accept',
      );

      final first = await fixture.server.acceptConnectionOrNull(
        timeout: const Duration(milliseconds: 50),
      );
      final second = await fixture.server.acceptConnectionOrNull(
        timeout: const Duration(milliseconds: 50),
      );

      expect(first, isNull);
      expect(second, isNull);
    }, skip: _nativeSkipReason);

    test('read/write after abnormal closure surfaces error', () async {
      final fixture = await _createConnectedPair(
        port: 58202,
        commonName: 'native-test-abnormal-closure',
      );

      final acceptFuture = fixture.serverConnection.acceptUnidirectionalStream(
        timeout: const Duration(seconds: 2),
      );
      final sendStream = await fixture.clientConnection.openUnidirectionalStream();
      await sendStream.write(Uint8List.fromList([1])); // write to trigger accept on server
      final recvStream = await acceptFuture;

      await fixture.clientConnection.close(errorCode: 99, reason: 'abnormal');
      await Future.delayed(const Duration(milliseconds: 100)); // wait for close

      expect(
        sendStream.write(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<QuicConnectionLostException>()),
      );

      expect(
        recvStream!.readToEnd(maxLen: 1024),
        throwsA(isA<QuicConnectionLostException>()),
      );
    }, skip: _nativeSkipReason);

    test('consecutive datagrams are received correctly', () async {
      final fixture = await _createConnectedPair(
        port: 58203,
        commonName: 'native-test-consecutive-datagrams',
      );

      final count = 10;
      final sends = <Future<void>>[];
      for (var i = 0; i < count; i++) {
        sends.add(fixture.clientConnection.sendDatagram(Uint8List.fromList([i])));
      }
      await Future.wait(sends);

      final received = <int>{};
      for (var i = 0; i < count; i++) {
        final data = await fixture.serverConnection.readDatagram();
        if (data != null) {
          received.add(data.first);
        }
      }

      expect(received.length, count);
      for (var i = 0; i < count; i++) {
        expect(received.contains(i), isTrue);
      }
    }, skip: _nativeSkipReason);
  });
}

Future<_NativeServerFixture> _createServerFixture({
  required int port,
  required String commonName,
}) async {
  final (:certDer, :keyDer) = await RustQuinnFacade.generateSelfSignedCert(
    commonName: commonName,
  );
  final config = await RustQuinnFacade.createServerConfig(
    certDer: certDer,
    keyDer: keyDer,
  );
  final addr = '127.0.0.1:$port';
  final server = await RustQuinnFacade.createServerEndpoint(
    addr: addr,
    config: config,
  );

  return _NativeServerFixture(
    server: server,
    addr: addr,
    serverName: commonName,
    certDer: certDer,
  );
}

Future<_ConnectedPair> _createConnectedPair({
  required int port,
  required String commonName,
}) async {
  final fixture = await _createServerFixture(
    port: port,
    commonName: commonName,
  );
  final client = await RustQuinnFacade.createClientEndpoint();

  final acceptFuture = fixture.server.acceptConnection(
    timeout: const Duration(seconds: 2),
  );
  final clientConnection = await client.connectInsecure(
    addr: fixture.addr,
    serverName: fixture.serverName,
  );
  final serverConnection = await acceptFuture;

  return _ConnectedPair(
    server: fixture.server,
    client: client,
    clientConnection: clientConnection,
    serverConnection: serverConnection,
    certDer: fixture.certDer,
    addr: fixture.addr,
    serverName: fixture.serverName,
  );
}

Future<bool> _waitForConnectionClosed(
  QuicConnectionHandle connection, {
  Duration timeout = const Duration(seconds: 2),
  Duration pollInterval = const Duration(milliseconds: 50),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (!await connection.isAlive()) {
      return true;
    }
    await Future<void>.delayed(pollInterval);
  }
  return !(await connection.isAlive());
}

String? _detectNativeSkipReason() {
  final candidates = <String>[
    '${Directory.current.path}${Platform.pathSeparator}target${Platform.pathSeparator}release${Platform.pathSeparator}rust_quinn.dll',
    '${Directory.current.path}${Platform.pathSeparator}target${Platform.pathSeparator}release${Platform.pathSeparator}librust_quinn.so',
    '${Directory.current.path}${Platform.pathSeparator}target${Platform.pathSeparator}release${Platform.pathSeparator}librust_quinn.dylib',
  ];

  final hasArtifact = candidates.any((path) => File(path).existsSync());
  if (!hasArtifact) {
    return 'Native Rust library not found in target/release.';
  }

  return null;
}

final class _NativeServerFixture {
  final QuicEndpointHandle server;
  final String addr;
  final String serverName;
  final Uint8List certDer;

  const _NativeServerFixture({
    required this.server,
    required this.addr,
    required this.serverName,
    required this.certDer,
  });
}

final class _ConnectedPair {
  final QuicEndpointHandle server;
  final QuicEndpointHandle client;
  final QuicConnectionHandle clientConnection;
  final QuicConnectionHandle serverConnection;
  final Uint8List certDer;
  final String addr;
  final String serverName;

  const _ConnectedPair({
    required this.server,
    required this.client,
    required this.clientConnection,
    required this.serverConnection,
    required this.certDer,
    required this.addr,
    required this.serverName,
  });
}
