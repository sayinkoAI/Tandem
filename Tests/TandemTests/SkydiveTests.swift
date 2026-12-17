import ApplicationServices
import Testing

@testable import Tandem

/// A stand-in for an Accessibility element.
final class Node {
    var values: [String: Any]
    init(_ role: String, _ values: [String: Any] = [:], children: [Node] = []) {
        self.values = values
        self.values[kAXRoleAttribute] = role
        if !children.isEmpty { self.values[kAXChildrenAttribute] = children }
    }

    static func composer(placeholder: String = Skydive.placeholder, characters: Int = 0, enabled: Bool = true)
        -> Node
    {
        Node(
            kAXTextAreaRole,
            [
                kAXPlaceholderValueAttribute: placeholder, kAXNumberOfCharactersAttribute: characters,
                kAXEnabledAttribute: enabled,
            ])
    }
}

@Suite struct SkydiveTests {
    private func find(_ roots: [Node]) throws -> Node? {
        try Skydive.findComposer(in: roots) { $0.values[$1] }
    }

    @Test func typingLaunchTemporarilyOverridesVoiceAndRestores() {
        var stored: String? = "voice"
        var launch = Skydive.TypingLaunch.prepare(read: { stored }, write: { stored = $0 })
        #expect(launch != nil)
        #expect(launch?.wasVoice == true)
        #expect(stored == "text")
        launch?.restore()
        #expect(stored == "voice")
        // Restoring twice is a no-op.
        stored = "text"
        launch?.restore()
        #expect(stored == "text")
    }

    @Test func findsSpeakButtonOnlyWhenVoiceIsNotAlreadyActive() {
        func speak(_ roots: [Node]) -> Node? { Skydive.findSpeakButton(in: roots) { $0.values[$1] } }
        let button = Node(kAXButtonRole, [kAXDescriptionAttribute: "Speak to Skydive", kAXEnabledAttribute: true])
        let stop = Node(kAXButtonRole, [kAXDescriptionAttribute: "Stop Skydive", kAXEnabledAttribute: true])
        let launcher = Node(kAXWindowRole, children: [Node(kAXGroupRole, children: [stop, button])])
        #expect(speak([launcher]) === button)

        let mute = Node(kAXButtonRole, [kAXDescriptionAttribute: "Mute microphone", kAXEnabledAttribute: true])
        #expect(speak([Node(kAXGroupRole, children: [button, mute])]) == nil)

        let unmute = Node(kAXButtonRole, [kAXDescriptionAttribute: "Unmute microphone", kAXEnabledAttribute: true])
        #expect(speak([Node(kAXGroupRole, children: [button, unmute])]) == nil)

        button.values[kAXEnabledAttribute] = false
        #expect(speak([launcher]) == nil)
    }

    @Test func findsEnabledStartVoiceMenuItem() {
        let item = Node(kAXMenuItemRole, [kAXTitleAttribute: "Start Voice", kAXEnabledAttribute: true])
        let menuBar = Node(kAXMenuBarRole, children: [Node(kAXMenuRole, children: [item])])
        #expect(Skydive.findStartVoiceMenuItem(in: menuBar) { $0.values[$1] } === item)
        item.values[kAXEnabledAttribute] = false
        #expect(Skydive.findStartVoiceMenuItem(in: menuBar) { $0.values[$1] } == nil)
    }

    @Test func typingLaunchLeavesTextUntouchedAndRespectsExternalChanges() {
        var stored: String? = "text"
        var writes = 0
        #expect(Skydive.TypingLaunch.prepare(read: { stored }, write: { stored = $0; writes += 1 }) == nil)
        #expect(writes == 0)

        // Unset preference is switched to text, then cleared back to nil.
        stored = nil
        var unset = Skydive.TypingLaunch.prepare(read: { stored }, write: { stored = $0 })
        #expect(stored == "text")
        unset?.restore()
        #expect(stored == nil)

        // If Skydive or the user changed the mode before restore, do not clobber it.
        stored = "voice"
        var changed = Skydive.TypingLaunch.prepare(read: { stored }, write: { stored = $0 })
        #expect(stored == "text")
        stored = "custom"
        changed?.restore()
        #expect(stored == "custom")
    }

