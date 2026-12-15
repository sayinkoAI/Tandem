import AppKit
import SwiftUI
import Testing

@testable import Tandem

@MainActor
@Suite struct PanelTests {
    /// Set TANDEM_PREVIEWS to a folder to also save each state as a PNG.
    @Test func rendersEveryStage() throws {
        let stages: [(String, SleepModel.Stage, [String])] = [
            ("idle", .idle, []),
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
            ("paused", .paused, ["Sent with a Return key sent to Skydive", "Skydive paused for its usage limit"]),
            ("settings", .idle, []),
            ("failed", .failed("Skydive isn’t open. Open it, then try again."), []),
        ]
        for (name, stage, log) in stages {
            let model = SleepModel()
            model.stage = stage
            model.hasScreenAccess = true
            model.windows = [
                WindowRef(id: 1, app: "Rex", title: "tandem"), WindowRef(id: 2, app: "Chrome", title: "YouTube"),
            ]
            // The address first: setting it looks up the key saved for that address.
            model.endpoint = "https://example.com/v1/decisions"
            model.hasKey = name != "settings"
            model.checkEnabled = true
            model.showsSettings = name == "settings"
            if name == "idle" {
                model.trigger = .window(model.windows[0])
                model.criterion = "the test summary has printed"
            }
            if name == "watching" {
                model.trigger = .window(model.windows[0])
                model.stillFor = 8
            }
            model.log = log
            let renderer = ImageRenderer(
                content: SleepPanel(model: model, refreshes: false) {}.environment(\.colorScheme, .light))
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            #expect(image.size.width == SleepPanel.size.width)
            guard let folder = ProcessInfo.processInfo.environment["TANDEM_PREVIEWS"],
                let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                let png = bitmap.representation(using: .png, properties: [:])
            else { continue }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
