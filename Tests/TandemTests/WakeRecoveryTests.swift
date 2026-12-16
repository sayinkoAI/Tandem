import Foundation
import Testing

@testable import Tandem

@MainActor
@Suite struct WakeRecoveryTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let bundle = URL(fileURLWithPath: "/test/Skydive.app")

    private func record(_ phase: SavedWake.Phase) -> SavedWake {
        SavedWake(bundle: bundle, message: "Pick up here", text: "Pick up here [wake early]", phase: phase)
    }

    private func model() -> SleepModel {
        SleepModel(defaults: UserDefaults(suiteName: "tandem.tests.\(UUID().uuidString)")!)
    }

    @Test func privateAtomicRecordHasOneWriter() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WakeStore(directory: directory)
        #expect(try store.load() == nil)
        let timer = record(.waiting(until: Date(timeIntervalSince1970: 2_000_000_000), minutes: 5))
        try store.save(timer)
        #expect(try store.load() == timer)
        #expect(throws: TandemError.self) { try WakeStore(directory: directory) }
        try store.save(record(.retry))
        #expect(try store.load() == record(.retry))
        let attrs = try FileManager.default.attributesOfItem(atPath: directory.appending(path: "pending-wake.json").path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        try store.clear()
        try store.clear()
        #expect(try store.load() == nil)
    }

    @Test func interruptedWindowOrLaunchCanBeRetriedOrForgotten() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try WakeStore(directory: directory).save(record(.retry))
        let recovered = model()
        try recovered.restoreWake(in: directory)
        #expect(recovered.canRetryWake && !recovered.busy && !recovered.canSleep)
        #expect(recovered.message == "Pick up here")
        recovered.forgetWake()
        #expect(!recovered.canRetryWake)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "pending-wake.json").path))
    }

    @Test func interruptedPasteNeverReplays() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try WakeStore(directory: directory).save(record(.checkDraft))
        let recovered = model()
        try recovered.restoreWake(in: directory)
        recovered.retryWake()
        #expect(!recovered.canRetryWake && !recovered.busy)
        #expect(recovered.needsDraftReview && !recovered.toolsAvailable)
        recovered.sleep()
        #expect(!recovered.busy)
        #expect(recovered.message == "Pick up here")
        guard case .failed = recovered.stage else { Issue.record("Expected manual draft review"); return }
    }

    @Test func windowRecoveryRejectsReusedIDsAndChangedOwners() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WakeStore(directory: directory)
        let date = Date()
        let watch = SavedWake.Watch(windowID: 10, pid: 92, bundleID: "org.example.Test",
            launched: date, deadline: date.addingTimeInterval(60), stillSeconds: 20)
        let saved = record(.watching(watch))
        try store.save(saved)
        #expect(try store.load() == saved)
        let live = WindowRef(id: 10, app: "Example", title: "Changed", pid: 92, bundle: "org.example.Test")
        #expect(watch.matches(live, launchedAt: date))
        #expect(!watch.matches(live, launchedAt: date.addingTimeInterval(1)))
        #expect(!watch.matches(live, launchedAt: nil))
        var other = live
        other.pid += 1
        #expect(!watch.matches(other, launchedAt: date))
        other = live
        other.bundle = "org.example.Other"
        #expect(!watch.matches(other, launchedAt: date))
    }

    @Test func interruptedWriteKeepsLastCompleteRecord() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try WakeStore(directory: directory).save(record(.checkDraft))
        let temporary = directory.appending(path: "pending-wake.tmp")
        try Data("unfinished".utf8).write(to: temporary)
        let reopened = try WakeStore(directory: directory)
        #expect(try reopened.load() == record(.checkDraft))
        #expect(!FileManager.default.fileExists(atPath: temporary.path))
    }

    @Test func unreadableWakeDoesNotBecomeAnEmptyQueue() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WakeStore(directory: directory)
        try Data("broken".utf8).write(to: directory.appending(path: "pending-wake.json"))
        #expect(throws: DecodingError.self) { try store.load() }
    }

    @Test func transientLaunchFailureBacksOffAndStopsOnSuccess() async throws {
        var attempts = 0
        var delays: [Duration] = []
        let result = try await WakeRetry.launch(delay: { delays.append($0) }, note: { _ in }) {
            attempts += 1
            if attempts == 1 { throw TandemError("Transient") }
            return "open"
        }
        #expect(result == "open" && attempts == 2)
        #expect(delays == [.seconds(1)])
    }

    @Test func permanentLaunchFailureIsBounded() async {
        var attempts = 0
        var delays: [Duration] = []
        do {
            try await WakeRetry.launch(delay: { delays.append($0) }, note: { _ in }) { () -> Void in
                attempts += 1
                throw TandemError("Still closed")
            }
            Issue.record("Expected failure")
        } catch { #expect(error as? TandemError == TandemError("Still closed")) }
        #expect(attempts == 3)
        #expect(delays == [.seconds(1), .seconds(2)])
    }

    @Test func cancellationDoesNotRelaunch() async {
        var attempts = 0
        do {
            try await WakeRetry.launch(delay: { _ in Issue.record("Unexpected delay") }, note: { _ in }) { () -> Void in
                attempts += 1
                throw CancellationError()
            }
            Issue.record("Expected cancellation")
        } catch { #expect(error is CancellationError) }
        #expect(attempts == 1)
    }

    @Test func activationRequestsAreSpacedAndBounded() {
        #expect((0..<80).filter { WakeRetry.shouldActivate(at: $0) } == [0, 4, 12])
    }
}
