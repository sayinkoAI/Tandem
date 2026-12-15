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
        NSApp.mainMenu = Self.menu()
        model.loadKeyState()
        panel = FloatingPanel(model: model)
        toggle()
    }

    /// Tandem shows no menu bar, but paste, copy and select-all in its text boxes
    /// only work when an Edit menu exists to carry their shortcuts.
    private static func menu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let holder = NSMenuItem()
        holder.submenu = edit
        let main = NSMenu()
        main.addItem(holder)
        return main
    }

    /// Quitting Tandem while Skydive is closed would leave nothing to reopen it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.busy ? .terminateCancel : .terminateNow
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
