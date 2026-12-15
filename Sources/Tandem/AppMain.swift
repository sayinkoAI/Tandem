import AppKit

@main
@MainActor
final class TandemMain: NSObject, NSApplicationDelegate {
    private let model = SleepModel()
    private var item: NSStatusItem?
    private var panel: FloatingPanel?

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
        item.button?.target = self
        item.button?.action = #selector(toggle)
        self.item = item
        model.loadKeyState()
        panel = FloatingPanel(model: model)
        toggle()
    }

    @objc private func toggle() {
        guard let panel else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.place(under: item?.button)
            panel.makeKeyAndOrderFront(nil)
        }
    }
}
