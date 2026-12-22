// Answers the app in place of Sidecar and of the iPad on the cable: see README.md beside this file.

#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>
#import "PrivateAPI.h"

static NSString *const name = @"Fake iPad";
static NSString *const firstID = @"FAKE-IPAD-1";
static NSString *const otherID = @"FAKE-IPAD-2";

// The app asks from several threads.
static _Atomic(bool) isSeenOnUSB, isLocked, needsPasscode, isDisplay, isOther;
static bool isCableIn, hasPasscode = true, wasLockedForHours, isSidecarSlow, isWiredOnly, isLying, isLockingItself;

static void say(NSString *text) {
    NSDateFormatter *clock = [NSDateFormatter new];
    clock.dateFormat = @"HH:mm:ss.SSS";
    FILE *log = fopen("/tmp/fake-ipad.log", "a");
    if (!log) return;
    fprintf(log, "%s iPad: %s\n", [clock stringFromDate:NSDate.date].UTF8String, text.UTF8String);
    fclose(log);
}

static void after(double seconds, dispatch_block_t action) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), action);
}

#pragma mark Sidecar

@interface FakeDevice : NSObject <SidecarDeviceAPI>
@end

@implementation FakeDevice
- (NSUUID *)identifier { return [[NSUUID alloc] initWithUUIDString:@"FA4E1BAD-0000-4000-8000-000000000001"]; }
- (NSString *)name { return name; }
- (NSString *)model { return @"iPad0,0"; }
- (uint64_t)status { return isSeenOnUSB ? SidecarStatusReachableOverUSB : 0; }
@end

@interface FakeConfig : NSObject <SidecarDisplayConfigAPI>
@end

@implementation FakeConfig
- (NSNumber *)dataLink { return !isSeenOnUSB ? @(SidecarDataLinkWiFi) : isCableIn ? @9 : nil; }
@end

typedef void (^Completion)(NSError *_Nullable error);

static FakeDevice *device;
static CGVirtualDisplay *display;

static void tell(NSString *notification) {
    [NSNotificationCenter.defaultCenter postNotificationName:notification object:nil];
}

static void devicesChanged(void) { tell(@"SidecarDevicesChangedNotification"); }
static void displaysChanged(void) { tell(@"SidecarDisplayManagerConnectedDevicesChangedNotification"); }

/// A display that looks like the one Sidecar makes: the serial number is the beginning of the device ID.
static CGVirtualDisplay *makeDisplay(void) {
    CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    descriptor.queue = dispatch_get_main_queue();
    descriptor.name = @"Sidecar Display";
    descriptor.maxPixelsWide = 1194;
    descriptor.maxPixelsHigh = 834;
    descriptor.sizeInMillimeters = CGSizeMake(228, 160);
    descriptor.vendorID = 'aapl';
    descriptor.productID = 'iPad';
    descriptor.serialNum = 0xFA4E1BAD;
    CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    settings.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1194 height:834 refreshRate:60]];
    CGVirtualDisplay *made = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
    [made applySettings:settings];
    return made;
}

static NSArray *devices(id self, SEL _cmd) { return isWiredOnly && !isSeenOnUSB ? @[] : @[device]; }
static NSArray *connectedDevices(id self, SEL _cmd) { return isDisplay ? @[device] : @[]; }
static id configForDevice(id self, SEL _cmd, id device) { return [FakeConfig new]; }

static void connectToDevice(id self, SEL _cmd, id device, Completion completion) {
    say(@"asked to be a display");
    if (isLockingItself) {
        after(0.6, ^{
            say(@"locks itself and doesn't answer");
            completion([NSError errorWithDomain:@"SidecarErrorDomain" code:-101 userInfo:nil]);
        });
        return;
    }
    after(isSidecarSlow ? 12 : 0.7, ^{
        display = makeDisplay();
        isDisplay = true;
        displaysChanged();
        say(@"is a display");
        completion(nil);
    });
}

