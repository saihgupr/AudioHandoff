import AppKit

/// The menu bar glyphs, drawn on the mockup's 24pt grid (round caps, ~1.8pt stroke).
///
/// The base mark is headphones inside a ring: it reads as "the headphones app"
/// rather than "headphones happen to be connected", and stays legible at 18pt
/// where the bare line drawing dissolved.
public enum MenuBarGlyph: Equatable, Sendable {
    /// Circled headphones: the default mark.
    case headphones
    /// Circled headphones cut by a slash: a failure involving the headphones.
    case headphonesSlash
    /// Empty ring with a slash: nothing is managed yet.
    case noHeadphones
    /// Circled waveform: playing through the headphones.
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
            path.lineWidth = 1.8 * scale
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
            return circledHead()
        case .headphonesSlash:
            // Deliberately unringed: at 18pt a ring plus a slash is indistinguishable
            // from the empty state, and this one has to read as broken headphones.
            let path = NSBezierPath()
            path.move(to: point(4, 14))
            path.line(to: point(4, 12))
            path.appendArc(withCenter: point(12, 12), radius: 8, startAngle: 180, endAngle: 45.6, clockwise: true)
            path.line(to: point(20, 14))
            path.appendRoundedRect(NSRect(x: 3, y: 4, width: 4, height: 6.5), xRadius: 2, yRadius: 2)
            path.appendRoundedRect(NSRect(x: 17, y: 4, width: 4, height: 6.5), xRadius: 2, yRadius: 2)
            slash(path)
            return path
        case .noHeadphones:
            let path = ring()
            slash(path)
            return path
        case .waveformCircle:
            let path = ring()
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
            let path = ring()
            segment(path, 12, 7.6, 12, 12.8)
            path.appendOval(in: NSRect(x: point(12, 16.5).x - 0.9, y: point(12, 16.5).y - 0.9, width: 1.8, height: 1.8))
            return path
        }
    }

    private func ring() -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: 2.4, y: 2.4, width: 19.2, height: 19.2))
    }

    private func circledHead() -> NSBezierPath {
        let path = ring()
        path.move(to: point(8.2, 13.4))
        path.line(to: point(8.2, 12))
        path.appendArc(withCenter: point(12, 12), radius: 3.8, startAngle: 180, endAngle: 0, clockwise: true)
        path.line(to: point(15.8, 13.4))
        return path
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

    private func slash(_ path: NSBezierPath) {
        segment(path, 4.2, 4.2, 19.8, 19.8)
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
