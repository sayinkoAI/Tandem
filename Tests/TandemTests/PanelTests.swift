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
            ("asleep", .asleep(until: Date().addingTimeInterval(42)), ["Asked Skydive to quit", "Skydive quit"]),
            (
                "finished", .finished("Message sent. Check Skydive for the reply."),
                ["Sent with the field’s Return action"]
            ),
            ("paused", .paused, ["Sent with a Return key sent to Skydive", "Skydive paused for its usage limit"]),
            ("failed", .failed("Skydive isn’t open. Open it, then try again."), []),
        ]
        for (name, stage, log) in stages {
            let model = SleepModel()
            model.stage = stage
            model.log = log
            let renderer = ImageRenderer(content: SleepPanel(model: model) {}.environment(\.colorScheme, .light))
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