    @Test func findsTheEmptyComposerInsideNestedGroups() throws {
        let field = Node.composer()
        let window = Node(
            kAXWindowRole, [kAXModalAttribute: false],
            children: [Node(kAXGroupRole, children: [Node(kAXButtonRole), Node(kAXGroupRole, children: [field])])])
        #expect(try find([window]) === field)
    }

    /// The shape Skydive exposed in a live run on 15 December 2026.
    @Test func acceptsAComposerThatReportsNoEnabledState() throws {
        let field = Node(
            kAXTextAreaRole,
            [kAXPlaceholderValueAttribute: Skydive.placeholder, kAXNumberOfCharactersAttribute: 0])
        let launcher = Node(
            kAXWindowRole, [kAXSubroleAttribute: kAXSystemDialogSubrole, kAXModalAttribute: false],
            children: [Node(kAXGroupRole, children: [Node(kAXScrollAreaRole, children: [field])])])
        let backdrop = Node(kAXWindowRole, [kAXSubroleAttribute: kAXSystemDialogSubrole, kAXModalAttribute: false])
        #expect(try find([launcher, backdrop]) === field)
    }

    @Test func resolvesTheLiveEditorAfterContinue() throws {
        let replacement = Node.composer(placeholder: "Talk or type")
        #expect(try find([replacement]) == nil)
        replacement.values[kAXDescriptionAttribute] = "Instructions"
        #expect(try find([replacement]) === replacement)
        #expect(throws: TandemError.self) { try find([Node.composer(), replacement]) }
        replacement.values[kAXNumberOfCharactersAttribute] = 74
        #expect(try find([replacement]) == nil)
        let pasted = try Skydive.findComposer(in: [replacement], characters: 74) { $0.values[$1] }
        #expect(pasted === replacement)
        replacement.values[kAXSubroleAttribute] = kAXSecureTextFieldSubrole
        #expect(try Skydive.findComposer(in: [replacement], characters: 74) { $0.values[$1] } == nil)
    }

