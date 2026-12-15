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

    static let defaultMessage = "Tandem woke you up. Reply “Ready” and take no other action."
    static let logFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Tandem.log")

    var stage: Stage = .idle
    var trigger = Trigger.timer(minutes: 1)
    /// Minutes before giving up on a trigger that might never happen.
    var limit = 30
    var windows: [WindowRef] = []
    var hasScreenAccess = WindowWatcher.hasAccess
    /// Seconds the watched window has been still, while asleep.
    var stillFor: TimeInterval = 0
    var message = SleepModel.defaultMessage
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

    var sendsMessage: Bool { !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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
            if !text.isEmpty && !Skydive.canSendKeys {
                throw TandemError(
                    "Tandem needs Accessibility access to send the message. Grant it, or clear the message to only reopen Skydive."
                )
            }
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
            if Skydive.canSendKeys { record("Before sleep. " + Skydive.snapshot(pid: app.processIdentifier)) }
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
            guard !text.isEmpty else {
                stage = .finished("Skydive reopened. No message was set.")
                return
            }
            let delivery: Skydive.Delivery
            do {
                delivery = try await Skydive.deliver(
                    trigger.wakeText(text, outcome: outcome), to: reopened
                ) { note($0) }
            } catch {
                record(Skydive.snapshot(pid: reopened.processIdentifier))
                throw error
            }
            note("Sent with \(delivery.rawValue)")
            // Skydive can pause for its usage limit right after a relaunch and hold the message.
            let pid = reopened.processIdentifier
            var paused = false
            var checks = 0
            while !paused && checks < 16 {
                try? await Task.sleep(for: .milliseconds(250))
                paused = Skydive.isPausedForUsage(pid: pid)
                checks += 1
            }
            record("After wake. " + Skydive.snapshot(pid: pid))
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
            var stillness = Stillness()
            var next = start
            while Date() < end {
                if wakeRequested { return .wokenEarly }
                if Date() >= next {
                    next = Date().addingTimeInterval(2)
                    switch await watcher.sample() {
                    case .gone: return .sourceGone
                    case .unavailable: break
                    case .frame(let pixels):
                        stillFor = stillness.add(pixels, at: Date())
                        if stillFor >= Trigger.stillSeconds { return .met }
                    }
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            return .timedOut
        }
    }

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

    /// Report whether the composer is reachable right now. Changes nothing in Skydive.
    func check() {
        guard !busy else { return }
        log = []
        do {
            note(try Skydive.check())
        } catch {
            note(error.localizedDescription)
        }
        if let app = try? Skydive.running() { record(Skydive.snapshot(pid: app.processIdentifier)) }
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
