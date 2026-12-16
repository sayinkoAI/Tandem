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
        if CommandLine.arguments.contains("--probe-skydive") {
            Task { @MainActor in
                let report = await Skydive.probeFocus()
                let file = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/Logs/Tandem-probe.log")
                try? (report + "\n").write(to: file, atomically: true, encoding: .utf8)
                exit(0)
            }
            app.run()
            return
        }
        let delegate = TandemMain()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = .tandemMark(size: 18)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        // A right-click offers Quit, as menu bar apps do. A plain click shows or hides the panel.
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        self.item = item
        NSApp.mainMenu = Self.menu()
        do { try model.restoreWake(in: WakeStore.standardDirectory) }
        catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        model.loadKeyState()
        panel = FloatingPanel(model: model)
        if !Self.launchedAtLogin { toggle() }
        // The menu bar icon shows what Tandem is doing, so it can be read without opening the panel.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.showState() }
        }
        RunLoop.main.add(timer, forMode: .common)
        showState()
    }

    private var shown = ""

    /// Idle: the plain mark. Waiting on a timer: green, with the time left. Watching a window:
    /// green, with an eye. Needs attention: red.
    private func showState() {
        guard let button = item?.button else { return }
        var symbol: String?
        var text = ""
        var tint: NSColor?
        var help = "Tandem"
        let lume = NSColor(red: 0.47, green: 0.98, blue: 0.27, alpha: 1)
        switch model.stage {
        case .idle, .finished:
            break
        case .preparing, .quitting:
            tint = lume
            help = "Tandem is pausing Skydive"
        case .asleep(let until, let watching):
            tint = lume
            let left = max(0, Int(until.timeIntervalSinceNow.rounded(.up)))
            let clock = "\(left / 60):\(String(format: "%02d", left % 60))"
            if let watching {
                symbol = model.checking ? "sparkle.magnifyingglass" : "eye.fill"
                help =
                    model.checking
                    ? "Tandem is checking whether the job in \(watching) finished"
                    : "Tandem is watching \(watching). Wakes Skydive anyway in \(clock)"
            } else {
                text = clock
                help = "Tandem wakes Skydive in \(clock)"
            }
        case .waking:
            tint = lume
            symbol = "sun.max.fill"
            help = "Tandem is waking Skydive"
        case .paused:
            tint = .systemRed
            symbol = "pause.fill"
            help = "Skydive is paused at its usage limit"
        case .failed:
            tint = .systemRed
            symbol = "exclamationmark.triangle.fill"
            help = "Tandem needs attention"
        }
        // Redraw only when something changed, so the menu bar isn't repainted every second.
        let key = "\(symbol ?? "")|\(text)|\(tint?.description ?? "")"
        button.toolTip = help
        button.setAccessibilityLabel(help)
        guard key != shown else { return }
        shown = key
        // The colour is drawn into the picture. The menu bar ignores a tint set on the button.
        button.image = .tandemMark(size: 18, beside: symbol, text: text, colour: tint)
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

    /// True when macOS launched Tandem as a login item, so it stays tucked in the menu bar.
    private static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
            event.eventID == kAEOpenApplication,
            let prop = event.paramDescriptor(forKeyword: keyAEPropData)
        else { return false }
        return prop.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Quitting Tandem while Skydive is closed would leave nothing to reopen it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.blocksQuit ? .terminateCancel : .terminateNow
    }

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp, let item else { return toggle() }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Show Tandem", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let quit = menu.addItem(
            withTitle: model.blocksQuit ? "Quit Tandem (Skydive is closed, wake it first)" : "Quit Tandem",
            action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.isEnabled = !model.blocksQuit
        // Attach the menu only for this click, so a plain click still toggles the panel.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func show() {
        guard let panel, !panel.isVisible else { return }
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
