import AppKit
import ServiceManagement
import SwiftUI
import Testing

@testable import Tandem

@MainActor
@Suite struct PanelTests {
    private func makeModel(setupDone: Bool = true, skydiveOpen: Bool = true) -> (SleepModel, UserDefaults) {
        let suite = "tandem.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = SleepModel(defaults: defaults)
        model.setupDone = setupDone
        model.skydiveOpen = skydiveOpen
        return (model, defaults)
    }

    @Test func instructionsUseThirtySecondsRegardlessOfWindowSettings() {
        let (model, _) = makeModel()
        model.setStillSeconds(90)
        #expect(SleepModel.skydiveInstructions.contains(">30s"))
        #expect(SleepModel.skydiveInstructions.contains("Never open Settings"))
        #expect(model.stillSeconds == 90)
    }

    @Test func wakeModeDefaultsToTextPersistsAndResolvesVoice() {
        let (model, defaults) = makeModel()
        #expect(model.wakeMode == .text)
        #expect(!SleepModel.WakeMode.text.startsVoice(wasVoice: true))
        #expect(SleepModel.WakeMode.voice.startsVoice(wasVoice: false))
        #expect(SleepModel.WakeMode.match.startsVoice(wasVoice: true))
        #expect(!SleepModel.WakeMode.match.startsVoice(wasVoice: false))
        model.wakeMode = .voice
        #expect(SleepModel(defaults: defaults).wakeMode == .voice)
        model.wakeMode = .match
        #expect(SleepModel(defaults: defaults).wakeMode == .match)
    }

