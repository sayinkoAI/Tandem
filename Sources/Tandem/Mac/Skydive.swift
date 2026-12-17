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

    enum DeliveryResult {
        case confirmed(Delivery)
        case unconfirmed
    }

    // A launch while the desktop is locked can exit before the launcher appears.
    static var desktopUnavailable: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool == true
            || session[kCGSessionOnConsoleKey as String] as? Bool == false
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

    static func reopen(_ bundle: URL, note: (String) -> Void) async throws -> NSRunningApplication {
        guard SignedProcess.skydive.matches(bundle: bundle) else {
            throw TandemError("The saved Skydive app could not be verified.")
        }
        return try await WakeRetry.launch(note: note) {
            while desktopUnavailable { try await Task.sleep(for: .seconds(1)) }
            let copies = runningCopies()
            let app: NSRunningApplication
            if copies.isEmpty {
                app = try await open(bundle)
            } else {
                app = try selectRunning(copies)
            }
            // Launch Services can report success just before a startup exit.
            try await Task.sleep(for: .milliseconds(900))
            guard !app.isTerminated, SignedProcess.skydive.matches(pid: app.processIdentifier),
                app.bundleURL?.resolvingSymlinksInPath().path == bundle.resolvingSymlinksInPath().path
            else { throw TandemError("Skydive closed or changed during launch.") }
            return app
        }
    }

    /// Temporarily switches Skydive's launch input mode to Typing (`"text"`) before
    /// reopening a closed Skydive, then restores the previous preference when done.
    /// Launching in Voice mode opens a non-key overlay that ignores synthetic Return.
    struct TypingLaunch {
        nonisolated static let preferenceKey = "skydive.launcherInput"
        nonisolated static let typingValue = "text"
        nonisolated static let voiceValue = "voice"

        private let previous: String?
        private let read: () -> String?
        private let write: (String?) -> Void
        private var restored = false

        nonisolated var wasVoice: Bool { previous == Self.voiceValue }

        nonisolated static func prepare(
            read: @escaping () -> String?,
            write: @escaping (String?) -> Void
        ) -> TypingLaunch? {
            let current = read()
            guard current != typingValue else { return nil }
            write(typingValue)
            return TypingLaunch(previous: current, read: read, write: write)
        }

        nonisolated mutating func restore() {
            guard !restored else { return }
            restored = true
            // Only restore if Skydive or the user didn't change the mode in the meantime.
            guard read() == Self.typingValue else { return }
            write(previous)
        }
    }

    static func savedInputMode() -> String? {
        let appID = SignedProcess.skydive.rawValue as CFString
        let key = TypingLaunch.preferenceKey as CFString
        CFPreferencesAppSynchronize(appID)
        return CFPreferencesCopyAppValue(key, appID) as? String
    }

    /// Ensure a fresh Skydive launch opens in Typing mode ("Control computer"),
    /// restoring the user's previous preference (such as "voice") once delivery finishes.
    static func prepareTypingLaunch(note: (String) -> Void) -> TypingLaunch? {
        guard runningCopies().isEmpty else { return nil }
        let appID = SignedProcess.skydive.rawValue as CFString
        let key = TypingLaunch.preferenceKey as CFString
        let launch = TypingLaunch.prepare(
            read: {
                CFPreferencesAppSynchronize(appID)
                return CFPreferencesCopyAppValue(key, appID) as? String
            },
            write: { value in
                CFPreferencesSetAppValue(key, value as CFString?, appID)
                CFPreferencesAppSynchronize(appID)
            }
        )
        if launch != nil {
            note("Temporarily switched Skydive launch mode to Typing for delivery")
        }
        return launch
    }

    /// Paste the message into Skydive’s focused, empty composer and submit it. Every step
    /// is reported through `note` so a failed live run says where it stopped.
    static func deliver(
        _ message: String, to app: NSRunningApplication, mayContinue: Bool = false,
        beforePaste: () throws -> Void, evidence: (String) -> Void = { _ in }, note: (String) -> Void
    ) async throws
        -> DeliveryResult
    {
        let pid = app.processIdentifier
        // Continue can replace the launcher or switch it to "Talk or type".
        // Leave the paused launcher untouched until the owner permits Continue.
        var continued = false
        var attempts = 0
        var previousMode: String?
        var ready: AXUIElement?
        for _ in 0..<80 {
            guard !app.isTerminated else { throw TandemError("Skydive exited before the message was sent.") }
            if desktopUnavailable { throw TandemError("Mac locked before paste. Retry after unlocking.") }
            let roots = windows(pid: pid)
            let candidate = try findComposer(in: roots, rejectDraft: true, attribute: { attribute($0, $1) })
            if findUsagePause(in: roots, attribute: { attribute($0, $1) }) != nil {
                guard mayContinue else {
                    note("Usage pause before delivery. Waiting for manual Continue.")
                    throw WaitingForContinue()
                }
                if !continued, try continuePastUsagePause(pid: pid) {
                    continued = true
                    attempts = 0
                    previousMode = nil
                    note("Pressed Continue before focusing the composer")
                    try await Task.sleep(for: .milliseconds(800))
                    continue
                }
                try await Task.sleep(for: .milliseconds(250))
                continue
            }
            if let field = candidate {
                let mode = attribute(field, kAXPlaceholderValueAttribute) as? String
                if mode != previousMode {
                    attempts = 0
                    previousMode = mode
                    note(mode == "Talk or type" ? "Found the Talk or type editor" : "Found the Control computer editor")
                }
                if app.isActive, isFocused(field, pid: pid) {
                    ready = field
                    break
                } else {
                    if WakeRetry.shouldActivate(at: attempts), !app.isActive {
                        if attempts > 0 { note("Requesting Skydive focus again") }
                        if NSApp.isActive { NSApp.yieldActivation(to: app) }
                        _ = app.activate()
                    }
                    // A frontmost app can still have no key window. Target the
                    // launcher's own window before asking its editor for focus.
                    if attempts == 0 || attempts == 6, let window = element(attribute(field, kAXWindowAttribute)) {
                        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                        AXUIElementSetAttributeValue(
                            AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, window)
                    }
                    if attempts < 8 {
                        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                        AXUIElementSetAttributeValue(
                            AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute as CFString, field)
                    }
                    attempts += 1
                    if attempts == 6, mode == placeholder, app.isActive {
                        // Leaving the voice launcher collapses it and removes its text area.
                        // Only cycle activation for the keyboard-only launcher.
                        note("Reactivating Skydive to restore keyboard focus")
                        NSApp.activate()
                        try await Task.sleep(for: .milliseconds(250))
                        if NSApp.isActive {
                            NSApp.yieldActivation(to: app)
                            _ = app.activate()
                        }
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard let field = ready, !desktopUnavailable else {
            if desktopUnavailable { throw TandemError("Mac locked before paste. Retry after unlocking.") }
            if let _ = try composer(pid: pid, rejectDraft: true) {
                throw TandemError(
                    "Tandem found Skydive’s text box but it didn’t take keyboard focus. Switch Skydive to Typing mode (⌘D) or click inside it, then choose Retry wake."
                )
            }
            throw TandemError(
                "Skydive didn’t show an empty Typing-mode box. Nothing was pasted. Switch Skydive to Typing mode (⌘D), then choose Retry wake. \(describe(pid: pid))"
            )
        }
        note("Found the focused, empty composer")
        let expected = message.utf16.count
        func paste(into target: AXUIElement) async throws -> Int? {
            let board = NSPasteboard.general
            // Keep everything on the clipboard, not only text: a copied picture or file survives.
            let saved = (board.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            }
            board.clearContents()
            guard board.setString(message, forType: .string) else {
                throw TandemError("Couldn’t set the clipboard.")
            }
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
            return attribute(target, kAXNumberOfCharactersAttribute) as? Int
        }
        func readyToPaste() throws -> Bool {
            guard let empty = try composer(pid: pid, rejectDraft: true), CFEqual(empty, field) else { return false }
            guard !app.isTerminated, app.isActive, !desktopUnavailable, SignedProcess.skydive.matches(pid: pid)
            else { return false }
            return isFocused(field, pid: pid)
        }
        guard try readyToPaste() else { throw TandemError("The Skydive editor changed. Nothing was pasted.") }
        try beforePaste()
        // Saving the recovery record can take time. Recheck before writing anything.
        guard (try? readyToPaste()) == true else { return .unconfirmed }
        let pasted = try await paste(into: field)
        guard pasted == expected else {
            throw TandemError(
                "The paste didn’t land as expected (composer shows \(pasted.map(String.init) ?? "an unknown number of") characters, expected \(expected)). Nothing was sent."
            )
        }
        note("Pasted the message")
        // Pasted but not yet sent: the state to tell apart from "sent and working".
        evidence("Before Return. " + snapshot(pid: pid))

        // Re-read the live launcher after the paste. A new window, focus
        // change or usage prompt must never redirect the submit keystroke.
        // A transient app switch during paste is recoverable only while
        // the same field and draft are still present. Never paste again.
        for poll in 0..<12 {
            if app.isActive && isFocused(field, pid: pid) { break }
            let live = windows(pid: pid)
            guard !desktopUnavailable, !app.isTerminated,
                let draft = try? findComposer(in: live, characters: expected, attribute: { attribute($0, $1) }),
                CFEqual(draft, field), findUsagePause(in: live, attribute: { attribute($0, $1) }) == nil
            else { return .unconfirmed }
            if WakeRetry.shouldActivate(at: poll) {
                note("Restoring composer focus after paste")
                _ = app.activate()
                AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        let roots = windows(pid: pid)
        guard !desktopUnavailable, !app.isTerminated, app.isActive,
            let current = try? findComposer(in: roots, characters: expected, attribute: { attribute($0, $1) }),
            CFEqual(current, field),
            findUsagePause(in: roots, attribute: { attribute($0, $1) }) == nil
        else {
            note("Skydive changed after paste. Skipped Return.")
            return .unconfirmed
        }
        guard isFocused(current, pid: pid) else {
            note("The draft is in Skydive, but its editor has no keyboard focus. Skipped Return.")
            throw TandemError(
                "Skydive is open. Tandem filled the box but didn’t send the note. Check the draft before pressing Return."
            )
        }
        guard !desktopUnavailable, app.isActive, !app.isTerminated, SignedProcess.skydive.matches(pid: pid)
        else { return .unconfirmed }
        let delivery: Delivery
        if offersConfirm(current), AXUIElementPerformAction(current, kAXConfirmAction as CFString) == .success {
            delivery = .fieldReturn
        } else {
            delivery = .returnKey
            for event in try keyEvents(CGKeyCode(kVK_Return), flags: []) { event.postToPid(pid) }
        }
        // Skydive sometimes restores the draft while connecting. Don't
        // submit twice, and don't count a momentary clear as success.
        var confirmation = ClearConfirmation()
        for _ in 0..<16 {
            try await Task.sleep(for: .milliseconds(250))
            // A Working indicator is normal *after* Return. Still require the same empty field.
            let live = try? composer(pid: pid, requireIdle: false)
            if confirmation.observe(sameEditorEmpty: live.map { CFEqual($0, current) } == true) {
                note("Composer cleared after sending")
                return .confirmed(delivery)
            }
        }
        note("Couldn’t verify that the composer cleared after Return")
        return .unconfirmed
    }

    struct ClearConfirmation {
        private var consecutive = 0

        mutating func observe(sameEditorEmpty: Bool) -> Bool {
            consecutive = sameEditorEmpty ? consecutive + 1 : 0
            return consecutive >= 5
        }
    }

    struct WaitingForContinue: Error {}
    struct AlreadyWorking: Error {}

    struct ExistingDraft: LocalizedError, Equatable {
        let count: Int
        var errorDescription: String? {
            let length = count == 1 ? "1 character" : "\(count) characters"
            return "Skydive’s box already contains \(length). Nothing was pasted. Save or clear the draft, then choose Retry wake."
        }
    }

    /// Explain a recovered wake without sending input or reading the draft.
    static func existingDraft() -> ExistingDraft? {
        guard !desktopUnavailable, AXIsProcessTrusted(), let app = try? running() else { return nil }
        do {
            _ = try findComposer(in: windows(pid: app.processIdentifier), rejectDraft: true) { attribute($0, $1) }
        } catch let draft as ExistingDraft { return draft }
        catch { return nil }
        return nil
    }

    /// The unique enabled Skydive field with the expected character count. A sheet,
    /// a modal window or a second candidate is an error, not a guess.
    nonisolated static func findComposer<Node>(
        in roots: [Node], characters: Int = 0, requireIdle: Bool = true, rejectDraft: Bool = false,
        attribute: (Node, String) -> Any?
    ) throws -> Node?
    {
        var remaining = roots
        var match: Node?
        var budget = 4000
        while let node = remaining.popLast(), budget > 0 {
            budget -= 1
            let role = attribute(node, kAXRoleAttribute) as? String
            let subrole = attribute(node, kAXSubroleAttribute) as? String
            // The voice launcher can already be acting on the visible note after Continue.
            // An empty "Talk or type" field alone is not permission to interrupt it.
            if requireIdle, role == kAXUnknownRole || role == kAXProgressIndicatorRole,
                attribute(node, kAXDescriptionAttribute) as? String == "Working"
            {
                throw AlreadyWorking()
            }
            // Floating panels report a dialog subrole, so only a sheet or a modal window counts.
            if role == kAXSheetRole
                || (role == kAXWindowRole && attribute(node, kAXModalAttribute) as? Bool == true)
            {
                throw TandemError("Skydive is showing a dialog, so no message was sent.")
            }
            if role == kAXTextFieldRole || role == kAXTextAreaRole {
                let hint = attribute(node, kAXPlaceholderValueAttribute) as? String
                guard hint == placeholder || isLauncherEditor(node, attribute: attribute),
                    subrole != kAXSecureTextFieldSubrole,
                    // Skydive’s composer reports no enabled state at all, so only an explicit “disabled” rules it out.
                    attribute(node, kAXEnabledAttribute) as? Bool != false
                else { continue }
                guard match == nil else {
                    throw TandemError("Skydive shows more than one matching composer, so no message was sent.")
                }
                match = node
            } else if let children = attribute(node, kAXChildrenAttribute) as? [Node] {
                remaining.append(contentsOf: children)
            }
        }
        guard remaining.isEmpty else { throw TandemError("Couldn’t inspect all of Skydive’s controls.") }
        // Count all eligible editors before checking for the expected draft.
        // A second editor may still contain text during a mode change.
        guard let match, let count = attribute(match, kAXNumberOfCharactersAttribute) as? Int else { return nil }
        if rejectDraft, count > 0 { throw ExistingDraft(count: count) }
        return count == characters ? match : nil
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

    /// The "Speak to Skydive" button shown beside the Typing-mode composer. Returns nil
    /// if Voice is already active (microphone mute/unmute controls are present).
    nonisolated static func findSpeakButton<Node>(in roots: [Node], attribute: (Node, String) -> Any?) -> Node? {
        var remaining = roots
        var budget = 4000
        var button: Node?
        while let node = remaining.popLast(), budget > 0 {
            budget -= 1
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXButtonRole {
                let desc = attribute(node, kAXDescriptionAttribute) as? String
                if desc == "Mute microphone" || desc == "Unmute microphone" { return nil }
                if desc == "Speak to Skydive", attribute(node, kAXEnabledAttribute) as? Bool != false {
                    guard button == nil else { return nil }
                    button = node
                }
            } else if let children = attribute(node, kAXChildrenAttribute) as? [Node] {
                remaining.append(contentsOf: children)
            }
        }
        return remaining.isEmpty ? button : nil
    }

    /// The enabled "Start Voice" item in Skydive's menu bar, used if the launcher button isn't shown.
    nonisolated static func findStartVoiceMenuItem<Node>(in menuBar: Node, attribute: (Node, String) -> Any?) -> Node? {
        var remaining = [menuBar]
        var budget = 500
        while let node = remaining.popLast(), budget > 0 {
            budget -= 1
            if attribute(node, kAXRoleAttribute) as? String == kAXMenuItemRole,
                attribute(node, kAXTitleAttribute) as? String == "Start Voice",
                attribute(node, kAXEnabledAttribute) as? Bool == true
            {
                return node
            }
            if let children = attribute(node, kAXChildrenAttribute) as? [Node] {
                remaining.append(contentsOf: children)
            }
        }
        return nil
    }

    /// Switch an already-open Skydive into Voice mode after the wake note has been sent.
    static func startVoice(pid: pid_t) -> Bool {
        if let button = findSpeakButton(in: windows(pid: pid), attribute: { attribute($0, $1) }),
            AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        {
            return true
        }
        if let menuBar = element(attribute(AXUIElementCreateApplication(pid), kAXMenuBarAttribute)),
            let item = findStartVoiceMenuItem(in: menuBar, attribute: { attribute($0, $1) }),
            AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
        {
            return true
        }
        return false
    }

    private static func composer(pid: pid_t, requireIdle: Bool = true, rejectDraft: Bool = false) throws -> AXUIElement? {
        let roots = windows(pid: pid)
        if requireIdle, findUsagePause(in: roots, attribute: { attribute($0, $1) }) != nil { return nil }
        return try findComposer(in: roots, requireIdle: requireIdle, rejectDraft: rejectDraft) { attribute($0, $1) }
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
            if let size = attribute(node, kAXSizeAttribute) {
                var box = CGSize.zero
                AXValueGetValue(size as! AXValue, .cgSize, &box)
                parts.append("Size=\(Int(box.width))x\(Int(box.height))")
            }
            var settable: DarwinBoolean = false
            if AXUIElementIsAttributeSettable(node, kAXValueAttribute as CFString, &settable) == .success {
                parts.append("ValueSettable=\(settable.boolValue)")
            }
            var actions: CFArray?
            if AXUIElementCopyActionNames(node, &actions) == .success, let names = actions as? [String],
                !names.isEmpty
            {
                parts.append("Actions=\(names.map { $0.dropFirst(2) }.joined(separator: ","))")
            }
            lines.append(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
            for child in attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
        }
        let roots = windows(pid: pid)
        for root in roots { walk(root, 0) }
        return "Skydive snapshot, \(roots.count) window(s), \(lines.count) element(s):\n"
            + lines.joined(separator: "\n")
    }

    private nonisolated static func isLauncherEditor<Node>(
        _ field: Node, attribute: (Node, String) -> Any?
    ) -> Bool {
        let hint = attribute(field, kAXPlaceholderValueAttribute) as? String
        return (hint == placeholder || hint == "Talk or type")
            && attribute(field, kAXRoleAttribute) as? String == kAXTextAreaRole
            && attribute(field, kAXDescriptionAttribute) as? String == "Instructions"
    }

    private static func isFocused(_ field: AXUIElement, pid: pid_t) -> Bool {
        guard
            let focused = element(
                attribute(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute))
        else { return (attribute(field, kAXFocusedAttribute) as? Bool) == true }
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