static void endDisplay(void) {
    display = nil;
    isDisplay = false;
    if (!isCableIn) isSeenOnUSB = false;
    displaysChanged();
    say(@"is a plain iPad");
}

static void disconnectFromDevice(id self, SEL _cmd, id device, Completion completion) {
    after(0.3, ^{
        endDisplay();
        completion(nil);
    });
}

static void replaceSidecar(void) {
    dlopen("/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_NOW);
    Class manager = NSClassFromString(@"SidecarDisplayManager");
    const struct { const char *name; IMP function; } methods[] = {
        {"devices", (IMP)devices},
        {"connectedDevices", (IMP)connectedDevices},
        {"configForDevice:", (IMP)configForDevice},
        {"connectToDevice:completion:", (IMP)connectToDevice},
        {"disconnectFromDevice:completion:", (IMP)disconnectFromDevice},
    };
    for (size_t i = 0; i < sizeof methods / sizeof *methods; i++) {
        Method method = class_getInstanceMethod(manager, sel_registerName(methods[i].name));
        if (method) method_setImplementation(method, methods[i].function);
        else say([NSString stringWithFormat:@"SidecarDisplayManager has no %s any more", methods[i].name]);
    }
}

#pragma mark MobileDevice

static NSString *const lockState = @"com.apple.springboard.lockstate";
static NSString *const lockComplete = @"com.apple.springboard.lockcomplete";

/// One plug-in: the app asks this object for values and waits for its events until the cable is out.
@interface FakeCable : NSObject
@property (atomic) bool isIn;
@property (atomic) bool isHeard;
/// macOS attaches the iPad under this one.
@property (readonly) NSString *hardwareID;
/// The iPad gives this one when it is asked.
@property (readonly) NSString *toldID;
@end

@implementation FakeCable {
    NSMutableArray<NSString *> *_events;
    dispatch_semaphore_t _news;
}

- (instancetype)init {
    self = [super init];
    _isIn = true;
    _hardwareID = isOther || isLying ? otherID : firstID;
    _toldID = isLying ? firstID : _hardwareID;
    _events = [NSMutableArray new];
    _news = dispatch_semaphore_create(0);
    return self;
}

- (void)send:(NSString *)event {
    if (!self.isHeard) return;
    @synchronized (self) { [_events addObject:event]; }
    dispatch_semaphore_signal(_news);
}

- (void)pull {
    self.isIn = false;
    dispatch_semaphore_signal(_news);
}

- (nullable NSString *)waitForEvent {
    dispatch_semaphore_wait(_news, DISPATCH_TIME_FOREVER);
    if (!self.isIn) return nil;
    @synchronized (self) {
        NSString *event = _events.firstObject;
        [_events removeObjectAtIndex:0];
        return event;
    }
}

@end

static FakeCable *cable;
/// The app may still ask a cable that is out.
static NSMutableArray<FakeCable *> *oldCables;
static AMDeviceNotificationCallback tellApp;
static void *app;

/// A session with a real iPad takes some 60 ms, and it consists of several calls.
static FakeCable *asked(const void *device) {
    usleep(20000);
    return (__bridge FakeCable *)device;
}

static int32_t subscribe(AMDeviceNotificationCallback callback, uint32_t unused, uint32_t unusedToo, void *context, void **subscription) {
    tellApp = callback;
    app = context;
    return 0;
}

static int32_t interfaceType(AMDeviceRef device) { return AMDeviceInterfaceUSB; }
static CFStringRef copyID(AMDeviceRef device) { return CFBridgingRetain(((__bridge FakeCable *)(void *)device).hardwareID); }
static int32_t session(AMDeviceRef device) { return asked(device).isIn ? 0 : -1; }

static CFTypeRef copyValue(AMDeviceRef device, CFStringRef domain, CFStringRef key) {
    FakeCable *cable = asked(device);
    if (!cable.isIn) return NULL;
    NSDictionary *values = @{
        @"DeviceClass": @"iPad",
        @"DeviceName": name,
        @"UniqueDeviceID": cable.toldID,
        @"PasswordProtected": @((bool)needsPasscode),
    };
    return CFBridgingRetain(values[(__bridge NSString *)key]);
}

static int32_t startService(AMDeviceRef device, CFStringRef service, CFDictionaryRef options, AMDServiceConnectionRef *connection) {
    FakeCable *cable = asked(device);
    if (!cable.isIn) return -1;
    cable.isHeard = true;
    *connection = (AMDServiceConnectionRef)CFBridgingRetain(cable);
    return 0;
}

static int32_t sendMessage(AMDServiceConnectionRef connection, CFPropertyListRef message, CFPropertyListFormat format) { return 0; }

static int32_t receiveMessage(AMDServiceConnectionRef connection, CFPropertyListRef *message, CFPropertyListFormat *format) {
    NSString *event = [(__bridge FakeCable *)(void *)connection waitForEvent];
    if (!event) return -1;
    *message = CFBridgingRetain(@{@"Command": @"RelayNotification", @"Name": event});
    return 0;
}

/// The app looks these calls up by name.
static void *fakeSymbol(void *library, const char *symbol) {
    static const struct { const char *name; void *function; } calls[] = {
        {"AMDeviceNotificationSubscribe", subscribe},
        {"AMDeviceGetInterfaceType", interfaceType},
        {"AMDeviceConnect", session},
        {"AMDeviceDisconnect", session},
        {"AMDeviceStartSession", session},
        {"AMDeviceStopSession", session},
        {"AMDeviceCopyDeviceIdentifier", copyID},
        {"AMDeviceCopyValue", copyValue},
        {"AMDeviceSecureStartService", startService},
        {"AMDServiceConnectionSendMessage", sendMessage},
        {"AMDServiceConnectionReceiveMessage", receiveMessage},
    };
    for (size_t i = 0; i < sizeof calls / sizeof *calls; i++) {
        if (!strcmp(symbol, calls[i].name)) return calls[i].function;
    }
    return dlsym(library, symbol);
}

__attribute__((used, section("__DATA,__interpose")))
static struct { void *replacement, *original; } interposed[] = {{(void *)fakeSymbol, (void *)dlsym}};

#pragma mark What happens to the iPad

static void openDataLink(void) {
    if (!isCableIn) return;
    FakeCable *plugged = [FakeCable new];
    cable = plugged;
    [oldCables addObject:plugged];
    say(isLocked ? @"visible on USB, locked" : @"visible on USB, open");
    AMDeviceNotificationInfo info = {(__bridge void *)plugged, AMDeviceNotificationAttached};
    if (tellApp) tellApp(&info, app);
    // Sidecar saw a real iPad 0.9 to 2.2 s after the app had asked it everything over USB.
    after(1.5 + arc4random_uniform(1300) / 1000.0, ^{
        if (!plugged.isIn) return;
        isSeenOnUSB = true;
        say(@"Sidecar sees it on USB");
        devicesChanged();
    });
}

static void plug(void) {
    if (isCableIn) return;
    isCableIn = true;
    say(@"cable in");
    // Such an iPad gives no data before somebody unlocks it.
    if (!wasLockedForHours || !isLocked) after(0.43, ^{ openDataLink(); });
}

static void unplug(void) {
    say(@"cable out");
    isCableIn = false;
    if (cable) {
        AMDeviceNotificationInfo info = {(__bridge void *)cable, AMDeviceNotificationDetached};
        [cable pull];
        cable = nil;
        if (tellApp) tellApp(&info, app);
    }
    // Sidecar noticed that a real iPad was unplugged 0.7 and 1.1 s later.
    after(0.7 + arc4random_uniform(400) / 1000.0, ^{
        if (isCableIn) return;
        // It repeats its last word about a display that it can't hear any more, also after hours.
        if (!isWiredOnly || !isDisplay) isSeenOnUSB = false;
        devicesChanged();
    });
}

static void lock(void) {
    say(@"locked with the button");
    isLocked = true;
    [cable send:lockState];
    after(0.03, ^{ [cable send:lockComplete]; });
    after(0.4, ^{ if (isLocked && hasPasscode) needsPasscode = true; });
}

static void unlock(void) {
    say(@"Face ID");
    needsPasscode = false;
    after(0.35, ^{
        isLocked = false;
        say(@"open");
        [cable send:lockState];
        wasLockedForHours = false;
        if (isCableIn && !cable) after(0.43, ^{ openDataLink(); });
    });
}

/// An app on the iPad sends the event of a lock just before somebody opens the iPad. The event of the opening then
/// looks like a part of that lock.
static void unlockHidden(void) {
    say(@"an app sends lockcomplete");
    [cable send:lockComplete];
    after(0.2, ^{
        say(@"Face ID, open");
        needsPasscode = false;
        isLocked = false;
    });
    after(0.35, ^{ [cable send:lockState]; });
}

/// Somebody closes the display on the iPad. A real one locked itself then, also when Face ID had opened it 11 s before.
static void closeDisplay(bool locksItself) {
    endDisplay();
    if (!locksItself) return;
    isLockingItself = true;
    after(0.43, ^{
        isLocked = true;
        needsPasscode = hasPasscode;
        [cable send:lockComplete];
    });
    after(0.54, ^{
        [cable send:lockState];
        isLockingItself = false;
    });
}

static void lockMac(void) {
    void *login = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW);
    int32_t (*lockScreen)(void) = login ? dlsym(login, "SACLockScreenImmediate") : NULL;
    if (lockScreen) lockScreen();
    else say(@"this macOS has no SACLockScreenImmediate, lock the Mac by hand");
}

