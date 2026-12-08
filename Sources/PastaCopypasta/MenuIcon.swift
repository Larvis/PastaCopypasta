import AppKit

enum MenuIcon {
    static func make() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setStroke()

            let back = NSBezierPath()
            back.move(to: NSPoint(x: 2.5, y: 12))
            back.line(to: NSPoint(x: 2.5, y: 3.5))
            back.curve(to: NSPoint(x: 4, y: 2), controlPoint1: NSPoint(x: 2.5, y: 2.7),
                       controlPoint2: NSPoint(x: 3.2, y: 2))
            back.line(to: NSPoint(x: 10.5, y: 2))
            stroke(back, width: 1.35)

            let front = NSBezierPath()
            front.move(to: NSPoint(x: 7, y: 5))
            front.line(to: NSPoint(x: 12, y: 5))
            front.line(to: NSPoint(x: 15.5, y: 8.5))
            front.line(to: NSPoint(x: 15.5, y: 14.5))
            front.curve(to: NSPoint(x: 14, y: 16), controlPoint1: NSPoint(x: 15.5, y: 15.3),
                        controlPoint2: NSPoint(x: 14.8, y: 16))
            front.line(to: NSPoint(x: 7, y: 16))
            front.curve(to: NSPoint(x: 5.5, y: 14.5), controlPoint1: NSPoint(x: 6.2, y: 16),
                        controlPoint2: NSPoint(x: 5.5, y: 15.3))
            front.line(to: NSPoint(x: 5.5, y: 6.5))
            front.curve(to: NSPoint(x: 7, y: 5), controlPoint1: NSPoint(x: 5.5, y: 5.7),
                        controlPoint2: NSPoint(x: 6.2, y: 5))
            front.close()
            stroke(front, width: 1.35)

            let details = NSBezierPath()
            details.move(to: NSPoint(x: 12, y: 5.5))
            details.line(to: NSPoint(x: 12, y: 8.5))
            details.line(to: NSPoint(x: 15, y: 8.5))
            details.move(to: NSPoint(x: 8, y: 11))
            details.line(to: NSPoint(x: 13, y: 11))
            details.move(to: NSPoint(x: 8, y: 13.5))
            details.line(to: NSPoint(x: 11.5, y: 13.5))
            stroke(details, width: 1.05)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "PastaCopypasta"
        return image
    }

    private static func stroke(_ path: NSBezierPath, width: CGFloat) {
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.stroke()
    }
}
