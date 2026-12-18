import Foundation
import notify

/// Requests from scripts. They also work over SSH, so a shortcut on the iPad can ask for a session.
enum RemoteRequest: String {
    case connect
    case disconnect

    var command: String { "notifyutil -p \(name)" }
    private var name: String { "\(Bundle.main.bundleIdentifier ?? "AdvancedSidecar").\(rawValue)" }

    @MainActor
    func observe(_ action: @escaping @MainActor () -> Void) {
        var token = NOTIFY_TOKEN_INVALID
        notify_register_dispatch(name, &token, .main) { _ in
            MainActor.assumeIsolated { action() }
        }
    }
}
