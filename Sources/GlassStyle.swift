import AppKit

enum GlassStyle: String, CaseIterable {
    case dock, regular, clear

    func resolved(reduceTransparency: Bool, increaseContrast: Bool) -> Self {
        if self == .dock && (reduceTransparency || increaseContrast) { return .regular }
        return self
    }

    static let dockTint = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.black.withAlphaComponent(0.14)
            : NSColor.white.withAlphaComponent(0.23)
    }
}

/// The system Dock catches light along its horizontal edges even when the
/// frontmost window belongs to another app. Keep that detail inside the
/// widget's bounds. AppKit still owns the blur, tint and interactive glass.
final class DockReflection {
    let layer = CAGradientLayer()
    private let rim = CAGradientLayer()
    private let outline = CAShapeLayer()

    init() {
        func white(_ alpha: CGFloat) -> CGColor { NSColor.white.withAlphaComponent(alpha).cgColor }
        layer.cornerCurve = .continuous
        layer.colors = [0.10, 0.037, 0.013, 0, 0, 0.013, 0.037, 0.10].map(white)
        // A 1.5-pixel highlight on a Retina display fades around the corners.
        outline.fillColor = nil
        outline.strokeColor = NSColor.black.cgColor
        outline.lineWidth = 0.75
        rim.mask = outline
        rim.colors = [0.304, 0.116, 0, 0, 0.116, 0.304].map(white)
        rim.locations = [0, 0.075, 0.3, 0.7, 0.925, 1]
        layer.addSublayer(rim)
    }

    func layout(in bounds: CGRect, scale: CGFloat) {
        guard !bounds.isEmpty, layer.frame != bounds || outline.contentsScale != scale else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.frame = bounds
        layer.cornerRadius = ShelfShape.glassRadius(for: bounds.height)
        // Keep the falloff eight points deep even on a very large Dock.
        let h = Double(bounds.height)
        let stops = [0, 2.5, 4.75, 8, h-8, h-4.75, h-2.5, h]
        layer.locations = stops.map { NSNumber(value: $0/h) }
        rim.frame = layer.bounds
        outline.frame = layer.bounds
        outline.contentsScale = scale
        outline.path = ShelfShape.path(layer.bounds, inset: outline.lineWidth/2)
    }
}