    @Test func workingVoiceLauncherStopsDeliveryEvenWhenItsEditorLooksReady() throws {
        let field = Node.composer(placeholder: "Talk or type")
        field.values[kAXDescriptionAttribute] = "Instructions"
        let working = Node(kAXUnknownRole, [kAXDescriptionAttribute: "Working"])
        let mic = Node(kAXButtonRole, [kAXDescriptionAttribute: "Mute microphone"])
        let group = Node(kAXGroupRole, children: [field, mic])
        #expect(try find([group]) === field)
        for focused in [false, true] {
            field.values[kAXFocusedAttribute] = focused
            for roots in [[group, working], [working, group]] {
                #expect(throws: Skydive.AlreadyWorking.self) { try find(roots) }
                let cleared = try Skydive.findComposer(in: roots, requireIdle: false) { $0.values[$1] }
                #expect(cleared === field)
            }
        }
        field.values[kAXNumberOfCharactersAttribute] = 74
        #expect(throws: Skydive.AlreadyWorking.self) {
            try Skydive.findComposer(in: [group, working], characters: 74) { $0.values[$1] }
        }
        #expect(try Skydive.findComposer(in: [group, working], requireIdle: false) { $0.values[$1] } == nil)
    }

    @Test func restoredDraftOrMissingEditorResetsConfirmation() {
        var confirmation = Skydive.ClearConfirmation()
        let samples = [true, true, true, true, false, true, true, true, true, true]
        let outcomes = samples.map { confirmation.observe(sameEditorEmpty: $0) }
        #expect(outcomes.dropLast().allSatisfy { !$0 })
        #expect(outcomes.last == true)
    }

    @Test func findsTheContinueButtonOnlyBesideTheUsageLabel() {
        func pause(_ roots: [Node]) -> Node? { Skydive.findUsagePause(in: roots) { $0.values[$1] } }
        let button = Node(kAXButtonRole, [kAXDescriptionAttribute: "Continue", kAXEnabledAttribute: true])
        let banner = Node(
            kAXGroupRole, children: [Node(kAXStaticTextRole, [kAXDescriptionAttribute: "Usage"]), button])
        let launcher = Node(
            kAXWindowRole,
            children: [
                Node(
                    kAXGroupRole,
                    children: [Node(kAXButtonRole, [kAXDescriptionAttribute: "Stop Skydive"]), banner])
            ])
        #expect(pause([launcher]) === button)

        let unrelated = Node(
            kAXWindowRole,
            children: [Node(kAXGroupRole, children: [Node(kAXButtonRole, [kAXDescriptionAttribute: "Continue"])])])
        #expect(pause([unrelated]) == nil)
        #expect(pause([]) == nil)
    }

    @Test func ignoresFieldsThatAreNotTheEmptyComposer() throws {
        let window = Node(
            kAXWindowRole,
            children: [
                Node.composer(placeholder: "Search"), Node.composer(characters: 4), Node.composer(enabled: false),
            ])
        #expect(try find([window]) == nil)
        #expect(try find([]) == nil)
    }

    @Test func focusedDraftIsDistinctFromAMissingEditor() throws {
        for hint in [Skydive.placeholder, "Talk or type"] {
            let field = Node.composer(placeholder: hint, characters: 2)
            field.values[kAXDescriptionAttribute] = "Instructions"
            field.values[kAXFocusedAttribute] = true
            #expect(throws: Skydive.ExistingDraft(count: 2)) {
                try Skydive.findComposer(in: [field], rejectDraft: true) { $0.values[$1] }
            }
            #expect(try Skydive.findComposer(in: [field], characters: 2) { $0.values[$1] } === field)
            field.values[kAXNumberOfCharactersAttribute] = 0
            #expect(try Skydive.findComposer(in: [field], rejectDraft: true) { $0.values[$1] } === field)
        }
    }

    @Test func workingTakesPriorityOverDraftWarning() {
        let busy = Node(kAXProgressIndicatorRole, [kAXDescriptionAttribute: "Working"])
        #expect(throws: Skydive.AlreadyWorking.self) {
            try Skydive.findComposer(in: [busy, Node.composer(characters: 2)], rejectDraft: true) { $0.values[$1] }
        }
    }

    @Test func neverTargetsAnotherEditorWhileADraftIsOpen() {
        let draft = Node.composer(characters: 3)
        let empty = Node.composer(placeholder: "Talk or type")
        empty.values[kAXDescriptionAttribute] = "Instructions"
        for roots in [[draft, empty], [empty, draft]] {
            #expect(throws: TandemError.self) { try find(roots) }
            #expect(throws: TandemError.self) {
                try Skydive.findComposer(in: roots, characters: 3) { $0.values[$1] }
            }
        }
    }

    @Test func incompleteScanCannotRuleOutAWorkingIndicator() {
        let busy = Node(kAXProgressIndicatorRole, [kAXDescriptionAttribute: "Working"])
        let roots = [busy] + Array(repeating: Node(kAXGroupRole), count: 4_000) + [Node.composer()]
        #expect(throws: TandemError.self) { try find(roots) }
    }

    @Test func refusesTwoCandidatesAndDialogs() {
        let twice = Node(kAXWindowRole, children: [Node.composer(), Node.composer()])
        #expect(throws: TandemError.self) { try find([twice]) }
        let sheet = Node(kAXWindowRole, children: [Node(kAXSheetRole), Node.composer()])
        #expect(throws: TandemError.self) { try find([sheet]) }
        let modal = Node(kAXWindowRole, [kAXModalAttribute: true], children: [Node.composer()])
        #expect(throws: TandemError.self) { try find([modal]) }
    }

    @Test func selectRunningDistinguishesNoneOneAndMultipleCopies() throws {
        #expect(try Skydive.selectRunning(["one"]) == "one")
        do {
            _ = try Skydive.selectRunning([String]())
            Issue.record("Expected closed error")
        } catch let error as TandemError {
            #expect(error.description.contains("isn’t open"))
        }
        do {
            _ = try Skydive.selectRunning(["first", "second"])
            Issue.record("Expected duplicate-copy error")
        } catch let error as TandemError {
            #expect(error.description.contains("More than one copy"))
        }
    }
}
