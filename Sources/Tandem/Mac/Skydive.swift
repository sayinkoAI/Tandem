import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Quit, reopen and message the signed Skydive app. Reads Accessibility metadata
/// only: roles, placeholders and character counts, never text values or titles.
@MainActor
enum Skydive {
    nonisolated static let placeholder = "Control computer"

    enum Delivery: String {
        case fieldReturn = "the field’s Return action"
        case returnKey = "a Return key sent to Skydive"
    }

    /// How the note was sent, and whether the composer emptied afterwards. An
    /// emptied composer is the only sign Tandem has that Skydive took the note.
    struct Sent {
        let how: Delivery
        let cleared: Bool
    }

    static var canSendKeys: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

    static func promptForAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        if let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(pane)
        }
    }

    static var isRunning: Bool {
        !runningCopies().isEmpty
    }

    private static func runningCopies() -> [NSRunningApplication] {
        let identity = SignedProcess.skydive
        return NSRunningApplication.runningApplications(withBundleIdentifier: identity.rawValue).filter {
            !$0.isTerminated && identity.matches(pid: $0.processIdentifier)
        }
    }

    nonisolated static func selectRunning<T>(_ matches: [T]) throws -> T {
        guard !matches.isEmpty else {
            throw TandemError("Skydive isn’t open. Open it, then try again.")
        }
        guard matches.count == 1, let app = matches.first else {
            throw TandemError("More than one copy of Skydive is running. Quit the extra copy, then try again.")
        }
        return app
    }

    static func running() throws -> NSRunningApplication {
        try selectRunning(runningCopies())
    }

    /// A normal Quit request, never a force quit. Returns the bundle to reopen.
    static func quit(_ app: NSRunningApplication, accepted: (URL) -> Void = { _ in }) async throws -> URL {
        guard let url = app.bundleURL?.resolvingSymlinksInPath(), SignedProcess.skydive.matches(bundle: url) else {
            throw TandemError("Couldn’t verify the installed Skydive app. Nothing was quit.")
        }
        guard app.terminate() else { throw TandemError("Skydive declined to quit.") }
        accepted(url)
        for _ in 0..<150 {
            if app.isTerminated { return url }
            try await Task.sleep(for: .milliseconds(100))
        }
        if app.isTerminated { return url }
        throw TandemError("Skydive was asked to quit but is still open after 15 seconds.")
    }

    /// Start Skydive without sending anything. `note` records each step for the log.
    static func launch(note: (String) -> Void) async throws {
        let active = runningCopies()
        if active.count > 1 {
            _ = try selectRunning(active)
        }
        if let app = active.first {
            // Bring the running copy forward best-effort and never start a second copy.
            _ = app.activate()
            return
        }
        let workspace = NSWorkspace.shared
        // Skydive runs from its own copy in the home folder. The copy inside ChatGPT is
        // the installer's, so it is tried last.
        let home = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/skydive/Skydive.app")
        let installed = workspace.urlForApplication(withBundleIdentifier: SignedProcess.skydive.rawValue)
        let embedded = workspace.urlForApplication(withBundleIdentifier: SignedProcess.chatGPT.rawValue)?
            .appendingPathComponent("Contents/Resources/Skydive.app")
        var tried: Set<String> = []
        var problem = "Couldn’t find a verified Skydive app. Check your ChatGPT installation."
        for url in [home, installed, embedded].compactMap({ $0?.resolvingSymlinksInPath() }) {
            guard tried.insert(url.path).inserted, FileManager.default.fileExists(atPath: url.path) else {
                continue
            }
            guard SignedProcess.skydive.matches(bundle: url) else {
                note("Skipped an unverified Skydive at \(url.path)")
                continue
            }
            do {
                let app = try await open(url)
                // Opening isn't enough: make sure it is still there a moment later.
                try await Task.sleep(for: .seconds(2))
                if !app.isTerminated {
                    note("Started Skydive from \(url.path)")
                    return
                }
                problem = "Skydive started and then closed again straight away."
                note("Skydive from \(url.path) closed again straight away")
            } catch let error as CancellationError {
                throw error
            } catch {
                problem = error.localizedDescription
                note("Couldn’t start Skydive from \(url.path): \(problem)")
            }
        }
        throw TandemError(problem)
    }

    static func open(_ url: URL) async throws -> NSRunningApplication {
        guard SignedProcess.skydive.matches(bundle: url) else {
            throw TandemError("The Skydive app changed while asleep. It was not reopened.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.promptsUserIfNeeded = false
        configuration.activates = true
        configuration.addsToRecentItems = false
        let pid: pid_t = try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
                if let app {
                    continuation.resume(returning: app.processIdentifier)
                } else {
                    continuation.resume(
                        throwing: TandemError(error?.localizedDescription ?? "Skydive did not reopen."))
                }
            }
        }
        guard let app = NSRunningApplication(processIdentifier: pid), SignedProcess.skydive.matches(pid: pid) else {
            throw TandemError("Couldn’t verify the reopened Skydive app. No message was sent.")
        }
        return app
    }

    /// Paste the message into Skydive’s empty composer and submit it. Every step
    /// is reported through `note` so a failed live run says where it stopped.
    static func deliver(_ message: String, to app: NSRunningApplication, note: (String) -> Void) async throws
        -> Sent
    {
        let pid = app.processIdentifier
        var field: AXUIElement?
        var problem: String?
        for _ in 0..<80 {
            guard !app.isTerminated else { throw TandemError("Skydive exited before the message was sent.") }
            do {
                field = try composer(pid: pid)
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            if field != nil { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard let field else {
            throw TandemError(
                "\(problem ?? "No empty “\(placeholder)” field appeared within 20 seconds.") \(describe(pid: pid))")
        }
        note("Found the empty composer")

        app.activate()
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        try await Task.sleep(for: .milliseconds(300))
        guard isFocused(field, pid: pid) else {
            throw TandemError("Couldn’t put the cursor in Skydive’s composer. No message was pasted.")
        }

        let board = NSPasteboard.general
        // Keep everything on the clipboard, not only text: a copied picture or file survives.
        let saved = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        board.clearContents()
        guard board.setString(message, forType: .string) else { throw TandemError("Couldn’t set the clipboard.") }
        let revision = board.changeCount
        for event in try keyEvents(CGKeyCode(kVK_ANSI_V), flags: .maskCommand) { event.postToPid(pid) }
        try await Task.sleep(for: .milliseconds(500))
        if board.changeCount == revision {
            board.clearContents()
            board.writeObjects(
                saved.map { parts in
                    let item = NSPasteboardItem()
                    for (type, data) in parts { item.setData(data, forType: type) }
                    return item
                })
        }

        let expected = message.utf16.count
        let pasted = attribute(field, kAXNumberOfCharactersAttribute) as? Int
        guard pasted == expected, isFocused(field, pid: pid) else {
            throw TandemError(
                "The paste didn’t land as expected (composer shows \(pasted.map(String.init) ?? "an unknown number of") characters, expected \(expected)). Nothing was sent."
            )
        }
        note("Pasted the message")

        let delivery: Delivery
        if offersConfirm(field), AXUIElementPerformAction(field, kAXConfirmAction as CFString) == .success {
            delivery = .fieldReturn
        } else {
            for event in try keyEvents(CGKeyCode(kVK_Return), flags: []) { event.postToPid(pid) }
            delivery = .returnKey
        }
        try await Task.sleep(for: .milliseconds(700))
        let remaining = attribute(field, kAXNumberOfCharactersAttribute) as? Int
        if remaining == 0 {
            note("Composer cleared after sending")
        } else {
            note(
                "Composer shows \(remaining.map(String.init) ?? "an unknown number of") characters after Return, so it may not have sent"
            )
        }
        return Sent(how: delivery, cleared: remaining == 0)
    }

    /// The one enabled, empty text field showing Skydive’s placeholder. A sheet,
    /// a modal window or a second candidate is an error, not a guess.
    nonisolated static func findComposer<Node>(in roots: [Node], attribute: (Node, String) -> Any?) throws
        -> Node?
    {
        var remaining = roots
        var match: Node?
        var budget = 4000
        while let node = remaining.popLast(), budget > 0 {
            budget -= 1
            let role = attribute(node, kAXRoleAttribute) as? String
            let subrole = attribute(node, kAXSubroleAttribute) as? String
            // Floating panels report a dialog subrole, so only a sheet or a modal window counts.
            if role == kAXSheetRole
                || (role == kAXWindowRole && attribute(node, kAXModalAttribute) as? Bool == true)
            {
                throw TandemError("Skydive is showing a dialog, so no message was sent.")
            }
            if role == kAXTextFieldRole || role == kAXTextAreaRole {
                guard attribute(node, kAXPlaceholderValueAttribute) as? String == placeholder,
                    subrole != kAXSecureTextFieldSubrole,
                    // Skydive’s composer reports no enabled state at all, so only an explicit “disabled” rules it out.
                    attribute(node, kAXEnabledAttribute) as? Bool != false,
                    attribute(node, kAXNumberOfCharactersAttribute) as? Int == 0
                else { continue }
                guard match == nil else {
                    throw TandemError("Skydive shows more than one empty composer, so no message was sent.")
                }
                match = node
            } else if let children = attribute(node, kAXChildrenAttribute) as? [Node] {
                remaining.append(contentsOf: children)
            }
        }
        return match
    }

    /// The Continue button of Skydive’s usage-pause banner: a “Usage” label and a
    /// “Continue” button side by side, as seen in live runs on 15 December 2026.
    nonisolated static func findUsagePause<Node>(in roots: [Node], attribute: (Node, String) -> Any?) -> Node? {
        var remaining = roots
        var budget = 4000
        while let node = remaining.popLast(), budget > 0 {
            budget -= 1
            guard let children = attribute(node, kAXChildrenAttribute) as? [Node] else { continue }
            let labelled = children.contains {
                attribute($0, kAXRoleAttribute) as? String == kAXStaticTextRole
                    && attribute($0, kAXDescriptionAttribute) as? String == "Usage"
            }
            let button = children.first {
                attribute($0, kAXRoleAttribute) as? String == kAXButtonRole
                    && attribute($0, kAXDescriptionAttribute) as? String == "Continue"
                    && attribute($0, kAXEnabledAttribute) as? Bool != false
            }
            if labelled, let button { return button }
            remaining.append(contentsOf: children)
        }
        return nil
    }

    static func isPausedForUsage(pid: pid_t) -> Bool {
        findUsagePause(in: windows(pid: pid)) { attribute($0, $1) } != nil
    }

    /// Press Continue on the usage-pause banner. Returns false when there is no banner.
    static func continuePastUsagePause(pid: pid_t) throws -> Bool {
        guard let button = findUsagePause(in: windows(pid: pid), attribute: { attribute($0, $1) }) else {
            return false
        }
        guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw TandemError("Skydive’s Continue button didn’t respond. Press it yourself.")
        }
        return true
    }

    private static func composer(pid: pid_t) throws -> AXUIElement? {
        try findComposer(in: windows(pid: pid)) { attribute($0, $1) }
    }

    private static func windows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        // Web-based apps only build their Accessibility tree once a client asks for it.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        var windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        // A floating panel can hold focus without being listed as a window.
        if let focused = element(attribute(app, kAXFocusedWindowAttribute)),
            !windows.contains(where: { CFEqual($0, focused) })
        {
            windows.append(focused)
        }
        return windows
    }

    /// What Skydive exposed, for diagnosing a run where no composer was found.
    private static func describe(pid: pid_t) -> String {
        let roots = windows(pid: pid)
        var remaining = roots
        var fields: [String] = []
        var budget = 4000
        while let node = remaining.popLast(), budget > 0 {
            budget -= 1
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXTextFieldRole || role == kAXTextAreaRole {
                let placeholder = attribute(node, kAXPlaceholderValueAttribute) as? String ?? "none"
                let count = (attribute(node, kAXNumberOfCharactersAttribute) as? Int).map(String.init) ?? "?"
                fields.append("placeholder “\(placeholder.prefix(40))”, \(count) characters")
            } else if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                remaining.append(contentsOf: children)
            }
        }
        let list = fields.isEmpty ? "no text fields" : fields.prefix(6).joined(separator: "; ")
        return "Skydive exposed \(roots.count) window(s) and \(list)."
    }

    /// The structure Skydive exposes: roles, identifiers, placeholders and counts.
    /// Never text values. Window and control labels are cut to 40 characters.
    static func snapshot(pid: pid_t) -> String {
        var lines: [String] = []
        func walk(_ node: AXUIElement, _ depth: Int) {
            guard lines.count < 500, depth < 30 else { return }
            var parts: [String] = []
            for name in [
                kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute, kAXPlaceholderValueAttribute,
                kAXTitleAttribute, kAXDescriptionAttribute, kAXModalAttribute, kAXNumberOfCharactersAttribute,
                kAXEnabledAttribute, kAXFocusedAttribute,
            ] {
                guard let value = attribute(node, name) else { continue }
                let text = String(describing: value).prefix(40)
                if !text.isEmpty { parts.append("\(name.dropFirst(2))=\(text)") }
            }
            if offersConfirm(node) { parts.append("Confirm") }
            lines.append(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
        }
        let roots = windows(pid: pid)
        for root in roots { walk(root, 0) }
        return "Skydive snapshot, \(roots.count) window(s), \(lines.count) element(s):\n"
            + lines.joined(separator: "\n")
    }

    private static func isFocused(_ field: AXUIElement, pid: pid_t) -> Bool {
        guard
            let focused = element(
                attribute(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute))
        else { return false }
        return CFEqual(focused, field)
    }

    private static func offersConfirm(_ field: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(field, &names) == .success else { return false }
        return (names as? [String])?.contains(kAXConfirmAction) == true
    }

    private static func attribute(_ object: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(object, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func keyEvents(_ key: CGKeyCode, flags: CGEventFlags) throws -> [CGEvent] {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
        else { throw TandemError("Couldn’t create the key event.") }
        down.flags = flags
        up.flags = flags
        return [down, up]
    }
}
