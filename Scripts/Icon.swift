// Build-time vector artwork. No icon downloads or template files.
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let rgb = CGColorSpaceCreateDeviceRGB()

func artwork(_ pixels: Int) throws -> Data {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    let tile = CGPath(
        roundedRect: CGRect(x: 92, y: 92, width: 840, height: 840),
        cornerWidth: 189, cornerHeight: 189, transform: nil)
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -12 * scale), blur: 26 * scale,
        color: CGColor(gray: 0.02, alpha: 0.24))
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()
    context.addPath(tile)
    context.clip()
    // The panel's own surface: near-black, lit from the top left.
    let shades = [
        CGColor(gray: 0.17, alpha: 1),
        CGColor(gray: 0.085, alpha: 1),
        CGColor(gray: 0.03, alpha: 1),
    ]
    let gradient = CGGradient(colorsSpace: rgb, colors: shades as CFArray, locations: [0, 0.52, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 316, y: 940), end: CGPoint(x: 650, y: 82),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let glow = CGGradient(
        colorsSpace: rgb,
        colors: [CGColor(gray: 1, alpha: 0.13), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(
        glow, startCenter: CGPoint(x: 300, y: 860), startRadius: 0, endCenter: CGPoint(x: 300, y: 860),
        endRadius: 620, options: [])
    // Fine grain, the same on every build.
    var seed: UInt64 = 7
    for _ in 0..<2600 {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let x = CGFloat((seed >> 33) % 840) + 92
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let y = CGFloat((seed >> 33) % 840) + 92
        context.setFillColor(CGColor(gray: 1, alpha: 0.05))
        context.fill(CGRect(x: x, y: y, width: 3, height: 3))
    }
    context.setLineWidth(9)
    context.addPath(tile)
    context.setStrokeColor(CGColor(red: 0.47, green: 0.98, blue: 0.27, alpha: 0.45))
    context.strokePath()
    context.setShadow(offset: .zero, blur: 30 * scale, color: CGColor(red: 0.47, green: 0.98, blue: 0.27, alpha: 0.35))
    context.setStrokeColor(CGColor(red: 0.47, green: 0.98, blue: 0.27, alpha: 1))
    context.setLineWidth(29)
    context.setLineCap(.round)
    for (x, y) in [(243, 514), (424, 515), (600, 515), (781, 514)] {
        context.move(to: CGPoint(x: x, y: y))
        context.addLine(to: CGPoint(x: x < 512 ? 443 : 581, y: 318))
        context.strokePath()
    }
    context.setFillColor(CGColor(red: 0.47, green: 0.98, blue: 0.27, alpha: 1))
    context.move(to: CGPoint(x: 220, y: 503))
    context.addCurve(
        to: CGPoint(x: 804, y: 503), control1: CGPoint(x: 246, y: 869),
        control2: CGPoint(x: 778, y: 869))
    for (mid, x) in [(706, 604), (512, 420), (318, 220)] {
        context.addQuadCurve(to: CGPoint(x: x, y: 503), control: CGPoint(x: mid, y: 594))
    }
    context.fillPath()
    for x in [391, 529] {
        context.setFillColor(CGColor(red: 0.47, green: 0.98, blue: 0.27, alpha: 1))
        context.fillEllipse(in: CGRect(x: x, y: 256, width: 104, height: 104))
    }
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    return bitmap.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let file = "icon_\(points)x\(points)\(scale == 1 ? "" : "@2x").png"
        try artwork(points * scale).write(to: output.appendingPathComponent(file))
    }
}
