import CoreGraphics
import Foundation
import PrivateAPI

/// Sidecar ends a session when the iPad would be the only display, so a Mac without a monitor needs
/// this invisible one beside it. It disappears together with the object.
@MainActor
final class CompanionDisplay {
    fileprivate static let vendorID: UInt32 = 0xF0F1
    fileprivate static let productID: UInt32 = 1

    private let display: CGVirtualDisplay

    var id: CGDirectDisplayID { display.displayID }

    init?() {
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.queue = .main
        descriptor.name = "Advanced Sidecar"
        descriptor.maxPixelsWide = 1280
        descriptor.maxPixelsHigh = 960
        descriptor.sizeInMillimeters = CGSize(width: 240, height: 180)
        descriptor.vendorID = Self.vendorID
        descriptor.productID = Self.productID
        descriptor.serialNum = 1
        let settings = CGVirtualDisplaySettings()
        settings.modes = [CGVirtualDisplayMode(width: 1280, height: 960, refreshRate: 60)]
        guard let display = CGVirtualDisplay(descriptor: descriptor), display.apply(settings) else { return nil }
        self.display = display
    }
}

@MainActor
enum Displays {
    static var online: [CGDirectDisplayID] {
        var displays = [CGDirectDisplayID](repeating: kCGNullDirectDisplay, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }

    /// Real displays, the main one first.
    static var monitors: [CGDirectDisplayID] {
        online
            .filter { !isSidecar($0) && !isPlaceholder($0) && !isCompanion($0) }
            .sorted { CGDisplayIsMain($0) > CGDisplayIsMain($1) }
    }

    /// The screen of one iPad: Sidecar uses the first four bytes of the device ID as the serial number.
    static func screen(of iPad: UUID) -> CGDirectDisplayID? {
        let bytes = iPad.uuid
        let serial = [bytes.0, bytes.1, bytes.2, bytes.3].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return online.first { isSidecar($0) && CGDisplaySerialNumber($0) == serial }
    }

    static func arrange(_ screen: CGDirectDisplayID, as arrangement: Arrangement, companion: CGDirectDisplayID?) {
        if let companion {
            configure {
                CGConfigureDisplayOrigin($0, screen, 0, 0)
                CGConfigureDisplayMirrorOfDisplay($0, companion, screen)
            }
            return
        }
        switch arrangement {
        case .remembered:
            break
        case .main:
            // A mirrored screen has no place of its own yet, so it leaves the mirror first.
            configure { CGConfigureDisplayMirrorOfDisplay($0, screen, kCGNullDirectDisplay) }
            configure { makeMain(screen, in: $0) }
        case .mirror:
            guard let monitor = monitors.first else { break }
            configure { CGConfigureDisplayMirrorOfDisplay($0, screen, monitor) }
        }
    }

    private static func configure(_ change: (CGDisplayConfigRef) -> Void) {
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success, let configuration else { return }
        change(configuration)
        CGCompleteDisplayConfiguration(configuration, .forSession)
    }

    /// The main display is the one at (0, 0), so the others move by the same distance.
    private static func makeMain(_ screen: CGDirectDisplayID, in configuration: CGDisplayConfigRef) {
        let origin = CGDisplayBounds(screen).origin
        for display in online where CGDisplayMirrorsDisplay(display) == kCGNullDirectDisplay {
            let bounds = CGDisplayBounds(display)
            CGConfigureDisplayOrigin(configuration, display, Int32(bounds.minX - origin.x), Int32(bounds.minY - origin.y))
        }
    }

    private static func isSidecar(_ display: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(display) == fourCharCode("aapl") && CGDisplayModelNumber(display) == fourCharCode("iPad")
    }

    /// Also true for a companion that is gone: macOS keeps listing it until a sleeping screen wakes up.
    private static func isCompanion(_ display: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(display) == CompanionDisplay.vendorID && CGDisplayModelNumber(display) == CompanionDisplay.productID
    }

    /// macOS makes up this display while nothing is attached.
    private static func isPlaceholder(_ display: CGDirectDisplayID) -> Bool {
        CGDisplayVendorNumber(display) == fourCharCode("unkn") && CGDisplayModelNumber(display) == fourCharCode("virt")
    }

    private static func fourCharCode(_ code: String) -> UInt32 {
        code.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
