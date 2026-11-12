import Foundation

/// SF Symbol names resolved from device names and platforms. Pure, so tests can assert them.
public enum Icons {
    public static func headphoneSymbol(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") || n.contains("buds") || n.contains("wf-") || n.contains("earbud") {
            return "airpods"
        }
        if n.contains("speaker") || n.contains("soundlink") || n.contains("soundcore") || n.contains("homepod") {
            return "hifispeaker.fill"
        }
        return "headphones"
    }

    public static func deviceSymbol(platform: String, name: String) -> String {
        let p = platform.lowercased()
        let n = name.lowercased()
        if p.contains("ipad") || n.contains("ipad") { return "ipad" }
        if p.contains("iphone") || n.contains("iphone") { return "iphone" }
        if p.contains("ios") { return "iphone" }
        if p.contains("tv") || n.contains("tv") || p.contains("android") { return "tv" }
        if n.contains("mini") { return "macmini" }
        if p.contains("mac") || n.contains("mac") { return "laptopcomputer" }
        return "display"
    }
}
