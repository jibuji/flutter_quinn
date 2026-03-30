#import <Flutter/Flutter.h>
#import "RustQuinnPlugin.h"

// Rust FFI declarations
extern void rust_quinn_init(void);

@implementation RustQuinnPlugin

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
    FlutterMethodChannel* channel = [FlutterMethodChannel
        methodChannelWithName:@"rust_quinn"
              binaryMessenger:[registrar messenger]];

    RustQuinnPlugin* instance = [[RustQuinnPlugin alloc] init];
    [registrar addMethodCallDelegate:instance channel:channel];

    // Initialize Rust library
    rust_quinn_init();
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
    if ([@"getPlatformVersion" isEqualToString:call.method]) {
        result([@"iOS " stringByAppendingString:[[UIDevice currentDevice] systemVersion]]);
    } else {
        result(FlutterMethodNotImplemented);
    }
}

@end