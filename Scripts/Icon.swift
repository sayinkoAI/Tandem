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
    let shades = [
        CGColor(red: 0.27, green: 0.80, blue: 1, alpha: 1),
        CGColor(red: 0.11, green: 0.49, blue: 1, alpha: 1),
        CGColor(red: 0.14, green: 0.20, blue: 0.80, alpha: 1),
    ]
    let gradient = CGGradient(colorsSpace: rgb, colors: shades as CFArray, locations: [0, 0.52, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 316, y: 940), end: CGPoint(x: 650, y: 82),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.setLineWidth(9)
    context.addPath(tile)
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.30))
    context.strokePath()
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.97))
    context.setLineWidth(29)
    context.setLineCap(.round)
    for (x, y) in [(243, 514), (424, 515), (600, 515), (781, 514)] {
        context.move(to: CGPoint(x: x, y: y))
        context.addLine(to: CGPoint(x: x < 512 ? 443 : 581, y: 318))
        context.strokePath()
    }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.move(to: CGPoint(x: 220, y: 503))
    context.addCurve(
        to: CGPoint(x: 804, y: 503), control1: CGPoint(x: 246, y: 869),
        control2: CGPoint(x: 778, y: 869))
    for (mid, x) in [(706, 604), (512, 420), (318, 220)] {
        context.addQuadCurve(to: CGPoint(x: x, y: 503), control: CGPoint(x: mid, y: 594))
    }
    context.fillPath()
    context.setFillColor(CGColor(red: 0.70, green: 0.94, blue: 1, alpha: 1))
    context.move(to: CGPoint(x: 420, y: 503))
    context.addQuadCurve(to: CGPoint(x: 512, y: 777), control: CGPoint(x: 420, y: 673))
    context.addQuadCurve(to: CGPoint(x: 604, y: 503), control: CGPoint(x: 604, y: 673))
    context.addQuadCurve(to: CGPoint(x: 420, y: 503), control: CGPoint(x: 512, y: 594))
    context.fillPath()
    for x in [391, 529] {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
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
