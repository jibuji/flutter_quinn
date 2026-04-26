// Minimal Windows plugin stub for flutter_rust_bridge v2
// FRB handles plugin registration through Dart FFI directly

#include <windows.h>

extern "C" {
    // FRB generated entry point
    void rust_quinn_init(void);

    // Flutter plugin registration - exports for Flutter
    __declspec(dllexport)
    void RustQuinnPluginRegisterWithRegistrar(void* registrar) {
        // FRB v2 handles registration through Dart FFI
        // Just initialize the Rust runtime
        rust_quinn_init();
    }
}