import SwiftUI

struct LinkMenu: View {
    let link: SidecarLink

    @AppStorage(Preferences.Key.mode) private var mode = Preferences().mode
    @AppStorage(Preferences.Key.iPad) private var chosenID = ""
    @AppStorage(Preferences.Key.iPadName) private var chosenName = ""
    @AppStorage(Preferences.Key.arrangement) private var arrangement = Preferences().arrangement
    @AppStorage(Preferences.Key.whenClosed) private var whenClosed = Preferences().whenClosed
    @AppStorage(Preferences.Key.openAtLogin) private var openAtLogin = Preferences().openAtLogin

    private var iPads: [IPad] { link.situation.iPads }

    var body: some View {
        Text(status)
        if link.situation.active != nil {
            Button("Disconnect", action: link.disconnect)
        } else if link.phase != .connecting {
            ForEach(iPads) { iPad in
                Button("Connect \(iPad.name)") { link.connect(iPad) }
            }
        }
        Picker("Connect the iPad", selection: $mode) {
            Text("While It Is on USB").tag(Mode.usb)
            Text("On USB, Then Stay on Wi-Fi").tag(Mode.usbThenWiFi)
            Text("Only When Asked").tag(Mode.manual)
        }
        .pickerStyle(.inline)
        Picker("iPad", selection: $chosenID) {
            Text("Any iPad").tag("")
            ForEach(iPads) { Text($0.name).tag($0.id.uuidString) }
            if !chosenID.isEmpty, name(of: chosenID) == nil {
                Text(chosenName.isEmpty ? chosenID : chosenName).tag(chosenID)
            }
        }
        .onChange(of: chosenID) { chosenName = name(of: chosenID) ?? "" }
        Picker("Use It As", selection: $arrangement) {
            Text("Arranged in System Settings").tag(Arrangement.remembered)
            Text("Main Display").tag(Arrangement.main)
            Text("Mirror of the Monitor").tag(Arrangement.mirror)
        }
        Picker("When Closed on the iPad", selection: $whenClosed) {
            Text("Reopen When It Is Unlocked Again").tag(WhenClosed.unlock)
            Text("Reopen at Once").tag(WhenClosed.atOnce)
            Text("Stay Closed Until It Is Plugged In Again").tag(WhenClosed.plugIn)
        }
        Toggle("Unlock the Mac with the iPad", isOn: unlocksMac)
            .disabled(!link.unlocksMac && link.situation.plugged.isEmpty)
        if link.unlocksMac, !link.mayType {
            Button("Allow It in Privacy & Security Settings…") { Task { await link.allowTyping() } }
        }
        Divider()
        Button("Copy Command for an iPad Shortcut") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(RemoteRequest.connect.command, forType: .string)
        }
        Toggle("Open at Login", isOn: $openAtLogin)
        Button("Quit Advanced Sidecar") {
            Task {
                await link.stop()
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private var unlocksMac: Binding<Bool> {
        Binding { link.unlocksMac } set: { $0 ? link.startUnlockingMac() : link.stopUnlockingMac() }
    }

    private var status: String {
        guard link.isSupported else { return "This version of macOS is not supported" }
        if let active = link.situation.active { return "\(name(of: active.uuidString) ?? "iPad") is a display" }
        switch link.phase {
        case .connecting: return "Connecting…"
        case .failed(let reason): return reason
        case .idle where mode == .manual: return iPads.isEmpty ? "No iPad nearby" : "Ready to connect"
        case .idle: return link.situation.plugged.isEmpty ? "Waiting for an iPad on USB" : "On USB, not connected"
        }
    }

    private func name(of id: String) -> String? {
        iPads.first { $0.id.uuidString == id }?.name
    }
}
