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

/// Follows whether an iPad can be unlocked only with its passcode or Face ID.
struct Passcode {
    private(set) var isNeeded: Bool

    /// An iPad turns this on some time after its screen is locked, and never without a passcode.
    mutating func update(isNeeded: Bool) {
        if isNeeded { self.isNeeded = true }
    }

    /// Any app on the iPad could send the event of an unlocking, so the iPad itself has to say that it is open.
    mutating func wasGiven(isStillNeeded: Bool?) -> Bool {
        guard isNeeded, isStillNeeded == false else { return false }
        isNeeded = false
        return true
    }
}

/// Follows which iPads are on the cable, by their hardware IDs.
struct Cable {
    private var plugged: Set<String> = []
    private var names: [String: String] = [:]

    mutating func plugIn(_ hardwareID: String) { plugged.insert(hardwareID) }
    mutating func unplug(_ hardwareID: String) { plugged.remove(hardwareID) }
    mutating func learn(_ name: String, of hardwareID: String) { names[hardwareID] = name }

    /// True only when every iPad with this name that was on the cable has been unplugged.
    func hasLost(_ name: String) -> Bool {
        let known = names.filter { $0.value == name }.keys
        return !known.isEmpty && plugged.isDisjoint(with: known)
    }
}

/// An iPad on the cable that has just been unlocked.
struct UnlockedIPad: Sendable {
    let name: String
    /// Two iPads can have the same name, but not the same ID.
    let hardwareID: String
    let byPasscode: Bool
}

extension AMDevice: @unchecked @retroactive Sendable {}

/// Tells when an iPad is plugged in, unplugged, or unlocked on the cable. Sidecar hears about it over Bluetooth, which
/// a Mac hardly listens to while its screen is asleep, so this asks the iPad over USB, the way Finder does.
final class UnlockWatcher: Sendable {
    private let calls: Calls
    private let onUnlock: @Sendable (UnlockedIPad) -> Void
    private let onCable: @Sendable () -> Void
    private let cable = OSAllocatedUnfairLock(initialState: Cable())
    private let hardwareIDs = OSAllocatedUnfairLock(initialState: [String: Set<String>]())
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AdvancedSidecar", category: "unlock")

    init?(onUnlock: @escaping @Sendable (UnlockedIPad) -> Void, onCable: @escaping @Sendable () -> Void) {
        guard let calls = Calls() else { return nil }
        self.calls = calls
        self.onUnlock = onUnlock
        self.onCable = onCable
        var subscription: UnsafeMutableRawPointer?
        // The subscription can't be cancelled, so the watcher has to stay for as long as the app runs.
        let context = Unmanaged.passRetained(self).toOpaque()
        _ = calls.subscribe({ info, context in
            guard let context, [AMDeviceNotificationAttached, AMDeviceNotificationDetached].contains(info.pointee.message) else { return }
            let device = info.pointee.device.takeUnretainedValue()
            let watcher = Unmanaged<UnlockWatcher>.fromOpaque(context).takeUnretainedValue()
            info.pointee.message == AMDeviceNotificationAttached ? watcher.attached(device) : watcher.detached(device)
        }, 0, 0, context, &subscription)
    }

    /// The ID of the iPad with this name, unless two of them have been on the cable.
    func hardwareID(of name: String) -> String? {
        let found = hardwareIDs.withLock { $0[name] ?? [] }
        return found.count == 1 ? found.first : nil
    }

    func hasLost(_ name: String) -> Bool {
        cable.withLock { $0.hasLost(name) }
    }

    private func attached(_ device: AMDevice) {
        // The same iPad can be there over Wi-Fi too.
        guard calls.interface(device) == AMDeviceInterfaceUSB else { return }
        let id = calls.copyID(device)?.takeRetainedValue() as String?
        if let id { cable.withLock { $0.plugIn(id) } }
        onCable()
        Thread.detachNewThread { self.follow(device, id) }
    }

    private func detached(_ device: AMDevice) {
        guard calls.interface(device) == AMDeviceInterfaceUSB, let id = calls.copyID(device)?.takeRetainedValue() as String? else { return }
        cable.withLock { $0.unplug(id) }
        onCable()
    }

    private func follow(_ device: AMDevice, _ id: String?) {
        // Whoever plugs an iPad in often unlocks it at once, so this is the first question.
        let wasLocked = needsPasscode(device) ?? false
        guard value("DeviceClass", of: device) as? String == "iPad",
              let name = value("DeviceName", of: device) as? String,
              let hardwareID = value("UniqueDeviceID", of: device) as? String,
              let events = lockEvents(of: device)
        else {
            log.notice("Can't tell when this device on USB is unlocked")
            return
        }
        hardwareIDs.withLock { _ = $0[name, default: []].insert(hardwareID) }
        if let id { cable.withLock { $0.learn(name, of: id) } }
        let isLocked = needsPasscode(device) ?? wasLocked
        log.notice("Waiting for the iPad on USB to be unlocked, locked at first: \(wasLocked), now: \(isLocked)")
        if wasLocked, !isLocked { onUnlock(UnlockedIPad(name: name, hardwareID: hardwareID, byPasscode: true)) }
        let passcode = OSAllocatedUnfairLock(initialState: Passcode(isNeeded: isLocked))
        var lock = Lock(isLocked: isLocked)
        while let event = nextEvent(from: events) {
            let isOpened = lock.opens(on: event)
            if event == Lock.closed { Thread.detachNewThread { self.await(passcode, of: device) } }
            guard isOpened else { continue }
            let isStillNeeded = needsPasscode(device)
            let byPasscode = passcode.withLock { $0.wasGiven(isStillNeeded: isStillNeeded) }
            onUnlock(UnlockedIPad(name: name, hardwareID: hardwareID, byPasscode: byPasscode))
        }
    }

    private func needsPasscode(_ device: AMDevice) -> Bool? {
        value("PasswordProtected", of: device) as? Bool
    }

    private func await(_ passcode: OSAllocatedUnfairLock<Passcode>, of device: AMDevice) {
        for _ in 0..<15 {
            let isNeeded = needsPasscode(device) ?? false
            passcode.withLock { $0.update(isNeeded: isNeeded) }
            if isNeeded { return }
            Thread.sleep(forTimeInterval: 1)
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
        // An iPad takes one session at a time, and two threads ask for it.
        objc_sync_enter(device)
        defer { objc_sync_exit(device) }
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
    let copyID: AMDeviceCopyDeviceIdentifierCall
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
              let copyID = find("AMDeviceCopyDeviceIdentifier", AMDeviceCopyDeviceIdentifierCall.self),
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
        self.copyID = copyID
        self.copyValue = copyValue
        self.startService = startService
        self.send = send
        self.receive = receive
    }
}
