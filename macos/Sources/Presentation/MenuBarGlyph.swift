import AppKit

/// The menu bar glyphs from `design/popover-v2.html`.
///
/// The mockup draws its own line icons on a 24pt grid (1.7pt stroke, round caps),
/// which is why SF Symbols looked wrong next to it: different geometry, different
/// weight, different proportions. These are those exact paths.
public enum MenuBarGlyph: Equatable, Sendable {
    case headphones
    case headphonesCircle
    case headphonesSlash
    case waveformCircle
    case swap
    case slashSwap
    case warning

    /// `color == nil` produces a template image so the menu bar can tint it itself.
    public func image(color: NSColor?, size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let scale = size / 24
            let path = self.path()
            path.transform(using: AffineTransform(scale: scale))
            path.lineWidth = 1.7 * scale
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            (color ?? .black).setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = (color == nil)
        return image
    }

    // MARK: - Paths (24pt grid; the mockup's y-down coordinates are flipped here)

    private func path() -> NSBezierPath {
        switch self {
        case .headphones:
            return headphones(headOnly: false)
        case .headphonesSlash:
            return headphones(headOnly: false, slash: true)
        case .headphonesCircle:
            let path = circle()
            path.move(to: point(8.5, 13))
            path.line(to: point(8.5, 12))
            path.appendArc(withCenter: point(12, 12), radius: 3.5, startAngle: 180, endAngle: 0, clockwise: true)
            path.line(to: point(15.5, 13))
            return path
        case .waveformCircle:
            let path = circle()
            segment(path, 8, 12, 9.4, 12)
            segment(path, 11, 9.2, 11, 14.8)
            segment(path, 14, 10.6, 14, 13.4)
            segment(path, 16.6, 12, 18, 12)
            return path
        case .swap:
            return arrows()
        case .slashSwap:
            let path = arrows()
            segment(path, 4, 4, 20, 20)
            return path
        case .warning:
            let path = circle()
            segment(path, 12, 7.6, 12, 12.8)
            path.appendOval(in: NSRect(x: point(12, 16.5).x - 0.9, y: point(12, 16.5).y - 0.9, width: 1.8, height: 1.8))
            return path
        }
    }

    private func headphones(headOnly: Bool, slash: Bool = false) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: point(4, 14))
        path.line(to: point(4, 12))
        if slash {
            // The link is cut where the slash crosses it.
            path.appendArc(withCenter: point(12, 12), radius: 8, startAngle: 180, endAngle: 45.6, clockwise: true)
        } else {
            path.appendArc(withCenter: point(12, 12), radius: 8, startAngle: 180, endAngle: 0, clockwise: true)
        }
        path.line(to: point(20, 14))
        guard !headOnly else { return path }

        path.appendRoundedRect(NSRect(x: 3, y: 4, width: 4, height: 6.5), xRadius: 2, yRadius: 2)
        path.appendRoundedRect(NSRect(x: 17, y: 4, width: 4, height: 6.5), xRadius: 2, yRadius: 2)
        if slash {
            segment(path, 4, 4, 20, 20)
        }
        return path
    }

    private func circle() -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 18, height: 18))
    }

    private func arrows() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: point(4, 8))
        path.line(to: point(17, 8))
        path.line(to: point(14, 5))

        path.move(to: point(20, 16))
        path.line(to: point(7, 16))
        path.line(to: point(10, 19))
        return path
    }

    private func segment(_ path: NSBezierPath, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        path.move(to: point(x1, y1))
        path.line(to: point(x2, y2))
    }

    /// Converts the mockup's y-down coordinate to AppKit's y-up.
    private func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: x, y: 24 - y)
    }
}
