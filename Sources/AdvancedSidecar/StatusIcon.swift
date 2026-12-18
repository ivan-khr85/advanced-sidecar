import AppKit

/// The mark in the menu bar: Apple's iPad symbol, with the Mac pointer in the corner while the iPad is a display.
enum StatusIcon {
    case display
    case waiting
    case manual

    var image: NSImage {
        let name = self == .manual ? "ipad.gen2.landscape.slash" : "ipad.gen2.landscape"
        let style = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular).applying(.preferringMonochrome())
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(style) ?? NSImage()
        // One canvas for every state, so that the iPad doesn't move when the pointer appears.
        let image = NSImage(size: NSSize(width: 27, height: 22), flipped: false) { canvas in
            symbol.draw(at: NSPoint(x: canvas.midX - symbol.size.width / 2, y: canvas.midY - symbol.size.height / 2),
                        from: .zero, operation: .sourceOver, fraction: 1)
            if self == .display { drawPointer() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }

    private var label: String {
        switch self {
        case .display: "Advanced Sidecar, the iPad is a display"
        case .waiting: "Advanced Sidecar, waiting for the iPad"
        case .manual: "Advanced Sidecar, connects only when asked"
        }
    }

    private func drawPointer() {
        let tip = NSPoint(x: 18.5, y: 11)
        let pointer = NSBezierPath()
        pointer.move(to: tip)
        for (x, y) in [(0, 9.1), (2.1, 7.2), (3.55, 10.5), (5.25, 9.75), (3.8, 6.5), (6.6, 6.5)] {
            pointer.line(to: NSPoint(x: tip.x + x, y: tip.y - y))
        }
        pointer.close()
        pointer.lineJoinStyle = .round
        pointer.lineWidth = 3.25
        NSGraphicsContext.current?.compositingOperation = .clear
        pointer.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.setFill()
        pointer.fill()
    }
}
