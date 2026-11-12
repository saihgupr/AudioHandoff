import AppKit
import SwiftUI
import AudioHandoffPresentation

/// Debug surface: renders the real popover for every fixture, no hardware required.
public final class GalleryDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Debug-only: AH_UI_EXPORT=/tmp/dir renders every state to PNG offscreen and exits.
        if let directory = ProcessInfo.processInfo.environment["AH_UI_EXPORT"] {
            GalleryExport.run(directory: directory)
            NSApp.terminate(nil)
            return
        }

        let hosting = NSHostingView(rootView: GalleryView())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "AudioHandoff — V2 popover gallery"
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// Renders the real popover components offscreen so layout can be inspected without
/// screen-capture permissions. Debug builds only reachable via `--ui-gallery`.
@MainActor
private enum GalleryExport {
    static func run(directory: String) {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        for (index, fixture) in Fixtures.gallery.enumerated() {
            let model = PopoverPresenter.make(fixture.snapshot, now: Fixtures.now)
            let content = ZStack {
                Color(red: 0.09, green: 0.09, blue: 0.10)
                PopoverContent(model: model)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                    )
                    .padding(16)
            }
            .environment(\.colorScheme, .dark)

            render(content, to: url.appendingPathComponent(String(format: "%02d-%@.png", index + 1, fixture.snapshot.state.rawValue)))
        }
    }

    private static func render(_ content: some View, to url: URL) {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return
        }
        try? png.write(to: url)
    }
}

private struct GalleryView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("V2 popover — every state")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Real SwiftUI components, fixture data. 320pt wide, adaptive height.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                ForEach(Fixtures.gallery) { fixture in
                    FixtureCard(fixture: fixture)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct FixtureCard: View {
    let fixture: GalleryFixture

    private var model: PopoverModel {
        PopoverPresenter.make(fixture.snapshot, now: Fixtures.now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(fixture.id)
                    .font(.system(size: 11, weight: .semibold))
                Text(fixture.snapshot.state.rawValue)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(heightLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            PopoverContent(model: model)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        }
    }

    private var heightLabel: String {
        switch model.state {
        case .noHeadphones: return "short"
        case .attention, .error: return "tallest"
        default: return "standard"
        }
    }
}
