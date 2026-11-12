import AppKit

let app = NSApplication.shared

if CommandLine.arguments.contains("--ui-gallery") {
    // Presenter preview only: no coordinator, no Bluetooth, no mesh.
    let galleryDelegate = GalleryDelegate()
    app.delegate = galleryDelegate
    app.setActivationPolicy(.regular)
    app.run()
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
