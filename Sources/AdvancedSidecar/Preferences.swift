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

/// How the app behaves. The menu edits these values; `defaults write` works too.
struct Preferences: Equatable {
    enum Key {
        static let mode = "mode"
        static let iPad = "iPad"
        static let iPadName = "iPadName"
        static let arrangement = "arrangement"
        static let reconnect = "reconnect"
        static let openAtLogin = "openAtLogin"
    }

    var mode = Mode.usb
    /// The only iPad to connect by itself; nil means any.
    var iPad: UUID?
    var arrangement = Arrangement.remembered
    var reconnect = false
    var openAtLogin = false
}

extension Preferences {
    init(_ defaults: UserDefaults) {
        func value<Value>(_ key: String, _ fallback: Value) -> Value { defaults.object(forKey: key) as? Value ?? fallback }
        mode = Mode(rawValue: value(Key.mode, "")) ?? mode
        iPad = UUID(uuidString: value(Key.iPad, ""))
        arrangement = Arrangement(rawValue: value(Key.arrangement, "")) ?? arrangement
        reconnect = value(Key.reconnect, reconnect)
        openAtLogin = value(Key.openAtLogin, openAtLogin)
    }
}
