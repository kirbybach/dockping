import AppKit

enum PingMark {
  static func bird() -> NSBezierPath {
    let swift = NSBezierPath()
    swift.move(to: NSPoint(x: 180, y: 223))
    swift.curve(
      to: NSPoint(x: 750, y: 497), controlPoint1: NSPoint(x: 417, y: 222),
      controlPoint2: NSPoint(x: 690, y: 300))
    swift.curve(
      to: NSPoint(x: 954, y: 435), controlPoint1: NSPoint(x: 827, y: 420),
      controlPoint2: NSPoint(x: 892, y: 414))
    swift.line(to: NSPoint(x: 1000, y: 435))
    swift.curve(
      to: NSPoint(x: 855, y: 657), controlPoint1: NSPoint(x: 899, y: 497),
      controlPoint2: NSPoint(x: 919, y: 529))
    swift.curve(
      to: NSPoint(x: 584, y: 1098), controlPoint1: NSPoint(x: 929, y: 837),
      controlPoint2: NSPoint(x: 743, y: 1004))
    swift.curve(
      to: NSPoint(x: 669, y: 752), controlPoint1: NSPoint(x: 673, y: 958),
      controlPoint2: NSPoint(x: 727, y: 789))
    swift.curve(
      to: NSPoint(x: 157, y: 1010), controlPoint1: NSPoint(x: 626, y: 717),
      controlPoint2: NSPoint(x: 440, y: 856))
    swift.curve(
      to: NSPoint(x: 435, y: 757), controlPoint1: NSPoint(x: 248, y: 932),
      controlPoint2: NSPoint(x: 355, y: 844))
    swift.curve(
      to: NSPoint(x: 122, y: 782), controlPoint1: NSPoint(x: 355, y: 743),
      controlPoint2: NSPoint(x: 241, y: 758))
    swift.curve(
      to: NSPoint(x: 561, y: 605), controlPoint1: NSPoint(x: 261, y: 710),
      controlPoint2: NSPoint(x: 477, y: 689))
    swift.curve(
      to: NSPoint(x: 180, y: 223), controlPoint1: NSPoint(x: 525, y: 461),
      controlPoint2: NSPoint(x: 383, y: 310))
    swift.close()
    return swift
  }

  // A template keeps the mark legible in light, dark and selected menu bars.
  static func menuImage(enabled: Bool, waiting: Bool) -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.saveGState()
      defer { context.restoreGState() }
      context.translateBy(x: -1, y: 20)
      context.scaleBy(x: 0.017, y: -0.017)
      NSColor.black.setFill()
      bird().fill()
      if enabled {
        let size: CGFloat = waiting ? 250 : 178
        let dot = NSBezierPath(
          ovalIn: NSRect(x: 1100 - size / 2, y: 310 - size / 2, width: size, height: size))
        dot.fill()
      } else {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 215, y: 184))
        slash.line(to: NSPoint(x: 1045, y: 1014))
        slash.lineCapStyle = .round
        slash.lineWidth = 200
        context.setBlendMode(.clear)
        slash.stroke()
        context.setBlendMode(.normal)
        slash.lineWidth = 85
        NSColor.black.setStroke()
        slash.stroke()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription =
      enabled ? (waiting ? "DockPing, needs attention" : "DockPing") : "DockPing, paused"
    return image
  }
}
