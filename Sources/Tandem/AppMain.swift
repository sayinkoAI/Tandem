import AppKit

/// Placeholder menu bar app. The sleep-then-wake flow has not been rebuilt yet.
@main
@MainActor
final class TandemMain: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TandemMain()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "moon.stars", accessibilityDescription: "Tandem")
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit Tandem", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        self.item = item
    }
}