    @Test func settingsViewHasScrollableDocumentTallerThanViewport() {
        let (model, _) = makeModel()
        model.showsSettings = false
        let panel = FloatingPanel(model: model)
        panel.contentView?.layoutSubtreeIfNeeded()
        model.showsSettings = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.contentView?.layoutSubtreeIfNeeded()

        func findScrollViews(_ view: NSView) -> [NSScrollView] {
            var out: [NSScrollView] = []
            if let sv = view as? NSScrollView { out.append(sv) }
            for sub in view.subviews { out.append(contentsOf: findScrollViews(sub)) }
            return out
        }
        let svs = panel.contentView.map(findScrollViews) ?? []
        #expect(!svs.isEmpty)
        if let sv = svs.first, let doc = sv.documentView, let root = panel.contentView {
            #expect(doc.frame.height > sv.contentView.bounds.height)
            if let hit = root.hitTest(NSPoint(x: 200, y: 300)),
                let cg = CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -100, wheel2: 0, wheel3: 0),
                let ev = NSEvent(cgEvent: cg)
            {
                let before = sv.contentView.bounds.origin.y
                hit.scrollWheel(with: ev)
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                #expect(sv.contentView.bounds.origin.y > before)
            }
        }
    }

    @Test func stillnessDefaultsToFifteenAndRemembersWholeSeconds() {
        let (model, defaults) = makeModel()
        #expect(model.stillSeconds == 15 && model.stillSecondsDraft.isEmpty)
        model.setStillSeconds(1)
        #expect(model.stillSeconds == 5 && model.stillSecondsDraft == "5")
        model.setStillSeconds(30)
        #expect(model.stillSeconds == 30 && model.stillSecondsDraft.isEmpty)
        model.setStillSeconds(900)
        #expect(model.stillSeconds == 300)
        model.setStillSeconds(77)
        #expect(Trigger.stillLabel(model.stillSeconds) == "77 s")
        #expect(model.stillSecondsDraft == "77")
        model.stillSecondsDraft = " 120 "
        model.commitStillSecondsDraft()
        #expect(model.stillSeconds == 120 && model.stillSecondsDraft == "120")
        model.stillSecondsDraft = "999"
        model.commitStillSecondsDraft()
        #expect(model.stillSeconds == 300 && model.stillSecondsDraft == "300")
        model.stillSecondsDraft = "abc"
        model.commitStillSecondsDraft()
        #expect(model.stillSeconds == 300 && model.stillSecondsDraft == "300")
        model.selectWindow(WindowRef(id: 1, app: "Rex", title: "tests"))
        model.stage = .asleep(until: .now, watching: "Rex")
        model.setStillSeconds(15)
        #expect(model.stillSeconds == 300)
        #expect(SleepModel(defaults: defaults).stillSeconds == 300)
    }

    @Test func anAlreadyWorkingAgentKeepsTheNoteUntilDismissal() {
        let (model, _) = makeModel()
        model.hasAccess = true
        model.message = "Check the build"
        model.rememberQuit(bundle: URL(fileURLWithPath: "/test.app"), text: model.message) { true }
        model.stage = .notePending
        #expect(model.canRetryWake && !model.busy && !model.canSleep)
        #expect(!model.blocksQuit)
        model.forgetWake()
        #expect(model.message == "Check the build" && !model.canRetryWake && model.canSleep)
    }

    @Test func requiresAnExplicitWindowBeforePausing() {
        let (model, _) = makeModel()
        model.hasAccess = true
        model.hasScreenAccess = true
        model.choosingWindow = true
        #expect(!model.canSleep)
        model.selectWindow(WindowRef(id: 1, app: "Rex", title: "tests"))
        #expect(model.canSleep)
        model.chosenMissing = true
        #expect(!model.canSleep)
        model.selectTimer(.timer(minutes: 5))
        #expect(!model.windowMode && model.canSleep)
        model.hasAccess = false
        #expect(!model.canSleep)
        model.hasAccess = true
        model.skydiveOpen = false
        #expect(!model.canSleep)
    }

    @Test func helpersRespectScheduledWakesAndSettingsLock() {
        let (model, _) = makeModel()
        model.hasAccess = true
        model.stage = .asleep(until: .now, watching: nil)
        #expect(!model.toolsAvailable && model.blocksQuit)
        model.stage = .idle
        #expect(!model.blocksQuit)
        model.controllingSkydive = true
        #expect(!model.canSleep)
        model.controllingSkydive = false
        model.showsSettings = true
        model.keyDraft = "unsaved"
        #expect(!model.toolsAvailable)
        model.lockSettings()
        #expect(!model.showsSettings && model.keyDraft.isEmpty)
        #expect(model.toolsAvailable)
        model.tool = .speech
        model.speechText = "   "
        model.toggleSpeech()
        #expect(!model.speaking && !model.canSleep)
    }

    @Test func resignKeyLocksSettingsExceptDuringPickerOrAuthentication() {
        let (model, _) = makeModel()
        model.showsSettings = true
        model.pickingApps = true
        model.handlePanelResignKey()
        #expect(model.showsSettings)

        model.pickingApps = false
        model.authenticating = true
        model.handlePanelResignKey()
        #expect(model.showsSettings)

        model.authenticating = false
        model.handlePanelResignKey()
        #expect(!model.showsSettings)
    }

    @Test func awakeOptionsHonourKeepAwakeAndUseUserInitiated() {
        let timer = Trigger.timer(minutes: 5)
        let window = Trigger.window(WindowRef(id: 1, app: "Rex", title: "tests"))
        #expect(SleepModel.awakeOptions(for: timer, keepAwake: false) == nil)
        #expect(SleepModel.awakeOptions(for: window, keepAwake: false) == nil)

        let timerOptions = SleepModel.awakeOptions(for: timer, keepAwake: true)
        #expect(timerOptions?.contains(.idleSystemSleepDisabled) == true)
        #expect(timerOptions?.contains(.userInitiated) == true)
        #expect(timerOptions?.contains(.idleDisplaySleepDisabled) == false)

        let windowOptions = SleepModel.awakeOptions(for: window, keepAwake: true)
        #expect(windowOptions?.contains(.idleDisplaySleepDisabled) == true)
        #expect(windowOptions?.contains(.userInitiated) == true)
    }

    @Test func acceptedQuitKeepsRecoveryThroughLateTermination() {
        let (model, _) = makeModel()
        final class ProcessState { var terminated = false }
        let process = ProcessState()
        model.stage = .quitting
        model.rememberQuit(bundle: URL(fileURLWithPath: "/test.app"), text: "Resume") { process.terminated }
        model.stage = .failed("Quit timed out")
        model.retryWake()
        #expect(model.waitingForQuit && model.blocksQuit && !model.busy)
        process.terminated = true
        #expect(model.canRetryWake && !model.waitingForQuit)
        model.forgetWake()
        #expect(!model.blocksQuit)
    }

    @Test func cancelWaitStopsActiveTimerWithoutWakingSkydive() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tandem-cancel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        do {
            let store = try WakeStore(directory: dir)
            try store.save(
                SavedWake(
                    bundle: URL(fileURLWithPath: "/nonexistent/Skydive.app"),
                    message: "Keep this note",
                    text: "Keep this note [Tandem: cancelled test.]",
                    phase: .waiting(until: Date().addingTimeInterval(300), minutes: 5)))
        }

        let (model, _) = makeModel(skydiveOpen: false)
        try model.restoreWake(in: dir)
        #expect(model.busy && model.canRetryWake)
        model.cancelWait()
        for _ in 0..<20 where model.busy {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!model.busy && !model.canRetryWake)
        #expect(model.message == "Keep this note")
        #expect(model.toolStatus.contains("Wait cancelled"))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("pending-wake.json").path))
    }

    @Test func conditionBelongsToOneWindow() {
        let (model, _) = makeModel()
        var window = WindowRef(id: 1, app: "Rex", title: "tests", pid: 12)
        model.selectWindow(window)
        model.criterion = "Done"
        model.selectWindow(WindowRef(id: 1, app: "Rex", title: "progress", pid: 12))
        #expect(model.criterion == "Done")
        window.pid = 13
        model.selectWindow(window)
        #expect(model.criterion.isEmpty)
        model.criterion = "Done"
        model.selectWindow(WindowRef(id: 2, app: "Rex", title: "tests", pid: 13))
        #expect(model.criterion.isEmpty)
        model.criterion = "Done"
        model.checkSchedule = .periodic
        #expect(SleepModel.CheckSchedule.whenStill.pollInterval(seconds: 60) == nil)
        #expect(SleepModel.CheckSchedule.periodic.pollInterval(seconds: 60) == 60)
        #expect(SleepModel.CheckSchedule.periodic.pollInterval(seconds: 5) == 15)
        #expect(model.pollSeconds == 30 && model.pollSecondsDraft.isEmpty)
        model.setPollSeconds(5)
        #expect(model.pollSeconds == 15 && model.pollSecondsDraft == "15")
        model.setPollSeconds(120)
        #expect(model.pollSeconds == 120 && model.pollSecondsDraft.isEmpty)
        model.pollSecondsDraft = " 45 "
        model.commitPollSecondsDraft()
        #expect(model.pollSeconds == 45 && model.pollSecondsDraft == "45")
        model.pollSecondsDraft = "999"
        model.commitPollSecondsDraft()
        #expect(model.pollSeconds == 300 && model.pollSecondsDraft == "300")
        model.pollSecondsDraft = "not-a-number"
        model.commitPollSecondsDraft()
        #expect(model.pollSeconds == 300 && model.pollSecondsDraft == "300")
        // Switching schedules commits the outgoing draft instead of losing it.
        model.pollSecondsDraft = "75"
        model.selectCheckSchedule(.whenStill)
        #expect(model.pollSeconds == 75 && model.pollSecondsDraft == "75" && model.checkSchedule == .whenStill)
        model.stillSecondsDraft = "42"
        model.selectCheckSchedule(.periodic)
        #expect(model.stillSeconds == 42 && model.stillSecondsDraft == "42" && model.checkSchedule == .periodic)
        // Periodic cadence advances from scheduled slot without drifting by API latency.
        let t0 = Date(timeIntervalSince1970: 1_000)
        #expect(SleepModel.nextCheckTime(after: t0, now: t0.addingTimeInterval(10), interval: 30) == t0.addingTimeInterval(30))
        #expect(SleepModel.nextCheckTime(after: t0, now: t0.addingTimeInterval(35), interval: 30) == t0.addingTimeInterval(60))
        model.hasAccess = true
        model.hasScreenAccess = true
        model.endpoint = "https://example.com/v1/decisions"
        model.hasKey = true
        model.checkEnabled = true
        #expect(!model.needsCriterion && model.canSleep)
        model.criterion = "   "
        #expect(model.needsCriterion && !model.canSleep)
        model.checkSchedule = .whenStill
        #expect(!model.needsCriterion && model.canSleep)
        model.checkSchedule = .periodic
        model.selectTimer(.timer(minutes: 1))
        #expect(model.criterion.isEmpty && model.checkSchedule == .whenStill && !model.needsCriterion)
    }

    @Test func windowViewWithFinishCheckFitsWithoutScrolling() throws {
        let (model, _) = makeModel()
        model.hasAccess = true
        model.hasScreenAccess = true
        model.endpoint = "https://example.com/v1/decisions"
        model.hasKey = true
        model.checkEnabled = true
        model.windows = [WindowRef(id: 1, app: "Rex", title: "tandem")]
        model.trigger = .window(model.windows[0])
        model.criterion = "the test summary has printed"
        let panel = FloatingPanel(model: model)
        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        panel.contentView?.layoutSubtreeIfNeeded()

        func findScrollViews(_ view: NSView) -> [NSScrollView] {
            var out: [NSScrollView] = []
            if let sv = view as? NSScrollView { out.append(sv) }
            for sub in view.subviews { out.append(contentsOf: findScrollViews(sub)) }
            return out
        }
        let svs = panel.contentView.map(findScrollViews) ?? []
        let sv = try #require(svs.first)
        let doc = try #require(sv.documentView)
        #expect(doc.frame.height <= sv.contentView.bounds.height + 1)
        let note = try #require(svs.first { ($0.documentView as? NSTextView)?.isFieldEditor == false && $0.frame.height > 40 })
        let initial = note.convert(note.bounds, to: panel.contentView)
        for criterion in ["", String(repeating: "Check the results. ", count: 8)] {
            model.criterion = criterion
            model.message = criterion.isEmpty ? "" : String(repeating: "Long note. ", count: 60)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            panel.contentView?.layoutSubtreeIfNeeded()
            #expect(doc.frame.height <= sv.contentView.bounds.height + 1)
            #expect(note.convert(note.bounds, to: panel.contentView) == initial)
        }
    }

    @Test func captureChecksLiveOwnerAndPrivacy() throws {
        let (model, _) = makeModel()
        let chosen = WindowRef(id: 1, app: "Rex", title: "tests", pid: 12, bundle: "test.rex")
        var live = chosen
        live.bundle = "test.other"
        #expect(throws: TandemError.self) { try WindowWatcher.validateCapture(chosen, live: live) { _ in } }
        live = chosen
        live.pid = 13
        #expect(throws: TandemError.self) { try WindowWatcher.validateCapture(chosen, live: live) { _ in } }
        let current = WindowRef(id: 1, app: "Rex", title: "new", pid: 12, bundle: "test.rex")
        try WindowWatcher.validateCapture(chosen, live: current) { #expect($0.title == "new") }
        model.privateApps["test.rex"] = "Rex"
        #expect(throws: TandemError.self) {
            try WindowWatcher.validateCapture(chosen, live: current) { try model.validateNotPrivate(.window($0)) }
        }
    }

    @Test func privateAppsDropChosenWindowAtOnceAndRefuseWatch() throws {
        let (model, _) = makeModel()
        let rex = WindowRef(id: 1, app: "Rex", title: "tests", bundle: "com.example.rex")
        let safari = WindowRef(id: 2, app: "Safari", title: "Docs", bundle: "com.apple.Safari")
        model.windows = [rex, safari]
        model.selectWindow(rex)
        #expect(model.trigger == .window(rex))

        model.criterion = "Done"
        model.privateApps["com.example.rex"] = "Rex"
        #expect(model.criterion.isEmpty)
        #expect(model.windows == [safari])
        #expect(model.trigger != .window(rex))
        #expect(model.choosingWindow)
        #expect(!model.chosenMissing)

        #expect(throws: TandemError.self) { try model.validateNotPrivate(.window(rex)) }
        try model.validateNotPrivate(.window(safari))
        try model.validateNotPrivate(.timer(minutes: 1))
    }

    @Test func loginStatusExplainsRequiresApproval() {
        let (model, _) = makeModel()
        model.applyLoginStatus(.requiresApproval)
        #expect(!model.opensAtLogin)
        #expect(model.loginNeedsApproval)
        #expect(model.loginStatus.contains("Login Items"))

        model.applyLoginStatus(.enabled)
        #expect(model.opensAtLogin)
        #expect(!model.loginNeedsApproval)
        #expect(model.loginStatus.isEmpty)
    }

    @Test func serviceNameTrimsWhitespaceAndNotifiesOffClearsStatus() async {
        let (model, _) = makeModel()
        model.endpoint = "  https://api.example.com/v1/decisions \n"
        #expect(model.serviceName == "api.example.com")

        model.notifies = true
        model.notifies = false
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.notifyStatus.isEmpty)
    }

    @Test func clampedTopLeftKeepsPartiallyOffScreenAndRejectsOffAllScreens() {
        let main = NSRect(x: 0, y: 70, width: 1440, height: 800)
        let side = NSRect(x: 1440, y: 0, width: 1440, height: 900)
        let size = SleepPanel.size

        // Already inside: kept unchanged.
        #expect(
            FloatingPanel.clampedTopLeft(for: NSPoint(x: 100, y: 860), size: size, screens: [main])
                == NSPoint(x: 100, y: 860))
        // Past right and bottom edges: clamped onto screen instead of reset.
        #expect(
            FloatingPanel.clampedTopLeft(for: NSPoint(x: 1200, y: 780), size: size, screens: [main])
                == NSPoint(x: 1440 - size.width, y: 70 + size.height))
        // Past left and top edges: clamped onto screen.
        #expect(
            FloatingPanel.clampedTopLeft(for: NSPoint(x: -50, y: 920), size: size, screens: [main])
                == NSPoint(x: 0, y: 870))
        // Completely off screen (e.g. unplugged display): returns nil so it anchors to menu bar.
        #expect(FloatingPanel.clampedTopLeft(for: NSPoint(x: 3000, y: 800), size: size, screens: [main]) == nil)
        // Mostly on second display: clamped to the display with larger overlap.
        #expect(
            FloatingPanel.clampedTopLeft(for: NSPoint(x: 1400, y: 850), size: size, screens: [main, side])
                == NSPoint(x: 1440, y: 850))
        // Short display: panel height shrinks to stay inside the visible frame so the Pause button stays reachable.
        let short = NSRect(x: 0, y: 40, width: 1280, height: 680)
        let fitted = FloatingPanel.fittedSize(for: short)
        #expect(fitted.width == size.width && fitted.height == 664)
        let shortFrame = FloatingPanel.clampedFrame(
            for: NSPoint(x: 100, y: 720), preferredSize: size, screens: [short])
        #expect(shortFrame != nil && shortFrame!.height == 664 && shortFrame!.minY >= short.minY)
    }

    @Test func setupBlocksPausingUntilFinishedAndPersistsFlag() {
        let (model, defaults) = makeModel(setupDone: false, skydiveOpen: true)
        model.hasAccess = false
        #expect(model.inSetup)
        #expect(!model.canSleep)

        model.finishSetup()
        #expect(model.inSetup && !defaults.bool(forKey: "setupDone"))

        model.hasAccess = true
        // Still cannot pause while on the setup screen.
        #expect(!model.canSleep)
        model.finishSetup()
        #expect(!model.inSetup && model.setupDone && defaults.bool(forKey: "setupDone"))
        #expect(model.canSleep)

        // Reopening from Settings locks Settings and returns to setup.
        model.showsSettings = true
        model.openSetup()
        #expect(!model.showsSettings && model.inSetup && !model.canSleep)
    }

    /// Set TANDEM_PREVIEWS to a folder to also save each state as a PNG.
    @Test func rendersEveryStage() throws {
        let stages: [(String, SleepModel.Stage, [String])] = [
            ("setup", .idle, []),
            ("setupready", .idle, []),
            ("idle", .idle, []),
            ("timer", .idle, []),
            ("note", .idle, []),
            ("choose", .idle, []),
            ("permissions", .idle, []),
            (
                "asleep", .asleep(until: Date().addingTimeInterval(42), watching: nil),
                ["Asked Skydive to quit", "Skydive quit"]
            ),
            (
                "watching", .asleep(until: Date().addingTimeInterval(1700), watching: "Rex"),
                ["Asked Skydive to quit", "Skydive quit"]
            ),
            (
                "finished", .finished("Message sent. Check Skydive for the reply."),
                ["Sent with the field’s Return action"]
            ),
            ("working", .notePending, ["Skydive is already working. The note was not pasted."]),
            ("paused", .paused, ["Sent with a Return key sent to Skydive", "Skydive paused for its usage limit"]),
            ("settings", .idle, []),
            ("connected", .idle, []),
            ("speech", .idle, []),
            ("close", .idle, []),
            ("checkoff", .idle, []),
            ("checkready", .idle, []),
            ("failed", .failed("Skydive isn’t open. Open it, then try again."), []),
        ]
        for (name, stage, log) in stages {
            let (model, _) = makeModel(setupDone: name != "setup" && name != "setupready", skydiveOpen: true)
            model.stage = stage
            model.skydiveOpen = !model.busy
            model.hasAccess = name != "permissions" && name != "setup"
            model.hasScreenAccess = name != "setup"
            model.copiedInstructions = name == "setupready"
            model.choosingWindow = name == "choose"
            model.windows = [
                WindowRef(id: 1, app: "Rex", title: "tandem"), WindowRef(id: 2, app: "Chrome", title: "YouTube"),
            ]
            // The address first: setting it looks up the key saved for that address.
            model.endpoint = "https://example.com/v1/decisions"
            model.hasKey = name != "settings"
            model.checkEnabled = name != "checkoff"
            model.showsSettings = name == "settings" || name == "connected"
            if name == "speech" { model.tool = .speech }
            if name == "close" { model.tool = .close }
            if name == "working" {
                model.rememberQuit(bundle: URL(fileURLWithPath: "/test.app"), text: "Resume") { true }
            }
            if name == "note" || name == "working" {
                model.message = "I started the app build in Rex. Check the output and report any errors."
            }
            if name == "checkoff" || name == "checkready" { model.trigger = .window(model.windows[0]) }
            if name == "idle" {
                model.trigger = .window(model.windows[0])
                model.criterion = "the test summary has printed"
            }
            if name == "watching" {
                model.trigger = .window(model.windows[0])
                model.stillFor = 8
            }
            model.log = log
            // ImageRenderer substitutes placeholders for AppKit controls and scroll views.
            let host = panelSurface(SleepPanel(model: model, refreshes: false) {})
            host.frame = NSRect(origin: .zero, size: SleepPanel.size)
            host.layoutSubtreeIfNeeded()
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            #expect(image.size.height == SleepPanel.size.height)
            #expect(image.size.width == SleepPanel.size.width)
            guard let folder = ProcessInfo.processInfo.environment["TANDEM_PREVIEWS"],
                let png = image.representation(using: .png, properties: [:])
            else { continue }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
