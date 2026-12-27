import AppKit

/// An independent reveal on the Dock's presentation clock. The same alert
/// may arrive from SQLite, the sidebar and a pair of visible prompt buttons.
struct ChatAttention {
    private struct Request {
        let id: String?
        let turn: String?
        let phase: ChatPhase
        let calls: Set<String>

        init(_ row: ChatRow) {
            id = row.source == .local ? row.id.lowercased() : row.linkedID
            // For idle catalog entries the update stamp distinguishes new activity.
            let trackTurn = row.source == .local || (row.source == .catalog && !row.phase.live)
            turn = trackTurn ? row.turn : nil
            phase = row.phase
            calls = row.phase == .input ? row.pendingIDs : []
        }

        func sameConversation(_ other: Self) -> Bool {
            guard phase == other.phase, id == other.id else { return false }
            if let turn, let next = other.turn { return turn == next }
            return true
        }

        func covers(_ next: Self) -> Bool {
            sameConversation(next) && (calls.isEmpty || next.calls.isSubset(of: calls))
        }
    }

    // Keep separate acknowledgements when another conversation takes the headline.
    // A new question can replace the last one between samples without changing phase.
    private var presented = [Request]()
    private var focus: Request?
    // A second request in the same sample should wait for a click.
    private var lastRequests = [Request]()

    // Kept only for the current session. Never retain titles or reorder the menu.
    private var opened = [Request]()

    mutating func didOpen(_ row: ChatRow) {
        guard row.destination != nil else { return }
        let visit = Request(row)
        opened.removeAll { $0.id == visit.id }
        opened.append(visit)
    }

    /// Unopened chats win in normal priority order. Once all have been
    /// opened, rotate back to the least recently opened conversation.
    mutating func presentation(_ snapshot: ChatSnapshot, requestsOnly: Bool = false) -> ChatSnapshot {
        let linked = snapshot.rows.filter { $0.destination != nil }
        let live = linked.filter { $0.request || $0.running }
        let candidates = requestsOnly ? linked.filter(\.request) : (live.isEmpty ? linked : live)
        let rows = Dictionary(linked.map { (Request($0).id, $0) }, uniquingKeysWith: { first, _ in first })
        opened.removeAll { visit in
            guard let row = rows[visit.id] else { return true }
            // Opening an unread ChatGPT reply can immediately clear its unread flag.
            if visit.phase == .unread && row.phase == .recent { return false }
            let next = Request(row)
            return !visit.sameConversation(next) || !next.calls.isSubset(of: visit.calls)
        }
        // Never substitute a guessed destination for an anonymous headline.
        guard snapshot.direct != nil, candidates.count > 1 else { return snapshot }
        let visited = Set(opened.map(\.id))
        let pending = candidates.filter { !visited.contains(Request($0).id) }
        let requests = pending.filter(\.request)
        let fresh = requests.first { row in !lastRequests.contains { $0.covers(Request(row)) } }
        let current = requests.first { row in focus?.sameConversation(Request(row)) == true }
        let eligible = Set(candidates.map { Request($0).id })
        let oldest = opened.first { eligible.contains($0.id) }.flatMap { rows[$0.id] }
        guard let choice = fresh ?? current ?? pending.first ?? oldest,
              choice != snapshot.rows.first else { return snapshot }
        var result = snapshot
        result.rows.removeAll { $0.identity == choice.identity }
        result.rows.insert(choice, at: 0)
        return result
    }

    private var reveal = Slide()
    private var deadline = 0.0
    private var jump: Double?
    var showing: Bool { reveal.end == 1 }

