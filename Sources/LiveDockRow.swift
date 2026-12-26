import AppKit
import ApplicationServices

/// Main-thread facade. All communication with the system Dock happens on
/// one private queue. A measurement remains authoritative until lost or reset.
final class LiveDockRow {
    static var permitted: Bool { AXIsProcessTrusted() }

    private var sampler: DockSampler?
    private var requestedUntil = 0.0
    private(set) var latest: NSRect?
    private(set) var lastLift: CGFloat?
    var changed: ((NSRect?) -> Void)?
    var motion: ((_ fraction: CGFloat, _ rising: Bool) -> Void)?

    /// Request one check or a brief burst. Repeated requests extend the burst.
    func watch(on screen: NSRect, primaryTop: CGFloat, for duration: Double = 0) {
        if sampler?.screen != screen || sampler?.primaryTop != primaryTop {
            reset()
            let reader = DockSampler(screen: screen, primaryTop: primaryTop)
            reader.deliver = { [weak self, weak reader] measured in
                guard let self, let reader, self.sampler === reader else { return }
                let row = measured.map { CGRect(x:$0.minX,y:screen.minY+5,width:$0.width,height:$0.height) }
                let prior = self.lastLift
                let lift = measured.map { Self.lift(of:$0,on:screen,primaryTop:primaryTop) }
                self.lastLift = lift
                if self.latest != row {
                    self.latest = row
                    self.changed?(row)
                }
                if let lift, prior != lift { self.motion?(lift, lift > (prior ?? 0)) }
            }
            sampler = reader
        }
        let now = CACurrentMediaTime()
        guard now+duration > requestedUntil && (now >= requestedUntil-0.08 || duration > 0.4) else { return }
        requestedUntil = now+duration
        sampler?.request(until: requestedUntil)
    }

    func reset() {
        sampler = nil
        latest = nil
        lastLift = nil
        requestedUntil = 0
    }

    /// When hidden, the AX list starts at the display edge. Raised, it
    /// includes five points of clearance above and below the visible glass.
    static func lift(of raw: CGRect, on screen: CGRect, primaryTop: CGFloat) -> CGFloat {
        min(1,max(0,(primaryTop-screen.minY-raw.minY)/(raw.height+10)))
    }

    static func shelf(from row: NSRect, on screen: NSRect, primaryTop: CGFloat, previous: NSRect? = nil) -> NSRect? {
        // Keep the settled layout independent of vertical motion. A moving
        // Dock must not cause the widget widths to be recomputed every tick.
        let fromBottom = primaryTop - screen.minY - row.minY
        guard (32...160).contains(row.size.height), row.size.width >= 40,
              row.minX >= screen.minX, row.maxX <= screen.maxX,
              (-2...row.height+20).contains(fromBottom) else { return nil }
        var x = row.minX
        if abs(row.midX-screen.midX) > 1 {
            // During a fast step, AX can pair the previous origin with the
            // new size. Only recover a known, centered row on this display.
            guard let previous, previous.minX == x, previous.width != row.width,
                  abs(previous.midX-screen.midX) <= 1, previous.minY == screen.minY+5,
                  abs(fromBottom-previous.height-10) <= 1 else { return nil }
            x = (screen.midX-row.width/2).rounded()
        }
        return NSRect(x: x, y: screen.minY+5, width: row.width, height: row.height)
    }
}

/// A busy main thread must not accumulate a queue of old Dock positions.
final class DockMailbox {
    private let lock = NSLock()
    private var pending: NSRect?
    private var scheduled = false

    func send(_ row: NSRect?, deliver: @escaping (NSRect?) -> Void) {
        let needsCallback = lock.withLock {
            pending = row
            if scheduled { return false }
            scheduled = true
            return true
        }
        guard needsCallback else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let latest = self.lock.withLock {
                self.scheduled = false
                return self.pending
            }
            deliver(latest)
        }
    }
}

