// Local-only helper. The experimental display API is private and may change.
// This process owns one display, never a capture stream, input or a socket.
// The host holds stdin open only as long as the local user wants that display.
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <unistd.h>
#import <errno.h>

@protocol PMMode
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)hz;
@end
@protocol PMScreen
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
@end

static id<PMScreen> makeDisplay(int width, int height) {
    Class cls = NSClassFromString(@"CGVirtualDisplay");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    NSObject *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    NSObject *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    if (!cls || !modeClass || !descriptor || !settings) { fputs("Mobile display API unavailable\n",stderr); return nil; }
    [descriptor setValue:@"PocketMac Mobile" forKey:@"name"];
    [descriptor setValue:@(width * 2) forKey:@"maxPixelsWide"];
    [descriptor setValue:@(height * 2) forKey:@"maxPixelsHigh"];
    [descriptor setValue:[NSValue valueWithSize:NSMakeSize(width * 0.23, height * 0.23)] forKey:@"sizeInMillimeters"];
    [descriptor setValue:@0x504d forKey:@"vendorID"];
    [descriptor setValue:@(width > height ? 2 : 1) forKey:@"productID"];
    [descriptor setValue:@1 forKey:@"serialNum"];
    if ([descriptor respondsToSelector:NSSelectorFromString(@"setQueue:")])
        [descriptor setValue:dispatch_get_main_queue() forKey:@"queue"];
    id<PMMode> mode = [(id<PMMode>)[modeClass alloc] initWithWidth:width height:height refreshRate:60.0];
    if (!mode) { fputs("Mode unavailable\n",stderr); return nil; }
    [settings setValue:@YES forKey:@"hiDPI"];
    [settings setValue:@[mode] forKey:@"modes"];
    id<PMScreen> display = [(id<PMScreen>)[cls alloc] initWithDescriptor:descriptor];
    if (!display) { fputs("WindowServer rejected display creation\n",stderr); return nil; }
    if (![display applySettings:settings] || !display.displayID) { fputs("Display settings unavailable\n",stderr); return nil; }
    return display;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3 || isatty(STDIN_FILENO)) return 2;
        long w = strtol(argv[1], NULL, 10), h = strtol(argv[2], NULL, 10);
        if (w < 525 || h < 525 || MAX(w,h) < 800 || MAX(w,h) > 1920 || w*h > 2200000) return 2;
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        @try {
            __attribute__((objc_precise_lifetime)) id<PMScreen> display = makeDisplay((int)w, (int)h);
            if (!display) return 3;
            printf("%u\n", (unsigned)display.displayID);
            fflush(stdout);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
                char byte;
                while (read(STDIN_FILENO,&byte,1) < 0 && errno == EINTR) {}
                dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
            });
            [NSApp run];
        } @catch (NSException *exception) {
            return 4;
        }
    }
    return 0;
}
