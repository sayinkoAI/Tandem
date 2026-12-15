import CoreGraphics
import Foundation
import Observation

/// The sleep flow: quit Skydive, wait for the trigger, reopen it, send the message.
@MainActor
@Observable
final class SleepModel {
    enum Stage: Equatable {
        case idle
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
        didSet { UserDefaults.standard.set(endpoint, forKey: "judgeEndpoint") }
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
    /// What the finish check said, added to the wake note.
    private var verdict: String?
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
        case .quitting, .asleep, .waking: true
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
        if case .window(let chosen) = trigger {
            // Follow a retitled window, and fall back to a timer when it closes.
            trigger = found.first { $0 == chosen }.map(Trigger.window) ?? .timer(minutes: 1)
        }
    }

    /// Where pictures would go, for the line under "Finished when".
    var serviceName: String { URL(string: endpoint)?.host ?? "the decision service" }

    /// The decision service as currently set up, or nil when no key is saved.
    private func makeJudge() throws -> Judge? {
        guard checkEnabled, let key = KeyStore.load() else { return nil }
        let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return Judge(
            name: serviceName, endpoint: try Judge.endpoint(from: endpoint),
            model: model.isEmpty ? Judge.defaultModel : model, key: key)
    }

    func loadKeyState() {
        hasKey = KeyStore.load() != nil
        keyStatus = ""
    }

    func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try KeyStore.save(trimmed)
            hasKey = true
            keyStatus = "Saved in your login keychain."
        } catch {
            keyStatus = error.localizedDescription
        }
    }

    func removeKey() {
        KeyStore.remove()
        hasKey = false
        keyStatus = "Key removed."
    }

    /// Ask one text-only question to prove the saved key works. Sends no picture.
    func testKey() async {
        keyStatus = "Checking…"
        do {
            guard let judge = try makeJudge() else {
                keyStatus = "Switch the finish check on to test the key."
                return
            }
            _ = try await judge.ask("Is 2 greater than 1?", context: nil)
            keyStatus = "The key works."
        } catch {
            keyStatus = error.localizedDescription
        }
    }

    func wakeNow() { wakeRequested = true }

    func sleep() {
        guard !busy else { return }
        wakeRequested = false
        log = []
        Task { await run() }
    }

    private func run() async {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard Skydive.canSendKeys else {
                throw TandemError("Tandem needs Accessibility access to wake Skydive with a message.")
            }
            // A mistyped service address should stop the sleep before Skydive is quit.
            if !criterion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { _ = try makeJudge() }
            // Prove the window can be seen before Skydive is quit.
            let trigger = trigger
            var watcher: WindowWatcher?
            if case .window(let window) = trigger {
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

            let outcome = try await wait(for: trigger, watcher: watcher)

            stage = .waking
            let fact = trigger.fact(outcome)
            note(fact.prefix(1).uppercased() + fact.dropFirst())
            let reopened = try await Skydive.open(bundle)
            note("Skydive reopened")
            let delivery: Skydive.Delivery
            do {
                delivery = try await Skydive.deliver(
                    trigger.wakeText(text, outcome: outcome, extra: verdict), to: reopened
                ) { note($0) }
            } catch {
                record(Skydive.snapshot(pid: reopened.processIdentifier))
                throw error
            }
            note("Sent with \(delivery.rawValue)")
            // The note has been used. The next sleep starts with empty boxes.
            message = ""
            criterion = ""
            // Skydive can pause for its usage limit right after a relaunch and hold the message.
            let pid = reopened.processIdentifier
            var paused = false
            var checks = 0
            while !paused && checks < 16 {
                try? await Task.sleep(for: .milliseconds(250))
                paused = Skydive.isPausedForUsage(pid: pid)
                checks += 1
            }
            guard paused else {
                stage = .finished("Message sent. Check Skydive for the reply.")
                return
            }
            note("Skydive paused for its usage limit")
            guard continuePastPause else {
                stage = .paused
                return
            }
            _ = try Skydive.continuePastUsagePause(pid: pid)
            note("Pressed Continue in Skydive")
            stage = .finished("Message sent. Tandem pressed Continue on Skydive’s usage pause.")
        } catch {
            note("Stopped: \(error.localizedDescription)")
            stage = .failed(error.localizedDescription)
        }
    }

    private func wait(for trigger: Trigger, watcher: WindowWatcher?) async throws -> Trigger.Outcome {
        let start = Date()
        switch trigger {
        case .timer(let minutes):
            let end = start.addingTimeInterval(Double(minutes) * 60)
            stage = .asleep(until: end, watching: nil)
            while Date() < end {
                if wakeRequested { return .wokenEarly }
                try await Task.sleep(for: .milliseconds(250))
            }
            return .met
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
            let criterion = criterion.trimmingCharacters(in: .whitespacesAndNewlines)
            let judge = criterion.isEmpty ? nil : try makeJudge()
            verdict = nil
            // Kept from the first sample, so the service can compare then with now.
            var before: Data?
            var sawFirst = false
            var stillness = Stillness()
            // Evidence for tuning: a gap close to the chosen length means it was nearly too short.
            defer {
                record(
                    "Longest quiet gap before the window changed again: \(Int(stillness.longestGap)) s, with \(stillSeconds) s needed"
                )
            }
            var next = start
            while Date() < end {
                if wakeRequested { return .wokenEarly }
                if Date() >= next {
                    next = Date().addingTimeInterval(2)
                    switch await watcher.sample() {
                    case .gone: return .sourceGone
                    case .unavailable: break
                    case .frame(let pixels, let image):
                        stillFor = stillness.add(pixels, at: Date())
                        if judge != nil && !sawFirst {
                            before = Judge.jpeg(of: image)
                            sawFirst = true
                        }
                        guard stillFor >= needed else { break }
                        guard let judge else { return .met }
                        // The window is still. Ask whether it looks finished before waking.
                        let seen = Int(Date().timeIntervalSince(start))
                        switch await opinion(
                            of: image, before: before, window: window, watched: seen, criterion: criterion,
                            from: judge)
                        {
                        case .notFinished(let probability):
                            note(
                                "Went still but doesn’t look finished (\(Self.percent(probability))). Waiting for it to change"
                            )
                            stillness.hold()
                            stillFor = 0
                        case .finished(let probability):
                            verdict = "It looks finished: “\(criterion)” is \(Self.percent(probability)) likely."
                            return .met
                        case .unsure(let probability):
                            verdict =
                                "It is unclear whether it finished: “\(criterion)” is \(Self.percent(probability)) likely. Check."
                            return .met
                        case .none:
                            verdict = "Tandem could not check whether it finished. Check."
                            return .met
                        }
                    }
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            return .timedOut
        }
    }

    /// One picture of the window goes to the decision service. A failure wakes
    /// Skydive to look for itself, so a broken key never strands it.
    private func opinion(
        of image: CGImage, before: Data?, window: WindowRef, watched: Int, criterion: String, from judge: Judge
    ) async -> Judge.Verdict? {
        guard let jpeg = Judge.jpeg(of: image) else {
            note("The window’s shape doesn’t fit the decision service, so it wasn’t asked")
            return nil
        }
        let context = Judge.Context(
            app: window.app, title: window.title,
            note: message.trimmingCharacters(in: .whitespacesAndNewlines), watchedSeconds: watched,
            stillSeconds: stillSeconds, before: before, now: jpeg)
        do {
            let probability = try await judge.ask(Judge.question(for: criterion), context: context)
            record("Finish check on “\(criterion)”: \(probability)")
            return Judge.Verdict(probability: probability)
        } catch {
            note("Finish check failed: \(error.localizedDescription)")
            return nil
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
