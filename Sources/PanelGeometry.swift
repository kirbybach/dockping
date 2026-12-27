import AppKit

// Dock preferences are read only. The pointer-based layout works without permissions.
struct DockMetrics {
    var iconSize: CGFloat
    let iconCount: Int
    var trailingCount = 1
    let autoHide: Bool
    let delay: Double
    let duration: Double
    let orientation: String
    let magnified: CGFloat

    init(size: CGFloat = 62, count: Int = 6, autoHide: Bool = true, delay: Double = 0.2,
         duration: Double = 0.15, orientation: String = "bottom", magnified: CGFloat = 0) {
        iconSize = max(16, min(Self.maximumTile, size))
        iconCount = max(2, count)
        self.autoHide = autoHide
        self.duration = min(1.5, max(0.03, duration))
        self.delay = max(0, min(delay, 1.5))
        self.orientation = orientation
        self.magnified = magnified
    }

    static func read(launching: Set<String> = []) -> DockMetrics {
        let d = UserDefaults(suiteName: "com.apple.dock") ?? .standard
        func rows(_ key: String) -> [[String: Any]] { d.array(forKey: key) as? [[String:Any]] ?? [] }
        let pins = rows("persistent-apps")
        let others = rows("persistent-others")
        var ids: Set<String> = ["com.apple.finder"]
        for pin in pins {
            if let id = (pin["tile-data"] as? [String:Any])?["bundle-identifier"] as? String { ids.insert(id) }
        }
        var count = 2 + pins.count + others.count // Finder and Trash
        if !d.bool(forKey: "static-only") {
            for id in launching where ids.insert(id).inserted { count += 1 }
            for application in NSWorkspace.shared.runningApplications where application.activationPolicy == .regular && !application.isTerminated {
                guard let id = application.bundleIdentifier ?? application.bundleURL?.path else { continue }
                if ids.insert(id).inserted { count += 1 }
            }
        }
        if d.object(forKey: "show-recents") == nil || d.bool(forKey: "show-recents") {
            count += min(3, rows("recent-apps").count)
        }
        let tile = d.object(forKey: "tilesize") == nil ? 54 : d.double(forKey: "tilesize")
        var settings = DockMetrics(size: tile, count: count, autoHide: d.bool(forKey: "autohide"),
                           delay: d.object(forKey: "autohide-delay") == nil ? 0.2 : d.double(forKey: "autohide-delay"),
                           duration: animationDuration(modifier: d.object(forKey: "autohide-time-modifier") == nil ? nil : d.double(forKey: "autohide-time-modifier")),
                           orientation: d.string(forKey: "orientation") ?? "bottom",
                           magnified: d.bool(forKey: "magnification") ? max(0, d.double(forKey: "largesize") - tile) : 0)
        settings.trailingCount = 1 + others.count
        return settings
    }

    // On this display the median exit-to-hidden interval is 38.7 ms at a 0.15 modifier.
    // The preference scales the system transition. It is not its duration in seconds.
    static func animationDuration(modifier: Double?) -> TimeInterval {
        guard let modifier else { return 0.24 }
        return min(1.5, max(0.03, modifier * (0.0387 / 0.15)))
    }

    static let maximumTile: CGFloat = 130
    static let tileSpacing: CGFloat = 4

    static func tile(forHeight height: CGFloat) -> CGFloat {
        max(16, height - (height < 64 ? 16 : 20))
    }

    // One divider occupies 45% of a tile pitch. Keep the fractional width
    // until both screen coordinates have been rounded, including odd widths.
    private func halfWidth(tile: CGFloat) -> CGFloat {
        let pitch = tile + Self.tileSpacing
        return (CGFloat(iconCount) + 0.45) * pitch / 2 + endInset(tile: tile)
    }

    private func endInset(tile: CGFloat) -> CGFloat {
        // At the drag limit the system adds a final point on each end.
        tile + Self.tileSpacing < 50 ? 3 : (tile == Self.maximumTile ? 9 : 8)
    }

    private func rowHeight(tile: CGFloat) -> CGFloat {
        tile + (tile + Self.tileSpacing < 50 ? 16 : 20)
    }

