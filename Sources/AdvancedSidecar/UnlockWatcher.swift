import Foundation
import OSLog
import PrivateAPI

/// Follows the lock of one iPad through the events it sends.
struct Lock {
    static let changed = "com.apple.springboard.lockstate"
    static let closed = "com.apple.springboard.lockcomplete"

    private(set) var isLocked: Bool
    private var closedAt: ContinuousClock.Instant?

    init(isLocked: Bool) {
        self.isLocked = isLocked
    }

    /// The first event comes for locking and unlocking. The second one comes only for locking, right after the
    /// first when somebody locks the iPad, and right before it when the iPad locks itself as Sidecar ends.
    mutating func opens(on event: String, at time: ContinuousClock.Instant = .now) -> Bool {
        if event == Self.closed {
            isLocked = true
            closedAt = time
        }
        guard event == Self.changed, isLocked else { return false }
        if let closedAt, time - closedAt < .milliseconds(500) { return false }
        isLocked = false
        return true
    }
}

extension AMDevice: @unchecked @retroactive Sendable {}

/// Tells when an iPad on the cable is unlocked. Sidecar hears about it over Bluetooth, which a Mac hardly
/// listens to while its screen is asleep, so this asks the iPad over USB, the way Finder does.
final class UnlockWatcher: Sendable {
    private let calls: Calls
    private let onUnlock: @Sendable (_ name: String) -> Void
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AdvancedSidecar", category: "unlock")

    init?(onUnlock: @escaping @Sendable (_ name: String) -> Void) {
        guard let calls = Calls() else { return nil }
        self.calls = calls
        self.onUnlock = onUnlock
        var subscription: UnsafeMutableRawPointer?
        // The subscription can't be cancelled, so the watcher has to stay for as long as the app runs.
        let context = Unmanaged.passRetained(self).toOpaque()
        _ = calls.subscribe({ info, context in
            guard let context, info.pointee.message == AMDeviceNotificationAttached else { return }
            let device = info.pointee.device.takeUnretainedValue()
            Unmanaged<UnlockWatcher>.fromOpaque(context).takeUnretainedValue().attached(device)
        }, 0, 0, context, &subscription)
    }

    private func attached(_ device: AMDevice) {
        guard calls.interface(device) == AMDeviceInterfaceUSB else { return }
        Thread.detachNewThread { self.follow(device) }
    }

    private func follow(_ device: AMDevice) {
        guard value("DeviceClass", of: device) as? String == "iPad",
              let name = value("DeviceName", of: device) as? String,
              let events = lockEvents(of: device)
        else {
            log.notice("Can't tell when this device on USB is unlocked")
            return
        }
        log.notice("Waiting for the iPad on USB to be unlocked")
        var lock = Lock(isLocked: value("PasswordProtected", of: device) as? Bool ?? false)
        while let event = nextEvent(from: events) {
            if lock.opens(on: event) { onUnlock(name) }
        }
    }

    private func lockEvents(of device: AMDevice) -> AMDServiceConnectionRef? {
        var connection: AMDServiceConnectionRef?
        withSession(on: device) {
            _ = calls.startService(device, "com.apple.mobile.notification_proxy" as CFString, nil, &connection)
        }
        guard let connection else { return nil }
        for name in [Lock.changed, Lock.closed] {
            let request = ["Command": "ObserveNotification", "Name": name] as CFDictionary
            guard calls.send(connection, request, .xmlFormat_v1_0) == 0 else { return nil }
        }
        return connection
    }

    private func nextEvent(from connection: AMDServiceConnectionRef) -> String? {
        var message: Unmanaged<CFPropertyList>?
        guard calls.receive(connection, &message, nil) == 0 else { return nil }
        return (message?.takeRetainedValue() as? [String: Any])?["Name"] as? String ?? ""
    }

    private func value(_ key: String, of device: AMDevice) -> Any? {
        withSession(on: device) { calls.copyValue(device, nil, key as CFString)?.takeRetainedValue() }
    }

    @discardableResult
    private func withSession<T>(on device: AMDevice, _ body: () -> T?) -> T? {
        guard calls.connect(device) == 0 else { return nil }
        defer { _ = calls.disconnect(device) }
        guard calls.startSession(device) == 0 else { return nil }
        defer { _ = calls.stopSession(device) }
        return body()
    }
}

private struct Calls: Sendable {
    let subscribe: AMDeviceNotificationSubscribeCall
    let interface, connect, disconnect, startSession, stopSession: AMDeviceCall
    let copyValue: AMDeviceCopyValueCall
    let startService: AMDeviceSecureStartServiceCall
    let send: AMDServiceConnectionSendMessageCall
    let receive: AMDServiceConnectionReceiveMessageCall

    init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice", RTLD_NOW) else { return nil }
        func find<Call>(_ name: String, _ type: Call.Type) -> Call? {
            dlsym(library, name).map { unsafeBitCast($0, to: type) }
        }
        guard let subscribe = find("AMDeviceNotificationSubscribe", AMDeviceNotificationSubscribeCall.self),
              let interface = find("AMDeviceGetInterfaceType", AMDeviceCall.self),
              let connect = find("AMDeviceConnect", AMDeviceCall.self),
              let disconnect = find("AMDeviceDisconnect", AMDeviceCall.self),
              let startSession = find("AMDeviceStartSession", AMDeviceCall.self),
              let stopSession = find("AMDeviceStopSession", AMDeviceCall.self),
              let copyValue = find("AMDeviceCopyValue", AMDeviceCopyValueCall.self),
              let startService = find("AMDeviceSecureStartService", AMDeviceSecureStartServiceCall.self),
              let send = find("AMDServiceConnectionSendMessage", AMDServiceConnectionSendMessageCall.self),
              let receive = find("AMDServiceConnectionReceiveMessage", AMDServiceConnectionReceiveMessageCall.self)
        else { return nil }
        self.subscribe = subscribe
        self.interface = interface
        self.connect = connect
        self.disconnect = disconnect
        self.startSession = startSession
        self.stopSession = stopSession
        self.copyValue = copyValue
        self.startService = startService
        self.send = send
        self.receive = receive
    }
}
