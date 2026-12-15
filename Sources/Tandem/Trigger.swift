import Foundation

/// Something Tandem can wait for while Skydive is closed. Every kind works the
/// same for any app: nothing here knows about a particular program.
enum Trigger: Hashable, Identifiable {
    case timer(minutes: Int)
    /// The window has shown no new picture for the chosen stillness length.
    case window(WindowRef)

    /// `cantSee` means Tandem lost its view of the window, so it can’t say what happened.
    enum Outcome { case met, wokenEarly, timedOut, sourceGone, cantSee }

    static let timers: [Trigger] = [1, 5, 15, 30].map { .timer(minutes: $0) }
    /// Choices for how long a window must stay unchanged before it counts as done, in seconds.
    static let stillChoices = [20, 60, 300]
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

    /// Read back on the Sleep button, so a wrong pick is visible before pressing.
    var summary: String {
        switch self {
        case .timer(let minutes): "Sleep for \(minutes) minute\(minutes == 1 ? "" : "s")"
        case .window(let window): "Sleep until \(window.app) goes still"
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
        case (.timer(let minutes), .timedOut), (.timer(let minutes), .sourceGone),
            (.timer(let minutes), .cantSee):
            "the \(minutes)-minute wait ended"
        case (.window(let window), .met): "the window \(window.name) stopped changing"
        case (.window(let window), .wokenEarly):
            "woken early, while the window \(window.name) was still changing"
        case (.window(let window), .timedOut):
            "the time limit ran out while the window \(window.name) was still changing"
        case (.window(let window), .sourceGone): "the window \(window.name) was closed"
        case (.window(let window), .cantSee): "Tandem could no longer see the window \(window.name)"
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
        seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min"
    }

    static func limitLabel(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr"
    }
}
