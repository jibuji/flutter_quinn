#import <Cocoa/Cocoa.h>
#import <FlutterMacOS/FlutterMacOS.h>

// Rust FFI declarations
extern void rust_quinn_init(void);

@interface RustQuinnPlugin : NSObject<FlutterPlugin>
@end

@implementation RustQuinnPlugin

+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar {
    FlutterMethodChannel* channel = [FlutterMethodChannel
        methodChannelWithName:@"rust_quinn"
              binaryMessenger:[registrar messenger]];

    RustQuinnPlugin* instance = [[RustQuinnPlugin alloc] init];
    [registrar addMethodCallDelegate:instance channel:channel];

    // Initialize Rust library
    rust_quinn_init();
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
    result(FlutterMethodNotImplemented);
}

@end