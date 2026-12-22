// Everything here is private to macOS and can change in any update. Checked on macOS 27.3.

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>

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

#pragma mark MobileDevice

// The framework that Finder uses for an iPad on the cable. Its calls are looked up by name.

typedef struct CF_BRIDGED_TYPE(id) AMDevice *AMDeviceRef;
typedef struct AMDServiceConnection *AMDServiceConnectionRef;

typedef struct {
    AMDeviceRef device;
    uint32_t message;
} AMDeviceNotificationInfo;

static const uint32_t AMDeviceNotificationAttached = 1;
static const uint32_t AMDeviceNotificationDetached = 2;
static const int32_t AMDeviceInterfaceUSB = 1;

typedef void (*AMDeviceNotificationCallback)(const AMDeviceNotificationInfo *info, void *_Nullable context);
typedef int32_t (*AMDeviceNotificationSubscribeCall)(AMDeviceNotificationCallback callback, uint32_t, uint32_t,
                                                     void *_Nullable context, void *_Nullable *_Nonnull subscription);
typedef int32_t (*AMDeviceCall)(AMDeviceRef device);
typedef CFStringRef _Nullable (*AMDeviceCopyDeviceIdentifierCall)(AMDeviceRef device);
typedef CFTypeRef _Nullable (*AMDeviceCopyValueCall)(AMDeviceRef device, CFStringRef _Nullable domain, CFStringRef key);
typedef int32_t (*AMDeviceSecureStartServiceCall)(AMDeviceRef device, CFStringRef service, CFDictionaryRef _Nullable options,
                                                  AMDServiceConnectionRef _Nullable *_Nonnull connection);
typedef int32_t (*AMDServiceConnectionSendMessageCall)(AMDServiceConnectionRef connection, CFPropertyListRef message,
                                                       CFPropertyListFormat format);
typedef int32_t (*AMDServiceConnectionReceiveMessageCall)(AMDServiceConnectionRef connection,
                                                          CFPropertyListRef _Nullable *_Nonnull message,
                                                          CFPropertyListFormat *_Nullable format);

#pragma mark Lock screen

// A property of the IORegistry root, true while the lock screen is up.
static NSString *const IOConsoleLockedKey = @"IOConsoleLocked";

// Makes the Keychain refuse instead of opening a window. It is deprecated, but the login keychain ignores
// LAContext.interactionNotAllowed, which should replace it.
static inline void KeychainNeverAsks(void) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    SecKeychainSetUserInteractionAllowed(false);
#pragma clang diagnostic pop
}

NS_ASSUME_NONNULL_END
