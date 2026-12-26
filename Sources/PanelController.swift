import AppKit

/// One companion surface next to the bottom Dock. The status menu remains
/// available for other orientations and screens without enough room.
@MainActor
final class DockPanel: NSObject {
    var onOpen: ((ChatRow?) -> Void)?
    var onList: (() -> Void)?
    var onSettings: (() -> Void)?
    var isVisible: Bool { panel.isVisible && slide.end == 1 }

    private let view = ChatSummary(frame: .zero)
    private lazy var panel = DockWidgetPanel(widget: view, label: "DockPing")
    private lazy var label = WidgetHoverPanel("DockPing")
    private var screen: NSScreen?
    private var dock = DockMetrics()
    private let geometry = DockWindowMonitor()
    private let row = LiveDockRow()
    private var follow = DockFollow()
    private var divider = DockDivider()
    private var slide = Slide()
    private var attention = ChatAttention()
    private var shelf = CGRect.zero
    private var target: CGRect?
    private var link: CADisplayLink?
    private var timer: Timer?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var watchUntil = 0.0
    private var left = false
    private var useAX = false
    private var overDock = false
    private var atEdge = false
    private var dragPreference: CGFloat?
    private var trackingMenu = false
    private var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var interval: Double { 1 / Double(max(60,screen?.maximumFramesPerSecond ?? 60)) }
    private var speed: Double { reduced ? 0.045 : follow.measured ?? dock.duration }

    override init() {
        super.init()
        view.onOpen = { [weak self] row in self?.onOpen?(row) }
        view.onShow = { [weak self] in self?.onList?() }
        view.onMenu = { [weak self] event in self?.showMenu(event) }
        view.hoverChanged = { [weak self] in self?.updateLabel() }
        row.changed = { [weak self] _ in self?.evaluate() }
        row.motion = { [weak self] fraction, rising in
            guard let self, self.dock.autoHide else { return }
            self.evaluate(motion: (fraction,rising))
        }
    }

    func update(snapshot: ChatSnapshot, usage: ChatUsage?, settings: Settings, bounce: Bool) {
        guard settings.enabled, !settings.quiet || snapshot.needsAttention else { hide(); return }
        var current = snapshot
        if settings.hideTitles { current.privateTitles = true }
        let changed = current.rows.first?.identity != view.snapshot.rows.first?.identity ||
            current.rows.first?.phase != view.snapshot.rows.first?.phase
        view.snapshot = current
        view.usage = settings.usage ? usage?.limiting(at: Date()) : nil
        left = settings.left
        let previous = useAX
        useAX = settings.accessibility && LiveDockRow.permitted
        if !useAX && previous { row.reset() }
        if timer == nil { start() }
        else { refresh() }
        if changed || !settings.bounce { attention = ChatAttention(); view.setIconLift(0) }
        // A request while hidden belongs in the menu bar. Do not unhide a
        // user's auto-hidden Dock or replay the alert on the next reveal.
        if bounce && settings.bounce && !reduced && isVisible {
            attention = ChatAttention()
            if attention.observe(current, at: CACurrentMediaTime(), visible: true, reduced: false) {
                animate()
            }
        }
    }

    func hide() {
        guard timer != nil else { return }
        timer?.invalidate()
        timer = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        reset()
        screen = nil
        view.snapshot = ChatSnapshot()
        view.usage = nil
    }

    private func closePanel() {
        label.hide()
        view.visibilityChanged(false)
        if panel.isVisible { panel.orderOut(nil) }
    }

    private func reset() {
        link?.invalidate()
        link = nil
        geometry.reset()
        row.reset()
        divider = DockDivider()
        dragPreference = nil
        follow = DockFollow()
        slide = Slide()
        attention = ChatAttention()
        target = nil
        watchUntil = 0
        overDock = false
        atEdge = false
        closePanel()
    }

