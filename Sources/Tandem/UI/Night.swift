import AppKit
import SwiftUI

extension Color {
    /// Night-vision green: the one accent, for what is chosen and for the main action.
    static let lume = Color(red: 0.47, green: 0.98, blue: 0.27)
    static let signal = Color(red: 1, green: 0.31, blue: 0.29)
}

/// Tandem's two display faces. The wide face is the system's own expanded cut. The
/// monospaced face is Space Mono, bundled under the SIL Open Font License.
enum Typeface {
    /// Whether Space Mono could be loaded. Without it the system monospace is used.
    static let hasMono: Bool = {
        #if DEBUG
            // Tests and previews run outside the app bundle, so they read the fonts from the source tree.
            var source = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { source.deleteLastPathComponent() }
            source.appendPathComponent("Resources/Fonts")
        #endif
        for name in ["SpaceMono-Regular", "SpaceMono-Bold"] {
            var font = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            #if DEBUG
                font = font ?? source.appendingPathComponent("\(name).ttf")
            #endif
            guard let url = font else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return NSFont(name: "SpaceMono-Bold", size: 12) != nil && NSFont(name: "SpaceMono-Regular", size: 12) != nil
    }()
}

extension Font {
    /// Space Mono. It has two weights, so 600 and above is bold and anything lighter is regular.
    static func mono(_ size: CGFloat, _ weight: CGFloat = 600) -> Font {
        guard Typeface.hasMono else {
            return .system(size: size + 1, weight: weight >= 600 ? .semibold : .regular, design: .monospaced)
        }
        return .custom(weight >= 600 ? "SpaceMono-Bold" : "SpaceMono-Regular", fixedSize: size)
    }

    /// The wide, heavy face for the name on the panel.
    static func wide(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy).width(.expanded) }
}

extension NSImage {
    /// The same scalloped canopy and two riders as the application icon, simplified for the menu bar.
    /// The parachute. `beside` adds a small system symbol to its right and `text` a few
    /// characters, for the menu bar's states. With a colour, everything is drawn in it;
    /// without one the image is a template that follows the menu bar.
    static func tandemMark(
        size: CGFloat, beside symbol: String? = nil, text: String = "", colour: NSColor? = nil
    ) -> NSImage {
        let label = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size * 0.72, weight: .semibold),
                .foregroundColor: colour ?? .black,
            ])
        let labelSize = text.isEmpty ? .zero : label.size()
        let extra =
            symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }?
            .withSymbolConfiguration(.init(pointSize: size * 0.62, weight: .semibold))
        let symbolWidth = extra.map { $0.size.width + 4 } ?? 0
        let width = size + symbolWidth + (text.isEmpty ? 0 : labelSize.width + 5)
        let image = NSImage(size: NSSize(width: width, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            if let extra {
                extra.draw(
                    in: NSRect(
                        x: size + 4, y: (size - extra.size.height) / 2, width: extra.size.width,
                        height: extra.size.height))
                // Recolour the symbol, which draws in black.
                if let colour {
                    colour.set()
                    rect.fill(using: .sourceAtop)
                }
            }
            if !text.isEmpty {
                label.draw(at: NSPoint(x: size + symbolWidth + 5, y: (size - labelSize.height) / 2))
            }
            let ink = (colour ?? .black).cgColor
            ctx.scaleBy(x: size / 32, y: rect.height / 32)
            ctx.setFillColor(ink)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.9)
            ctx.setLineCap(.round)
            for x in [2, 11, 21, 30] {
                ctx.move(to: CGPoint(x: x, y: 17))
                ctx.addLine(to: CGPoint(x: x < 16 ? 12 : 20, y: 5))
                ctx.strokePath()
            }
            ctx.move(to: CGPoint(x: 0.5, y: 16))
            ctx.addCurve(
                to: CGPoint(x: 31.5, y: 16), control1: CGPoint(x: 2, y: 36), control2: CGPoint(x: 30, y: 36))
            for (mid, x) in [(26.25, 21.0), (16.0, 11.0), (5.75, 0.5)] {
                ctx.addQuadCurve(to: CGPoint(x: x, y: 16), control: CGPoint(x: mid, y: 21))
            }
            ctx.fillPath()
            for x in [9, 17] { ctx.fillEllipse(in: CGRect(x: x, y: 1, width: 6, height: 6)) }
            return true
        }
        image.isTemplate = colour == nil
        image.accessibilityDescription = "Tandem"
        return image
    }
}

