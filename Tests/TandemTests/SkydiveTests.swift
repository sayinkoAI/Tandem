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
