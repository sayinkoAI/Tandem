import Foundation

/// Something Tandem can wait for while Skydive is closed. Timers are the only
/// kind so far. Each later kind adds a case here and nothing else changes shape.
enum Trigger: Hashable, Identifiable {
    case timer(minutes: Int)

    enum Outcome { case met, wokenEarly, timedOut }

    static let timers: [Trigger] = [1, 5, 15, 30].map { .timer(minutes: $0) }

    var id: String {
        switch self {
        case .timer(let minutes): "timer-\(minutes)"
        }
    }

    /// Short text for the row or chip that selects this trigger.
    var label: String {
        switch self {
        case .timer(let minutes): "\(minutes) min"
        }
    }

    /// Read back on the Sleep button, so a wrong pick is visible before pressing.
    var summary: String {
        switch self {
        case .timer(let minutes): "Sleep for \(minutes) minute\(minutes == 1 ? "" : "s")"
        }
    }

    /// When the wait is known to end, for the countdown.
    func end(from start: Date) -> Date {
        switch self {
        case .timer(let minutes): start.addingTimeInterval(Double(minutes) * 60)
        }
    }

    func isMet(since start: Date, now: Date) -> Bool {
        switch self {
        case .timer: now >= end(from: start)
        }
    }

    /// Why Skydive was woken, in a sentence the agent can read.
    func fact(_ outcome: Outcome) -> String {
        switch (self, outcome) {
        case (.timer(let minutes), .met): "the \(minutes)-minute timer finished"
        case (.timer(let minutes), .wokenEarly): "woken early, before the \(minutes)-minute timer finished"
        case (.timer(let minutes), .timedOut): "the \(minutes)-minute wait ran out"
        }
    }

    /// The text sent to Skydive: the owner’s message, then the reason for waking.
    func wakeText(_ message: String, outcome: Outcome) -> String {
        "\(message) [Tandem: \(fact(outcome)).]"
    }
}
