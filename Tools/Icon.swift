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
    tint(0.031, 0.141, 0.169).setFill()
    face.fill()
    context.cgContext.translateBy(x: 95, y: 929)
    context.cgContext.scaleBy(x: 834.0/1254, y: -834.0/1254)
    let swift = NSBezierPath()
    swift.move(to: NSPoint(x: 180, y: 223))
    swift.curve(to: NSPoint(x: 750, y: 497), controlPoint1: NSPoint(x: 417, y: 222), controlPoint2: NSPoint(x: 690, y: 300))
    swift.curve(to: NSPoint(x: 954, y: 435), controlPoint1: NSPoint(x: 827, y: 420), controlPoint2: NSPoint(x: 892, y: 414))
    swift.line(to: NSPoint(x: 1000, y: 435))
    swift.curve(to: NSPoint(x: 855, y: 657), controlPoint1: NSPoint(x: 899, y: 497), controlPoint2: NSPoint(x: 919, y: 529))
    swift.curve(to: NSPoint(x: 584, y: 1098), controlPoint1: NSPoint(x: 929, y: 837), controlPoint2: NSPoint(x: 743, y: 1004))
    swift.curve(to: NSPoint(x: 669, y: 752), controlPoint1: NSPoint(x: 673, y: 958), controlPoint2: NSPoint(x: 727, y: 789))
    swift.curve(to: NSPoint(x: 157, y: 1010), controlPoint1: NSPoint(x: 626, y: 717), controlPoint2: NSPoint(x: 440, y: 856))
    swift.curve(to: NSPoint(x: 435, y: 757), controlPoint1: NSPoint(x: 248, y: 932), controlPoint2: NSPoint(x: 355, y: 844))
    swift.curve(to: NSPoint(x: 122, y: 782), controlPoint1: NSPoint(x: 355, y: 743), controlPoint2: NSPoint(x: 241, y: 758))
    swift.curve(to: NSPoint(x: 561, y: 605), controlPoint1: NSPoint(x: 261, y: 710), controlPoint2: NSPoint(x: 477, y: 689))
    swift.curve(to: NSPoint(x: 180, y: 223), controlPoint1: NSPoint(x: 525, y: 461), controlPoint2: NSPoint(x: 383, y: 310))
    swift.close()
    tint(1, 0.98, 0.945).setFill()
    swift.fill()
    tint(0.69, 0.98, 0.125).setFill()
    NSBezierPath(ovalIn: NSRect(x: 1005, y: 320, width: 132, height: 132)).fill()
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
