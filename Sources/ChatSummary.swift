import AppKit

extension ChatPhase {
    var color: NSColor {
        switch self {
        case .approval: return .systemOrange
        case .input: return .systemYellow
        case .failed: return .systemRed
        case .thinking, .unread: return .systemBlue
        case .done: return .systemGreen
        case .interrupted, .unknown: return .secondaryLabelColor
        }
    }
}

final class ChatSummary: DockWidgetView {
    private let button = HitArea("ChatGPT activity")
    private lazy var icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chatAppID)
        .map { NSWorkspace.shared.icon(forFile: $0.path) }
    private let showIndicator = UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "show-process-indicators") as? Bool ?? true
    private var showing = false
    private var tick: CADisplayLink?
    private var flight: ChatIconFlight?
    private let dots = [CALayer(), CALayer(), CALayer()]
    var onVisibility: ((Bool) -> Void)?
    var usage: ChatUsage.Window? {
        didSet {
            guard oldValue != usage else { return }
            button.setAccessibilityHelp((usage.map { $0.description + ". " } ?? "") + "Option-click to see all chats")
            button.toolTip = usage?.description
            button.needsDisplay = true
        }
    }
    var onShow: (() -> Void)?
    var onOpen: ((ChatRow?) -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var hoverChanged: (() -> Void)?
    var snapshot = ChatSnapshot() {
        didSet {
            if snapshot == oldValue { return }
            if snapshot.rows.first?.phase != oldValue.rows.first?.phase ||
                snapshot.rows.first?.request != oldValue.rows.first?.request { setIconLift(0) }
            let link = snapshot.direct
            let action = link == nil ? "Open ChatGPT" : "Open this chat"
            button.action = { [weak self] in self?.onOpen?(link) }
            button.name = "\(snapshot.headline), \(snapshot.detail). \(action)"
            updateDots()
            button.needsDisplay = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(button)
        for dot in dots {
            dot.isHidden = true
            button.layer?.addSublayer(dot)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        button.action = { [weak self] in self?.onOpen?(nil) }
        button.optionAction = { [weak self] in self?.onShow?() }
        button.setAccessibilityHelp("Option-click to see all chats")
        button.secondary = { [weak self] event in self?.onMenu?(event) }
        button.onHover = { [weak self] _ in self?.hoverChanged?() }
        button.paint = { [weak self] r, hover, press in self?.drawSummary(r, hover, press) }
        button.startFrames = { [weak self] in self?.startFeedback() }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func displayOptionsChanged(_ note: Notification) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { setIconLift(0) }
        updateDots()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDots()
    }

    /// Animate just the three tiny layers. No display timer is required between
    /// pointer gestures, and there is no animation when the Dock is offscreen.
    func updateDots() {
        let h = bounds.height
        let scale = min(1.60, max(0.72, h / 78))
        let artRight = (h + DockMetrics.tile(forHeight: h))/2
        let origin = round(artRight + 8*scale)
        let baseline = bounds.midY + (h >= 52 ? round(10*scale) : 0)
        let size = round(3.5*scale)
        let shown = snapshot.rows.first?.phase == .thinking && bounds.width >= h + 66
        let animate = showing && shown && window?.isVisible == true && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (i,dot) in dots.enumerated() {
            dot.isHidden = !shown
            dot.frame = CGRect(x: origin+CGFloat(i)*round(6*scale), y: baseline-size/2, width: size, height: size)
            dot.cornerRadius = size/2
            dot.backgroundColor = effectiveAppearance.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua
                ? NSColor.white.cgColor : NSColor.black.cgColor
            dot.opacity = 0.5 + Float(i)*0.2
            if animate && dot.animation(forKey: "thinking") == nil {
                let pulse = CAKeyframeAnimation(keyPath: "opacity")
                pulse.values = [0.38, 0.96, 0.38, 0.38]
                pulse.keyTimes = [0, 0.22, 0.50, 1]
                pulse.duration = 1.28
                pulse.beginTime = CACurrentMediaTime() + Double(i)*0.14
                pulse.repeatCount = .infinity
                dot.add(pulse, forKey: "thinking")
            } else if !animate { dot.removeAnimation(forKey: "thinking") }
        }
    }

    private func startFeedback() {
        guard tick == nil, window?.isVisible == true else { return }
        let link = displayLink(target: self, selector: #selector(feedback(_:)))
        link.add(to: .main, forMode: .common)
        tick = link
    }

    @objc private func feedback(_ sender: CADisplayLink) {
        if window?.isVisible != true || !button.advance(sender.targetTimestamp) {
            sender.invalidate()
            tick = nil
        }
    }

    override func visibilityChanged(_ shown: Bool) {
        showing = shown
        onVisibility?(shown)
        if shown { updateDots() } else { stopFeedback() }
    }

    func stopFeedback() {
        setIconLift(0)
        tick?.invalidate()
        tick = nil
        button.cancelFeedback()
        for dot in dots { dot.removeAnimation(forKey: "thinking") }
    }

    override func layout() {
        super.layout()
        button.frame = bounds
        updateDots()
        button.needsDisplay = true
    }

    override var iconMidX: CGFloat { bounds.width < bounds.height + 66 ? bounds.midX : bounds.height/2 }

    /// Reuse one transparent surface for all the arcs. The only data drawn
    /// outside the glass are the app icon and its request glyph.
    func setIconLift(_ lift: CGFloat) {
        let h = bounds.height
        guard lift > 0, h > 0, let window, window.isVisible, !window.ignoresMouseEvents,
              let first = snapshot.rows.first, first.phase.needsYou, !button.isOver,
              !button.trackingPress, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            if let flight {
                flight.orderOut(nil)
                self.flight = nil
                button.needsDisplay = true
            }
            return
        }
        if flight?.frame.height != h {
            flight?.orderOut(nil)
            let phase = first.phase, possible = first.possible, image = icon
            let art = NSImage(size: NSSize(width:h, height:h), flipped:true) { rect in
                Self.drawIcon(image, in:rect, phase:phase, possible:possible, compact:false, press:0)
                return true
            }
            flight = ChatIconFlight(image:art, parent:window)
            button.needsDisplay = true
        }
        let local = CGRect(x:iconMidX-h/2, y:0, width:h, height:h)
        let base = window.convertToScreen(convert(local, to:nil))
        let scale = window.backingScaleFactor
        let point = CGPoint(x:base.minX, y:base.minY + (lift*scale).rounded()/scale)
        flight?.place(at:point, above:window)
    }

    // Budget the action before the decorative chevron. Increasing the panel
    // width must never remove letters from an action that already fits.
    static func fit(_ snapshot: ChatSnapshot, space: CGFloat, scale: CGFloat) -> (text: String, chevron: Bool) {
        let font = NSFont.systemFont(ofSize: max(10.5,12.5*scale), weight: .medium)
        let first = snapshot.rows.first
        let short = first?.possible == true ? "Check" : first?.phase.compactBadge ?? "ChatGPT"
        let request = first?.request == true ? first?.phase.badge : nil
        for candidate in [snapshot.detail, request, short].compactMap({ $0 }) {
            let w = ceil((candidate as NSString).size(withAttributes: [.font: font]).width)
            if w <= space { return (candidate, w + round(33*scale) <= space) }
        }
        return ("", false)
    }

    private static func drawIcon(_ icon: NSImage?, in box: NSRect, phase: ChatPhase?,
                                 possible: Bool, compact: Bool, press: CGFloat) {
        let h = box.height
        let scale = min(1.60, max(0.72, h / 78))
        let side = DockMetrics.tile(forHeight: h)
        let art = box.square(side)
        if let icon {
            icon.draw(in: art, from: .zero, operation: .sourceOver, fraction: 1 - 0.3*press,
                      respectFlipped: true, hints: nil)
        } else {
            symbol("bubble.left.and.bubble.right.fill", size: 24*scale, color: .labelColor, in: art)
        }
        if let phase, compact || phase.needsYou {
            let d = round(17*scale)
            let badge = CGRect(x: art.maxX-0.82*d, y: art.minY-0.06*d, width: d, height: d)
            badge.fillRound(possible ? .systemOrange : phase.needsYou ? .systemRed : phase.color, d/2)
            let glyph = possible ? "questionmark" : phase == .done ? "checkmark" : phase.icon
            symbol(glyph, size: 10*scale, in: badge)
        }
    }

    func drawSummary(_ box: NSRect, _ hover: CGFloat, _ press: CGFloat, previewLift: CGFloat? = nil) {
        let h = box.height
        let scale = min(1.60, max(0.72, h / 78))
        let compact = box.width < h + 66
        let cx = compact ? box.midX : h/2
        let iconBox = NSRect(x: cx-h/2, y:0, width:h, height:h)
        let art = iconBox.square(DockMetrics.tile(forHeight: h))
        let first = snapshot.rows.first
        let phase = first?.phase
        if flight == nil {
            Self.drawIcon(icon, in:iconBox.offsetBy(dx: 0, dy: -(previewLift ?? 0)), phase:phase, possible:first?.possible == true, compact:compact, press:press)
        }
        if showIndicator {
            NSRect(x: cx-2, y: h-8, width: 4, height: 4).fillRound(.labelColor.withAlphaComponent(0.63), 2)
        }
        if snapshot.limited {
            let notice = CGRect(x: art.minX, y: art.minY, width: round(13*scale), height: round(13*scale))
            notice.fillRound(.systemOrange, notice.width/2)
            symbol("questionmark",size:8*scale,color:.white,in:notice)
        }
        let limit = usage.flatMap { $0.active(at:Date()) ? $0 : nil }
        guard !compact else {
            if let limit { limit.drawBar(in:box,center:cx,width:h*0.45) }
            return
        }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if matchesDock {
            let shadow = NSShadow()
            shadow.shadowOffset = .zero
            shadow.shadowBlurRadius = 1.3
            shadow.shadowColor = (dark ? NSColor.black : .white).withAlphaComponent(0.45)
            shadow.set()
        }
        let x = round(art.maxX + 8*scale)
        let dot = round(8*scale)
        // The app badge already shows the approval hand. Give its space to the label.
        let inlinePhase = phase == .approval ? nil : phase
        let indent: CGFloat = inlinePhase == nil ? 0 : inlinePhase == .thinking ? round(22*scale) : dot*2 + round(4*scale)
        let end = box.maxX - round(12*scale)
        let fit = Self.fit(snapshot, space: end-x-indent, scale: scale)
        let wide = limit == nil && fit.chevron && box.width > h + 125*scale
        var right = end - (wide ? round(33*scale) : 0)
        var titleRight = right
        if let limit {
            let font = NSFont.systemFont(ofSize:max(10.5,12.5*scale),weight:.medium)
            let statusWidth = ceil((fit.text as NSString).size(withAttributes:[.font:font]).width)
            switch Self.usagePlacement(height:h,space:end-x,scale:scale,statusWidth:statusWidth+indent) {
            case .ring(let d):
                limit.drawRing(in:NSRect(x:end-d,y:box.midY-d/2,width:d,height:d))
                right = end-d-round(9*scale)
                titleRight = right
            case .inline(let w):
                limit.drawCaption(in:NSRect(x:end-w,y:box.midY-round(20*scale),width:w,height:round(21*scale)),scale:scale)
                titleRight = end-w-round(5*scale)
            case .bar:
                limit.drawBar(in:box,center:(x+end)/2-2,width:end-x-4,inset:round(8*scale))
            }
        }
        let primary = NSColor.labelColor.withAlphaComponent(0.96 - 0.25*press)
        let secondary = NSColor.labelColor.withAlphaComponent(0.74 - 0.2*press)
        let twoLines = h >= 52
        let baseline = twoLines ? box.midY + round(10*scale) : box.midY
        if twoLines {
            let title = CGRect(x: x, y: box.midY - round(20*scale), width: titleRight-x, height: round(21*scale))
            label(snapshot.headline, in: title, size: max(11.5, 14*scale), weight: .semibold, color: primary)
        }
        if let phase = inlinePhase {
            if phase == .thinking {
                // Bitmap previews have no Core Animation render server.
                if previewLift != nil {
                    let size = round(3.5*scale)
                    for i in 0..<3 {
                        let dot = CGRect(x:x+CGFloat(i)*round(6*scale),y:baseline-size/2,width:size,height:size)
                        dot.fillRound(.labelColor.withAlphaComponent(0.50+CGFloat(i)*0.2),size/2)
                    }
                }
            } else {
                let target = NSRect(x: x, y: baseline-dot, width: dot*2, height: dot*2)
                symbol(phase.icon, size: round(12*scale), color: phase.color, in: target)
            }
        }
        let textX = x + indent
        let status = CGRect(x: textX, y: baseline-round(10*scale), width: max(1,right-textX), height: round(20*scale))
        let detail = fit.text
        label(detail, in: status,
              size: max(10.5,12.5*scale), weight: .medium, color: twoLines ? secondary : primary)
        if wide {
            let rightBox = CGRect(x: right, y: 0, width: box.maxX-right-12*scale, height: h)
            if hover > 0 || press > 0 {
                rightBox.square(28*scale).fillRound(.labelColor.withAlphaComponent(0.09*hover+0.08*press), 14*scale)
            }
            symbol("arrow.up.right", size: 11*scale, color: .labelColor.withAlphaComponent(0.63+0.30*hover),
                   weight: .semibold, in: rightBox, offset: 0)
        }
    }
}

extension ChatSummary {
    enum UsagePlacement: Equatable {
        case ring(CGFloat), inline(CGFloat), bar
    }

    /// Never shorten a status or request to make room for a meter.
    static func usagePlacement(height: CGFloat, space: CGFloat, scale: CGFloat,
                               statusWidth: CGFloat) -> UsagePlacement {
        guard height >= 52 else { return .bar }
        let diameter = max(40,round(48*scale))
        if space >= diameter+round(9*scale)+max(68*scale,statusWidth) { return .ring(diameter) }
        let caption = max(51,round(57*scale))
        return space >= caption+round(5*scale)+61*scale ? .inline(caption) : .bar
    }
}

private extension ChatUsage.Window {
    var color: NSColor {
        if remaining <= 10 { return .systemRed }
        if remaining <= 25 { return .systemOrange }
        let dark = NSAppearance.currentDrawing().bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        return dark ? NSColor(srgbRed:0.37,green:0.92,blue:0.75,alpha:1) :
                      NSColor(srgbRed:0.02,green:0.48,blue:0.38,alpha:1)
    }

    func drawRing(in rect: NSRect) {
        let d = rect.width, stroke = d*0.076
        let ring = NSBezierPath(ovalIn:rect.insetBy(dx:stroke/2,dy:stroke/2))
        ring.lineWidth = stroke
        NSColor.labelColor.withAlphaComponent(0.15).setStroke()
        ring.stroke()
        if remaining > 0 {
            let path = NSBezierPath()
            path.appendArc(withCenter:NSPoint(x:rect.midX,y:rect.midY),radius:(d-stroke)/2,
                           startAngle:270,endAngle:270+3.6*Double(remaining))
            path.lineWidth = stroke
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        label("\(remaining)%",in:rect.offsetBy(dx:0,dy:-0.10*d),size:d*0.269,weight:.bold,
              color:.labelColor,centered:true)
        label("left",in:rect.offsetBy(dx:0,dy:0.165*d),size:d*0.208,weight:.medium,
              color:.labelColor.withAlphaComponent(0.76),centered:true)
    }

    func drawCaption(in rect: NSRect, scale: CGFloat) {
        let badge = rect.insetBy(dx:0,dy:1)
        badge.fillRound(color.withAlphaComponent(0.17),badge.height/2)
        label("\(remaining)% left",in:badge,size:max(9.5,11*scale),weight:.semibold,color:.labelColor,centered:true)
    }

    func drawBar(in rect: NSRect, center: CGFloat, width: CGFloat, inset: CGFloat = 3.5) {
        let track = NSRect(x:center-width/2,y:rect.maxY-inset,width:width,height:2)
        track.fillRound(.labelColor.withAlphaComponent(0.18),1)
        if remaining > 0 {
            var fill = track
            fill.size.width = max(1,width*CGFloat(remaining)/100)
            fill.fillRound(color,1)
        }
    }
}