    func estimatedShelf(on screen: NSRect, visible: NSRect, resizing: Bool = false) -> NSRect {
        let limit = (screen.width-18)/2
        var tile = iconSize
        if halfWidth(tile: tile) > limit {
            var lo = 16, hi = Int(tile)
            while lo < hi {
                let mid = (lo+hi+1)/2
                if halfWidth(tile: CGFloat(mid)) <= limit { lo = mid }
                else { hi = mid-1 }
            }
            tile = CGFloat(lo)
        }
        let reserved = visible.minY-screen.minY
        // The work area may include an extra point above the visible glass.
        // Keep the nominal size if it already accounts for the reservation.
        if !resizing && !autoHide && orientation == "bottom" && reserved >= 37 &&
            abs(reserved-5-rowHeight(tile: tile)) > 1 {
            tile = min(Self.maximumTile, Self.tile(forHeight: reserved-5))
        }
        let half = min(limit, halfWidth(tile: tile))
        let left = (screen.midX-half).rounded()
        let right = (screen.midX+half).rounded()
        let height = rowHeight(tile: tile)
        return NSRect(x: left, y: screen.minY+5, width: right-left, height: height)
    }

    func dividerX(_ shelf: NSRect) -> CGFloat {
        // The number of app icons can be stale during a launch. Anchor
        // the divider to the measured Trash end of the row instead.
        let tile = Self.tile(forHeight: shelf.height)
        let pitch = tile + Self.tileSpacing
        return shelf.maxX - endInset(tile: tile) - (CGFloat(trailingCount)+0.225)*pitch
    }


    /// The single-widget case of the Dock layout. Never wrap this widget
    /// into application content. The menu bar remains available on overflow.
    func widgetFrame(shelf: CGRect, visible: CGRect, left: Bool, overflowed: Bool = false,
                     gap: Int = 8, width: Int = 324) -> CGRect? {
        guard orientation == "bottom" else { return nil }
        let ids = [0]
        return WidgetPlacer(dock:self, shelf:shelf, screen:visible, visible:visible, dockGap:CGFloat(gap), spacing:8)
            .frames(left:left ? ids : [], right:left ? [] : ids, detail:0,
                    overflowed:overflowed ? [0] : [], requested:[0:width])[0]
    }
}

/// Keep the inner edge anchored. Compact widgets stay beside a bottom Dock.
/// Rows are available for vertical Docks and clients without compact controls.
struct WidgetPlacer {
    let dock: DockMetrics
    let shelf: CGRect
    let screen: CGRect
    let visible: CGRect
    let dockGap: CGFloat
    let spacing: CGFloat

