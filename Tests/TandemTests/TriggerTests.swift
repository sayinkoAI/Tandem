import Foundation
import Testing

@testable import Tandem

@Suite struct TriggerTests {
    @Test func aTimerIsMetOnlyOnceItsMinutesHavePassed() {
        let start = Date(timeIntervalSince1970: 1_000)
        let timer = Trigger.timer(minutes: 5)
        #expect(!timer.isMet(since: start, now: start.addingTimeInterval(299)))
        #expect(timer.isMet(since: start, now: start.addingTimeInterval(300)))
        #expect(timer.end(from: start) == start.addingTimeInterval(300))
    }

    @Test func theWakeTextSaysWhySkydiveWasWoken() {
        let timer = Trigger.timer(minutes: 1)
        #expect(timer.summary == "Sleep for 1 minute")
        #expect(Trigger.timer(minutes: 15).summary == "Sleep for 15 minutes")
        #expect(
            timer.wakeText("Check the build.", outcome: .met)
                == "Check the build. [Tandem: the 1-minute timer finished.]")
        #expect(timer.wakeText("Check the build.", outcome: .wokenEarly).contains("woken early"))
    }
}
