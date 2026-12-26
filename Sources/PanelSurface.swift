import AppKit

/// AppKit points. The 68 and 78 pt shelves have the same corner, while
/// the 128 pt shelf bends over about 40 pt.
enum ShelfShape {
    static func radius(for height: CGFloat) -> CGFloat {
        min(height/2, max(31.25,height*0.31))
    }

    // Native continuous corners extend beyond their nominal radius.
    static func glassRadius(for height: CGFloat) -> CGFloat {
        radius(for: height) * 0.70
    }

    static func path(_ box: CGRect, cornerFraction: CGFloat? = nil, inset: CGFloat = 0) -> CGPath {
        let rect = box.insetBy(dx:inset,dy:inset)
        let curveRadius = cornerFraction.map { box.height*$0 } ?? radius(for:box.height)
        let r = max(0,min(rect.width/2,curveRadius-inset))
        let p = CGMutablePath()
        p.move(to: CGPoint(x: rect.minX+r, y: rect.minY))
        // Two tangent cubic segments per corner. Fitted to the 3.06 exponent
        // profile within 0.05 pt over the full range of supported Dock sizes.
        func corner(_ x: CGFloat, _ y: CGFloat, _ a: CGVector, _ b: CGVector) {
            func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                CGPoint(x: x+a.dx*u+b.dx*v, y: y+a.dy*u+b.dy*v)
            }
            p.addLine(to: point(1,0))
            p.addCurve(to: point(0.2027,0.2027), control1: point(0.716,0), control2: point(0.4054,0))
            p.addCurve(to: point(0,1), control1: point(0,0.4054), control2: point(0,0.716))
        }
        let left = CGVector(dx:-r,dy:0), right = CGVector(dx:r,dy:0)
        let up = CGVector(dx:0,dy:r), down = CGVector(dx:0,dy:-r)
        corner(rect.maxX,rect.minY,left,up)
        corner(rect.maxX,rect.maxY,down,left)
        corner(rect.minX,rect.maxY,right,down)
        corner(rect.minX,rect.minY,up,right)
        p.closeSubpath()
        return p
    }
}

/// Host all controls inside the system glass so it can respond to interaction.
enum DockGlass {
    static func make(content: NSView, interactive: Bool) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: content.frame)
            #if compiler(>=6.4)
            if #available(macOS 27.0, *) { glass.effectIsInteractive = interactive }
            #endif
            glass.contentView = content
            return glass
        }
        let effect = NSVisualEffectView(frame: content.frame)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.addSubview(content)
        return effect
    }

    static func setRadius(_ radius: CGFloat, on view: NSView) {
        if #available(macOS 26.0, *), let glass = view as? NSGlassEffectView {
            if glass.cornerRadius != radius { glass.cornerRadius = radius }
        } else {
            view.layer?.cornerRadius = radius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        }
    }
}

class DockWidgetView: Flipped {
    private lazy var reflection = DockReflection()
    var matchesDock = false {
        didSet {
            guard matchesDock != oldValue else { return }
            if matchesDock {
                layer?.insertSublayer(reflection.layer, at: 0)
                layoutReflection()
            } else {
                reflection.layer.removeFromSuperlayer()
            }
            updateLegibility()
        }
    }

    private func layoutReflection() {
        guard matchesDock else { return }
        reflection.layout(in: bounds, scale: window?.backingScaleFactor ?? 2)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutReflection()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if matchesDock { updateLegibility() }
    }

    func updateLegibility() {}
    var iconMidX: CGFloat { bounds.height/2 }
    func visibilityChanged(_ shown: Bool) {}

    override func layout() {
        super.layout()
        layoutReflection()
    }
}

class DockWidgetPanel: NSPanel {
    let widget: DockWidgetView
    private let backdrop: NSView
    var glassStyle: GlassStyle {
        didSet { if glassStyle != oldValue { refreshGlass() } }
    }

    @objc private func refreshGlass(_ notification: Notification? = nil) {
        let settings = NSWorkspace.shared
        guard #available(macOS 26.0, *), let glass = backdrop as? NSGlassEffectView else { return }
        let style = glassStyle.resolved(reduceTransparency: settings.accessibilityDisplayShouldReduceTransparency,
                                        increaseContrast: settings.accessibilityDisplayShouldIncreaseContrast)
        glass.style = style == .regular ? .regular : .clear
        glass.tintColor = style == .dock ? GlassStyle.dockTint : nil
        widget.matchesDock = style == .dock
    }

    private var laidOutSize: NSSize?
    private(set) var usingResizeArea = false