    func frames<ID: Hashable>(left: [ID], right: [ID], detail: ID? = nil, overflowed: Set<ID> = [], compact: Set<ID> = [], requested: [ID:Int] = [:]) -> [ID:CGRect] {
        guard !left.isEmpty || !right.isEmpty else { return [:] }
        let h = max(32, shelf.height.rounded())
        let ideal = max(172, round(324*h/78))
        let minimum = max(165,ceil(h*1.85))
        let gap = max(3, round(dockGap + dock.magnified*0.42))
        let between = max(3, spacing.rounded())
        var result = [ID:CGRect]()
        var low = ceil(visible.minX+8), high = floor(visible.maxX-8)
        let bottom = dock.orientation == "bottom"
        if dock.orientation == "left" { low = max(low,ceil(screen.minX+dock.iconSize+20+gap)) }
        if dock.orientation == "right" { high = min(high,floor(screen.maxX-dock.iconSize-20-gap)) }
        func capacity(_ space: CGFloat) -> Int {
            max(0,Int(floor((space+between)/(minimum+between))))
        }
        func fit(_ space: CGFloat, count: Int) -> CGFloat {
            min(ideal,floor((space+between)/CGFloat(count))-between)
        }
        func place(_ group: [ID], left: Bool) -> [ID] {
            guard bottom else { return group }
            let edge = left ? floor(shelf.minX-gap) : ceil(shelf.maxX+gap)
            let space = left ? edge-low : high-edge
            if let detail, !group.isEmpty {
                // Expand only after clearing the boundary by a few points.
                // A squeezed-out widget remains available from the menu bar.
                let icon = max(40, h)
                var remaining = space
                var selected = Set<ID>()
                for id in group.filter({ $0 == detail }) + group.filter({ $0 != detail }) {
                    let cost = icon + (selected.isEmpty ? 0 : between)
                    guard remaining >= cost + (overflowed.contains(id) ? 8 : 0) else { continue }
                    selected.insert(id)
                    remaining -= cost
                }
                let members = group.filter(selected.contains)
                guard !members.isEmpty else { return [] }
                var widths = Array(repeating: icon, count: members.count)
                let flexible = members.indices.filter { !compact.contains(members[$0]) }
                let pool = remaining + icon * CGFloat(flexible.count)
                if !flexible.isEmpty && pool >= minimum * CGFloat(flexible.count) {
                    // Honor shorter requests first, then share space that
                    // remains. No widget can push the center away from macOS.
                    func goal(_ i: Int) -> CGFloat {
                        guard let request = requested[members[i]], request > 0 else { return max(minimum,ideal) }
                        return max(minimum, round(CGFloat(request) * h / 78))
                    }
                    if requested.isEmpty {
                        let share = min(ideal,floor(pool / CGFloat(flexible.count)))
                        for i in flexible { widths[i] = share }
                    } else {
                        var room = pool
                        for (rank,i) in flexible.sorted(by: { goal($0) < goal($1) }).enumerated() {
                            widths[i] = min(goal(i), floor(room / CGFloat(flexible.count - rank)))
                            room -= widths[i]
                        }
                    }
                } else {
                    for i in flexible.sorted(by: { members[$0] == detail && members[$1] != detail }) {
                        let increment = min(max(0, minimum-icon), remaining)
                        remaining -= increment
                        widths[i] += increment
                    }
                }
                var cursor = edge
                for (id, w) in zip(members, widths) {
                    result[id] = CGRect(x: left ? cursor-w : cursor, y: shelf.minY.rounded(), width: w, height: h)
                    cursor += (left ? -1 : 1)*(w+between)
                }
                return []
            }
            let count = min(group.count,capacity(space))
            guard count > 0 else { return group }
            let width = fit(space,count:count)
            for (i,id) in group.prefix(count).enumerated() {
                let offset = CGFloat(i)*(width+between)
                result[id] = CGRect(x: left ? edge-offset-width : edge+offset, y: shelf.minY.rounded(),
                                    width: width, height: h)
            }
            return Array(group.dropFirst(count))
        }

        let overflowLeft = place(left,left:true)
        let overflowRight = place(right,left:false)
        let overflow = Array(overflowLeft.reversed()) + overflowRight
        guard !overflow.isEmpty else { return result }
        let space = high-low
        let perRow = max(1, capacity(space))
        let rows = (overflow.count+perRow-1)/perRow
        let base = bottom ? ceil(shelf.maxY + min(gap, max(3,visible.maxY-shelf.maxY-h-8))) : screen.minY+5
        let rowHeight = max(1,min(h,floor((visible.maxY-base-8+between)/CGFloat(rows))-between))
        for first in stride(from: 0, to: overflow.count, by: perRow) {
            let count = min(overflow.count-first,perRow)
            let width = max(1,fit(space,count:count))
            let row = overflow[first..<(first+count)]
            let widths = row.map { id -> CGFloat in
                if compact.contains(id) { return min(width,max(40,rowHeight)) }
                guard let request = requested[id], request > 0 else { return width }
                return min(width,ceil(CGFloat(request) * rowHeight / 78))
            }
            let total = widths.reduce(0,+)+CGFloat(count-1)*between
            let x: CGFloat
            if !bottom { x = dock.orientation == "left" ? low : high-total }
            else if left.isEmpty || right.isEmpty, total < space/2 {
                x = right.isEmpty ? floor((low+high)/2)-total : ceil((low+high)/2)
            } else { x = floor((low+high-total)/2) }
            let y = base + CGFloat(first/perRow)*(rowHeight+between)
            var cursor = x
            for (id,itemWidth) in zip(row,widths) {
                result[id] = CGRect(x:cursor,y:y,width:itemWidth,height:rowHeight)
                cursor += itemWidth+between
            }
        }
        return result
    }
}

