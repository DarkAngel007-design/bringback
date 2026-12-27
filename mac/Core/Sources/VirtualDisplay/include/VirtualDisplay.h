#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A display that only exists in software, for as long as this object does.
///
/// Apple has the classes for it, but does not document them. They are looked up by name, so that the
/// app still opens if a new macOS drops them. Then this is nil. See decision 055.
@interface VirtualDisplay : NSObject

@property(readonly) CGDirectDisplayID displayID;

/// The size is in real pixels. The person sees everything twice as large, as on any Retina display.
- (nullable instancetype)initWithName:(NSString *)name width:(uint32_t)width height:(uint32_t)height;
- (instancetype)init NS_UNAVAILABLE;

/// Call once macOS has taken the display in. Returns false if it does not offer the sharp setting.
- (BOOL)makeSharp;

@end

NS_ASSUME_NONNULL_END
