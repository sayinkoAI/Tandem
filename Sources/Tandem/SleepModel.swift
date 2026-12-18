import AVFoundation
import AppKit
import CoreGraphics
import Foundation
import LocalAuthentication
import Observation
import ServiceManagement

/// Forwards AVSpeechSynthesizer completion back to the main actor.
private final class SpeechDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    let onEnd: @MainActor @Sendable (ObjectIdentifier) -> Void

    init(onEnd: @escaping @MainActor @Sendable (ObjectIdentifier) -> Void) {
        self.onEnd = onEnd
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in onEnd(id) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in onEnd(id) }
    }
}

/// The sleep flow: quit Skydive, wait for the trigger, reopen it, send the message.
@MainActor
@Observable
final class SleepModel {
    enum Stage: Equatable {
        case idle
        /// Sleep was pressed and Tandem is checking it can see the window. Busy from
        /// the first instant, so a second press can’t start a second sleep.
        case preparing
        case quitting
        /// `watching` names the app whose window is being watched, when there is one.
        case asleep(until: Date, watching: String?)
        case waking
        case finished(String)
        /// The usage banner can appear before or after submission.
        case paused
        /// Skydive started working before we could paste. The note is still available.
        case notePending
        case failed(String)
    }

    /// What mode Skydive should end up in after Tandem delivers a wake note.
    /// Tandem always launches in Typing mode to deliver the note reliably first.
    enum WakeMode: String, CaseIterable, Identifiable {
        case text
        case voice
        case match

        var id: String { rawValue }

        var label: String {
            switch self {
            case .text: "Text"
            case .voice: "Voice"
            case .match: "Match Skydive"
            }
        }

        nonisolated func startsVoice(wasVoice: Bool) -> Bool {
            switch self {
            case .text: false
            case .voice: true
            case .match: wasVoice
            }
        }
    }

    /// When the optional AI finish check asks the decision model.
    enum CheckSchedule: String, CaseIterable, Identifiable {
        case whenStill
        case periodic

        var id: String { rawValue }

        var label: String {
            switch self {
            case .whenStill: "When still"
            case .periodic: "Check periodically"
            }
        }

        nonisolated func pollInterval(seconds: Int) -> TimeInterval? {
            switch self {
            case .whenStill: nil
            case .periodic: TimeInterval(Trigger.validPollSeconds(seconds))
            }
        }
    }

    static let logFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Tandem.log")

    static let skydiveInstructions =
        "If you expect to wait >30s with nothing else to do, open Tandem (menu bar parachute icon), set a wake + note to yourself, and pause. Never open Settings. Hide Tandem (−) when not using it."

    private let defaults: UserDefaults
    var stage: Stage = .idle
    var trigger = Trigger.timer(minutes: 1) {
        didSet {
            if trigger != oldValue {
                criterion = ""
                checkSchedule = .whenStill
            }
        }
    }
    /// Minutes before giving up on a trigger that might never happen.
    var limit = 30
    /// Seconds of stillness before waking or asking the optional finish check.
    private(set) var stillSeconds: Int
    /// Editable text for typing an exact stillness duration without clamping mid-keystroke.
    var stillSecondsDraft: String
    /// Seconds between periodic AI finish checks.
    private(set) var pollSeconds: Int
    /// Editable text for typing an exact periodic check interval without clamping mid-keystroke.
    var pollSecondsDraft: String

    private static func draft(forSeconds seconds: Int, presets: [Int]) -> String {
        presets.contains(seconds) ? "" : String(seconds)
    }

    func setStillSeconds(_ seconds: Int) {
        guard !busy else { return }
        stillSeconds = Trigger.validStillSeconds(seconds)
        stillSecondsDraft = Self.draft(forSeconds: stillSeconds, presets: Trigger.stillPresets)
        defaults.set(stillSeconds, forKey: "stillSeconds")
    }

