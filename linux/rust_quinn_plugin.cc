// Minimal Linux plugin stub for flutter_rust_bridge v2
// FRB handles plugin registration through Dart FFI directly

extern "C" {
    // FRB generated entry point
    void rust_quinn_init(void);

    // Flutter plugin registration - just calls FRB init
    __attribute__((visibility("default")))
    void rust_quinn_plugin_register_with_registrar(void* registrar) {
        // FRB v2 handles registration through Dart FFI
        // Just initialize the Rust runtime
        rust_quinn_init();
    }
}