import AppKit
import CoreGraphics

func sample(_ side: Int) -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  let context = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  let scale = CGFloat(side) / 1024
  context.cgContext.scaleBy(x: scale, y: scale)
  let face = NSBezierPath(
    roundedRect: NSRect(x: 95, y: 95, width: 834, height: 834), xRadius: 190, yRadius: 190)
  func tint(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
  }
  NSGraphicsContext.saveGraphicsState()
  context.cgContext.setShadow(
    offset: CGSize(width: 0, height: -14 * scale), blur: 19 * scale,
    color: NSColor.black.withAlphaComponent(0.35).cgColor)
  NSColor.black.setFill()
  face.fill()
  NSGraphicsContext.restoreGraphicsState()
  tint(0.031, 0.141, 0.169).setFill()
  face.fill()
  context.cgContext.translateBy(x: 95, y: 929)
  context.cgContext.scaleBy(x: 834.0 / 1254, y: -834.0 / 1254)
  tint(1, 0.98, 0.945).setFill()
  PingMark.bird().fill()
  tint(0.69, 0.98, 0.125).setFill()
  NSBezierPath(ovalIn: NSRect(x: 1005, y: 320, width: 132, height: 132)).fill()
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}

@main
enum IconBuilder {
  static func main() throws {
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    for size in [16, 32, 128, 256, 512] {
      for m in 1...2 {
        let path = out.appendingPathComponent("icon_\(size)x\(size)\(m == 2 ? "@2x" : "").png")
        try sample(size * m).write(to: path)
      }
    }

    // Assemble modern PNG icon elements directly, including Retina variants.
    func element(_ key: String, _ data: Data) -> Data {
      var size = UInt32(data.count + 8).bigEndian
      return Data(key.utf8) + withUnsafeBytes(of: &size) { Data($0) } + data
    }
    var icons = Data()
    for (index, size) in [16, 32, 128, 256, 512].enumerated() {
      for factor in 0...1 {
        let name = "icon_\(size)x\(size)\(factor == 1 ? "@2x" : "").png"
        let key = [
          ["icp4", "icp5", "ic07", "ic08", "ic09"], ["ic11", "ic12", "ic13", "ic14", "ic10"],
        ][factor][index]
        icons.append(element(key, try Data(contentsOf: out.appendingPathComponent(name))))
      }
    }
    try element("icns", icons).write(
      to: out.deletingPathExtension().appendingPathExtension("icns"), options: .atomic)
  }
}
