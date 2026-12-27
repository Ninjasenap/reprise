// Regenerate from the repository root with swift Scripts/make-icon.swift.
import AppKit

let files = FileManager.default
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let output = root.appendingPathComponent("Packaging/Reprise.icns")
let iconset = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: false)
defer { try? files.removeItem(at: iconset) }

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
    let rgb = [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 }
    return CGColor(colorSpace: space, components: rgb + [alpha])!
}

func bitmap(_ side: Int) -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

// Four identical continuous corners on an 824-point face in a 1024-point canvas.
func face() -> CGPath {
    let path = CGMutablePath()
    for i in 0..<4 {
        let turn = CGAffineTransform(rotationAngle: CGFloat(i) * .pi / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y).applying(turn) }
        if i == 0 { path.move(to: p(0, -412)) }
        path.addLine(to: p(93, -412))
        path.addCurve(to: p(355, -355), control1: p(236, -412), control2: p(306, -404))
        path.addCurve(to: p(412, -93), control1: p(404, -306), control2: p(412, -236))
    }
    path.closeSubpath()
    return path
}

func render(_ pixels: Int) -> Data {
    let side = max(512, pixels)
    let c = bitmap(side)
    let scale = CGFloat(side) / 1024
    c.scaleBy(x: scale, y: scale)
    c.translateBy(x: 512, y: 512)
    func fill(_ shape: CGPath, _ upper: Int, _ lower: Int, _ start: CGPoint, _ end: CGPoint) {
        c.saveGState()
        c.addPath(shape)
        c.clip()
        let ramp = CGGradient(colorsSpace: space, colors: [ink(upper), ink(lower)] as CFArray, locations: nil)!
        c.drawLinearGradient(ramp, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    func shadow(_ shape: CGPath, color: Int, alpha: CGFloat, blur: CGFloat, offset: CGFloat = 0) {
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: offset * scale), blur: blur * scale, color: ink(color, alpha: alpha))
        c.addPath(shape)
        c.setFillColor(ink(color))
        c.fillPath()
        c.restoreGState()
    }

    let tile = face()
    shadow(tile, color: 0x08090c, alpha: 0.4, blur: 32, offset: -18)
    fill(tile, 0x393e47, 0x121418, CGPoint(x: -110, y: 405), CGPoint(x: 110, y: -345))
    c.addPath(tile)
    c.setLineWidth(4)
    c.setStrokeColor(ink(0xffffff, alpha: 0.17))
    c.strokePath()
    c.addPath(tile)
    c.clip()

    // The active sector is centred at two o'clock in the upward-positive drawing space.
    let small = pixels <= 32
    let halfAngle = CGFloat(small ? 24 : 26.5) * .pi / 180
    for index in 0..<6 {
        let angle = .pi / 2 - CGFloat(index) * .pi / 3
        let arc = CGMutablePath()
        arc.addArc(center: .zero, radius: 224, startAngle: angle - halfAngle,
                   endAngle: angle + halfAngle, clockwise: false)
        let band = arc.copy(strokingWithWidth: 140, lineCap: .butt, lineJoin: .round, miterLimit: 1)
        let shape = CGMutablePath()
        shape.addPath(band)
        shape.addPath(band.copy(strokingWithWidth: 12, lineCap: .round, lineJoin: .round, miterLimit: 1))
        if index == 1 {
            shadow(shape, color: 0xff8a4d, alpha: 0.8, blur: 62)
            fill(shape, 0xffe1c4, 0xff995d, CGPoint(x: 108, y: 212), CGPoint(x: 254, y: 15))
        } else {
            let y = 224 * sin(angle)
            fill(shape, 0xe9ebed, 0xa2abb6, CGPoint(x: -70, y: y + 100), CGPoint(x: 70, y: y - 100))
        }
    }

    // A crisp compass tip points to the selected sector.
    let tip = CGMutablePath()
    let turn = CGAffineTransform(rotationAngle: .pi / 6)
    tip.addLines(between: [CGPoint(x: 104, y: 0), CGPoint(x: -68, y: 77),
                           CGPoint(x: -42, y: 0), CGPoint(x: -68, y: -77)], transform: turn)
    tip.closeSubpath()
    fill(tip, 0xffe8d1, 0xffac79, CGPoint(x: 0, y: 62), CGPoint(x: 0, y: -80))

    let result = bitmap(pixels)
    result.interpolationQuality = .high
    result.draw(c.makeImage()!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return NSBitmapImageRep(cgImage: result.makeImage()!).representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try render(size * multiplier).write(to: iconset.appendingPathComponent(name))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", "-o", output.path, iconset.path]
try tool.run()
tool.waitUntilExit()
if tool.terminationStatus != 0 { exit(1) }
