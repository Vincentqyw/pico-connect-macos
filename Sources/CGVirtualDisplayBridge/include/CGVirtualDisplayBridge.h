#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// Safe ObjC bridge to macOS `CGVirtualDisplay` (Apple Silicon & Intel, macOS 11+).
/// Uses dynamic Objective-C runtime class lookup so it compiles cleanly against
/// standard public macOS SDK headers and degrades gracefully if unavailable.
@interface PicoVirtualDisplayHandle : NSObject

@property (nonatomic, readonly) CGDirectDisplayID displayID;
@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;
@property (nonatomic, readonly) double refreshRate;
@property (nonatomic, readonly, copy) NSString *name;

/// Returns YES if the private CGVirtualDisplay runtime classes are present on this macOS version.
+ (BOOL)isSupported;

/// Creates and activates a new virtual display with the specified logical dimensions, HiDPI flag, and refresh rate.
/// Returns nil if creation fails or CGVirtualDisplay is unsupported.
+ (nullable instancetype)createWithName:(NSString *)name
                                  width:(NSUInteger)width
                                 height:(NSUInteger)height
                            refreshRate:(double)refreshRate
                                  hiDPI:(BOOL)hiDPI
                              serialNum:(uint32_t)serialNum;

/// Updates the active mode of the virtual display.
- (BOOL)updateResolutionWidth:(NSUInteger)width
                       height:(NSUInteger)height
                  refreshRate:(double)refreshRate
                        hiDPI:(BOOL)hiDPI;

/// Tears down the virtual display and removes it from macOS display topology.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