/// Two clipped corners. The drawn edge and the clickable area use the same shape.
struct CutPanel: InsettableShape {
    var cut: CGFloat = 8
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> CutPanel {
        CutPanel(cut: cut, inset: inset + amount)
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let c = min(cut - inset * 0.586, r.height / 2, r.width / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.closeSubpath()
        return p
    }
}

/// Texture behind the controls: a fine grain, as on anodised metal, and a few
/// very faint contour lines low in one corner. Neither competes with the controls.
private struct Contours: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            // Grain. The same pattern every time, so the panel never shimmers.
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            func next() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(seed >> 40) / CGFloat(1 << 24)
            }
            for _ in 0..<5200 {
                let dot = CGRect(x: next() * w, y: next() * h, width: 1, height: 1)
                context.fill(Path(dot), with: .color(.white.opacity(0.018 + 0.04 * next())))
            }
            context.translateBy(x: w * 0.9, y: h * 0.8)
            for ring in 0..<18 {
                var path = Path()
                let r = CGFloat(14 + ring * 10)
                for step in 0...144 {
                    let a = CGFloat(step) * .pi / 72
                    let offset = 0.16 * sin(3 * a + r / 80) + 0.09 * cos(5 * a) + 0.035 * sin(9 * a + r / 45)
                    let x = r * (1 + offset) * cos(a)
                    let y = r * (1 + offset) * sin(a)
                    let point = CGPoint(x: x * 1.4 + y * 0.46, y: y * 0.68 - x * 0.34)
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.stroke(path, with: .color(Color.lume.opacity(ring % 5 == 0 ? 0.10 : 0.045)), lineWidth: 0.6)
            }
        }
        .drawingGroup()
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A plain hairline.
struct PanelRule: View {
    var body: some View {
        Rectangle().fill(.white.opacity(0.22)).frame(height: 1).accessibilityHidden(true)
    }
}

/// The visible outline and clickable area share a shape, including the padding around the label.
struct PanelButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var selected = false
    var primary = false
    var expand = false
    var height: CGFloat = 32
    var inset: CGFloat = 10

    var mode = false
    /// A key that ends something: a red outline, with the same face and lettering as the rest.
    var danger = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = CutPanel(cut: mode || primary ? 11 : 6)
        let destructive = configuration.role == .destructive
        // Hard-edged keys that sit only just proud of the panel: a crisp outline and a face
        // barely lit from above. Green marks what is chosen. The main action is solid green.
        let top: Color = primary ? .lume : selected ? .lume.opacity(0.20) : Color(white: 0.105)
        let bottom: Color =
            primary
            ? Color(red: 0.38, green: 0.88, blue: 0.21) : selected ? .lume.opacity(0.13) : Color(white: 0.07)
        // Every key is outlined in green: dim at rest, bright when chosen. Red is kept for quitting.
        // At rest the red and green outlines are equally faint, so neither looks heavier.
        let edge: Color =
            destructive ? .signal : danger ? .signal.opacity(0.6) : primary || selected ? .lume : .lume.opacity(0.5)
        configuration.label
            .lineLimit(1)
            .foregroundStyle(primary ? Color.black : selected ? .lume : .white)
            .padding(.horizontal, inset)
            .frame(minWidth: 30, maxWidth: expand ? .infinity : nil, minHeight: height)
            .background {
                // The shadow belongs to the key, not to the lettering on it.
                // Skip offscreen shadow passes on ordinary keys so scrolling stays smooth.
                let fill = shape.fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                if primary {
                    fill.shadow(color: Color.lume.opacity(0.2), radius: 5, y: 0)
                } else {
                    fill
                }
                if destructive { shape.fill(Color.signal.opacity(0.24)) }
            }
            .overlay(shape.fill(.white.opacity(configuration.isPressed ? 0.16 : 0)))
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            primary ? .white.opacity(0.85) : edge, edge.opacity(primary || selected ? 0.9 : 0.5),
                        ],
                        startPoint: .top, endPoint: .bottom), lineWidth: selected ? 1.4 : 1)
            )
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.42)
    }
}

extension View {
    func pianoGlass(showContours: Bool) -> some View {
        let edge = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return background {
            ZStack {
                // Dark graphite over the system's own blur, not a bright frost.
                Color(white: 0.075).opacity(0.80)
                RadialGradient(
                    colors: [.white.opacity(0.07), .clear], center: .topLeading, startRadius: 0, endRadius: 420)
                LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
                if showContours { Contours() }
            }
            .clipShape(edge)
            .drawingGroup()
        }
        .overlay {
            edge.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.5), .white.opacity(0.16)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1
            )
            .allowsHitTesting(false)
        }
    }

    func entryField() -> some View {
        // An inset well: darker than the panel, with a crisp rim lit along its lower edge.
        background(Color.black.opacity(0.5), in: CutPanel(cut: 8))
            .overlay(
                CutPanel(cut: 8).strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.14), .white.opacity(0.34)], startPoint: .top, endPoint: .bottom)
                )
                .allowsHitTesting(false))
    }
}