static void on(NSString *command, dispatch_block_t action) {
    int token;
    NSString *notification = [@"fake-ipad." stringByAppendingString:command];
    notify_register_dispatch(notification.UTF8String, &token, dispatch_get_main_queue(), ^(int _) { action(); });
}

static bool isVirtualMachine(void) {
    int answer = 0;
    size_t size = sizeof answer;
    return sysctlbyname("kern.hv_vmm_present", &answer, &size, NULL, 0) == 0 && answer;
}

__attribute__((constructor))
static void start(void) {
    if (!isVirtualMachine()) {
        fputs("The fake iPad is for virtual machines only.\n", stderr);
        exit(1);
    }
    // Only this app gets the iPad, not the apps it opens.
    unsetenv("DYLD_INSERT_LIBRARIES");
    device = [FakeDevice new];
    oldCables = [NSMutableArray new];
    replaceSidecar();
    on(@"plug", ^{ plug(); });
    on(@"unplug", ^{ unplug(); });
    on(@"lock", ^{ lock(); });
    on(@"unlock", ^{ unlock(); });
    on(@"hidden-unlock", ^{ unlockHidden(); });
    on(@"false-unlock", ^{ say(@"an app sends lockstate"); [cable send:lockState]; });
    on(@"end-display", ^{ closeDisplay(isLocked); });
    on(@"end-display-and-lock", ^{ closeDisplay(true); });
    on(@"lock-mac", ^{ lockMac(); });
    on(@"locked-for-hours", ^{ wasLockedForHours = true; });
    on(@"no-passcode", ^{ hasPasscode = false; });
    on(@"passcode", ^{ hasPasscode = true; });
    on(@"other-ipad", ^{ isOther = true; });
    on(@"first-ipad", ^{ isOther = false; });
    on(@"lying-ipad", ^{ isLying = true; });
    on(@"honest-ipad", ^{ isLying = false; });
    on(@"wired-only", ^{ isWiredOnly = true; devicesChanged(); });
    on(@"wireless-too", ^{ isWiredOnly = false; devicesChanged(); });
    on(@"slow-sidecar", ^{ isSidecarSlow = true; });
    on(@"fast-sidecar", ^{ isSidecarSlow = false; });
    say(@"ready");
}