/// Recognize only drags that begin on the bottom Dock separator. A drag across
/// the separator from elsewhere must never turn into a resize halfway through.
struct DockDivider {
    private var anchor: CGFloat?
    private var ignored = false
    private var drag: DockResize?
    var active: Bool { drag != nil }
    var hovering: Bool { anchor != nil && !ignored && !active }
    var needsSample: Bool { active || anchor != nil || ignored }

    mutating func update(_ point: NSPoint, down: Bool, visible: Bool, dock: DockMetrics,
                         shelf: NSRect, preference: @autoclosure () -> CGFloat, deltaY: CGFloat = 0) -> CGFloat? {
        let dx = abs(point.x-dock.dividerX(shelf))
        let near = dx <= 5.5 && point.y <= shelf.maxY+4 && point.y >= shelf.minY-5
        if !down {
            ignored = false
            drag = nil
            anchor = near ? point.y : nil
            return nil
        }
        if ignored { return nil }
        if drag == nil {
            guard dock.orientation == "bottom", visible, near || (anchor != nil && dx < 18) else {
                ignored = true
                return nil
            }
            // macOS measures a divider drag from the icon pitch, while
            // tilesize omits the space between icons. Add it only once.
            let tile = DockMetrics.tile(forHeight: shelf.height)
            drag = DockResize(startY: anchor ?? point.y+deltaY, initialSize: tile + DockMetrics.tileSpacing,
                              lastPreference: dock.iconSize, waitingForMotion: true)
        }
        return projectedSize(at: point.y, preference: preference())
    }

    mutating func projectedSize(at y: CGFloat, preference: CGFloat) -> CGFloat? {
        drag?.size(at: y, preference: preference)
    }
}

struct DockResize {
    var startY: CGFloat
    var initialSize: CGFloat
    var lastPreference: CGFloat

    var previousY: CGFloat?
    var waitingForMotion = false

    // Some systems publish tilesize only on release. Others deliver it a
    // couple of events behind the pointer. Never rewind a continuous drag
    // to a value that just passed through the same path.
    mutating func size(at y: CGFloat, preference: CGFloat) -> CGFloat {
        if waitingForMotion {
            if abs(y-startY) < 0.5 && preference == lastPreference { return lastPreference }
            waitingForMotion = false
        }
        // The Dock advances in whole points. A fractional move just short
        // of the next step must not send the widget ahead of the divider.
        let prediction = min(DockMetrics.maximumTile, max(16, (initialSize+y-startY).rounded(.down)))
        let movement = y-(previousY ?? startY)
        previousY = y
        guard preference != lastPreference else { return prediction }
        lastPreference = preference
        let difference = prediction-preference
        if difference*movement > 0 && abs(difference) <= 5 { return prediction }
        startY = y
        initialSize = preference
        return preference
    }
}

/// A divider drag can finish before the Dock saves its setting. Accept any
/// new value immediately. Ignore a stale starting value only for a short grace
/// period, then let the system win even for a cancelled drag.
struct DockRelease {
    let original: CGFloat
    let released: Double
    func waiting(for size: CGFloat, at now: Double) -> Bool {
        size == original && now-released < 0.35
    }
}

/// An event stream can run much faster than the display. The next frame takes
/// the newest sample only. AppKit then receives one position and size together.
struct ResizeSamples {
    private var pending: CGFloat?
    mutating func submit(_ size: CGFloat) { pending = size }
    mutating func take() -> CGFloat? {
        defer { pending = nil }
        return pending
    }
}

// The system Dock normally owns a screen-sized, level-20 window. Its on-screen bit
// changes even when its frame stays fixed. nil means we have no trustworthy observation.
struct DockSample {
    var visible: Bool?
    var bounds: NSRect?
    var changedAt: CFTimeInterval = 0

