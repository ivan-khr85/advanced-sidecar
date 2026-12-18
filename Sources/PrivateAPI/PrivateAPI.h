// Everything here is private to macOS and can change in any update. Checked on macOS 27.3.

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark CoreGraphics

@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSString *name;
@property (nonatomic) uint32_t maxPixelsWide;
@property (nonatomic) uint32_t maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) uint32_t vendorID;
@property (nonatomic) uint32_t productID;
@property (nonatomic) uint32_t serialNum;
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic, strong) NSArray<CGVirtualDisplayMode *> *modes;
@end

@interface CGVirtualDisplay : NSObject
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

#pragma mark SidecarCore

// SidecarCore can't be linked, so its classes are found at run time and used through these protocols.

@protocol SidecarDeviceAPI
@property (readonly) NSUUID *identifier;
@property (readonly) NSString *name;
@property (readonly) NSString *model;
@property (readonly) uint64_t status;
@end

static const uint64_t SidecarStatusReachableOverUSB = 0x1000000;

// Values of dataLink for the two wireless links.
static const NSInteger SidecarDataLinkAWDL = 4;
static const NSInteger SidecarDataLinkWiFi = 6;

@protocol SidecarDisplayConfigAPI
@property (readonly, nullable) NSNumber *dataLink;
@end

NS_SWIFT_UI_ACTOR
@protocol SidecarDisplayManagerAPI
@property (readonly) NSArray *devices;
@property (readonly) NSArray *connectedDevices;
- (nullable id)configForDevice:(id)device;
- (void)connectToDevice:(id)device completion:(void (^)(NSError *_Nullable error))completion;
- (void)disconnectFromDevice:(id)device completion:(void (^)(NSError *_Nullable error))completion;
@end

NS_ASSUME_NONNULL_END
