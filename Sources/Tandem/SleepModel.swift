import Foundation
import Observation

/// The sleep flow: quit Skydive, wait for the trigger, reopen it, send the message.
@MainActor
@Observable
final class SleepModel {
    enum Stage: Equatable {
        case idle
        case quitting
        case asleep(until: Date)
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
            let app = try Skydive.running()
            if Skydive.canSendKeys { record("Before sleep. " + Skydive.snapshot(pid: app.processIdentifier)) }
            stage = .quitting
            note("Asked Skydive to quit")
            let bundle = try await Skydive.quit(app)
            note("Skydive quit")

            let trigger = trigger
            let start = Date()
            stage = .asleep(until: trigger.end(from: start))
            while !wakeRequested && !trigger.isMet(since: start, now: Date()) {
                try await Task.sleep(for: .milliseconds(250))
            }
            let outcome: Trigger.Outcome = wakeRequested ? .wokenEarly : .met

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
