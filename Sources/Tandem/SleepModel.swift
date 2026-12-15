import Foundation
import Observation

/// One hard-coded flow: quit Skydive, wait a minute, reopen it, send the message.
@MainActor
@Observable
final class SleepModel {
    enum Stage: Equatable {
        case idle
        case quitting
        case asleep(until: Date)
        case waking
        case finished(String)
        case failed(String)
    }

    static let wait: TimeInterval = 60
    static let defaultMessage = "Tandem woke you up. Reply “Ready” and take no other action."
    static let logFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Tandem.log")

    var stage: Stage = .idle
    var message = SleepModel.defaultMessage
    var log: [String] = []
    var hasAccess = Skydive.canSendKeys

    private var wakeRequested = false

    var busy: Bool {
        switch stage {
        case .quitting, .asleep, .waking: true
        case .idle, .finished, .failed: false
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

            let until = Date().addingTimeInterval(Self.wait)
            stage = .asleep(until: until)
            while Date() < until && !wakeRequested {
                try await Task.sleep(for: .milliseconds(250))
            }

            stage = .waking
            note(wakeRequested ? "Woken early" : "Timer finished")
            let reopened = try await Skydive.open(bundle)
            note("Skydive reopened")
            guard !text.isEmpty else {
                stage = .finished("Skydive reopened. No message was set.")
                return
            }
            let delivery: Skydive.Delivery
            do {
                delivery = try await Skydive.deliver(text, to: reopened) { note($0) }
            } catch {
                record(Skydive.snapshot(pid: reopened.processIdentifier))
                throw error
            }
            note("Sent with \(delivery.rawValue)")
            // Skydive can pause for a usage limit right after a relaunch. Record what it shows.
            try? await Task.sleep(for: .seconds(2))
            record("After wake. " + Skydive.snapshot(pid: reopened.processIdentifier))
            stage = .finished("Message sent. Check Skydive for the reply.")
        } catch {
            note("Stopped: \(error.localizedDescription)")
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
