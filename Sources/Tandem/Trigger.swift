import Foundation

/// Something Tandem can wait for while Skydive is closed. Every kind works the
/// same for any app: nothing here knows about a particular program.
enum Trigger: Hashable, Identifiable {
    case timer(minutes: Int)
    /// The window has shown no new picture for the chosen stillness length.
    case window(WindowRef)

    /// `cantSee` means Tandem lost its view of the window, so it can’t say what happened.
    enum Outcome { case met, checked, wokenEarly, cancelled, timedOut, sourceGone, cantSee }

    static let timers: [Trigger] = [1, 5, 15, 30].map { .timer(minutes: $0) }
    /// How long a watched window must stay unchanged, in whole seconds.
    static let stillRange = 5...300
    static let stillPresets = [15, 30, 60]
    static let defaultStillSeconds = 15

    static func validStillSeconds(_ seconds: Int) -> Int {
        min(stillRange.upperBound, max(stillRange.lowerBound, seconds))
    }

    /// How often a periodic AI finish check asks the decision model, in whole seconds.
    static let pollRange = 15...300
    static let pollPresets = [30, 60, 120]
    static let defaultPollSeconds = 30

    static func validPollSeconds(_ seconds: Int) -> Int {
        min(pollRange.upperBound, max(pollRange.lowerBound, seconds))
    }
    /// Time limits offered for triggers that might never happen, in minutes.
    static let limits = [15, 30, 60, 120]

    var id: String {
        switch self {
        case .timer(let minutes): "timer-\(minutes)"
        case .window(let window): "window-\(window.id)"
        }
    }

    /// Short text for the row or chip that selects this trigger.
    var label: String {
        switch self {
        case .timer(let minutes): "\(minutes) min"
        case .window(let window): window.app
        }
    }

    /// Whether this trigger might never happen, and so needs a time limit.
    var needsLimit: Bool {
        switch self {
        case .timer: false
        case .window: true
        }
    }

    /// Why Skydive was woken, in a sentence the agent can read.
    func fact(_ outcome: Outcome) -> String {
        switch (self, outcome) {
        case (.timer(let minutes), .met): "the \(minutes)-minute timer finished"
        case (.timer(let minutes), .wokenEarly): "woken early, before the \(minutes)-minute timer finished"
        case (.timer, .cancelled), (.window, .cancelled): "the wait was cancelled"
        case (.timer(let minutes), .checked), (.timer(let minutes), .timedOut), (.timer(let minutes), .sourceGone),
            (.timer(let minutes), .cantSee):
            "the \(minutes)-minute wait ended"
        case (.window(let window), .met): "the window in \(window.app) stopped changing"
        case (.window(let window), .checked): "Tandem ended its watch of the window in \(window.app)"
        case (.window(let window), .wokenEarly):
            "woken early while watching the window in \(window.app)"
        case (.window(let window), .timedOut):
            "the time limit ran out while watching the window in \(window.app)"
        case (.window(let window), .sourceGone): "the window in \(window.app) was closed"
        case (.window(let window), .cantSee): "Tandem could no longer see the window in \(window.app)"
        }
    }

    /// The text sent to Skydive: the note, then the reason for waking. With no
    /// note the reason is sent alone, so Skydive still learns why it is back.
    /// `extra` is a further sentence, such as the finish check’s view on whether the job looked finished.
    func wakeText(_ message: String, outcome: Outcome, extra: String? = nil) -> String {
        let reason = fact(outcome) + "." + (extra.map { " \($0)" } ?? "")
        return message.isEmpty ? "Tandem woke you up: \(reason)" : "\(message) [Tandem: \(reason)]"
    }

    static func stillLabel(_ seconds: Int) -> String {
        "\(seconds) s"
    }

    static func limitLabel(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr"
    }
}
