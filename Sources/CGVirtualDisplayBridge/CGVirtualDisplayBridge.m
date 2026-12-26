#import "CGVirtualDisplayBridge.h"
#import <objc/message.h>
#import <objc/runtime.h>

// Minimal informal protocols for dynamic invocation of Apple's CoreGraphics virtual display API.
@protocol PicoCGVirtualDisplayDescriptor <NSObject>
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic, copy) void (^terminationHandler)(id, id);
@end

@protocol PicoCGVirtualDisplayMode <NSObject>
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)refreshRate;
@end

@protocol PicoCGVirtualDisplaySettings <NSObject>
@property (nonatomic) unsigned int hiDPI;
@property (nonatomic, copy) NSArray *modes;
@end

@protocol PicoCGVirtualDisplay <NSObject>
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@end

@interface PicoVirtualDisplayHandle ()
@property (nonatomic, strong, nullable) id<PicoCGVirtualDisplay> virtualDisplay;
@property (nonatomic, readwrite) CGDirectDisplayID displayID;
@property (nonatomic, readwrite) NSUInteger width;
@property (nonatomic, readwrite) NSUInteger height;
@property (nonatomic, readwrite) double refreshRate;
@property (nonatomic, readwrite, copy) NSString *name;
@end

@implementation PicoVirtualDisplayHandle

+ (BOOL)isSupported {
    return NSClassFromString(@"CGVirtualDisplay") != Nil
        && NSClassFromString(@"CGVirtualDisplayDescriptor") != Nil
        && NSClassFromString(@"CGVirtualDisplayMode") != Nil
        && NSClassFromString(@"CGVirtualDisplaySettings") != Nil;
}

+ (nullable instancetype)createWithName:(NSString *)name
                                  width:(NSUInteger)width
                                 height:(NSUInteger)height
                            refreshRate:(double)refreshRate
                                  hiDPI:(BOOL)hiDPI
                              serialNum:(uint32_t)serialNum {
    if (![self isSupported]) {
        return nil;
    }

    Class descClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");

    id<PicoCGVirtualDisplayDescriptor> descriptor = [[descClass alloc] init];
    if (!descriptor) {
        return nil;
    }

    unsigned int maxW = (unsigned int)MAX(width * (hiDPI ? 2 : 1), 3840);
    unsigned int maxH = (unsigned int)MAX(height * (hiDPI ? 2 : 1), 2160);
    descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    descriptor.name = name;
    descriptor.maxPixelsWide = maxW;
    descriptor.maxPixelsHigh = maxH;
    // Approximate 27-inch physical size in mm so macOS scales fonts sensibly.
    descriptor.sizeInMillimeters = CGSizeMake(597.0, 336.0);
    descriptor.vendorID = 0x2D40;  // PICO vendor ID
    descriptor.productID = 0x5043; // 'PC' for PICO Connect
    descriptor.serialNum = serialNum;

    id<PicoCGVirtualDisplay> display = [[displayClass alloc] initWithDescriptor:descriptor];
    if (!display) {
        return nil;
    }

    id<PicoCGVirtualDisplaySettings> settings = [[settingsClass alloc] init];
    settings.hiDPI = hiDPI ? 1 : 0;

    NSMutableArray *modes = [NSMutableArray array];
    id primaryMode = [[modeClass alloc] initWithWidth:width height:height refreshRate:refreshRate];
    if (primaryMode) {
        [modes addObject:primaryMode];
    }
    // Add common fallback modes so macOS Display settings & HMD resolution switches stay smooth.
    NSArray<NSArray<NSNumber *> *> *fallbacks = @[
        @[@1920, @1080],
        @[@2560, @1440],
        @[@1280, @720],
    ];
    for (NSArray<NSNumber *> *pair in fallbacks) {
        NSUInteger fw = pair[0].unsignedIntegerValue;
        NSUInteger fh = pair[1].unsignedIntegerValue;
        if (fw == width && fh == height) { continue; }
        id fallbackMode = [[modeClass alloc] initWithWidth:fw height:fh refreshRate:refreshRate];
        if (fallbackMode) {
            [modes addObject:fallbackMode];
        }
    }
    settings.modes = modes;

    if (![display applySettings:settings]) {
        return nil;
    }

    PicoVirtualDisplayHandle *handle = [[PicoVirtualDisplayHandle alloc] init];
    handle.virtualDisplay = display;
    handle.displayID = display.displayID;
    handle.width = width;
    handle.height = height;
    handle.refreshRate = refreshRate;
    handle.name = name;
    return handle;
}

- (BOOL)updateResolutionWidth:(NSUInteger)width
                       height:(NSUInteger)height
                  refreshRate:(double)refreshRate
                        hiDPI:(BOOL)hiDPI {
    if (!self.virtualDisplay) {
        return NO;
    }
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    if (!modeClass || !settingsClass) {
        return NO;
    }

    id<PicoCGVirtualDisplaySettings> settings = [[settingsClass alloc] init];
    settings.hiDPI = hiDPI ? 1 : 0;
    id mode = [[modeClass alloc] initWithWidth:width height:height refreshRate:refreshRate];
    if (!mode) {
        return NO;
    }
    settings.modes = @[mode];
    BOOL ok = [self.virtualDisplay applySettings:settings];
    if (ok) {
        self.width = width;
        self.height = height;
        self.refreshRate = refreshRate;
    }
    return ok;
}

- (void)invalidate {
    self.virtualDisplay = nil;
    self.displayID = kCGNullDirectDisplay;
}

- (void)dealloc {
    [self invalidate];
}

@end
