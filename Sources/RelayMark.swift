import AppKit

/// The same four bars and four-point glint as the transmitter's blue button.
/// Draw in points so the system can rasterize at either menu bar scale.
enum RelayMark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (index, height) in [6, 10, 16, 10].enumerated() {
                let rect = NSRect(x: 1 + 3 * index, y: 8 - height / 2, width: 2, height: height)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
            let star = NSBezierPath()
            star.move(to: NSPoint(x: 16, y: 17))
            star.curve(
                to: NSPoint(x: 20, y: 12), controlPoint1: NSPoint(x: 16.6, y: 13.4),
                controlPoint2: NSPoint(x: 17, y: 12.8))
            star.curve(
                to: NSPoint(x: 16, y: 7), controlPoint1: NSPoint(x: 17, y: 11.2),
                controlPoint2: NSPoint(x: 16.6, y: 10.6))
            star.curve(
                to: NSPoint(x: 12, y: 12), controlPoint1: NSPoint(x: 15.4, y: 10.6),
                controlPoint2: NSPoint(x: 15, y: 11.2))
            star.curve(
                to: NSPoint(x: 16, y: 17), controlPoint1: NSPoint(x: 15, y: 12.8),
                controlPoint2: NSPoint(x: 15.4, y: 13.4))
            star.close()
            star.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Mic Relay"
        return image
    }()
}
