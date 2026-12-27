import AppKit

/// One companion surface next to the bottom Dock. The status menu remains
/// available for other orientations and screens without enough room.
@MainActor
final class DockPanel: NSObject {
    var onOpen: ((ChatRow?) -> Void)?
    var onList: (() -> Void)?
    var onSettings: (() -> Void)?
    // Deliver the same show/hide events as Tempo, including short Dock reveals.
    var onVisibility: ((Bool) -> Void)? {
        get { view.onVisibility }
        set { view.onVisibility = newValue }
    }
    func refreshAccess() {
        if followRequested { refresh() }
    }
    static let liveStatus = "Live Dock sizing active"
    var sizingStatus: String {
        if !followRequested { return "Pointer sizing" }
        if !LiveDockRow.permitted { return "Pointer sizing · Accessibility needed for live measurements" }
        return row.latest == nil ? "Pointer sizing" : Self.liveStatus
    }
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
    private var running = false
    private var heartbeat: Timer?
    private var lastSettingsCheck = 0.0
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var watchUntil = 0.0
    private var left = false
    private var gap = 8
    private var width = 324
    private var overflowed = false
    private var useAX = false
    private var overDock = false
    private var atEdge = false
    private let dockSettings = UserDefaults(suiteName: "com.apple.dock")
    private var lastPreferenceCheck = 0.0
    private var dragOrigin: CGFloat?
    private var release: DockRelease?
    private var resizeSamples = ResizeSamples()
    private var pendingLaunches: [String:Double] = [:]
    private var followRequested = false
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
        row.changed = { [weak self] measured in
            guard let self else { return }
            if let measured {
                self.dock.iconSize = DockMetrics.tile(forHeight: measured.height)
                self.release = nil
            }
            if measured == nil && !self.divider.active { self.refresh() }
            else { self.evaluate() }
        }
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
        let layoutChanged = left != settings.left || followRequested != settings.accessibility
            || gap != settings.dockGap || width != settings.widgetWidth
        if layoutChanged { overflowed = false }
        left = settings.left
        gap = settings.dockGap
        width = settings.widgetWidth
        followRequested = settings.accessibility
        if !running { start() }
        else if layoutChanged { refresh() }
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
        guard running else { return }
        running = false
        heartbeat?.invalidate()
        heartbeat = nil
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
        dragOrigin = nil
        release = nil
        resizeSamples = ResizeSamples()
        pendingLaunches.removeAll()
        follow = DockFollow()
        slide = Slide()
        attention = ChatAttention()
        target = nil
        overflowed = false
        watchUntil = 0
        overDock = false
        atEdge = false
        closePanel()
    }

    // Pointer approach, app lifecycle and the display link wake the Dock
    // immediately. Idle checks only reconcile missed events and settings.
    private func scheduleHeartbeat() {
        guard running, heartbeat == nil else { return }
        let idle = !isVisible && !overDock && !divider.active
        let interval = idle ? 0.65 : (divider.needsSample || overDock ? 0.085 : 0.24)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                self.heartbeat = nil
                if self.link == nil {
                    self.refreshSize(at: CACurrentMediaTime())
                    self.evaluate()
                }
                self.scheduleHeartbeat()
            }
        }
        timer.tolerance = interval*0.12
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    private func start() {
        running = true
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for event in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
                      NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                      NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(workspaceChanged(_:)),
                name: event, object: nil)
        }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDragged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] in self?.pointer($0) }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited]) { [weak self] in
            self?.pointer($0)
            return $0
        }
        displayChanged()
        scheduleHeartbeat()
    }

    @objc private func displayChanged() {
        let p = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let current = screens.first { $0.frame.contains(p) } ?? NSScreen.main
        if current?.frame != screen?.frame { reset() }
        screen = current
        refresh()
    }

    @objc private func workspaceChanged(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           let id = app.bundleIdentifier {
            if id == "com.apple.dock" { reset() }
            if note.name == NSWorkspace.willLaunchApplicationNotification && app.activationPolicy == .regular {
                pendingLaunches[id] = CACurrentMediaTime()+3
            }
            if note.name == NSWorkspace.didTerminateApplicationNotification ||
               note.name == NSWorkspace.didLaunchApplicationNotification {
                pendingLaunches.removeValue(forKey: id)
            }
        } else if note.name == NSWorkspace.didWakeNotification { reset() }
        refresh()
        if note.name != NSWorkspace.didActivateApplicationNotification { watchRow(for: 0.9) }
    }

    private func refresh() {
        guard running else { return }
        lastSettingsCheck = CACurrentMediaTime()
        let previous = dock
        let now = CACurrentMediaTime()
        pendingLaunches = pendingLaunches.filter { $0.value > now }
        dock = DockMetrics.read(launching: Set(pendingLaunches.keys))
        if divider.active || release != nil { dock.iconSize = previous.iconSize }
        if previous.orientation != dock.orientation || previous.autoHide != dock.autoHide { reset() }
        guard dock.orientation == "bottom" else { return }
        if !dock.autoHide, let reserved = NSScreen.screens.first(where: { $0.visibleFrame.minY - $0.frame.minY >= 32 }) {
            if reserved.frame != screen?.frame { reset() }
            screen = reserved
        }
        // Consent can be granted or revoked while Settings stays open.
        let permitted = followRequested && LiveDockRow.permitted
        if !permitted && useAX { row.reset() }
        useAX = permitted
        if let measured = row.latest { dock.iconSize = DockMetrics.tile(forHeight: measured.height) }
        let changed = dock.iconCount != previous.iconCount || dock.iconSize != previous.iconSize
        watchRow(for: changed ? 0.75 : 0)
        evaluate()
    }

    private func watchRow(for duration: Double) {
        guard useAX, dock.orientation == "bottom", let screen else { return }
        row.watch(on: screen.frame, primaryTop: NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY, for: duration)
    }

    private var preferredSize: CGFloat {
        let value = dockSettings?.double(forKey: "tilesize") ?? 0
        return (16...DockMetrics.maximumTile).contains(value) ? value : dock.iconSize
    }

    private func refreshSize(at now: Double) {
        if now-lastSettingsCheck > 4 && !divider.active { refresh() }
        // The Dock may take ownership of the drag. Keep sampling the divider
        // on the display clock even if mouseDragged events stop arriving.
        let down = NSEvent.pressedMouseButtons & 1 != 0
        if divider.needsSample || (down && isVisible) {
            followResize(at: NSEvent.mouseLocation, down: down, now: now)
        }
        let projected = resizeSamples.take()
        if divider.active || release != nil || (down && overDock && isVisible) {
            watchRow(for: 0.22)
        } else if (isVisible || !dock.autoHide) && now-lastPreferenceCheck > 0.08 {
            watchRow(for: 0)
        }
        if row.latest != nil {
            // A saved preference can lag or describe the unconstrained tile
            // size. It must never displace a row that macOS is still reporting.
            release = nil
            if now-lastPreferenceCheck > 0.08 { lastPreferenceCheck = now }
            return
        }
        if divider.active {
            if let projected { adoptSize(projected) }
            return
        }
        guard release != nil || now-lastPreferenceCheck > 0.012 else { return }
        lastPreferenceCheck = now
        let saved = preferredSize
        if release?.waiting(for: saved, at: now) == true {
            if let projected { adoptSize(projected) }
            return
        }
        adoptSize(saved)
        release = nil
    }

    private func adoptSize(_ size: CGFloat) {
        guard dock.iconSize != size else { return }
        dock.iconSize = size
    }

    private func followResize(at p: NSPoint, down: Bool, now: Double, deltaY: CGFloat = 0) {
        guard dock.orientation == "bottom" else { return }
        let wasActive = divider.active
        let wasHovering = divider.hovering
        if wasActive && !down {
            // The release can arrive between ticks. Include its last movement
            // if the system hasn't published a final frame or preference yet.
            if let last = divider.projectedSize(at: p.y, preference: preferredSize) { resizeSamples.submit(last) }
        }
        let size = divider.update(p, down: down, visible: isVisible,
                                  dock: dock, shelf: shelf, preference: preferredSize, deltaY: deltaY)
        if let size {
            if !wasActive {
                dragOrigin = dock.iconSize
                release = nil
                watchRow(for: 0.32)
                label.hide()
            }
            watchUntil = max(watchUntil, now+0.25)
            animate()
            resizeSamples.submit(size)
        } else if wasActive {
            release = DockRelease(original: dragOrigin ?? dock.iconSize, released: now)
            dragOrigin = nil
            watchUntil = max(watchUntil,now+0.4)
        } else if divider.hovering && isVisible {
            // The Dock can consume the entire gesture, including button-down.
            // Sample at refresh rate before it moves away from the press point.
            if !wasHovering { watchRow(for: 0.15) }
            animate()
        }
    }

    private func pointer(_ event: NSEvent) {
        guard running, dock.orientation == "bottom", let screen else { return }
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
        let now = CACurrentMediaTime()
        let previous = divider.active
        let down = event.type == .leftMouseDown || event.type == .leftMouseDragged ||
            (event.type == .mouseMoved && NSEvent.pressedMouseButtons & 1 != 0)
        if event.type == .leftMouseDown && !divider.active {
            followResize(at: p, down: false, now: now)
        }
        followResize(at: p, down: down, now: now, deltaY: event.type == .leftMouseDragged ? event.deltaY : 0)
        if edge != atEdge || over != overDock || previous != divider.active {
            overDock = over
            atEdge = edge
            let duration = edge ? max(0.75, dock.delay+dock.duration+0.26) : max(0.36,speed+0.16)
            watchUntil = max(watchUntil,now+duration)
            watchRow(for: duration)
            evaluate()
            animate()
        }
    }

    private func evaluate(motion: (fraction: CGFloat, rising: Bool)? = nil, draw: Bool = true) {
        guard running, let screen, dock.orientation == "bottom" else { return }
        let now = CACurrentMediaTime()
        let p = NSEvent.mouseLocation
        let frame = screen.frame
        let reserved = screen.visibleFrame.minY-frame.minY
        // A normally pinned Dock can still be hidden in a full-screen Space.
        let pinned = !dock.autoHide && reserved >= 32
        let sample: DockSample
        if let lift = row.lastLift {
            sample = DockSample(visible:pinned || lift > 0, changedAt:now)
        } else {
            let observed = geometry.sample(on:frame,now:now) { [weak self] _ in self?.evaluate() }
            sample = pinned ? DockSample(visible:true, bounds:observed.bounds) : observed
        }
        // A window sample can lag a divider drag. Use measured glass only
        // if it is the centered row on this display, never a fullscreen host.
        let resizing = divider.active || release != nil
        let actual = resizing ? nil : sample.centeredShelf(on:frame, reserved:pinned ? reserved : nil)
        shelf = row.latest ?? actual ?? dock.estimatedShelf(on:frame, visible:screen.visibleFrame, resizing:resizing)
        target = dock.widgetFrame(shelf:shelf, visible:screen.visibleFrame, left:left, overflowed:overflowed, gap:gap, width:width)
        overflowed = target == nil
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
        refreshSize(at: now)
        evaluate(draw:false)
        let time = min(now+interval,max(now,sender.targetTimestamp))
        render(at:time)
        let waitingForDrag = divider.hovering && isVisible
        if now >= watchUntil && time >= slide.began+slide.duration && !attention.animating(at:time)
            && !waitingForDrag && !divider.active && release == nil {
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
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
        menu.addItem(.sectionHeader(title:sizingStatus))
        menu.addItem(withTitle:"DockPing Settings…", action:#selector(settingsAction), keyEquivalent:"").target = self
        NSMenu.popUpContextMenu(menu, with:event, for:view)
        trackingMenu = false
        evaluate()
    }
    @objc private func listAction() { onList?() }
    @objc private func settingsAction() { onSettings?() }
}
