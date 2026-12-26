import AppKit
import CoreGraphics

let out = URL(fileURLWithPath: CommandLine.arguments[1])
func sample(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let scale = CGFloat(side) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let face = NSBezierPath(roundedRect: NSRect(x: 95, y: 95, width: 834, height: 834), xRadius: 190, yRadius: 190)
    func tint(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }
    NSGraphicsContext.saveGraphicsState()
    context.cgContext.setShadow(offset: CGSize(width: 0, height: -14*scale), blur: 19*scale,
                                color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill()
    face.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [tint(0.045, 0.052, 0.066), tint(0.056, 0.10, 0.106), tint(0.13, 0.22, 0.23)])?
        .draw(in: face, angle: 74)
    NSColor.white.withAlphaComponent(0.20).setStroke()
    face.lineWidth = 5
    face.stroke()
    let tray = NSBezierPath()
    tray.move(to: NSPoint(x: 260, y: 488))
    tray.line(to: NSPoint(x: 260, y: 380))
    tray.curve(to: NSPoint(x: 342, y: 298), controlPoint1: NSPoint(x: 260, y: 327), controlPoint2: NSPoint(x: 289, y: 298))
    tray.line(to: NSPoint(x: 682, y: 298))
    tray.curve(to: NSPoint(x: 764, y: 380), controlPoint1: NSPoint(x: 735, y: 298), controlPoint2: NSPoint(x: 764, y: 327))
    tray.line(to: NSPoint(x: 764, y: 488))
    tray.lineWidth = 76
    tray.lineCapStyle = .round
    NSColor.white.setStroke()
    tray.stroke()
    let dot = NSBezierPath(ovalIn: NSRect(x: 381, y: 490, width: 262, height: 262))
    NSGradient(starting: tint(0.64, 0.94, 0.23), ending: tint(0.87, 1, 0.47))?.draw(in: dot, angle: 90)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for m in 1...2 {
        let path = out.appendingPathComponent("icon_\(size)x\(size)\(m == 2 ? "@2x" : "").png")
        try sample(size*m).write(to: path)
    }
}

// Assemble modern PNG icon elements directly, including Retina variants.
func element(_ key: String, _ data: Data) -> Data {
    var size = UInt32(data.count + 8).bigEndian
    return Data(key.utf8) + withUnsafeBytes(of: &size) { Data($0) } + data
}
var icons = Data()
for (index,size) in [16,32,128,256,512].enumerated() {
    for factor in 0...1 {
        let name = "icon_\(size)x\(size)\(factor == 1 ? "@2x" : "").png"
        let key = [["icp4","icp5","ic07","ic08","ic09"],["ic11","ic12","ic13","ic14","ic10"]][factor][index]
        icons.append(element(key,try Data(contentsOf:out.appendingPathComponent(name))))
    }
}
try element("icns",icons).write(to:out.deletingPathExtension().appendingPathExtension("icns"),options:.atomic)
