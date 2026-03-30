// Windows plugin glue for rust_quinn

#include <flutter/plugin_registrar_windows.h>

// Rust FFI declarations
extern "C" {
    void rust_quinn_init(void);
}

class RustQuinnPlugin : public flutter::Plugin {
public:
    static void RegisterWithRegistrar(flutter::PluginRegistrarWindows *registrar) {
        auto plugin = std::make_unique<RustQuinnPlugin>();
        registrar->AddPlugin(std::move(plugin));

        // Initialize Rust library
        rust_quinn_init();
    }

    RustQuinnPlugin() {}
    virtual ~RustQuinnPlugin() {}
};

void RustQuinnPluginRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
    RustQuinnPlugin::RegisterWithRegistrar(
        flutter::PluginRegistrarManager::GetInstance()
            ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}