    func commitStillSecondsDraft() {
        let trimmed = stillSecondsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            setStillSeconds(parsed)
        } else {
            stillSecondsDraft = Self.draft(forSeconds: stillSeconds, presets: Trigger.stillPresets)
        }
    }

    func setPollSeconds(_ seconds: Int) {
        guard !busy else { return }
        pollSeconds = Trigger.validPollSeconds(seconds)
        pollSecondsDraft = Self.draft(forSeconds: pollSeconds, presets: Trigger.pollPresets)
        defaults.set(pollSeconds, forKey: "pollSeconds")
    }

    func commitPollSecondsDraft() {
        let trimmed = pollSecondsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            setPollSeconds(parsed)
        } else {
            pollSecondsDraft = Self.draft(forSeconds: pollSeconds, presets: Trigger.pollPresets)
        }
    }

    func selectCheckSchedule(_ schedule: CheckSchedule) {
        guard schedule != checkSchedule else { return }
        if checkSchedule == .periodic {
            commitPollSecondsDraft()
        } else {
            commitStillSecondsDraft()
        }
        checkSchedule = schedule
    }

    /// What "finished" looks like, in the agent’s words. Empty means no finish check.
    var criterion = ""
    /// Whether the AI finish check waits for stillness (default) or polls every 30 seconds.
    var checkSchedule: CheckSchedule = .whenStill
    /// True while asleep in periodic-check mode (for the panel's status line).
    var periodicChecking = false
    enum Tool { case home, speech, close }
    var tool: Tool = .home
    var toolStatus = ""
    var controllingSkydive = false
    var authenticating = false
    weak var panel: NSPanel?
    private var unlockedAt: Date?
    var pickingApps = false
    private var authContext: LAContext?
    var speechText = ""
    var speaking = false
    private let speaker = AVSpeechSynthesizer()
    private var speechDelegate: SpeechDelegate?
    private var activeUtteranceID: ObjectIdentifier?

    /// First-run onboarding stays visible until the owner finishes it.
    var setupDone: Bool {
        didSet { defaults.set(setupDone, forKey: "setupDone") }
    }
    var showsSetup = false
    var inSetup: Bool { !setupDone || showsSetup }
    var copiedInstructions = false

    func copyInstructions() {
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(Self.skydiveInstructions, forType: .string) {
            copiedInstructions = true
        }
    }

    func openSetup() {
        lockSettings()
        copiedInstructions = false
        showsSetup = true
    }

    func finishSetup() {
        guard hasAccess else { return }
        setupDone = true
        showsSetup = false
        copiedInstructions = false
    }

    var toolsAvailable: Bool {
        !busy && !canRetryWake && !needsDraftReview && !controllingSkydive && !authenticating && !showsSettings
    }

    func handlePanelResignKey() {
        guard !pickingApps, !authenticating else { return }
        // The keyboard changes hands as the Touch ID prompt closes. That is not the owner leaving.
        if let unlockedAt, Date().timeIntervalSince(unlockedAt) < 1.5 { return }
        lockSettings()
    }

    func lockSettings() {
        let wasOpen = showsSettings
        authContext?.invalidate()
        authContext = nil
        authenticating = false
        showsSettings = false
        keyDraft = ""
        keyStatus = ""
        if wasOpen { Task { await refresh() } }
    }

    func unlockSettings() async {
        guard toolsAvailable else { return }
        let context = LAContext()
        authContext = context
        authenticating = true
        toolStatus = ""
        defer {
            if authContext === context {
                authContext = nil
                authenticating = false
            }
        }
        do {
            let granted = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                // macOS puts "Tandem is trying to" in front of this.
                localizedReason: "unlock Tandem settings so only you (not Skydive) can change them")
            guard authContext === context, granted else { return }
            // The Touch ID prompt takes activation. Take it back so scrolling and menus
            // inside Settings stay active, while switching to another app still locks Settings.
            unlockedAt = Date()
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
            refreshLoginItem()
            refreshNotifyStatus()
            refreshVoices()
            showsSettings = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.showsSettings, !self.pickingApps else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.panel?.makeKeyAndOrderFront(nil)
            }
        } catch {
            if authContext === context { toolStatus = "Settings locked. " + error.localizedDescription }
        }
    }

    private static let closedNote = "Skydive closed. No wake scheduled."
    private static let cancelledNote = "Wait cancelled. Skydive is still closed."

    func controlSkydive(open: Bool) async {
        guard toolsAvailable, open || tool == .close else { return }
        controllingSkydive = true
        toolStatus = open ? "Opening Skydive…" : "Closing Skydive…"
        defer { controllingSkydive = false }
        do {
            if open {
                try await Skydive.launch { note($0) }
                skydiveOpen = true
                // The status row says it is open. A second line saying so could go stale.
                toolStatus = ""
            } else {
                _ = try await Skydive.quit(Skydive.running())
                skydiveOpen = false
                toolStatus = Self.closedNote
            }
            stage = .idle
            tool = .home
        } catch {
            toolStatus = error.localizedDescription
        }
    }

    func toggleSpeech() {
        if speaking {
            activeUtteranceID = nil
            speaking = false
            speaker.stopSpeaking(at: .immediate)
            return
        }
        let text = speechText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, toolsAvailable else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        activeUtteranceID = ObjectIdentifier(utterance)
        speaking = true
        speaker.speak(utterance)
    }

    /// The voice the owner picked in Settings. Empty means the best one installed.
    var voiceID: String {
        didSet { defaults.set(voiceID, forKey: "speechVoice") }
    }

    /// Voices for the Mac's language that other apps may use, most natural first.
    /// Siri voices are not among them: macOS keeps those to itself.
    static var voices: [AVSpeechSynthesisVoice] {
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        let all = AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
        let exact = all.filter { $0.language == language }
        let near = all.filter { $0.language.prefix(2) == language.prefix(2) }
        return (exact.isEmpty ? near : exact).sorted {
            ($1.quality.rawValue, $0.name) < ($0.quality.rawValue, $1.name)
        }
    }

    static func label(for voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: "\(voice.name) (Premium)"
        case .enhanced: "\(voice.name) (Enhanced)"
        default: voice.name
        }
    }

    /// Cached voice list so Settings doesn't query speechsynthesisd on every SwiftUI render.
    private(set) var availableVoices: [AVSpeechSynthesisVoice] = []

    func refreshVoices() {
        availableVoices = Self.voices
    }

    /// The picked voice if it is still installed, or else the most natural one. With
    /// nothing better installed, that is the system's own default.
    var voice: AVSpeechSynthesisVoice? {
        let list = availableVoices.isEmpty ? Self.voices : availableVoices
        if !voiceID.isEmpty, let picked = list.first(where: { $0.identifier == voiceID }) { return picked }
        if !voiceID.isEmpty, let picked = AVSpeechSynthesisVoice(identifier: voiceID) { return picked }
        let best = list.first
        return best?.quality == .default ? AVSpeechSynthesisVoice(language: nil) : best
    }

    /// Let the owner hear the voice from Settings.
    func previewVoice() {
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "This is how Tandem sounds.")
        utterance.voice = voice
        speaker.speak(utterance)
    }

    var showsSettings = false
    var showsOptions = false
    var choosingWindow = false
    var windowMode: Bool { choosingWindow || trigger.needsLimit }
    var skydiveOpen = Skydive.isRunning
    /// Periodic AI checks have no stillness fallback, so a condition is required before pausing.
    var needsCriterion: Bool {
        trigger.needsLimit && checkReady && checkSchedule == .periodic
            && criterion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var canSleep: Bool {
        !inSetup && toolsAvailable && tool == .home && skydiveOpen && hasAccess && !choosingWindow
            && (!trigger.needsLimit || (hasScreenAccess && !chosenMissing))
            && !needsCriterion
    }

    func selectTimer(_ timer: Trigger) {
        choosingWindow = false
        chosenMissing = false
        trigger = timer
    }

    func selectWindow(_ window: WindowRef) {
        choosingWindow = false
        chosenMissing = false
        trigger = .window(window)
    }

    /// The address of the decision service, such as https://example.com/v1/decisions.
    var endpoint: String {
        didSet {
            guard endpoint != oldValue else { return }
            defaults.set(endpoint, forKey: "judgeEndpoint")
            // A key is saved for one service. Only query Keychain when the origin actually changes.
            let oldOrigin = (try? Judge.endpoint(from: oldValue)).map(Judge.origin)
            if origin != oldOrigin { loadKeyState() }
        }
    }
    /// The model to ask. Editable because each service names its models its own way.
    var modelName: String {
        didSet { defaults.set(modelName, forKey: "judgeModel") }
    }
    var hasKey = false
    /// The finish check can be switched off without losing the saved key.
    var checkEnabled: Bool {
        didSet {
            defaults.set(checkEnabled, forKey: "judgeEnabled")
            if !checkEnabled { checkSchedule = .whenStill }
        }
    }
    /// On, with a key and an address: the "Finished when" box is offered.
    var checkReady: Bool {
        checkEnabled && hasKey && !endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var checkStatus: String {
        if !checkEnabled { return hasKey ? "Off · key saved" : "Off" }
        if endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Needs an address" }
        return hasKey ? "Ready" : "Needs a key"
    }
    /// The key being typed in settings, before it is saved. Held here because
    /// Apple’s Command Line Tools can’t build SwiftUI’s own view state.
    var keyDraft = ""
    /// The result of saving or testing a key, shown in settings.
    var keyStatus = ""
    /// True while the decision service is being asked, for the panel’s status line.
    var checking = false
    /// True while a "not finished" hold is waiting for the window to change before counting stillness again.
    var waitingForChange = false
    /// The chosen window is not on screen right now. It stays chosen, with a warning.
    var chosenMissing = false
    /// Keep the original process until its accepted Quit has actually completed.
    private var quitCompleted: (() -> Bool)?

    private var wakeStore: WakeStore?
    private(set) var needsDraftReview = false

    /// Called once at app startup, before the user can start another sleep.
    func restoreWake(in directory: URL) throws {
        let store = try WakeStore(directory: directory)
        wakeStore = store
        guard let saved = try store.load() else { return }
        message = saved.message
        log.append("Recovered a pending wake")
        switch saved.phase {
        case .checkDraft:
            needsDraftReview = true
            stage = .failed("Delivery was interrupted. Check Skydive before using this note again.")
        case .retry:
            pending = (saved.bundle, saved.text)
            let draft = directory == WakeStore.standardDirectory ? Skydive.existingDraft() : nil
            stage = .failed(draft?.localizedDescription ?? "A previous note is still pending. Check Skydive before retrying.")
        case .watching(let watch):
            pending = (saved.bundle, saved.text)
            stage = .preparing
            wakeRequested = false
            cancelRequested = false
            Task { await resumeWatch(saved, watch: watch) }
        case .waiting(let deadline, let minutes):
            trigger = .timer(minutes: minutes)
            pending = (saved.bundle, saved.text)
            stage = .asleep(until: deadline, watching: nil)
            wakeRequested = false
            cancelRequested = false
            Task { await resumeTimer(saved, deadline: deadline, minutes: minutes) }
        }
    }

    private func resumeWatch(_ saved: SavedWake, watch: SavedWake.Watch) async {
        defer { announce() }
        do {
            let windows = await WindowWatcher.windows()
            let launched = NSRunningApplication(processIdentifier: watch.pid)?.launchDate
            guard let window = windows.first(where: { watch.matches($0, launchedAt: launched) }) else {
                throw TandemError("Couldn’t verify the original window. Retry to wake Skydive now.")
            }
            try validateNotPrivate(.window(window))
            trigger = .window(window)
            stillSeconds = Trigger.validStillSeconds(watch.stillSeconds)
            stillSecondsDraft = Self.draft(forSeconds: stillSeconds, presets: Trigger.stillPresets)
            let activity = Self.awakeOptions(for: trigger, keepAwake: keepAwake).map {
                ProcessInfo.processInfo.beginActivity(options: $0, reason: "Resuming a Tandem window watch")
            }
            defer { if let activity { ProcessInfo.processInfo.endActivity(activity) } }
            let watcher = try await WindowWatcher(window) { try validateNotPrivate(.window($0)) }
            let (outcome, verdict) = try await waitForWindow(
                window, watcher: watcher, judge: nil, criterion: "", pollInterval: nil, until: watch.deadline)
            try await finishWait(bundle: saved.bundle, trigger: .window(window), text: saved.message,
                outcome: outcome, verdict: verdict)
        } catch { fail(error) }
    }

    private func resumeTimer(_ saved: SavedWake, deadline: Date, minutes: Int) async {
        let timer = Trigger.timer(minutes: minutes)
        let activity = Self.awakeOptions(for: timer, keepAwake: keepAwake).map {
            ProcessInfo.processInfo.beginActivity(options: $0, reason: "Resuming a Tandem timer")
        }
        defer {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            announce()
        }
        do {
            let outcome = try await waitForTimer(until: deadline)
            try await finishWait(bundle: saved.bundle, trigger: timer, text: saved.message, outcome: outcome, verdict: nil)
        } catch { fail(error) }
    }

    private func waitForTimer(until end: Date) async throws -> Trigger.Outcome {
        stage = .asleep(until: end, watching: nil)
        while Date() < end {
            if cancelRequested { return .cancelled }
            if wakeRequested { return .wokenEarly }
            try await Task.sleep(for: .milliseconds(250))
        }
        return cancelRequested ? .cancelled : .met
    }

    private func finishWait(bundle: URL, trigger: Trigger, text: String, outcome: Trigger.Outcome,
                            verdict: String?) async throws {
        if outcome == .cancelled {
            try wakeStore?.clear()
            pending = nil
            needsDraftReview = false
            note("Wait cancelled. Skydive stays closed.")
            toolStatus = Self.cancelledNote
            stage = .idle
            return
        }
        stage = .waking
        let fact = trigger.fact(outcome)
        note(fact.prefix(1).uppercased() + fact.dropFirst())
        let wakeText = trigger.wakeText(text, outcome: outcome, extra: verdict)
        pending = (bundle, wakeText)
        try wakeStore?.save(SavedWake(bundle: bundle, message: text, text: wakeText, phase: .retry))
        try await wake(bundle: bundle, text: wakeText)
    }

    func rememberQuit(bundle: URL, text: String, completed: @escaping () -> Bool) {
        pending = (bundle, text)
        quitCompleted = completed
    }

    var waitingForQuit: Bool { quitCompleted?() == false }

    /// Skydive was asked to quit and its wake has not been confirmed. Kept so a
    /// failed wake can be retried instead of leaving Skydive closed.
    private var pending: (bundle: URL, text: String)?
    var canRetryWake: Bool { pending != nil }

    var usagePauseMessage: String {
        canRetryWake
            ? "Skydive paused before the note was sent. Continue to try delivery."
            : "Tandem sent the note. Skydive is paused at its usage limit."
    }
    /// Quitting is refused only while Skydive is closed and Tandem is what will reopen it.
    var blocksQuit: Bool { busy || waitingForQuit || (canRetryWake && !skydiveOpen) }
    /// The answer to a finish check that is in flight.
    private enum Opinion {
        case verdict(Judge.Verdict)
        case failed
    }
    /// Local storage for one in-flight decision check so a cancelled request can never affect a later watch.
    private final class PendingOpinion { var value: Opinion? }

    /// A sleep stops asking after this many finish checks (stillness or periodic) and wakes Skydive to look.
    static let maxChecks = 30
    /// How long a window may sit unchanged after a "not finished" before Skydive is woken to look.
    static let holdLimit: TimeInterval = 600
    /// Looks at the window that may fail in a row (30 seconds) before Skydive is woken.
    static let maxMisses = 15
    var windows: [WindowRef] = []
    var hasScreenAccess = WindowWatcher.hasAccess
    /// Seconds the watched window has been still, while asleep.
    var stillFor: TimeInterval = 0
    /// The note Skydive leaves for itself. Starts empty so there is nothing to erase first.
    var message = ""
    var log: [String] = []
    var hasAccess = Skydive.canSendKeys
    /// Off by default: pressing Continue for the owner spends credits past Skydive’s pause.
    // The owner's own settings. None of these is offered to Skydive on the main panel.

    /// Stop the Mac sleeping while Skydive is paused, so the wake comes on time.
    var keepAwake: Bool {
        didSet { defaults.set(keepAwake, forKey: "keepAwake") }
    }
    private var notifyTask: Task<Void, Never>?
    /// Post a notification when a wake goes through or fails.
    var notifies: Bool {
        didSet {
            defaults.set(notifies, forKey: "notifyOnWake")
            notifyTask?.cancel()
            notifyTask = nil
            notifyStatus = ""
            guard notifies, !oldValue else { return }
            notifyTask = Task {
                let allowed = await Notices.ask()
                guard !Task.isCancelled, notifies else { return }
                notifyStatus = allowed ? "" : "Notifications are turned off for Tandem in System Settings."
            }
        }
    }
    var notifyStatus = ""
    /// Apps the owner has made private, as bundle identifier to name. Their windows are never offered for watching.
    var privateApps: [String: String] {
        didSet {
            defaults.set(privateApps, forKey: "privateApps")
            dropPrivateWindows()
        }
    }
    var opensAtLogin = false
    var loginNeedsApproval = false
    var loginStatus = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let initialStill = Trigger.validStillSeconds(
            defaults.object(forKey: "stillSeconds") as? Int ?? Trigger.defaultStillSeconds)
        self.stillSeconds = initialStill
        self.stillSecondsDraft = Self.draft(forSeconds: initialStill, presets: Trigger.stillPresets)
        let initialPoll = Trigger.validPollSeconds(
            defaults.object(forKey: "pollSeconds") as? Int ?? Trigger.defaultPollSeconds)
        self.pollSeconds = initialPoll
        self.pollSecondsDraft = Self.draft(forSeconds: initialPoll, presets: Trigger.pollPresets)
        self.setupDone = defaults.bool(forKey: "setupDone")
        self.voiceID = defaults.string(forKey: "speechVoice") ?? ""
        self.endpoint = defaults.string(forKey: "judgeEndpoint") ?? ""
        self.modelName = defaults.string(forKey: "judgeModel") ?? Judge.defaultModel
        self.checkEnabled = defaults.object(forKey: "judgeEnabled") as? Bool ?? true
        self.keepAwake = defaults.object(forKey: "keepAwake") as? Bool ?? true
        self.notifies = defaults.bool(forKey: "notifyOnWake")
        self.privateApps = defaults.dictionary(forKey: "privateApps") as? [String: String] ?? [:]
        self.continuePastPause = defaults.bool(forKey: "continuePastUsagePause")
        self.wakeMode = WakeMode(rawValue: defaults.string(forKey: "wakeMode") ?? "") ?? .text
        let delegate = SpeechDelegate { [weak self] id in
            guard let self, self.activeUtteranceID == id else { return }
            self.activeUtteranceID = nil
            self.speaking = false
        }
        self.speechDelegate = delegate
        self.speaker.delegate = delegate
        refreshLoginItem()
    }

    func applyLoginStatus(_ status: SMAppService.Status, error: String? = nil) {
        opensAtLogin = status == .enabled
        loginNeedsApproval = status == .requiresApproval
        if status == .requiresApproval {
            loginStatus = "Approve Tandem in System Settings under Login Items."
        } else if let error {
            loginStatus = error
        } else {
            loginStatus = ""
        }
    }

    func refreshLoginItem() {
        applyLoginStatus(SMAppService.mainApp.status)
    }

    func setOpensAtLogin(_ on: Bool) {
        var problem: String?
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = error.localizedDescription
        }
        applyLoginStatus(SMAppService.mainApp.status, error: problem)
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func refreshNotifyStatus() {
        notifyTask?.cancel()
        notifyTask = nil
        guard notifies else {
            notifyStatus = ""
            return
        }
        notifyTask = Task {
            let allowed = await Notices.isAllowed()
            guard !Task.isCancelled, notifies else { return }
            notifyStatus = allowed ? "" : "Notifications are turned off for Tandem in System Settings."
        }
    }

    func isPrivate(_ window: WindowRef) -> Bool {
        !window.bundle.isEmpty && privateApps[window.bundle] != nil
    }

    private func dropPrivateWindows() {
        windows.removeAll { isPrivate($0) }
        if case .window(let chosen) = trigger, isPrivate(chosen) {
            trigger = Trigger.timers[0]
            choosingWindow = true
            chosenMissing = false
        }
    }

    func validateNotPrivate(_ trigger: Trigger) throws {
        if case .window(let window) = trigger, isPrivate(window) {
            throw TandemError("That app is private, so Tandem won’t watch its windows.")
        }
    }

    /// Make the chosen apps private. Anything that isn't an app with an identifier is skipped.
    func addPrivateApps(_ apps: [URL]) {
        for url in apps {
            guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else { continue }
            privateApps[id] = FileManager.default.displayName(atPath: url.path).replacingOccurrences(
                of: ".app", with: "")
        }
        Task { await refresh() }
    }

    func removePrivateApp(_ id: String) {
        privateApps[id] = nil
        Task { await refresh() }
    }

    var continuePastPause: Bool {
        didSet { defaults.set(continuePastPause, forKey: "continuePastUsagePause") }
    }

    /// Whether to leave Skydive in Text or switch it to Voice after sending the wake note.
    var wakeMode: WakeMode {
        didSet { defaults.set(wakeMode.rawValue, forKey: "wakeMode") }
    }

    private var wakeRequested = false
    private var cancelRequested = false

    var busy: Bool {
        switch stage {
        case .preparing, .quitting, .asleep, .waking: true
        case .idle, .finished, .paused, .notePending, .failed: false
        }
    }

    func refreshAccess() {
        let current = Skydive.canSendKeys
        if current != hasAccess { hasAccess = current }
    }

    /// Keep the window list current while the panel is idle and visible.
    func refresh() async {
        // Don't poll ScreenCaptureKit or re-verify Skydive's code signature while editing Settings
        // or while the panel is hidden in the menu bar.
        guard !showsSettings, panel?.isVisible != false else { return }
        refreshAccess()
        let screen = WindowWatcher.hasAccess
        if screen != hasScreenAccess { hasScreenAccess = screen }
        let open = Skydive.isRunning
        if open != skydiveOpen { skydiveOpen = open }
        // Drop the note about closing or cancelling once Skydive opens again.
        if (toolStatus == Self.closedNote || toolStatus == Self.cancelledNote), open { toolStatus = "" }
        guard !busy else { return }
        // A private app is never listed, so it can never be watched.
        let found = await WindowWatcher.windows().filter { !isPrivate($0) }
        if found != windows || found.map(\.name) != windows.map(\.name) { windows = found }
        var missing = false
        if case .window(let chosen) = trigger {
            // Follow a retitled window. One that drops off the list stays chosen,
            // with a warning: a brief absence must not turn the wait into a timer.
            if let current = found.first(where: { $0 == chosen }) {
                if current.name != chosen.name { trigger = .window(current) }
            } else {
                missing = true
            }
        }
        if missing != chosenMissing { chosenMissing = missing }
    }

    /// Where pictures would go, for the line under "Finished when".
    var serviceName: String {
        URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines))?.host ?? "the decision service"
    }

    /// The service the address names, or nil while the address is not a valid one.
    private var origin: String? { (try? Judge.endpoint(from: endpoint)).map(Judge.origin) }

    /// The decision service as currently set up, or nil when it is off or has no key.
    private func makeJudge() throws -> Judge? {
        guard checkEnabled else { return nil }
        let url = try Judge.endpoint(from: endpoint)
        guard let key = KeyStore.load(Judge.origin(of: url)) else { return nil }
        let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return Judge(name: serviceName, endpoint: url, model: model.isEmpty ? Judge.defaultModel : model, key: key)
    }

    func loadKeyState() {
        let found = origin.map { KeyStore.load($0) != nil } ?? false
        if found != hasKey { hasKey = found }
        if !keyStatus.isEmpty { keyStatus = "" }
    }

    func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            // The key is saved for this address, so the address comes first.
            let url = try Judge.endpoint(from: endpoint)
            try KeyStore.save(trimmed, for: Judge.origin(of: url))
            hasKey = true
            keyStatus = "Saved in your login keychain for \(serviceName)."
        } catch {
            keyStatus = error.localizedDescription
        }
    }

    func removeKey() {
        guard let origin else { return }
        do {
            try KeyStore.remove(origin)
            hasKey = false
            keyStatus = "Key removed."
        } catch {
            keyStatus = error.localizedDescription
        }
    }

    /// Ask one text-only question to prove the saved key works. Sends no picture.
    func testKey() async {
        keyStatus = "Checking…"
        do {
            guard let judge = try makeJudge() else {
                keyStatus = "Switch the finish check on to test the key."
                return
            }
            _ = try await judge.ask(["finished": "Is 2 greater than 1?"], context: nil)
            keyStatus = "The key works."
        } catch {
            keyStatus = error.localizedDescription
        }
    }

    func wakeNow() { wakeRequested = true }

    /// Abort the active sleep without reopening Skydive or sending the note.
    func cancelWait() { cancelRequested = true }

    func sleep() {
        if trigger.needsLimit {
            if checkReady && checkSchedule == .periodic {
                commitPollSecondsDraft()
            } else {
                commitStillSecondsDraft()
            }
        }
        guard canSleep else { return }
        guard wakeStore != nil else {
            fail(TandemError("Wake storage is unavailable. Relaunch Tandem before pausing."))
            return
        }
        // Busy from this line on, before anything is awaited.
        toolStatus = ""
        stage = .preparing
        wakeRequested = false
        cancelRequested = false
        pending = nil
        log = []
        Task { await run() }
    }

    /// Reopen Skydive and send the note again, after a wake that failed.
    func retryWake() {
        guard !busy, let pending else { return }
        guard !waitingForQuit else {
            stage = .failed("Skydive is still quitting. Retry once it closes.")
            return
        }
        quitCompleted = nil
        stage = .waking
        Task {
            defer { announce() }
            do {
                try await wake(bundle: pending.bundle, text: pending.text)
            } catch {
                fail(error)
            }
        }
    }

    /// Give up on a failed wake. The note stays in its box.
    func forgetWake() {
        do { try wakeStore?.clear() } catch { fail(error); return }
        needsDraftReview = false
        quitCompleted = nil
        pending = nil
        stage = .idle
    }

    private func fail(_ error: Error) {
        note("Stopped: \(error.localizedDescription)")
        stage = .failed(error.localizedDescription)
    }

    nonisolated static func awakeOptions(for trigger: Trigger, keepAwake: Bool) -> ProcessInfo.ActivityOptions? {
        guard keepAwake else { return nil }
        switch trigger {
        case .timer:
            return [.idleSystemSleepDisabled, .userInitiated]
        case .window:
            return [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated]
        }
    }

    private func run() async {
        // Everything the sleep depends on is read once here, so changes made in
        // the panel while it is under way can’t alter it.
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let trigger = trigger
        // A sleeping Mac stops timers and display sleep makes watched windows look still.
        let awake = Self.awakeOptions(for: trigger, keepAwake: keepAwake).map {
            ProcessInfo.processInfo.beginActivity(options: $0, reason: "Waiting to wake Skydive")
        }
        var didQuit = false
        defer {
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            if didQuit || canRetryWake { announce() }
        }
        do {
            guard Skydive.canSendKeys else {
                throw TandemError("Tandem needs Accessibility access to wake Skydive with a message.")
            }
            try validateNotPrivate(trigger)
            var watcher: WindowWatcher?
            var judge: Judge?
            var criterion = ""
            var pollInterval: TimeInterval?
            if case .window(let window) = trigger {
                let wantsPeriodic = checkReady && checkSchedule == .periodic
                criterion = self.criterion.trimmingCharacters(in: .whitespacesAndNewlines)
                if wantsPeriodic && criterion.isEmpty {
                    throw TandemError("Enter a finish condition to check periodically.")
                }
                // A mistyped address or missing Keychain key must stop the sleep before Skydive is quit.
                if wantsPeriodic || (checkReady && !criterion.isEmpty) {
                    guard let createdJudge = try makeJudge() else {
                        loadKeyState()
                        throw TandemError(
                            "Tandem couldn’t read the saved API key from Keychain. Re-save it in Settings.")
                    }
                    judge = createdJudge
                    pollInterval = checkSchedule.pollInterval(seconds: pollSeconds)
                }
                // Prove the window can be seen before Skydive is quit.
                let created = try await WindowWatcher(window) { try validateNotPrivate(.window($0)) }
                guard case .frame = await created.sample() else {
                    throw TandemError("Tandem couldn’t see that window. Pick it again.")
                }
                watcher = created
            }
            let app = try Skydive.running()
            stage = .quitting
            guard let url = app.bundleURL?.resolvingSymlinksInPath() else {
                throw TandemError("Couldn’t locate Skydive.")
            }
            let recovery = trigger.wakeText(
                text, outcome: .wokenEarly, extra: "Tandem couldn’t finish the wait.")
            // A crash between requesting Quit and observing termination
            // must leave a recoverable note without assuming Quit succeeded.
            try wakeStore?.save(SavedWake(bundle: url, message: text, text: recovery, phase: .retry))
            note("Asked Skydive to quit")
            let bundle: URL
            do {
                bundle = try await Skydive.quit(app) { url in
                    rememberQuit(bundle: url, text: recovery) { app.isTerminated }
                }
            } catch {
                if pending == nil { try wakeStore?.clear() }
                throw error
            }
            quitCompleted = nil
            didQuit = true
            skydiveOpen = false
            note("Skydive quit")

            let outcome: Trigger.Outcome
            let verdict: String?
            switch trigger {
            case .timer(let minutes):
                let deadline = Date().addingTimeInterval(Double(minutes) * 60)
                try wakeStore?.save(SavedWake(bundle: bundle, message: text, text: recovery,
                    phase: .waiting(until: deadline, minutes: minutes)))
                outcome = try await waitForTimer(until: deadline)
                verdict = nil
            case .window(let window):
                let deadline = Date().addingTimeInterval(Double(limit) * 60)
                // Never resume external screenshot uploads from a saved file.
                // A finish check retains its manual wake instead.
                if judge == nil, let launched = NSRunningApplication(processIdentifier: window.pid)?.launchDate {
                    let watch = SavedWake.Watch(windowID: window.id, pid: window.pid, bundleID: window.bundle,
                        launched: launched, deadline: deadline, stillSeconds: stillSeconds)
                    try wakeStore?.save(SavedWake(bundle: bundle, message: text, text: recovery, phase: .watching(watch)))
                }
                (outcome, verdict) = try await waitForWindow(
                    window, watcher: watcher, judge: judge, criterion: criterion, pollInterval: pollInterval,
                    until: deadline)
            }
            try await finishWait(bundle: bundle, trigger: trigger, text: text, outcome: outcome, verdict: verdict)
        } catch {
            fail(error)
        }
    }

    /// Tell the owner how the wake ended, if they asked to be told.
    private func announce() {
        guard notifies else { return }
        switch stage {
        case .finished(let text): Notices.post("Skydive is awake", text)
        case .paused:
            Notices.post("Skydive is paused", usagePauseMessage)
        case .notePending:
            Notices.post("Skydive is already working", "Tandem kept the note without sending it. Check Skydive.")
        case .failed(let text): Notices.post("Tandem needs attention", text)
        default: break
        }
    }

    /// Reopen Skydive, send the note, and report honestly whether it went.
    private func wake(bundle: URL, text: String) async throws {
        if Skydive.desktopUnavailable {
            note("Waiting for the Mac to unlock before reopening Skydive")
            while Skydive.desktopUnavailable { try await Task.sleep(for: .seconds(1)) }
        }
        guard Skydive.canSendKeys else { throw TandemError("Tandem needs Accessibility access to send the note.") }
        // While Tandem's panel holds the keyboard, Skydive's box can't take the cursor and
        // Return goes nowhere. Step aside before launch, then come back without the keyboard.
        let stepsAside = panel?.isKeyWindow == true
        if stepsAside {
            panel?.orderOut(nil)
            note("Tandem’s panel gave up the keyboard for the delivery")
        }
        defer { if stepsAside { panel?.orderFrontRegardless() } }
        var typingLaunch = Skydive.prepareTypingLaunch { note($0) }
        defer { typingLaunch?.restore() }
        let wasVoiceBeforeSleep = typingLaunch?.wasVoice ?? (Skydive.savedInputMode() == Skydive.TypingLaunch.voiceValue)
        let reopened = try await Skydive.reopen(bundle) { note($0) }
        skydiveOpen = true
        note("Skydive reopened")
        let sent: Skydive.DeliveryResult
        var pasteStarted = false
        do {
            sent = try await Skydive.deliver(
                text, to: reopened, mayContinue: continuePastPause,
                beforePaste: {
                    try wakeStore?.save(SavedWake(bundle: bundle, message: message, text: text, phase: .checkDraft))
                    pasteStarted = true
                }, evidence: { record($0) }
            ) { note($0) }
        } catch is Skydive.AlreadyWorking {
            note("Skydive is already working. The note was not pasted.")
            stage = .notePending
            return
        } catch is Skydive.WaitingForContinue {
            note("Waiting for Continue before pasting the note")
            stage = .paused
            return
        } catch {
            record(Skydive.snapshot(pid: reopened.processIdentifier))
            if pasteStarted {
                pending = nil
                needsDraftReview = true
            }
            throw error
        }
        // The note has reached Skydive. Never paste twice on an ambiguous result.
        pending = nil
        guard case .confirmed(let how) = sent else {
            needsDraftReview = true
            record("Delivery unconfirmed. " + Skydive.snapshot(pid: reopened.processIdentifier))
            stage = .failed(
                "Couldn’t confirm delivery. Check Skydive and press Return only if the note is still in the box."
            )
            return
        }
        do { try wakeStore?.clear() } catch { note("Message sent, but the recovery file couldn’t be removed.") }
        note("Sent with \(how.rawValue)")
        // Skydive can pause for its usage limit right after a relaunch and hold the message.
        let pid = reopened.processIdentifier
        var paused = false
        var checks = 0
        while !paused && checks < 16 {
            try? await Task.sleep(for: .milliseconds(250))
            paused = Skydive.isPausedForUsage(pid: pid)
            checks += 1
        }
        // The note has been used. The next sleep starts with empty boxes.
        message = ""
        criterion = ""
        checkSchedule = .whenStill
        let wantsVoice = wakeMode.startsVoice(wasVoice: wasVoiceBeforeSleep)
        func enableVoiceIfWanted() async -> Bool {
            guard wantsVoice else { return false }
            for _ in 0..<4 {
                if Skydive.startVoice(pid: pid) {
                    note("Started Voice in Skydive")
                    return true
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            note("Couldn’t switch Skydive to Voice after sending")
            return false
        }
        guard paused else {
            let voiceStarted = await enableVoiceIfWanted()
            stage = .finished(
                voiceStarted
                    ? "Message sent and Voice started. Check Skydive for the reply."
                    : "Message sent. Check Skydive for the reply.")
            return
        }
        note("Skydive paused for its usage limit")
        guard continuePastPause else {
            stage = .paused
            return
        }
        guard try Skydive.continuePastUsagePause(pid: pid) else {
            note("Couldn’t find Continue in Skydive")
            stage = .paused
            return
        }
        note("Pressed Continue in Skydive")
        if wantsVoice { try? await Task.sleep(for: .milliseconds(500)) }
        let voiceStarted = await enableVoiceIfWanted()
        stage = .finished(
            voiceStarted
                ? "Message sent, continued, and Voice started."
                : "Message sent. Tandem pressed Continue on Skydive’s usage pause.")
    }

    /// Advance a periodic check schedule from the previous target time so API latency
    /// does not drift the cadence, skipping missed slots if a request took longer than `interval`.
    nonisolated static func nextCheckTime(after scheduled: Date, now: Date, interval: TimeInterval) -> Date {
        let step = max(1, interval)
        var next = scheduled.addingTimeInterval(step)
        while next <= now {
            next = next.addingTimeInterval(step)
        }
        return next
    }

    private func interruptedOutcome(until end: Date) -> Trigger.Outcome? {
        if cancelRequested { return .cancelled }
        if wakeRequested { return .wokenEarly }
        if Date() >= end { return .timedOut }
        return nil
    }

    /// Wait for a single decision check while letting Cancel, Wake now or the deadline interrupt cleanly.
    private func askUntilReady(
        _ judge: Judge, criterion: String, context: Judge.Context, until end: Date
    ) async throws -> (Opinion?, Trigger.Outcome?) {
        if let outcome = interruptedOutcome(until: end) {
            return (nil, outcome)
        }
        checking = true
        defer { checking = false }
        let box = PendingOpinion()
        let request = Task { box.value = await ask(judge, criterion: criterion, context: context) }
        defer { request.cancel() }
        while box.value == nil {
            if let outcome = interruptedOutcome(until: end) {
                return (nil, outcome)
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        // Recheck after sleeping so Cancel, Wake now or deadline always wins over a simultaneously arriving verdict.
        if let outcome = interruptedOutcome(until: end) {
            return (nil, outcome)
        }
        return (box.value, nil)
    }

    /// Wait for the trigger. The second value is the finish check’s view, for the wake note.
    private func waitForWindow(
        _ window: WindowRef, watcher: WindowWatcher?, judge: Judge?, criterion: String,
        pollInterval: TimeInterval?, until end: Date
    ) async throws
        -> (Trigger.Outcome, String?)
    {
        let start = Date()
        guard let watcher else { throw TandemError("Tandem lost track of that window.") }
        stillFor = 0
        waitingForChange = false
        periodicChecking = pollInterval != nil
        stage = .asleep(until: end, watching: window.app)
        let needed = Double(stillSeconds)
        // Kept from the first sample, so the service can compare then with now.
        var before: Data?
        var sawFirst = false
        var asked = 0
        var misses = 0
        var heldSince: Date?
        var nextPeriodicCheck = pollInterval.map { start.addingTimeInterval($0) }
        var stillness = Stillness()
        // Evidence for tuning: a gap close to the chosen length means it was nearly too short.
        defer {
            checking = false
            waitingForChange = false
            periodicChecking = false
            if pollInterval == nil {
                record(
                    "Longest quiet gap before the window changed again: \(Int(stillness.longestGap)) s, with \(stillSeconds) s needed"
                )
            }
        }
        var next = start
        while Date() < end {
            if cancelRequested { return (.cancelled, nil) }
            if wakeRequested { return (.wokenEarly, nil) }
            if Date() >= next {
                next = Date().addingTimeInterval(2)
                switch await watcher.sample() {
                case .gone: return (.sourceGone, nil)
                case .unavailable:
                    // Time Tandem couldn’t see the window is not time it was still.
                    stillness.reset()
                    stillFor = 0
                    misses += 1
                    if misses >= Self.maxMisses { return (.cantSee, nil) }
                case .frame(let pixels, let image):
                    if let outcome = interruptedOutcome(until: end) {
                        return (outcome, nil)
                    }
                    misses = 0
                    let now = Date()
                    if judge != nil && !sawFirst {
                        before = Judge.jpeg(of: image)
                        sawFirst = true
                    }
                    if let interval = pollInterval, let checkAt = nextPeriodicCheck {
                        guard now >= checkAt else {
                            next = min(next, checkAt)
                            break
                        }
                        guard let judge else { return (.checked, nil) }
                        guard asked < Self.maxChecks else {
                            return (
                                .checked, "Tandem checked \(asked) times and stopped asking. Check."
                            )
                        }
                        guard let jpeg = Judge.jpeg(of: image) else {
                            note("The window’s shape doesn’t fit the decision service, so it wasn’t asked")
                            return (.checked, "Tandem could not check whether it finished. Check.")
                        }
                        asked += 1
                        let context = Judge.Context(
                            app: window.app, title: window.title,
                            watchedSeconds: Int(now.timeIntervalSince(start)), stillSeconds: 0,
                            periodic: true, before: before, now: jpeg)
                        let (result, interrupted) = try await askUntilReady(
                            judge, criterion: criterion, context: context, until: end)
                        if let interrupted { return (interrupted, nil) }
                        switch result {
                        case .verdict(.notFinished(let probability)):
                            if asked >= Self.maxChecks {
                                return (
                                    .checked, "Tandem checked \(asked) times and stopped asking. Check."
                                )
                            }
                            let scheduledNext = Self.nextCheckTime(after: checkAt, now: Date(), interval: interval)
                            let wait = max(1, Int(scheduledNext.timeIntervalSinceNow.rounded()))
                            note(
                                "Checked and doesn’t look finished (\(Self.percent(probability))). Checking again in \(wait) s"
                            )
                            nextPeriodicCheck = scheduledNext
                        case .verdict(.finished(let probability)):
                            return (
                                .checked, "It looks finished: “\(criterion)” is \(Self.percent(probability)) likely."
                            )
                        case .verdict(.needsAttention(let probability)):
                            return (
                                .checked,
                                "It does not look finished. It looks failed or stuck on a prompt (\(Self.percent(probability)) likely). Check."
                            )
                        case .verdict(.unsure(let probability)):
                            return (
                                .checked,
                                "It is unclear whether it finished: “\(criterion)” is \(Self.percent(probability)) likely. Check."
                            )
                        case .failed, .none:
                            return (.checked, "Tandem could not check whether it finished. Check.")
                        }
                        break
                    }
                    stillFor = stillness.add(pixels, at: now)
                    waitingForChange = stillness.isHeld
                    if !stillness.isHeld { heldSince = nil }
                    if let held = heldSince, Date().timeIntervalSince(held) >= Self.holdLimit {
                        return (
                            .met,
                            "It didn’t look finished, but the window hasn’t changed in the \(Int(Self.holdLimit / 60)) minutes since. Check."
                        )
                    }
                    guard stillFor >= needed else {
                        // Take a final sample at the threshold, including odd durations like 15 s.
                        if !waitingForChange {
                            next = min(next, Date().addingTimeInterval(needed - stillFor))
                        }
                        break
                    }
                    guard let judge else { return (.met, nil) }
                    guard asked < Self.maxChecks else {
                        return (
                            .met, "Tandem asked \(asked) times whether it finished and stopped asking. Check."
                        )
                    }
                    guard let jpeg = Judge.jpeg(of: image) else {
                        note("The window’s shape doesn’t fit the decision service, so it wasn’t asked")
                        return (.met, "Tandem could not check whether it finished. Check.")
                    }
                    // The window is still. Ask whether it looks finished before waking,
                    // while staying ready for Wake now and the time limit.
                    asked += 1
                    let context = Judge.Context(
                        app: window.app, title: window.title,
                        watchedSeconds: Int(Date().timeIntervalSince(start)), stillSeconds: stillSeconds,
                        before: before, now: jpeg)
                    let (result, interrupted) = try await askUntilReady(
                        judge, criterion: criterion, context: context, until: end)
                    if let interrupted { return (interrupted, nil) }
                    switch result {
                    case .verdict(.notFinished(let probability)):
                        if asked >= Self.maxChecks {
                            return (
                                .met, "Tandem asked \(asked) times whether it finished and stopped asking. Check."
                            )
                        }
                        note(
                            "Went still but doesn’t look finished (\(Self.percent(probability))). Waiting for it to change"
                        )
                        stillness.hold()
                        waitingForChange = true
                        heldSince = Date()
                        stillFor = 0
                    case .verdict(.finished(let probability)):
                        return (
                            .met, "It looks finished: “\(criterion)” is \(Self.percent(probability)) likely."
                        )
                    case .verdict(.needsAttention(let probability)):
                        return (
                            .met,
                            "It does not look finished. It looks failed or stuck on a prompt (\(Self.percent(probability)) likely). Check."
                        )
                    case .verdict(.unsure(let probability)):
                        return (
                            .met,
                            "It is unclear whether it finished: “\(criterion)” is \(Self.percent(probability)) likely. Check."
                        )
                    case .failed, .none:
                        return (.met, "Tandem could not check whether it finished. Check.")
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        return (.timedOut, nil)
    }

    /// A failed decision check wakes Skydive to look for itself.
    private func ask(_ judge: Judge, criterion: String, context: Judge.Context) async -> Opinion {
        do {
            let answers = try await judge.ask(Judge.questions(for: criterion), context: context)
            let blocked = answers["blocked"]
            record(
                "Finish check: finished \(answers["finished"] ?? -1), blocked \(blocked.map { "\($0)" } ?? "unanswered")"
            )
            return .verdict(Judge.Verdict(finished: answers["finished"] ?? 0.5, blocked: blocked))
        } catch {
            if !Task.isCancelled { note("Finish check failed: \(error.localizedDescription)") }
            return .failed
        }
    }

    private static func percent(_ probability: Double) -> String { "\(Int((probability * 100).rounded()))%" }

    /// Press Continue on Skydive’s usage pause, at the owner’s request.
    func pressContinue() {
        do {
            let app = try Skydive.running()
            let pressed = try Skydive.continuePastUsagePause(pid: app.processIdentifier)
            if pending != nil {
                retryWake()
                return
            }
            if pressed {
                note("Pressed Continue in Skydive")
                stage = .finished("Continued. Check Skydive for the reply.")
            } else {
                stage = .finished("Skydive is no longer paused.")
            }
        } catch {
            note(error.localizedDescription)
            stage = .failed(error.localizedDescription)
        }
    }

    private func note(_ text: String) {
        log.append(text)
        record(text)
    }

    /// Append to the log file only.
    private func record(_ text: String) {
        let line = "\(Date().formatted(.iso8601)) \(text)\n"
        let file = Self.logFile
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: file)
        }
    }
}
