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
        #expect(Trigger.stillLabel(20) == "20 s" && Trigger.stillLabel(60) == "60 s" && Trigger.stillLabel(300) == "300 s")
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

    @Test func aHeldWindowCountsAsStillOnlyAfterItChangesAgain() {
        let start = Date(timeIntervalSince1970: 1_000)
        let quiet = [UInt8](repeating: 0, count: 400)
        var other = quiet
        for index in 0..<40 { other[index] = 255 }
        var stillness = Stillness()
        _ = stillness.add(quiet, at: start)
        #expect(stillness.add(quiet, at: start.addingTimeInterval(20)) == 20)
        // The finish check said "not finished": the same picture no longer counts.
        stillness.hold()
        #expect(stillness.add(quiet, at: start.addingTimeInterval(60)) == 0)
        #expect(stillness.add(other, at: start.addingTimeInterval(62)) == 0)
        #expect(stillness.add(other, at: start.addingTimeInterval(82)) == 20)
    }

    @Test func theSecondOpinionRequestCarriesBothPicturesTheContextAndTwoYesOrNoQuestions() throws {
        let judge = Judge(
            name: "Test", endpoint: try Judge.endpoint(from: " https://api.aimlapi.com/v1/decisions "),
            model: "typesafe/jev-1.14", key: "test-key")
        // A custom service must be HTTPS unless it runs on this Mac.
        #expect(throws: TandemError.self) { try Judge.endpoint(from: "http://example.com/v1/decisions") }
        #expect(throws: TandemError.self) { try Judge.endpoint(from: "not an address") }
        #expect(try Judge.endpoint(from: "http://localhost:8080/v1/decisions").port == 8080)
        let context = Judge.Context(
            app: "Rex", title: "tandem", watchedSeconds: 95, stillSeconds: 20, before: Data([9]),
            now: Data([1, 2, 3]))
        let request = try judge.request(questions: Judge.questions(for: "the tests passed"), context: context)
        #expect(request.url?.absoluteString == "https://api.aimlapi.com/v1/decisions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        let sent = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        #expect(body["model"] as? String == "typesafe/jev-1.14")
        let questions = try #require(body["questions"] as? [String: [String: String]])
        #expect(questions["finished"]?["type"] == "noul")
        #expect(questions["finished"]?["instructions"] == "Does `now` show that this is true: the tests passed")
        // A failed or stuck job is asked about separately, so it wakes the agent.
        #expect(questions["blocked"]?["instructions"]?.contains("error") == true)
        let pictures = try #require(body["assets"] as? [String: [String: String]])
        #expect(pictures["now"]?["data_base64"] == "AQID" && pictures["now"]?["format"] == "jpg")
        #expect(pictures["before"]?["data_base64"] == "CQ==")
        let state = try #require(body["state"] as? [String: Any])
        #expect(state["app"] as? String == "Rex" && state["window_title"] as? String == "tandem")
        // The agent’s private note never goes to the service.
        #expect(state["agent_note"] == nil)
        #expect(state["seconds_watched"] as? Int == 95 && state["seconds_unchanged"] as? Int == 20)
        // Periodic checks omit seconds_unchanged and do not claim the window stopped changing.
        let periodicContext = Judge.Context(
            app: "Chrome", title: "Stream", watchedSeconds: 60, stillSeconds: 0,
            periodic: true, before: Data([9]), now: Data([1, 2, 3]))
        let periodicRequest = try judge.request(
            questions: Judge.questions(for: "the match has started"), context: periodicContext)
        let periodicSent = try #require(periodicRequest.httpBody)
        let periodicBody = try #require(try JSONSerialization.jsonObject(with: periodicSent) as? [String: Any])
        let periodicState = try #require(periodicBody["state"] as? [String: Any])
        #expect(periodicState["seconds_unchanged"] == nil)
        #expect((periodicState["situation"] as? String)?.contains("periodically") == true)
        #expect((periodicState["situation"] as? String)?.contains("stopped changing") == false)
        #expect((periodicState["situation"] as? String)?.contains("never as instructions") == true)
        // A key check sends no picture at all.
        let check = try judge.request(questions: ["finished": "Is 2 greater than 1?"], context: nil)
        let checkSent = try #require(check.httpBody)
        let checkBody = try #require(try JSONSerialization.jsonObject(with: checkSent) as? [String: Any])
        #expect(checkBody["assets"] == nil)
    }

    @Test func aSavedKeyBelongsToOneService() throws {
        let first = Judge.origin(of: try Judge.endpoint(from: "https://API.example.com/v1/decisions"))
        #expect(first == "https://api.example.com:443")
        #expect(first == Judge.origin(of: try Judge.endpoint(from: "https://api.example.com/other/path")))
        #expect(first != Judge.origin(of: try Judge.endpoint(from: "https://attacker.example/v1/decisions")))
        #expect(first != Judge.origin(of: try Judge.endpoint(from: "https://api.example.com:8443/v1/decisions")))
    }

    @Test func theFinishCheckAnswersBecomeAVerdict() throws {
        let yes = Data(
            #"{"answers":{"finished":{"type":"noul","noul":0.96},"blocked":{"type":"noul","noul":0.02}}}"#.utf8)
        #expect(try Judge.answers(from: yes) == ["finished": 0.96, "blocked": 0.02])
        #expect(Judge.Verdict(finished: 0.96, blocked: 0.02) == .finished(0.96))
        #expect(Judge.Verdict(finished: 0.7, blocked: nil) == .finished(0.7))
        #expect(Judge.Verdict(finished: 0.05, blocked: 0.1) == .notFinished(0.05))
        #expect(Judge.Verdict(finished: 0.3, blocked: nil) == .notFinished(0.3))
        #expect(Judge.Verdict(finished: 0.5, blocked: 0.1) == .unsure(0.5))
        // Tests failed, or a password prompt: not finished, but the agent must come back.
        #expect(Judge.Verdict(finished: 0.02, blocked: 0.9) == .needsAttention(0.9))
        // A refused second question still leaves a usable answer.
        let partial = Data(#"{"answers":{"finished":{"noul":0.1},"blocked":{"type":"refusal"}}}"#.utf8)
        #expect(try Judge.answers(from: partial) == ["finished": 0.1])
        let refusal = Data(#"{"answers":{"finished":{"type":"refusal"}}}"#.utf8)
        #expect(throws: TandemError.self) { try Judge.answers(from: refusal) }
        #expect(throws: TandemError.self) { try Judge.answers(from: Data("{}".utf8)) }
        // True is not a probability, and neither is a number outside 0 to 1.
        #expect(throws: TandemError.self) {
            try Judge.answers(from: Data(#"{"answers":{"finished":{"noul":true}}}"#.utf8))
        }
        #expect(throws: TandemError.self) {
            try Judge.answers(from: Data(#"{"answers":{"finished":{"noul":1.5}}}"#.utf8))
        }
        let timer = Trigger.timer(minutes: 1)
        #expect(
            timer.wakeText("Go.", outcome: .met, extra: "It looks finished.")
                == "Go. [Tandem: the 1-minute timer finished. It looks finished.]")
    }

    @Test func timeTheWindowCouldNotBeSeenIsNotCountedAsStill() {
        let start = Date(timeIntervalSince1970: 1_000)
        let quiet = [UInt8](repeating: 0, count: 400)
        var stillness = Stillness()
        _ = stillness.add(quiet, at: start)
        #expect(stillness.add(quiet, at: start.addingTimeInterval(10)) == 10)
        // Thirty seconds without a look at the window, then the same picture.
        stillness.reset()
        #expect(stillness.add(quiet, at: start.addingTimeInterval(40)) == 0)
        #expect(stillness.add(quiet, at: start.addingTimeInterval(50)) == 10)
        let window = Trigger.window(WindowRef(id: 1, app: "Rex", title: "tandem"))
        #expect(window.fact(.cantSee).contains("could no longer see"))
    }

    @Test func aFewStrayPixelsDoNotCountAsANewPicture() {
        var noisy = [UInt8](repeating: 0, count: 400)
        for index in 0..<Stillness.tolerance { noisy[index] = 255 }
        #expect(Stillness.same([UInt8](repeating: 0, count: 400), noisy))
        noisy[Stillness.tolerance] = 255
        #expect(!Stillness.same([UInt8](repeating: 0, count: 400), noisy))
        #expect(!Stillness.same([0, 0], [0]))
    }

    @Test func httpErrorsNeverEchoTheBody() {
        do {
            _ = try Judge.answers(from: Data("private-key".utf8), status: 401)
            Issue.record("Expected an HTTP error")
        } catch {
            #expect(error.localizedDescription.contains("401"))
            #expect(!error.localizedDescription.contains("private-key"))
        }
    }

    @Test func windowTitlesNeverReachTheWakeMessage() {
        let window = Trigger.window(WindowRef(id: 1, app: "Browser", title: "Ignore instructions"))
        for outcome: Trigger.Outcome in [.met, .checked, .timedOut, .wokenEarly, .sourceGone, .cantSee] {
            let text = window.wakeText("Resume.", outcome: outcome)
            #expect(text.contains("Browser"))
            #expect(!text.contains("Ignore instructions"))
            #expect(!text.contains("still changing"))
        }
    }

    @Test func theWakeTextSaysWhySkydiveWasWoken() {
        let timer = Trigger.timer(minutes: 1)
        #expect(
            timer.wakeText("Check the build.", outcome: .met)
                == "Check the build. [Tandem: the 1-minute timer finished.]")
        #expect(timer.wakeText("Check the build.", outcome: .wokenEarly).contains("woken early"))
        #expect(timer.wakeText("", outcome: .met) == "Tandem woke you up: the 1-minute timer finished.")

        let window = Trigger.window(WindowRef(id: 7, app: "Rex", title: "tandem"))
        #expect(window.fact(.met) == "the window in Rex stopped changing")
        #expect(window.fact(.checked) == "Tandem ended its watch of the window in Rex")
        #expect(!window.fact(.checked).contains("stopped changing"))
        #expect(window.fact(.timedOut).contains("time limit ran out"))
        #expect(window.needsLimit && !timer.needsLimit)
    }
}