/// Put the content inside AppKit's glass so the window server samples the actual desktop.
@MainActor
func panelSurface<Content: View>(_ content: Content) -> NSView {
    let bounds = NSRect(origin: .zero, size: SleepPanel.size)
    let host = NSHostingView(rootView: content)
    host.appearance = NSAppearance(named: .darkAqua)
    host.frame = bounds
    host.autoresizingMask = [.width, .height]
    let surface: NSView
    if #available(macOS 26, *) {
        let glass = NSGlassEffectView(frame: bounds)
        glass.style = .regular
        glass.cornerRadius = 9
        // Regular glass frosts what is behind it. The tint keeps text readable over a bright desktop.
        glass.tintColor = NSColor.black.withAlphaComponent(0.66)
        glass.contentView = host
        surface = glass
    } else {
        let blur = NSVisualEffectView(frame: bounds)
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.material = .hudWindow
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 9
        blur.layer?.masksToBounds = true
        blur.addSubview(host)
        surface = blur
    }
    surface.appearance = NSAppearance(named: .darkAqua)
    return surface
}

/// Twelve luminous hour markers. The minute hand follows the selected timer duration.
struct TimerDial: View {
    let minutes: Int
    let selected: Bool

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let ink = selected ? Color.lume : .white.opacity(0.75)
            for mark in 0..<12 {
                let major = mark.isMultiple(of: 3)
                let width: CGFloat = major ? 2.6 : 1.45
                let rect = CGRect(x: -width / 2, y: -17, width: width, height: major ? 5 : 3)
                context.fill(Path(roundedRect: rect, cornerRadius: 0.7), with: .color(ink))
                context.rotate(by: .degrees(30))
            }
            context.rotate(by: .degrees(Double(minutes) * 6))
            context.fill(
                Path(roundedRect: CGRect(x: -1.1, y: -10, width: 2.2, height: 13), cornerRadius: 1),
                with: .color(ink))
            context.fill(Path(ellipseIn: CGRect(x: -2.4, y: -2.4, width: 4.8, height: 4.8)), with: .color(ink))
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

/// A simplified monochrome trace of the installed Skydive icon's two contours.
struct SkydiveMark: View {
    /// The colour of the traced lines.
    var tint: Color = .white

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 128, y: size.height / 128)
            var outer = Path()
            outer.move(to: CGPoint(x: 77, y: 12))
            outer.addCurve(
                to: CGPoint(x: 114, y: 50), control1: CGPoint(x: 102, y: 7), control2: CGPoint(x: 123, y: 27))
            outer.addCurve(
                to: CGPoint(x: 99, y: 99), control1: CGPoint(x: 133, y: 70), control2: CGPoint(x: 120, y: 94))
            outer.addCurve(
                to: CGPoint(x: 48, y: 114), control1: CGPoint(x: 91, y: 122), control2: CGPoint(x: 67, y: 130))
            outer.addCurve(
                to: CGPoint(x: 12, y: 77), control1: CGPoint(x: 24, y: 120), control2: CGPoint(x: 5, y: 100))
            outer.addCurve(
                to: CGPoint(x: 26, y: 26), control1: CGPoint(x: -3, y: 59), control2: CGPoint(x: 3, y: 34))
            outer.addCurve(
                to: CGPoint(x: 77, y: 12), control1: CGPoint(x: 34, y: 4), control2: CGPoint(x: 57, y: -3))
            outer.closeSubpath()
            var inner = Path()
            inner.move(to: CGPoint(x: 54, y: 46))
            inner.addLine(to: CGPoint(x: 81, y: 56))
            inner.addCurve(
                to: CGPoint(x: 80, y: 68), control1: CGPoint(x: 91, y: 59), control2: CGPoint(x: 89, y: 67))
            inner.addQuadCurve(to: CGPoint(x: 68, y: 81), control: CGPoint(x: 69, y: 69))
            inner.addCurve(
                to: CGPoint(x: 55, y: 81), control1: CGPoint(x: 66, y: 91), control2: CGPoint(x: 58, y: 91))
            inner.addLine(to: CGPoint(x: 45, y: 55))
            inner.addQuadCurve(to: CGPoint(x: 54, y: 46), control: CGPoint(x: 41, y: 42))
            inner.closeSubpath()
            context.fill(outer, with: .color(.black))
            for contour in [outer, inner] {
                context.stroke(contour, with: .color(tint), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }
}
