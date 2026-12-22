import Foundation

enum Mode: String, CaseIterable {
    /// The iPad is a display only while it is on USB.
    case usb
    /// The session starts on USB and stays on over Wi-Fi after unplugging.
    case usbThenWiFi
    /// Nothing starts by itself.
    case manual
}

enum Arrangement: String, CaseIterable {
    case remembered
    case main
    case mirror
}

/// When a display that was closed on the iPad comes back while the cable is in.
enum WhenClosed: String, CaseIterable {
    /// When the iPad is locked and unlocked again.
    case unlock
    case atOnce
    case plugIn
}

/// How the app behaves. The menu edits these values; `defaults write` works too.
struct Preferences: Equatable {
    enum Key {
        static let mode = "mode"
        static let iPad = "iPad"
        static let iPadName = "iPadName"
        static let arrangement = "arrangement"
        static let whenClosed = "whenClosed"
        static let openAtLogin = "openAtLogin"
    }

    var mode = Mode.usb
    /// The only iPad to connect by itself; nil means any.
    var iPad: UUID?
    var arrangement = Arrangement.remembered
    var whenClosed = WhenClosed.unlock
    var openAtLogin = false
}

extension Preferences {
    init(_ defaults: UserDefaults) {
        func value<Value>(_ key: String, _ fallback: Value) -> Value { defaults.object(forKey: key) as? Value ?? fallback }
        mode = Mode(rawValue: value(Key.mode, "")) ?? mode
        iPad = UUID(uuidString: value(Key.iPad, ""))
        arrangement = Arrangement(rawValue: value(Key.arrangement, "")) ?? arrangement
        whenClosed = WhenClosed(rawValue: value(Key.whenClosed, "")) ?? whenClosed
        openAtLogin = value(Key.openAtLogin, openAtLogin)
    }

    /// Up to 0.2.2 a switch called Reconnect If Interrupted on USB reopened a closed display at once.
    static func takeOverReconnect(in defaults: UserDefaults) {
        guard let reconnect = defaults.object(forKey: "reconnect") as? Bool else { return }
        if reconnect, defaults.object(forKey: Key.whenClosed) == nil {
            defaults.set(WhenClosed.atOnce.rawValue, forKey: Key.whenClosed)
        }
        defaults.removeObject(forKey: "reconnect")
    }
}
