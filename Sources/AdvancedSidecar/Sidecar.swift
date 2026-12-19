import Foundation
import PrivateAPI

/// An iPad that Sidecar can reach now, over the cable or wirelessly.
struct IPad: Equatable, Identifiable {
    let id: UUID
    let name: String
    let onUSB: Bool
    /// Known only on the cable.
    var isLocked = false
}

@MainActor
final class Sidecar {
    struct Unreachable: LocalizedError {
        let errorDescription: String? = "The iPad is out of reach"
    }

    static let changeNotifications = [
        Notification.Name("SidecarDevicesChangedNotification"),
        Notification.Name("SidecarDisplayManagerConnectedDevicesChangedNotification"),
    ]

    private let manager: any SidecarDisplayManagerAPI

    /// Returns nil when this version of macOS has no Sidecar or changed the calls used here.
    init?() {
        let sharedManager = NSSelectorFromString("sharedManager")
        let calls = ["devices", "connectedDevices", "configForDevice:", "connectToDevice:completion:", "disconnectFromDevice:completion:"]
        guard dlopen("/System/Library/PrivateFrameworks/SidecarCore.framework/SidecarCore", RTLD_NOW) != nil,
              let managerClass = NSClassFromString("SidecarDisplayManager") as? NSObject.Type,
              managerClass.responds(to: sharedManager),
              let manager = managerClass.perform(sharedManager)?.takeUnretainedValue() as? NSObject,
              calls.allSatisfy({ manager.responds(to: NSSelectorFromString($0)) })
        else { return nil }
        self.manager = unsafeBitCast(manager, to: (any SidecarDisplayManagerAPI).self)
    }

    var iPads: [IPad] {
        devices(manager.devices)
            .filter { $0.model.hasPrefix("iPad") }
            .map { IPad(id: $0.identifier, name: $0.name, onUSB: $0.status & SidecarStatusReachableOverUSB != 0) }
    }

    /// The device that shows this Mac's screen now.
    var active: UUID? {
        devices(manager.connectedDevices).first?.identifier
    }

    func isWireless(_ id: UUID) -> Bool {
        [SidecarDataLinkAWDL, SidecarDataLinkWiFi].contains(dataLink(of: id))
    }

    func dataLink(of id: UUID) -> Int? {
        guard let device = devices(manager.connectedDevices).first(where: { $0.identifier == id }),
              let config = manager.config(forDevice: device) as? NSObject,
              config.responds(to: NSSelectorFromString("dataLink"))
        else { return nil }
        return unsafeBitCast(config, to: (any SidecarDisplayConfigAPI).self).dataLink?.intValue
    }

    func connect(_ id: UUID) async throws {
        guard let device = devices(manager.devices).first(where: { $0.identifier == id }) else { throw Unreachable() }
        try await manager.connect(toDevice: device)
    }

    func disconnect(_ id: UUID) async throws {
        guard let device = devices(manager.connectedDevices).first(where: { $0.identifier == id }) else { return }
        try await manager.disconnect(fromDevice: device)
    }

    private func devices(_ list: [Any]) -> [any SidecarDeviceAPI] {
        list.map { unsafeBitCast($0 as AnyObject, to: (any SidecarDeviceAPI).self) }
    }
}
