# Contributing to flutter_quinn

## Development Setup

### Prerequisites

- Rust toolchain (install via [rustup](https://rustup.rs))
- Flutter SDK ≥ 3.x
- `flutter_rust_bridge_codegen` — install with:
  ```bash
  cargo install flutter_rust_bridge_codegen
  ```

### Build & Test

```bash
# Build Rust library
cargo build --release

# Run Rust tests (E2E, uses tokio)
cargo test

# Run Dart unit tests (mock-based, no native build required)
flutter test test/rust_quinn_test.dart
```

## Workflow

### Adding/Modifying Rust API

1. Edit `src/api/mod.rs` — add or change `#[frb]` functions
2. Regenerate FFI bindings:
   ```bash
   flutter_rust_bridge_codegen generate
   ```
3. Update the Dart facade (`lib/src/facade.dart`) if the public API changed
4. Update Dart tests (`test/rust_quinn_test.dart`) to cover new behavior
5. Run all tests

### Code Style

- **Rust:** Follow standard `cargo fmt` formatting. Run `cargo clippy` — CI enforces zero warnings.
- **Dart:** Follow `flutter analyze` — CI enforces zero issues.

### Commit Messages

Use clear, descriptive commit messages. Prefix with conventional commit types when appropriate:
- `feat:` for new features
- `fix:` for bug fixes
- `refactor:` for code reorganization
- `test:` for test additions/changes
- `docs:` for documentation updates
- `chore:` for build/CI/tooling changes

### Pull Requests

- Ensure CI passes (Rust tests, Rust lint, Dart tests, Dart analyze)
- Add tests for new functionality
- Keep PRs focused — one concern per PR
