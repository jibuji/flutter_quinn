# rust_quinn TODO

## Completed
- [x] Generate FFI bindings with flutter_rust_bridge 2.x
- [x] Build Rust library (cargo build --release)
- [x] Run Rust tests (4/4 passing)
- [x] Fix Quinn 0.11 API compatibility
- [x] Fix rustls 0.23 API compatibility
- [x] Fix rcgen 0.13 API compatibility

## Next Steps

### 1. Flutter Setup
- [ ] Run `flutter pub get` in rust_quinn directory
- [ ] Verify Dart analysis passes (`flutter analyze`)

### 2. Platform Builds
- [ ] Android: `cd android && ./gradlew build`
- [ ] iOS: Build with Xcode or `flutter build ios`
- [ ] macOS: `flutter build macos`
- [ ] Windows: `flutter build windows`
- [ ] Linux: `flutter build linux`

### 3. Integration with local_chat
- [ ] Add rust_quinn as dependency in local_chat/pubspec.yaml:
  ```yaml
  dependencies:
    rust_quinn:
      path: ../rust_quinn
  ```
- [ ] Initialize RustLib in app startup:
  ```dart
  import 'package:rust_quinn/rust_quinn.dart';

  void main() async {
    await RustLib.init();
    runApp(MyApp());
  }
  ```

### 4. Replace flutter_quic with rust_quinn
- [ ] Update QuicConfig to use rust_quinn types
- [ ] Update QuicServer to use:
  - `createQuinnServerConfig()`
  - `createQuinnServerEndpoint()`
  - `acceptConnection()` - THE KEY MISSING API!
  - `acceptBidirectionalStream()`
- [ ] Update QuicClient to use:
  - `createQuinnClientEndpoint()`
  - `connectToServer()` with TOFU support
- [ ] Update stream handling with new tuple return types

### 5. Testing
- [ ] Write integration tests for server accept
- [ ] Test TOFU certificate flow
- [ ] Test bidirectional stream communication
- [ ] Test on real devices (Android, iOS)

### 6. Documentation
- [ ] Update README with usage examples
- [ ] Document security considerations for TOFU
- [ ] Add migration guide from flutter_quic

## Known Issues
- None currently