    private func start() {
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for event in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
                      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                name: event, object: nil)
        }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDragged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] in self?.pointer($0) }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited]) { [weak self] in
            self?.pointer($0)
            return $0
        }
        let heartbeat = Timer(timeInterval: 1.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        heartbeat.tolerance = 0.18
        timer = heartbeat
        RunLoop.main.add(heartbeat, forMode: .common)
        displayChanged()
    }

    @objc private func displayChanged() {
        let p = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let current = screens.first { $0.frame.contains(p) } ?? NSScreen.main
        if current?.frame != screen?.frame { reset() }
        screen = current
        refresh()
    }

    @objc private func refresh() {
        guard timer != nil else { return }
        let previous = dock
        if !divider.active { dock = DockMetrics.read() }
        if previous.orientation != dock.orientation || previous.autoHide != dock.autoHide { reset() }
        guard dock.orientation == "bottom" else { return }
        if !dock.autoHide, let reserved = NSScreen.screens.first(where: { $0.visibleFrame.minY - $0.frame.minY >= 32 }),
           reserved.frame != screen?.frame {
            reset()
            screen = reserved
        }
        if useAX && !LiveDockRow.permitted { useAX = false; row.reset() }
        let changed = dock.iconCount != previous.iconCount || dock.iconSize != previous.iconSize
        watchRow(for: changed ? 0.75 : 0)
        evaluate()
    }

    private func watchRow(for duration: Double) {
        guard useAX, let screen else { return }
        row.watch(on: screen.frame, primaryTop: NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY, for: duration)
    }

    private func pointer(_ event: NSEvent) {
        guard timer != nil, dock.orientation == "bottom", let screen else { return }
        let p = NSEvent.mouseLocation
        if !screen.frame.contains(p), let next = NSScreen.screens.first(where: { $0.frame.contains(p) }),
           p.y <= next.frame.minY+2, dock.autoHide {
            displayChanged()
            return
        }
        let over = p.y >= screen.frame.minY-1 && p.y <= shelf.maxY+6 &&
            screen.frame.insetBy(dx:-1,dy:-1).contains(p)
        if !over && !overDock && !divider.needsSample && !atEdge { return }
        let edge = over && p.y <= screen.frame.minY+1.5
        let previous = divider.active
        // Feed back only preferences actually published by macOS. Reusing
        // the predicted size as the preference adds drift on each drag.
        if !previous { dragPreference = dock.iconSize }
        let down = event.type == .leftMouseDown || event.type == .leftMouseDragged ||
            (event.type == .mouseMoved && NSEvent.pressedMouseButtons & 1 != 0)
        if let size = divider.update(p, down:down, visible:isVisible, dock:dock, shelf:shelf,
                                     preference:dragPreference ?? dock.iconSize, deltaY:event.type == .leftMouseDragged ? event.deltaY : 0),
           row.latest == nil {
            dock.iconSize = size
        }
        if edge != atEdge || over != overDock || previous || divider.active {
            overDock = over
            atEdge = edge
            let duration = edge ? max(0.75, dock.delay+dock.duration+0.26) : max(0.36,speed+0.16)
            watchUntil = CACurrentMediaTime()+duration
            watchRow(for: duration)
            evaluate()
            animate()
        }
    }

    private func evaluate(motion: (fraction: CGFloat, rising: Bool)? = nil, draw: Bool = true) {
        guard timer != nil, let screen, dock.orientation == "bottom" else { return }
        let now = CACurrentMediaTime()
        let p = NSEvent.mouseLocation
        let frame = screen.frame
        let reserved = screen.visibleFrame.minY-frame.minY
        // A normally pinned Dock can still be hidden in a full-screen Space.
        let pinned = !dock.autoHide && reserved >= 32
        let sample: DockSample
        if pinned { sample = DockSample(visible:true) }
        else if let lift = row.lastLift { sample = DockSample(visible:lift > 0, changedAt:now) }
        else {
            sample = geometry.sample(on:frame,now:now) { [weak self] _ in self?.evaluate() }
        }
        shelf = row.latest ?? sample.bounds ?? dock.estimatedShelf(on:frame, visible:screen.visibleFrame, resizing:divider.active)
        target = dock.widgetFrame(shelf:shelf, visible:screen.visibleFrame, left:left)
        guard let target else {
            closePanel()
            slide = Slide()
            return
        }
        let inside = frame.insetBy(dx:-1,dy:-1).contains(p) && p.y <= shelf.maxY+4
        let edge = inside && p.y <= frame.minY+1.5
        let hovered = target.insetBy(dx:-6,dy:-6).contains(p)
        let reveal = follow.update(now:now, visible:sample.visible, atEdge:edge, overPlayer:hovered,
                                   override:pinned || trackingMenu, fallbackDelay:dock.delay, inDock:inside, duration:dock.duration)
        if !reveal && sample.visible == false {
            slide = Slide()
            if panel.isVisible { closePanel() }
            return
        }
        let next: CGFloat = reveal ? 1 : 0
        if next != slide.end {
            if !reveal {
                label.hide()
                attention = ChatAttention()
                view.setIconLift(0)
            }
            let start = !reveal ? follow.retreat ?? now : max(now-interval,sample.changedAt)
            if pinned { slide = Slide(start:1,end:1,began:now,duration:0) }
            else { slide.aim(next, now:start, speed:speed); animate() }
        }
        if let motion, !reduced, motion.rising == reveal, motion.fraction > 0 && motion.fraction < 1 {
            let elapsed = Slide.elapsed(at: reveal ? motion.fraction : 1-motion.fraction)
            slide = Slide(start:1-next, end:next, began:now-speed*elapsed, duration:speed)
            animate()
        }
        if draw { render(at:now) }
    }

    private func animate() {
        guard link == nil, let screen else { return }
        let displayLink = screen.displayLink(target:self, selector:#selector(tick(_:)))
        displayLink.add(to:.main,forMode:.common)
        link = displayLink
    }

    @objc private func tick(_ sender: CADisplayLink) {
        let now = CACurrentMediaTime()
        if now < watchUntil && (dock.autoHide || divider.active || slide.end == 0) { evaluate(draw:false) }
        let time = min(now+interval,max(now,sender.targetTimestamp))
        render(at:time)
        if now >= watchUntil && time >= slide.began+slide.duration && !attention.animating(at:time) {
            sender.invalidate()
            if sender === link { link = nil }
        }
    }

    private func render(at time: Double) {
        guard var frame = target else { return }
        let t = slide.value(time)
        if t <= 0 && slide.end == 0 {
            if panel.isVisible { closePanel() }
            return
        }
        if !reduced { frame.origin.y -= ((frame.height+10)*(1-t)).rounded() }
        let opacity = reduced ? t : 1
        panel.present(frame, resizingOn: divider.active && t == 1 ? screen?.frame : nil)
        if panel.alphaValue != opacity { panel.alphaValue = opacity }
        let pass = panel.usingResizeArea || t < 0.55
        if panel.ignoresMouseEvents != pass { panel.ignoresMouseEvents = pass }
        if !panel.isVisible { panel.orderFrontRegardless(); view.visibilityChanged(true) }
        let canBounce = t >= 0.999 && !reduced && !divider.active && !trackingMenu
        view.setIconLift(canBounce ? attention.lift(at:time, height:frame.height) : 0)
        updateLabel()
    }

    private func updateLabel() {
        if isVisible && !trackingMenu && !panel.ignoresMouseEvents &&
            panel.glassFrame.insetBy(dx:0,dy:-5).contains(NSEvent.mouseLocation) {
            label.show(above:panel.glassFrame,iconX:panel.glassFrame.minX+view.iconMidX)
        } else { label.hide() }
    }

    private func showMenu(_ event: NSEvent) {
        trackingMenu = true
        view.setIconLift(0)
        label.hide()
        let menu = NSMenu()
        menu.addItem(withTitle:"All Chats", action:#selector(listAction), keyEquivalent:"").target = self
        menu.addItem(withTitle:"DockPing Settings…", action:#selector(settingsAction), keyEquivalent:"").target = self
        NSMenu.popUpContextMenu(menu, with:event, for:view)
        trackingMenu = false
        evaluate()
    }
    @objc private func listAction() { onList?() }
    @objc private func settingsAction() { onSettings?() }
}