    func centeredShelf(on screen: CGRect, reserved: CGFloat?) -> CGRect? {
        guard visible == true, let bounds, screen.contains(bounds),
              abs(bounds.midX - screen.midX) <= 1,
              abs(bounds.minY - screen.minY - 5) <= 1,
              (32...150).contains(bounds.height), bounds.width >= 40 else { return nil }
        if let reserved, abs(bounds.maxY - screen.minY - reserved) > 1 { return nil }
        return bounds
    }
}

final class DockGeometry {
    private(set) var surface: CFArray?
    private var nextDiscovery: CFTimeInterval = 0
    private var lastCheck: CFTimeInterval = -1
    private var last = DockSample()

    init(observing windowID: CGWindowID? = nil) {
        surface = windowID.map(Self.windowList)
    }

    func reset() {
        surface = nil
        nextDiscovery = 0
        lastCheck = -1
        last = DockSample()
    }

    private func findSurface(on screen: NSRect, top: CGFloat) -> CFArray? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier,
              let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String:Any]] else { return nil }
        let level = Int(CGWindowLevelForKey(.dockWindow))
        var best: CGWindowID?
        var area: CGFloat = 0
        for row in rows where row[kCGWindowOwnerPID as String] as? Int32 == pid &&
                              row[kCGWindowLayer as String] as? Int == level {
            guard let id = row[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = Self.rect(row, top: top) else { continue }
            let overlap = bounds.intersection(screen)
            let size = overlap.width * overlap.height
            if !overlap.isNull && size > area && max(bounds.width,bounds.height) >= 80 {
                best = id
                area = size
            }
        }
        return best.map(Self.windowList)
    }

    private static func windowList(_ number: CGWindowID) -> CFArray {
        // Core Graphics expects an array of raw window IDs with no retain/release callbacks.
        var id = UnsafeRawPointer(bitPattern: Int(number))
        return CFArrayCreate(nil, &id, 1, nil)
    }

    private static func rect(_ row: [String:Any], top: CGFloat) -> NSRect? {
        guard let raw = row[kCGWindowBounds as String] as? [String:Any],
              let r = CGRect(dictionaryRepresentation: raw as CFDictionary) else { return nil }
        return NSRect(x: r.minX, y: top-r.maxY, width: r.width, height: r.height)
    }

    func sample(on screen: NSRect, now: CFTimeInterval, primaryTop: CGFloat? = nil) -> DockSample {
        if now-lastCheck < 0.003 { return last }
        let previousTime = lastCheck
        lastCheck = now
        let top = primaryTop ?? NSScreen.screens.first?.frame.maxY ?? screen.maxY
        if surface == nil && now >= nextDiscovery {
            surface = findSurface(on: screen, top: top)
            nextDiscovery = now+0.5
        }
        guard let surface else { return DockSample() }
        // Using .optionIncludingWindow by itself returns an empty list on this Mac.
        // Query just the known system surface, including while the Dock is offscreen.
        guard let rows = CGWindowListCreateDescriptionFromArray(surface) as? [[String:Any]],
              let row = rows.first else {
            self.surface = nil
            nextDiscovery = 0
            last = DockSample()
            return last
        }
        let isOn = row[kCGWindowIsOnscreen as String] as? Bool == true
        if last.visible != isOn {
            // The transition happened between our last two samples. Stay within one frame.
            last.changedAt = now - min(0.008, (now - previousTime)/2)
            last.visible = isOn
        }
        if isOn, let rect = Self.rect(row, top: top),
           rect.width < screen.width-18 && rect.height < 152 && rect.height > 30 &&
           abs(rect.minY-screen.minY) < 16 {
            last.bounds = rect
        } else { last.bounds = nil }
        return last
    }
}

/// When AX is unavailable, the fallback may wait for WindowServer while
/// apps are launching. Keep at most one request in flight and discard
/// outdated results (including replies for a previous display or Dock).
final class DockWindowMonitor {
    private let queue = DispatchQueue(label:"com.kirbybach.DockPing.dock-window", qos:.userInteractive)
    private var reader = DockGeometry()
    private var pending = false
    private var requested = -1.0
    private var latest = DockSample()
    private(set) var surface: CFArray?

    func reset() {
        reader = DockGeometry()
        surface = nil
        pending = false
        requested = -1
        latest = DockSample()
    }

