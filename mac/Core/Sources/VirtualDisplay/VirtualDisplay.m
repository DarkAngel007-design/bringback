#import "VirtualDisplay.h"

// What we use of the classes that Apple does not document.
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)rate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property uint32_t hiDPI;
@property(strong) NSArray *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property(strong) NSString *name;
@property(strong) dispatch_queue_t queue;
@property uint32_t vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@end

@interface CGVirtualDisplay : NSObject
@property(readonly) uint32_t displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@implementation VirtualDisplay {
    CGVirtualDisplay *_display;
    size_t _width;
}

- (instancetype)initWithName:(NSString *)name width:(uint32_t)width height:(uint32_t)height {
    if (!(self = [super init])) return nil;
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!displayClass || !descriptorClass || !settingsClass || !modeClass) return nil;
    @try {
        CGVirtualDisplayDescriptor *descriptor = [descriptorClass new];
        descriptor.name = name;
        descriptor.queue = dispatch_get_main_queue();
        // Always the same, so that macOS remembers where the person has put it.
        descriptor.vendorID = 0x4242;
        descriptor.productID = 0x5048;
        descriptor.serialNum = 1;
        descriptor.maxPixelsWide = width;
        descriptor.maxPixelsHigh = height;
        // About as dense as a phone.
        descriptor.sizeInMillimeters = CGSizeMake(width / 16.0, height / 16.0);
        _display = [[displayClass alloc] initWithDescriptor:descriptor];
        CGVirtualDisplaySettings *settings = [settingsClass new];
        settings.hiDPI = 1;
        settings.modes = @[ [[modeClass alloc] initWithWidth:width / 2 height:height / 2 refreshRate:60] ];
        if (!_display || ![_display applySettings:settings]) return nil;
    } @catch (NSException *exception) {
        // A new macOS has changed them.
        return nil;
    }
    _width = width;
    _displayID = _display.displayID;
    return self;
}

- (BOOL)makeSharp {
    NSDictionary *all = @{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes : @YES};
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(_displayID, (__bridge CFDictionaryRef)all);
    if (!modes) return NO;
    BOOL isDone = NO;
    for (CFIndex index = 0; index < CFArrayGetCount(modes) && !isDone; index++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, index);
        if (CGDisplayModeGetPixelWidth(mode) != _width || CGDisplayModeGetWidth(mode) != _width / 2) continue;
        isDone = CGDisplaySetDisplayMode(_displayID, mode, NULL) == kCGErrorSuccess;
    }
    CFRelease(modes);
    return isDone;
}

@end
