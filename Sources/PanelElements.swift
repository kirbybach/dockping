import AppKit

extension NSRect {
    func square(_ side: CGFloat, dy: CGFloat = 0) -> NSRect {
        NSRect(x: midX - side / 2, y: midY - side / 2 + dy, width: side, height: side)
    }

    func fillRound(_ color: NSColor, _ radius: CGFloat) {
        color.setFill()
        NSBezierPath(roundedRect: self, xRadius: radius, yRadius: radius).fill()
    }
}

func symbol(_ name: String, size: CGFloat, color: NSColor = .white,
            weight: NSFont.Weight = .medium, in rect: NSRect, offset: CGFloat = 0) {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    let target = NSRect(x: (rect.midX - base.size.width / 2 + offset).rounded(),
                        y: (rect.midY - base.size.height / 2).rounded(),
                        width: base.size.width, height: base.size.height)
    let img = NSImage(size: base.size, flipped: false) { r in
        base.draw(in: r)
        color.setFill()
        r.fill(using: .sourceIn)
        return true
    }
    img.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}

func label(_ string: String, in rect: NSRect, size: CGFloat, weight: NSFont.Weight,
           color: NSColor, centered: Bool = false) {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    style.alignment = centered ? .center : .natural
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
    let text = string.replacingOccurrences(of: "\n", with: " ") as NSString
    let h = ceil(text.size(withAttributes: attrs).height)
    text.draw(in: NSRect(x: rect.minX, y: (rect.midY - h / 2).rounded(),
                         width: max(0, rect.width), height: h + 1), withAttributes: attrs)
}

class Flipped: NSView {
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// Fast response on contact, a short ease out on release. A change of
/// direction starts at the current value, including rapid passes over a row.
struct Feedback {
    private(set) var value: CGFloat = 0
    private var from: CGFloat = 0
    private var target: CGFloat = 0
    private var began = 0.0
    private var duration = 0.0
    var moving: Bool { value != target }

    mutating func set(_ on: Bool, now: Double, duration seconds: Double) {
        let next: CGFloat = on ? 1 : 0
        guard next != target || seconds == 0 else { return }
        from = value
        target = next
        began = now
        duration = seconds
        if seconds == 0 { value = target }
    }

    mutating func tick(_ now: Double) {
        guard moving else { return }
        let t = min(1,max(0,(now-began)/max(duration,0.001)))
        value = t >= 1 ? target : target+(from-target)*pow(1-t,3)
    }
}

class InteractivePart: Flipped {
    var startFrames: (() -> Void)?
    var secondary: ((NSEvent) -> Void)?
    var onHover: ((Bool) -> Void)?
    private(set) var isOver = false
    private(set) var trackingPress = false
    private var highlight = Feedback()
    private var pressure = Feedback()
    var hover: CGFloat { highlight.value }
    var press: CGFloat { pressure.value }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // inVisibleRect follows every resize. Keep the same tracking area and
        // hover state instead of tearing them down on each layout pass.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited,
            .mouseMoved, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    func trackHover(_ over: Bool) {
        guard isOver != over else { return }
        isOver = over
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        highlight.set(over, now: CACurrentMediaTime(), duration: reduced ? 0 : (over ? 0.085 : 0.125))
        onHover?(over)
        refreshFeedback()
    }
    private func setPressure(_ down: Bool) {
        if down && press == 1 && !pressure.moving { return }
        if !down && (pressure.moving || press == 0) { return }
        let immediate = down || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        pressure.set(down, now: CACurrentMediaTime(), duration: immediate ? 0 : 0.11)
        refreshFeedback()
    }
    private func refreshFeedback() {
        needsDisplay = true
        if highlight.moving || pressure.moving { startFrames?() }
    }
    func advance(_ now: Double) -> Bool {
        guard highlight.moving || pressure.moving else { return false }
        highlight.tick(now)
        pressure.tick(now)
        needsDisplay = true
        return highlight.moving || pressure.moving
    }
    func cancelFeedback() {
        guard isOver || trackingPress || highlight.moving || pressure.moving || hover != 0 || press != 0 else { return }
        isOver = false
        trackingPress = false
        pressure = Feedback()
        highlight = Feedback()
        needsDisplay = true
    }
    func contains(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { trackHover(true) }
    override func mouseExited(with event: NSEvent) { trackHover(false) }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
        trackingPress = true
        trackHover(true)
        setPressure(true)
    }
    override func mouseDragged(with event: NSEvent) {
        guard trackingPress else { return }
        trackHover(contains(event))
        setPressure(isOver)
    }
    override func mouseUp(with event: NSEvent) {
        guard trackingPress else { return }
        trackingPress = false
        trackHover(contains(event))
        setPressure(false)
    }
    override func rightMouseDown(with event: NSEvent) {
        if let secondary { secondary(event) } else { super.rightMouseDown(with: event) }
    }
}

final class HitArea: InteractivePart {
    var action: (() -> Void)?
    var optionAction: (() -> Void)?
    private var pressedAction: (() -> Void)?
    var paint: ((NSRect, CGFloat, CGFloat) -> Void)?
    init(_ title: String = "") {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        name = title
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    var name = "" { didSet { if name != oldValue { setAccessibilityLabel(name) } } }
    override func accessibilityPerformPress() -> Bool { action?(); return action != nil }
    override func mouseDown(with event: NSEvent) {
        // Freeze the click destination before a new activity sample can
        // change the displayed chat while the pointer is still down.
        pressedAction = event.modifierFlags.contains(.option) ? (optionAction ?? action) : action
        super.mouseDown(with: event)
        if !trackingPress { pressedAction = nil }
    }
    override func cancelFeedback() {
        pressedAction = nil
        super.cancelFeedback()
    }
    override func mouseUp(with event: NSEvent) {
        guard trackingPress else { return }
        let chosen = pressedAction
        pressedAction = nil
        super.mouseUp(with: event)
        if isOver { chosen?() }
    }
    override func draw(_ dirtyRect: NSRect) { paint?(bounds, hover, press) }
}