    /// A single request stays acknowledged until it clears or is replaced.
    /// Store no titles and never restart for an anonymous copy of the signal.
    @discardableResult
    mutating func observe(_ snapshot: ChatSnapshot, at now: Double, visible: Bool, reduced: Bool) -> Bool {
        var live = snapshot.rows.filter { $0.phase.needsYou }.map(Request.init)
        // An approval can temporarily outrank an unanswered question in the
        // same turn. Its still-pending call must not bounce again on return.
        for var hidden in snapshot.rows where hidden.phase == .approval && !hidden.pendingIDs.isEmpty {
            hidden.phase = .input
            live.append(Request(hidden))
        }
        lastRequests = live
        presented.removeAll { old in
            // A degraded sidebar must not retain stale IDs from healthy local turns.
            if snapshot.limited && (old.turn == nil || !snapshot.localAvailable) { return false }
            return !live.contains { old.sameConversation($0) || ($0.id == nil && $0.phase == old.phase) }
        }
        guard let row = snapshot.rows.first, row.phase.needsYou else {
            focus = nil
            dismiss(at: now, reduced: reduced)
            return false
        }
        guard row.source != .window || snapshot.controlsAvailable else { return false }
        let next = Request(row)
        let previous = focus
        focus = next
        // An anonymous window hint may be the same approval just seen via
        // SQLite. Keep its known identity while the hint is the only evidence.
        let hintCopy = previous?.phase == next.phase && (previous?.id == nil || next.id == nil)
        let repeatRequest = presented.contains { $0.covers(next) } || hintCopy
        if next.id != nil || !hintCopy {
            presented.removeAll { $0.sameConversation(next) }
            presented.append(next)
        }
        if next.id == nil && hintCopy { focus = previous }
        if repeatRequest {
            if let previous, previous.id != nil, next.id != nil, !previous.sameConversation(next) {
                dismiss(at: now, reduced: reduced)
            }
            return false
        }
        let duration = reduced ? 0.12 : 0.22
        if visible { reveal = Slide(start:1, end:1, began:now, duration:0) }
        else { reveal.aim(1, now: now, speed: duration) }
        jump = reduced ? nil : now + (visible ? 0 : duration)
        deadline = now + 5
        return true
    }

    mutating func dismiss(at now: Double, reduced: Bool) {
        jump = nil
        reveal.aim(0, now: now, speed: reduced ? 0.12 : 0.18)
    }

    mutating func expire(at now: Double, hovering: Bool, reduced: Bool) -> Bool {
        if reduced || hovering { jump = nil }
        guard showing, now >= deadline, !hovering else { return false }
        dismiss(at: now, reduced: reduced)
        return true
    }

    func visibility(at now: Double) -> CGFloat { reveal.value(now) }

    func animating(at now: Double) -> Bool {
        if reveal.start != reveal.end && now < reveal.began + reveal.duration { return true }
        return jump.map { now < $0 + Self.flight } ?? false
    }

    private static let arcs: [Double] = [0.50, 0.27, 0.14]
    private static let flight = arcs.reduce(0, +)

    /// Ballistic arcs with the same gravity. Each impact retains a little
    /// over half the velocity. Use time in seconds on both 60 and 120 Hz Macs.
    func lift(at now: Double, height: CGFloat) -> CGFloat {
        guard let jump, now >= jump, now < jump + Self.flight else { return 0 }
        var elapsed = now - jump
        for duration in Self.arcs {
            if elapsed < duration {
                let half = Self.arcs[0] / 2
                return height * 0.62 * elapsed * (duration - elapsed) / (half * half)
            }
            elapsed -= duration
        }
        return 0
    }
}

/// Only the icon travels above the glass. The widget retains its original
/// hit area and position. This temporary surface never takes focus or clicks.
final class ChatIconFlight: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(image: NSImage, parent: NSWindow) {
        super.init(contentRect: NSRect(origin: .zero, size: image.size),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        alphaValue = parent.alphaValue
        level = parent.level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let face = NSImageView(image: image)
        face.setAccessibilityElement(false)
        contentView = face
        setAccessibilityElement(false)
    }

    func place(at point: NSPoint, above parent: NSWindow) {
        if frame.origin != point { setFrameOrigin(point) }
        if !isVisible { order(.above, relativeTo: parent.windowNumber) }
    }
}
