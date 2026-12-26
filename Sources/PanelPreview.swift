import AppKit

/// Uses the live widget's drawing path with a static glass backing for offline
/// previews. No Dock watcher, account client, or chat reader is created.
@MainActor
extension DockPanel {
    static func demoView(snapshot: ChatSnapshot, usage: ChatUsage?, frame: NSRect, lift: CGFloat = 0) -> NSView {
        let preview = WidgetPreview(frame: NSRect(origin: frame.origin,
            size: NSSize(width: frame.width, height: frame.height + ceil(max(0,lift)))))
        preview.snapshot = snapshot
        preview.usage = usage
        preview.lift = max(0,lift)
        preview.setAccessibilityElement(true)
        preview.setAccessibilityRole(.image)
        preview.setAccessibilityLabel("\(snapshot.headline), \(snapshot.detail)")
        return preview
    }

    /// The caller supplies a flipped drawing context. Frame is the stationary
    /// glass bounds. Reserve the bounce height above it in the bitmap.
    static func drawDemo(snapshot: ChatSnapshot, usage: ChatUsage?, frame: NSRect, lift: CGFloat = 0) {
        guard !frame.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: frame.minX, y: frame.minY)
        let box = CGRect(origin: .zero, size: frame.size)
        let view = ChatSummary(frame: box)
        view.snapshot = snapshot
        view.usage = usage?.limiting(at: Date())
        view.matchesDock = true
        view.appearance = NSAppearance.currentDrawing()
        let dark = view.effectiveAppearance.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua
        ctx.addPath(ShelfShape.path(box, inset: 0.5))
        ctx.setFillColor((dark ? NSColor(white: 0.16, alpha: 0.88) : NSColor(white: 0.96, alpha: 0.86)).cgColor)
        ctx.setStrokeColor((dark ? NSColor.white : .black).withAlphaComponent(dark ? 0.22 : 0.14).cgColor)
        ctx.setLineWidth(1)
        ctx.drawPath(using: .fillStroke)
        view.drawSummary(box, 0, 0, previewLift: max(0,lift))
    }
}

private final class WidgetPreview: Flipped {
    var snapshot = ChatSnapshot()
    var usage: ChatUsage?
    var lift: CGFloat = 0

    // Forward the complete preview hit area to the onboarding button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let box = CGRect(x: 0, y: ceil(lift), width: bounds.width, height: bounds.height-ceil(lift))
        DockPanel.drawDemo(snapshot: snapshot, usage: usage, frame: box, lift: lift)
    }
}
