import AppKit
import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// An open window the owner or the agent can pick to wait on.
struct WindowRef: Hashable, Identifiable {
    let id: CGWindowID
    let app: String
    let title: String
    /// The owning process, also used to show the app’s icon beside the row.
    var pid: pid_t = 0
    /// The owning app's bundle identifier, so the owner's private apps can be left out.
    var bundle = ""

    var name: String { title.isEmpty ? app : "“\(title)” in \(app)" }

    static func == (left: Self, right: Self) -> Bool {
        left.id == right.id && left.pid == right.pid && left.bundle == right.bundle
    }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Decides when a run of frames has stopped changing.
///
/// A blinking cursor flips between two pictures forever, while a ticking clock,
/// a spinner or a video keeps producing new ones. So a window counts as still
/// while every frame matches one of at most two remembered pictures.
struct Stillness {
    /// How many pixels may differ before two frames count as different pictures.
    static let tolerance = 4
    /// How far apart two grey values must be to count as a differing pixel.
    static let contrast = 24

    private var references: [[UInt8]] = []
    private var since: Date?
    /// The longest the window sat unchanged before changing again. Logged after
    /// each watch to show whether the chosen stillness length was long enough.
    private(set) var longestGap: TimeInterval = 0
    private var held = false

    /// Ignore the current stillness. Nothing counts until the window changes again.
    mutating func hold() { held = true }
    var isHeld: Bool { held }

    /// Forget what was seen. Called when a look at the window fails, so time
    /// Tandem couldn’t see is never counted as time the window was still.
    mutating func reset() {
        references = []
        since = nil
    }

    /// Record a frame and return how long the window has been still.
    mutating func add(_ frame: [UInt8], at now: Date) -> TimeInterval {
        if let since, references.contains(where: { Self.same($0, frame) }) {
            return held ? 0 : now.timeIntervalSince(since)
        }
        // A real change ends a hold. The first look after a gap does not.
        if since != nil { held = false }
        if let since { longestGap = max(longestGap, now.timeIntervalSince(since)) }
        // A new picture restarts the clock. Keep the previous one so that an
        // alternating pair settles, but a third picture drops both.
        references = references.count == 1 ? references + [frame] : [frame]
        since = now
        return 0
    }

    static func same(_ left: [UInt8], _ right: [UInt8]) -> Bool {
        guard left.count == right.count else { return false }
        var differing = 0
        for index in left.indices where abs(Int(left[index]) - Int(right[index])) > contrast {
            differing += 1
            if differing > tolerance { return false }
        }
        return true
    }
}

/// Takes small grey pictures of one window. Nothing is stored or sent anywhere.
@MainActor
final class WindowWatcher {
    enum Sample {
        /// Grey pixels for comparing, and the picture itself in case the finish check is on.
        case frame([UInt8], CGImage)
        case gone
        case unavailable
    }

    static let width = 960

    static var hasAccess: Bool { CGPreflightScreenCaptureAccess() }

    static func requestAccess() {
        if !CGRequestScreenCaptureAccess(),
            let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(pane)
        }
    }

    /// Windows of ordinary apps on screen, leaving out Tandem and Skydive themselves.
    static func windows() async -> [WindowRef] {
        guard hasAccess,
            let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return [] }
        let skipped = [Bundle.main.bundleIdentifier, SignedProcess.skydive.rawValue]
        let found: [WindowRef] = content.windows.compactMap { window in
            guard window.windowLayer == 0, window.frame.width >= 200, window.frame.height >= 120,
                let app = window.owningApplication, !skipped.contains(app.bundleIdentifier),
                !app.applicationName.isEmpty,
                // Only ordinary apps. This leaves out system prompts and background helpers.
                NSRunningApplication(processIdentifier: app.processID)?.activationPolicy == .regular
            else { return nil }
            return WindowRef(
                id: window.windowID, app: app.applicationName, title: window.title ?? "", pid: app.processID,
                bundle: app.bundleIdentifier)
        }
        return arrange(found, frontToBack: frontToBack())
    }

    /// Put the window used most recently first, and drop an app’s untitled
    /// helper windows when it also has a titled one, so the list stays short.
    nonisolated static func arrange(_ windows: [WindowRef], frontToBack order: [CGWindowID]) -> [WindowRef] {
        let titled = Set(windows.filter { !$0.title.isEmpty }.map(\.app))
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return
            windows
            .filter { !$0.title.isEmpty || !titled.contains($0.app) }
            .enumerated()
            .sorted { left, right in
                let a = rank[left.element.id] ?? Int.max
                let b = rank[right.element.id] ?? Int.max
                return a == b ? left.offset < right.offset : a < b
            }
            .map(\.element)
    }

    /// Window IDs in stacking order, front first. Needs no permission.
    private static func frontToBack() -> [CGWindowID] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
    }

    private let id: CGWindowID
    private let filter: SCContentFilter
    private let configuration = SCStreamConfiguration()

    static func validateCapture(_ chosen: WindowRef, live: WindowRef, checkPrivacy: (WindowRef) throws -> Void)
        throws
    {
        try checkPrivacy(live)
        guard chosen == live, live.pid > 0 else {
            throw TandemError("That window changed owners. Pick another.")
        }
    }

    init(_ window: WindowRef, checkPrivacy: (WindowRef) throws -> Void) async throws {
        guard Self.hasAccess else {
            throw TandemError("Tandem needs Screen Recording access to wait on a window.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let match = content.windows.first(where: { $0.windowID == window.id }), match.frame.width > 0,
            let owner = match.owningApplication
        else {
            throw TandemError("That window is no longer open. Pick another.")
        }
        let live = WindowRef(
            id: match.windowID, app: owner.applicationName, title: match.title ?? "",
            pid: owner.processID, bundle: owner.bundleIdentifier)
        try Self.validateCapture(window, live: live, checkPrivacy: checkPrivacy)
        id = window.id
        filter = SCContentFilter(desktopIndependentWindow: match)
        configuration.width = Self.width
        configuration.height = max(1, Int(match.frame.height * CGFloat(Self.width) / match.frame.width))
        configuration.showsCursor = false
    }

    func sample() async -> Sample {
        do {
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: configuration)
            guard let pixels = Self.grey(image, width: configuration.width, height: configuration.height) else {
                return .unavailable
            }
            return .frame(pixels, image)
        } catch {
            let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            guard let content else { return .unavailable }
            return content.windows.contains { $0.windowID == id } ? .unavailable : .gone
        }
    }

    private static func grey(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}
