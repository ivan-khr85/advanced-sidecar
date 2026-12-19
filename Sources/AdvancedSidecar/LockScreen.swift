import AppKit
import Carbon.HIToolbox
import IOKit
import PrivateAPI

/// The lock screen of this Mac. macOS has no call that opens it, so the password has to be typed there.
@MainActor
enum LockScreen {
    private static let loginWindow = "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
    static let opened = Notification.Name("com.apple.screenIsUnlocked")

    /// It covers the session of this user, not of another one who is logged in too.
    static var isUp: Bool {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        let isLocked = IORegistryEntryCreateCFProperty(root, IOConsoleLockedKey as CFString, nil, 0)?.takeRetainedValue()
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return isLocked as? Bool == true && session?[kCGSessionOnConsoleKey] as? Bool == true
    }

    /// The process that shows the lock screen, as soon as it takes keys.
    static var process: pid_t? {
        guard isUp, CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let process = NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return nil }
        // Any app can call itself com.apple.loginwindow, but none can run from this path.
        var path = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(process, &path, UInt32(path.count))
        return String(decoding: path.prefix(Int(max(length, 0))), as: UTF8.self) == loginWindow ? process : nil
    }

    /// CGPreflightPostEventAccess repeats its first no until the app quits, also after the user has allowed it.
    static var mayType: Bool {
        guard #available(macOS 27.3, *) else { return AXIsProcessTrusted() || CGPreflightPostEventAccess() }
        // The user can now allow single apps too, and then AXIsProcessTrusted is true. That isn't enough for the lock
        // screen: System Settings takes loginwindow as such an app, but macOS drops the keys all the same.
        // The SDK names this kAXTrustedCheckOptionTargetBundleIdentifier and kAXTrustedCheckTargetAllApplications.
        let wholeMac: [String: Any] = ["AXTrustedCheckOptionPrompt": false, "AXTrustedCheckOptionTargetBundleIdentifier": "*"]
        return AXIsProcessTrustedWithOptions(wholeMac as CFDictionary) || CGPreflightPostEventAccess()
    }

    /// Puts the app on the list in System Settings. Before 27.3 macOS also asks the user.
    static func askToType() {
        _ = CGRequestPostEventAccess()
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// A screen saver hides the password field until somebody presses a key, and that key is lost. Shift types nothing.
    static func showPasswordField() {
        if let process { press(.shift, in: process) }
    }

    /// Types only into the given process. Keys sent to the whole system could end up in an app when the lock screen goes away.
    static func type(_ password: String, into process: pid_t) {
        type(password, while: { isUp }) { press($0, in: process) }
    }

    private static func press(_ key: Key, in process: pid_t) {
        for event in key.events { event.postToPid(process) }
    }

    nonisolated static func type(_ password: String, while isUp: () -> Bool, press: (Key) -> Void) {
        for key in password.map(Key.character) + [.return] {
            guard isUp() else { return }
            press(key)
        }
    }
}

enum Key: Equatable {
    case character(Character)
    case `return`
    case shift

    /// Pressing and releasing the key, whatever the keyboard layout is.
    var events: [CGEvent] {
        [true, false].compactMap { isDown in
            guard let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: isDown) else { return nil }
            event.flags = self == .shift && isDown ? .maskShift : []
            if case .character(let character) = self {
                let units = Array(character.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            return event
        }
    }

    private var code: CGKeyCode {
        switch self {
        case .character: CGKeyCode(kVK_Space)
        case .return: CGKeyCode(kVK_Return)
        case .shift: CGKeyCode(kVK_Shift)
        }
    }
}
