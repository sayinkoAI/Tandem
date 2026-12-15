import Foundation
import Testing

@testable import Tandem

@Suite struct TriggerTests {
    @Test func aBlinkingCursorCountsAsStillButATickingClockDoesNot() {
        let start = Date(timeIntervalSince1970: 1_000)
        func frame(_ marks: Int...) -> [UInt8] {
            var pixels = [UInt8](repeating: 0, count: 400)
            for mark in marks { for offset in 0..<10 { pixels[mark * 10 + offset] = 255 } }
            return pixels
        }
        // Cursor on, cursor off, forever: two pictures, so the clock keeps running.
        var blinking = Stillness()
        var still: TimeInterval = 0
        for step in 0..<12 {
            still = blinking.add(step % 2 == 0 ? frame(1) : frame(), at: start.addingTimeInterval(Double(step) * 2))
        }
        #expect(still == 20)

        // A new picture every sample never settles.
        var ticking = Stillness()
        for step in 0..<12 {
            still = ticking.add(frame(step + 2), at: start.addingTimeInterval(Double(step) * 2))
        }
        #expect(still == 0)

        // One change restarts the clock from the change, not from the start.
        var changed = Stillness()
        _ = changed.add(frame(1), at: start)
        _ = changed.add(frame(1), at: start.addingTimeInterval(18))
        #expect(changed.add(frame(5), at: start.addingTimeInterval(20)) == 0)
        #expect(changed.add(frame(5), at: start.addingTimeInterval(26)) == 6)
        // The 20 quiet seconds before that change are kept as evidence for tuning.
        #expect(changed.longestGap == 20)
        #expect(Trigger.stillLabel(20) == "20 s" && Trigger.stillLabel(300) == "5 min")
    }

    @Test func theWindowListPutsTheFrontWindowFirstAndDropsUntitledHelpers() {
        let windows = [
            WindowRef(id: 1, app: "Rex", title: "tandem"), WindowRef(id: 2, app: "Safari", title: ""),
            WindowRef(id: 3, app: "Safari", title: "YouTube"), WindowRef(id: 4, app: "Notes", title: ""),
        ]
        let arranged = WindowWatcher.arrange(windows, frontToBack: [9, 3, 4, 1, 2])
        #expect(arranged.map(\.id) == [3, 4, 1])
        #expect(WindowWatcher.arrange(windows, frontToBack: []).map(\.id) == [1, 3, 4])
    }

    @Test func aFewStrayPixelsDoNotCountAsANewPicture() {
        var noisy = [UInt8](repeating: 0, count: 400)
        for index in 0..<Stillness.tolerance { noisy[index] = 255 }
        #expect(Stillness.same([UInt8](repeating: 0, count: 400), noisy))
        noisy[Stillness.tolerance] = 255
        #expect(!Stillness.same([UInt8](repeating: 0, count: 400), noisy))
        #expect(!Stillness.same([0, 0], [0]))
    }

    @Test func theWakeTextSaysWhySkydiveWasWoken() {
        let timer = Trigger.timer(minutes: 1)
        #expect(timer.summary == "Sleep for 1 minute")
        #expect(Trigger.timer(minutes: 15).summary == "Sleep for 15 minutes")
        #expect(
            timer.wakeText("Check the build.", outcome: .met)
                == "Check the build. [Tandem: the 1-minute timer finished.]")
        #expect(timer.wakeText("Check the build.", outcome: .wokenEarly).contains("woken early"))
        #expect(timer.wakeText("", outcome: .met) == "Tandem woke you up: the 1-minute timer finished.")

        let window = Trigger.window(WindowRef(id: 7, app: "Rex", title: "tandem"))
        #expect(window.summary == "Sleep until Rex goes still")
        #expect(window.fact(.met) == "the window “tandem” in Rex stopped changing")
        #expect(window.fact(.timedOut).contains("time limit ran out"))
        #expect(window.needsLimit && !timer.needsLimit)
    }
}
