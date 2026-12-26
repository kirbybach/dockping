import Foundation

func checkLayout() {
    // A secondary display may have negative coordinates. Cover compact layouts,
    // the icon-only boundary and menu-only fallback without reading preferences.
    var compact = 0, full = 0, hidden = 0
    for width: CGFloat in [640, 800, 1024, 1280, 1470, 1920, 3440] {
        let screen = CGRect(x: -width, y: -200, width: width, height: 860)
        for count in 2...40 {
            for size: CGFloat in [16, 28, 50, 58, 62, 72, 128] {
                let dock = DockMetrics(size: size, count: count)
                let shelf = dock.estimatedShelf(on: screen, visible: screen)
                for left in [true, false] {
                    guard let frame = dock.widgetFrame(shelf: shelf, visible: screen, left: left) else {
                        hidden += 1
                        let room = left ? shelf.minX-screen.minX : screen.maxX-shelf.maxX
                        require(room < max(40,shelf.height) + 16, "Widget hidden despite sufficient space")
                        continue
                    }
                    require(screen.contains(frame) && !shelf.intersects(frame), "Widget escaped display or covered Dock")
                    require(frame.height == shelf.height && frame.minY == shelf.minY, "Dock alignment changed")
                    require(left ? frame.maxX == shelf.minX - 8 : frame.minX == shelf.maxX + 8,
                            "Widget changed side or gap")
                    if frame.width < frame.height + 66 {
                        compact += 1
                        require(frame.width == max(40,frame.height), "Clipped compact icon")
                    } else { full += 1 }
                }
            }
        }
    }
    require(compact > 0 && full > 0 && hidden > 0, "Missing a layout mode")
    for side in ["left", "right"] {
        let dock = DockMetrics(orientation: side)
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let shelf = dock.estimatedShelf(on: screen, visible: screen)
        require(dock.widgetFrame(shelf: shelf, visible: screen, left: false) == nil,
                "Side Dock should fall back to menu")
    }
    print("Layout passed for \(compact) compact, \(full) full and \(hidden) hidden placements")
}
