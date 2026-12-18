import OSLog
import ServiceManagement
import SwiftUI

@main
struct AdvancedSidecarApp: App {
    // Not @State: that macro needs Xcode, and the Command Line Tools are enough for everything else.
    private let link = SidecarLink()
    @AppStorage(Preferences.Key.mode) private var mode = Preferences().mode
    @AppStorage(Preferences.Key.openAtLogin) private var openAtLogin = Preferences().openAtLogin

    var body: some Scene {
        MenuBarExtra {
            LinkMenu(link: link)
        } label: {
            Image(systemName: symbol)
                .onChange(of: openAtLogin, initial: true) { updateLoginItem() }
        }
    }

    private var symbol: String {
        if link.situation.active != nil { return "ipad.gen2.landscape.badge.play" }
        return mode == .manual ? "ipad.gen2.landscape.slash" : "ipad.gen2.landscape"
    }

    private func updateLoginItem() {
        let loginItem = SMAppService.mainApp
        guard openAtLogin != (loginItem.status == .enabled) else { return }
        do {
            try openAtLogin ? loginItem.register() : loginItem.unregister()
        } catch {
            Logger().error("Login item not changed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
