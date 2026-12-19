import Foundation

/// Windows that macOS shows for the app, because the app has none of its own.
enum SystemDialog {
    static func askPassword(_ title: String, _ message: String) async -> String? {
        await onOwnThread { waitForPassword(title, message) }
    }

    /// False when the user would rather not.
    static func confirm(_ title: String, _ message: String, _ button: String) async -> Bool {
        await onOwnThread {
            var answer: CFOptionFlags = 0
            CFUserNotificationDisplayAlert(
                0, kCFUserNotificationNoteAlertLevel, icon, nil, nil,
                title as CFString, message as CFString, button as CFString, "Not Now" as CFString, nil, &answer
            )
            return answer & 3 == kCFUserNotificationDefaultResponse
        }
    }

    static func tell(_ title: String, _ message: String) {
        CFUserNotificationDisplayNotice(0, kCFUserNotificationCautionAlertLevel, icon, nil, nil, title as CFString, message as CFString, nil)
    }

    /// Waiting for the answer blocks the thread.
    private static func onOwnThread<Answer: Sendable>(_ wait: @escaping @Sendable () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread { continuation.resume(returning: wait()) }
        }
    }

    private static var icon: CFURL? {
        Bundle.main.url(forResource: "AppIcon", withExtension: "icns") as CFURL?
    }

    private static func waitForPassword(_ title: String, _ message: String) -> String? {
        var content: [CFString: Any] = [
            kCFUserNotificationAlertHeaderKey: title,
            kCFUserNotificationAlertMessageKey: message,
            kCFUserNotificationTextFieldTitlesKey: "Password:",
            kCFUserNotificationDefaultButtonTitleKey: "Save",
            kCFUserNotificationAlternateButtonTitleKey: "Cancel",
        ]
        content[kCFUserNotificationIconURLKey] = icon
        let flags = kCFUserNotificationPlainAlertLevel | CFUserNotificationSecureTextField(0)
        var answer: CFOptionFlags = 0
        guard let dialog = CFUserNotificationCreate(nil, 0, flags, nil, content as CFDictionary),
              CFUserNotificationReceiveResponse(dialog, 0, &answer) == 0,
              answer & 3 == kCFUserNotificationDefaultResponse
        else { return nil }
        return CFUserNotificationGetResponseValue(dialog, kCFUserNotificationTextFieldValuesKey, 0) as String?
    }
}