    var glassFrame: NSRect {
        backdrop.frame.offsetBy(dx: frame.minX, dy: frame.minY)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(widget: DockWidgetView, label: String, glassStyle: GlassStyle = .dock) {
        self.widget = widget
        self.glassStyle = glassStyle
        backdrop = DockGlass.make(content: widget, interactive: true)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 324, height: 78),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        // The standard panel shadow adds a black keyline beyond the glass.
        hasShadow = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let group = NSView(frame:NSRect(origin:.zero,size:frame.size))
        group.wantsLayer = true
        group.addSubview(backdrop)
        contentView = group
        setAccessibilityLabel(label)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshGlass(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refreshGlass()
        applySize(frame.size)
    }

    func applySize(_ size: NSSize, origin: NSPoint? = nil) {
        present(NSRect(origin: origin ?? glassFrame.origin, size: size))
    }

    /// Keep a steady, click-through window only while the divider is held.
    /// The glass and controls are always drawn at their true size. Changing
    /// their frames in a single transaction avoids a WindowServer resize on
    /// every step. Mouse-up returns to a tightly fitted, interactive panel.
    func present(_ rect: NSRect, resizingOn screen: NSRect? = nil) {
        // A fitted panel owns its whole content area. A reveal or a row
        // translation needs no view-tree queries, even for stationary slots.
        let current = frame
        if screen == nil && !usingResizeArea && current.size == rect.size && laidOutSize == rect.size {
            if current.origin != rect.origin { setFrameOrigin(rect.origin) }
            return
        }
        var outer = rect
        if let screen, usingResizeArea || glassFrame.size != rect.size {
            let half = NSRect(x: rect.midX >= screen.midX ? screen.midX : screen.minX,
                              y: screen.minY, width: screen.width/2, height: 165).integral
            if half.contains(rect) { outer = half }
        }
        let padded = outer != rect
        let local = rect.offsetBy(dx: -outer.minX, dy: -outer.minY)
        if current == outer && padded == usingResizeArea && laidOutSize == local.size {
            if backdrop.frame.origin != local.origin { backdrop.setFrameOrigin(local.origin) }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if padded != usingResizeArea {
            ignoresMouseEvents = padded
            usingResizeArea = padded
        }
        if current != outer { setFrame(outer, display: false, animate: false) }
        backdrop.frame = local
        DockGlass.setRadius(ShelfShape.glassRadius(for: local.height), on: backdrop)
        widget.frame = NSRect(origin: .zero, size: local.size)
        contentView?.layoutSubtreeIfNeeded()
        laidOutSize = local.size
    }
}

/// Keep the pointer centered on the logo. The label never captures mouse events.
final class WidgetHoverPanel: NSPanel {
    let caption: NSTextField
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(_ title: String) {
        caption = NSTextField(labelWithString: title)
        caption.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        caption.textColor = .labelColor
        caption.alignment = .center
        let width = ceil(caption.intrinsicContentSize.width + 22)
        let rect = NSRect(x: 0, y: 0, width: width, height: 34)
        super.init(contentRect: rect, styleMask: [.nonactivatingPanel, .borderless],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        ignoresMouseEvents = true
        hasShadow = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let wrapper = NSView(frame: rect)
        wrapper.wantsLayer = true
        let body = NSView(frame: rect)
        let glass = DockGlass.make(content: body, interactive: false)
        DockGlass.setRadius(10, on: glass)
        wrapper.addSubview(glass)
        // The small pointer belongs to the hover label alone.
        let bubble = NSBezierPath(roundedRect: NSRect(x:0,y:5,width:width,height:29), xRadius:10, yRadius:10)
        bubble.move(to: NSPoint(x: rect.midX-7, y: 6))
        bubble.line(to: NSPoint(x: rect.midX-1, y: 0.6))
        bubble.line(to: NSPoint(x: rect.midX+1, y: 0.6))
        bubble.line(to: NSPoint(x: rect.midX+7, y: 6))
        bubble.close()
        let mask = CAShapeLayer()
        mask.path = bubble.cgPath
        mask.frame = rect
        wrapper.layer?.mask = mask
        let h = caption.intrinsicContentSize.height
        caption.frame = NSRect(x: 0, y: 5 + round((29-h)/2), width: width, height: h)
        body.addSubview(caption)
        contentView = wrapper
        setAccessibilityElement(false)
    }
    func show(above widget: NSRect, iconX: CGFloat) {
        let origin = NSPoint(x: round(iconX-frame.width/2), y: widget.maxY+5)
        if frame.origin != origin { setFrameOrigin(origin) }
        if !isVisible { orderFrontRegardless() }
    }
    func hide() {
        if isVisible { orderOut(nil) }
    }
}