/// The first miss starts the outage. An idle interval before the miss is
/// never evidence that the Dock is unresponsive.
struct DockReadContinuity {
    private var firstMiss: Double?
    mutating func received() { firstMiss = nil }
    mutating func unavailable(at now: Double) -> Bool {
        guard let firstMiss else {
            self.firstMiss = now
            return false
        }
        return now-firstMiss >= 0.18
    }
}

/// The Dock's AXList does not support moved/resized notifications here.
/// While the row is changing, sample it independently of the render clock
/// and deliver changes immediately. An idle widget has no sampling timer.
private final class DockSampler {
    let screen: NSRect
    let primaryTop: CGFloat
    var deliver: ((NSRect?) -> Void)?
    private let queue = DispatchQueue(label: "com.kirbybach.DockPing.dock-row", qos: .userInteractive)
    private let mailbox = DockMailbox()
    private let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
    private var list: AXUIElement?
    private var timer: DispatchSourceTimer?
    private var until = 0.0
    private var retryAfter = 0.0
    private var continuity = DockReadContinuity()
    private var last: NSRect?
    private var lastShelf: NSRect?

    init(screen: NSRect, primaryTop: CGFloat) {
        self.screen = screen
        self.primaryTop = primaryTop
    }

    func request(until deadline: Double) {
        queue.async { [weak self] in
            guard let self else { return }
            self.until = max(self.until, deadline)
            if self.timer == nil { self.tick() }
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        guard now >= retryAfter else { return }
        if list == nil { list = Self.findList() }
        if let list, let raw = read(list),
           var frame = LiveDockRow.shelf(from: raw, on: screen, primaryTop: primaryTop, previous: lastShelf) {
            continuity.received()
            lastShelf = frame
            frame.origin.y = raw.minY
            if last != frame {
                // Complete the transition even if a launch notification came
                // late or the press was outside the estimated divider bounds.
                if last != nil { until = max(until, now+0.18) }
                publish(frame)
            }
        } else if list == nil || continuity.unavailable(at: now) {
            continuity.received()
            // Isolated timeouts must not hand a live resize back to the pointer.
            retryAfter = now + (list == nil ? 1.5 : 0.15)
            list = nil
            lastShelf = nil
            publish(nil)
            until = 0
        } else {
            until = max(until, CACurrentMediaTime()+0.035)
        }
        if CACurrentMediaTime() >= until {
            timer?.cancel()
            timer = nil
        } else if timer == nil {
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + .milliseconds(5), repeating: .milliseconds(5),
                            leeway: .microseconds(500))
            source.setEventHandler { [weak self] in autoreleasepool { self?.tick() } }
            timer = source
            source.resume()
        }
    }

    private func publish(_ frame: NSRect?) {
        guard last != frame, let deliver else { return }
        last = frame
        mailbox.send(frame, deliver: deliver)
    }

    deinit { timer?.cancel() }

    private static func findList() -> AXUIElement? {
        guard LiveDockRow.permitted,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        guard AXUIElementSetMessagingTimeout(app, 0.12) == .success else { return nil }
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let roots = children as? [AXUIElement] else { return nil }
        for candidate in roots {
            guard AXUIElementSetMessagingTimeout(candidate, 0.05) == .success else { continue }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(candidate, kAXRoleAttribute as CFString, &role) == .success,
               role as? String == kAXListRole,
               AXUIElementSetMessagingTimeout(candidate, 0.020) == .success {
                return candidate
            }
        }
        return nil
    }

    private func read(_ list: AXUIElement) -> NSRect? {
        var result: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(list, attributes, [], &result) == .success,
              let values = result as? [AnyObject], values.count == 2,
              CFGetTypeID(values[0]) == AXValueGetTypeID(),
              CFGetTypeID(values[1]) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(values[0] as! AXValue, .cgPoint, &position),
              AXValueGetValue(values[1] as! AXValue, .cgSize, &size) else { return nil }
        return NSRect(origin: position, size: size)
    }
}
