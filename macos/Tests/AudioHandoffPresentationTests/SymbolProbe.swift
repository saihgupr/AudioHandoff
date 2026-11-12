import AppKit

/// Guard for a real bug class: an SF Symbol name that does not ship renders as a
/// blank menu bar item / empty icon tile. The presentation target cannot import
/// AppKit, so the check lives in the test target.
enum NSImageSymbolProbe {
    static func exists(_ name: String) -> Bool {
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }
}