    func sample(on screen: NSRect, now: Double, changed: @escaping (DockSample) -> Void) -> DockSample {
        if pending && now-requested > 0.08 { latest = DockSample() }
        guard !pending, now-requested >= 0.003 else { return latest }
        requested = now
        pending = true
        let top = NSScreen.screens.first?.frame.maxY ?? screen.maxY
        let current = reader
        queue.async { [weak self] in
            let result = current.sample(on:screen, now:CACurrentMediaTime(), primaryTop:top)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.reader === current else { return }
                self.pending = false
                self.surface = current.surface
                guard CACurrentMediaTime()-now < 0.08 else { self.latest = DockSample(); return }
                let previous = self.latest
                self.latest = result
                if previous.visible != result.visible || previous.bounds != result.bounds { changed(result) }
            }
        }
        return latest
    }
}

struct DockFollow {
    private(set) var showing = false
    private var edgeBegan: Double?
    private(set) var retreat: Double?
    private var lastInside = false
    private(set) var measured: Double?
    private var lastWasVisible = false
    private var missingSince: Double?

    mutating func update(now: Double, visible: Bool?, atEdge: Bool, overPlayer: Bool,
                         override: Bool, fallbackDelay: Double, inDock: Bool = true,
                         duration: Double = 0.039, eventTime: Double? = nil) -> Bool {
        if atEdge {
            if edgeBegan == nil { edgeBegan = now }
        } else { edgeBegan = nil }
        if visible != nil { missingSince = nil }
        else if missingSince == nil { missingSince = now }
        let native = visible ?? (edgeBegan.map { now - $0 >= fallbackDelay } ?? false)
        let inside = inDock || atEdge || overPlayer
        let left = lastInside && !inside
        lastInside = inside
        defer { lastWasVisible = native }
        if override {
            retreat = nil
            showing = true
            return true
        }
        // A real negative sample wins over a hover, a drag or an earlier
        // reveal. Only use a hover as a bridge when no signal is available.
        if let missingSince, showing && overPlayer && now - missingSince < 0.12 {
            retreat = nil
            return true
        }
        // Start the downward motion at the boundary, not at the end of the Dock's
        // animation. Keep the old on-screen bit from immediately reversing the motion.
        if left && showing && lastWasVisible && native {
            retreat = min(now, max(now-0.03, eventTime ?? now))
        }
        if let began = retreat {
            let elapsed = now-began
            if !native {
                if elapsed > duration*0.55 && elapsed < duration*1.8 {
                    let updated = (measured ?? duration) * 0.78 + elapsed*0.22
                    measured = max(duration*0.72, min(duration*1.4, updated))
                }
                retreat = nil
            } else if inside {
                retreat = nil
            } else {
                showing = false
                return false
            }
        }
        // A late positive from a prior edge visit must not resurrect widgets
        // after the pointer has already left the Dock.
        showing = native && inside
        return showing
    }
}

struct Slide {
    var start: CGFloat = 0
    var end: CGFloat = 0
    var began: Double = 0
    var duration: Double = 0.15

    // Inverse of the smoothstep used by value(). An observation halfway
    // through a gesture should resume at the same point on the curve.
    static func elapsed(at progress: CGFloat) -> Double {
        0.5 - sin(asin(1 - 2 * min(1,max(0,Double(progress)))) / 3)
    }

    /// A late "hidden" sample includes IPC and callback latency. It can
    /// extend the measured slide, but must not extend the final frame.
    func lastSubmission(nativeDuration:Double, frameInterval:Double) -> Double {
        let span = min(duration,nativeDuration)
        return began + max(span * 0.32, span - frameInterval * 1.6)
    }

    func value(_ now: Double) -> CGFloat {
        let t = min(1, max(0, (now - began) / max(0.001, duration)))
        return start + (end-start) * (t*t*(3 - 2*t))
    }

    mutating func aim(_ target: CGFloat, now: Double, speed: Double) {
        guard target != end else { return }
        start = value(now)
        end = target
        began = now
        duration = max(0.001, speed * sqrt(abs(end-start)))
    }
}
