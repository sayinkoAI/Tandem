import CoreGraphics
import Foundation
import Observation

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
        /// The message is in, but Skydive is holding it behind its usage-limit banner.
        case paused
        case failed(String)
    }

    static let logFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Tandem.log")

    var stage: Stage = .idle
    var trigger = Trigger.timer(minutes: 1)
    /// Minutes before giving up on a trigger that might never happen.
    var limit = 30
    /// Seconds a watched window must stay unchanged before it counts as done.
    var stillSeconds = Trigger.stillChoices[0]

    /// What "finished" looks like, in the agent’s words. Empty means no finish check.
    var criterion = ""
    var showsSettings = false
    /// The address of the decision service, such as https://example.com/v1/decisions.
    var endpoint = UserDefaults.standard.string(forKey: "judgeEndpoint") ?? "" {
        didSet {
            UserDefaults.standard.set(endpoint, forKey: "judgeEndpoint")
            // A key is saved for one service. A new address has no key until one is saved for it.
            loadKeyState()
        }
    }
    /// The model to ask. Editable because each service names its models its own way.
    var modelName = UserDefaults.standard.string(forKey: "judgeModel") ?? Judge.defaultModel {
        didSet { UserDefaults.standard.set(modelName, forKey: "judgeModel") }
    }
    var hasKey = false
    /// The finish check can be switched off without losing the saved key.
    var checkEnabled = UserDefaults.standard.object(forKey: "judgeEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(checkEnabled, forKey: "judgeEnabled") }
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
    /// The chosen window is not on screen right now. It stays chosen, with a warning.
    var chosenMissing = false
    /// Skydive has been quit and its wake has not been confirmed. Kept so a
    /// failed wake can be retried instead of leaving Skydive closed.
    private var pending: (bundle: URL, text: String)?
    var canRetryWake: Bool { pending != nil }
    /// The answer to a finish check that is in flight.
    private enum Opinion {
        case verdict(Judge.Verdict)
        case failed
    }
    private var opinion: Opinion?

    /// A sleep stops asking after this many finish checks and wakes Skydive to look.
    static let maxChecks = 6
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
    var continuePastPause = UserDefaults.standard.bool(forKey: "continuePastUsagePause") {
        didSet { UserDefaults.standard.set(continuePastPause, forKey: "continuePastUsagePause") }
    }

    private var wakeRequested = false

    var busy: Bool {
        switch stage {
        case .preparing, .quitting, .asleep, .waking: true
        case .idle, .finished, .paused, .failed: false
        }
    }

    func refreshAccess() {
        let current = Skydive.canSendKeys
        if current != hasAccess { hasAccess = current }
    }

    /// Keep the window list current while the panel is idle.
    func refresh() async {
        refreshAccess()
        let screen = WindowWatcher.hasAccess
        if screen != hasScreenAccess { hasScreenAccess = screen }
        guard !busy else { return }
        let found = await WindowWatcher.windows()
        if found.map(\.id) != windows.map(\.id) || found.map(\.name) != windows.map(\.name) { windows = found }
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
    var serviceName: String { URL(string: endpoint)?.host ?? "the decision service" }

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

    func sleep() {
        guard !busy else { return }
        // Busy from this line on, before anything is awaited.
        stage = .preparing
        wakeRequested = false
        pending = nil
        log = []
        Task { await run() }
    }

    /// Reopen Skydive and send the note again, after a wake that failed.
    func retryWake() {
        guard !busy, let pending else { return }
        stage = .waking
        Task {
            do {
                try await wake(bundle: pending.bundle, text: pending.text)
            } catch {
                fail(error)
            }
        }
    }

    /// Give up on a failed wake. The note stays in its box.
    func forgetWake() {
        pending = nil
        stage = .idle
    }

    private func fail(_ error: Error) {
        note("Stopped: \(error.localizedDescription)")
        stage = .failed(error.localizedDescription)
    }

    private func run() async {
        // Everything the sleep depends on is read once here, so changes made in
        // the panel while it is under way can’t alter it.
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let trigger = trigger
        do {
            guard Skydive.canSendKeys else {
                throw TandemError("Tandem needs Accessibility access to wake Skydive with a message.")
            }
            var watcher: WindowWatcher?
            var judge: Judge?
            var criterion = ""
            if case .window(let window) = trigger {
                criterion = self.criterion.trimmingCharacters(in: .whitespacesAndNewlines)
                // A mistyped service address should stop the sleep before Skydive is quit.
                if !criterion.isEmpty { judge = try makeJudge() }
                // Prove the window can be seen before Skydive is quit.
                let created = try await WindowWatcher(window)
                guard case .frame = await created.sample() else {
                    throw TandemError("Tandem couldn’t see that window. Pick it again.")
                }
                watcher = created
            }
            let app = try Skydive.running()
            stage = .quitting
            note("Asked Skydive to quit")
            let bundle = try await Skydive.quit(app)
            note("Skydive quit")
            // From here Skydive is closed, so every failure must leave a way to reopen it.
            pending = (
                bundle, trigger.wakeText(text, outcome: .wokenEarly, extra: "Tandem had a problem while waiting.")
            )

            let (outcome, verdict) = try await wait(
                for: trigger, watcher: watcher, judge: judge, criterion: criterion)

            stage = .waking
            let fact = trigger.fact(outcome)
            note(fact.prefix(1).uppercased() + fact.dropFirst())
            let wakeText = trigger.wakeText(text, outcome: outcome, extra: verdict)
            pending = (bundle, wakeText)
            try await wake(bundle: bundle, text: wakeText)
        } catch {
            fail(error)
        }
    }

    /// Reopen Skydive, send the note, and report honestly whether it went.
    private func wake(bundle: URL, text: String) async throws {
        let reopened = try await Skydive.open(bundle)
        note("Skydive reopened")
        let sent: Skydive.Sent
        do {
            sent = try await Skydive.deliver(text, to: reopened) { note($0) }
        } catch {
            record(Skydive.snapshot(pid: reopened.processIdentifier))
            throw error
        }
        note("Sent with \(sent.how.rawValue)")
        // The note has reached Skydive’s composer, so pasting it again could send it twice.
        pending = nil
        // Skydive can pause for its usage limit right after a relaunch and hold the message.
        let pid = reopened.processIdentifier
        var paused = false
        var checks = 0
        while !paused && checks < 16 {
            try? await Task.sleep(for: .milliseconds(250))
            paused = Skydive.isPausedForUsage(pid: pid)
            checks += 1
        }
        guard paused || sent.cleared else {
            // The note box keeps its text, since Tandem can’t say the note was taken.
            stage = .failed(
                "Tandem couldn’t confirm the note was sent. Look at Skydive: if the note is still in its box, press Return there."
            )
            return
        }
        // The note has been used. The next sleep starts with empty boxes.
        message = ""
        criterion = ""
        guard paused else {
            stage = .finished("Message sent. Check Skydive for the reply.")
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
        stage = .finished("Message sent. Tandem pressed Continue on Skydive’s usage pause.")
    }

    /// Wait for the trigger. The second value is the finish check’s view, for the wake note.
    private func wait(for trigger: Trigger, watcher: WindowWatcher?, judge: Judge?, criterion: String) async throws
        -> (Trigger.Outcome, String?)
    {
        let start = Date()
        switch trigger {
        case .timer(let minutes):
            let end = start.addingTimeInterval(Double(minutes) * 60)
            stage = .asleep(until: end, watching: nil)
            while Date() < end {
                if wakeRequested { return (.wokenEarly, nil) }
                try await Task.sleep(for: .milliseconds(250))
            }
            return (.met, nil)
        case .window(let window):
            guard let watcher else { throw TandemError("Tandem lost track of that window.") }
            let end = start.addingTimeInterval(Double(limit) * 60)
            stillFor = 0
            stage = .asleep(until: end, watching: window.app)
            // A window stops redrawing when the display sleeps, which would look like “still”.
            let awake = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Watching a window for Tandem")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            let needed = Double(stillSeconds)
            // Kept from the first sample, so the service can compare then with now.
            var before: Data?
            var sawFirst = false
            var asked = 0
            var misses = 0
            var heldSince: Date?
            var stillness = Stillness()
            // Evidence for tuning: a gap close to the chosen length means it was nearly too short.
            defer {
                checking = false
                record(
                    "Longest quiet gap before the window changed again: \(Int(stillness.longestGap)) s, with \(stillSeconds) s needed"
                )
            }
            var next = start
            while Date() < end {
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
                        misses = 0
                        stillFor = stillness.add(pixels, at: Date())
                        if judge != nil && !sawFirst {
                            before = Judge.jpeg(of: image)
                            sawFirst = true
                        }
                        if !stillness.isHeld { heldSince = nil }
                        if let held = heldSince, Date().timeIntervalSince(held) >= Self.holdLimit {
                            return (
                                .met,
                                "It didn’t look finished, but the window hasn’t changed in the \(Int(Self.holdLimit / 60)) minutes since. Check."
                            )
                        }
                        guard stillFor >= needed else { break }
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
                        opinion = nil
                        checking = true
                        let request = Task { opinion = await ask(judge, criterion: criterion, context: context) }
                        while opinion == nil {
                            if wakeRequested || Date() >= end {
                                request.cancel()
                                return (wakeRequested ? .wokenEarly : .timedOut, nil)
                            }
                            try await Task.sleep(for: .milliseconds(250))
                        }
                        checking = false
                        switch opinion {
                        case .verdict(.notFinished(let probability)):
                            note(
                                "Went still but doesn’t look finished (\(Self.percent(probability))). Waiting for it to change"
                            )
                            stillness.hold()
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
    }

    /// Ask the decision service. A failure wakes Skydive to look for itself, so
    /// a broken key never strands it.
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
            if try Skydive.continuePastUsagePause(pid: app.processIdentifier) {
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
