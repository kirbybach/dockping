import Foundation

func checkLayout() {
    checkLiveResize()
    for h in 32...150 {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let shelf = CGRect(x:600, y:5, width:720, height:h)
        for left in [false, true] {
            let frame = DockMetrics().widgetFrame(shelf:shelf,visible:display,left:left,gap:44,width:166)!
            require((left ? shelf.minX - frame.maxX : frame.minX - shelf.maxX) == 44, "Custom gap drifted")
            require(frame.width == max(165,ceil(CGFloat(h)*1.85),round(166*CGFloat(h)/78)), "Custom width drifted")
        }
    }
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
                        require(frame.width >= max(40,frame.height), "Clipped compact icon")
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

private func checkLiveResize() {
    let display = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let reference = DockMetrics(size: 58, count: 5)
    let shelf = reference.estimatedShelf(on:display, visible:display)
    let measured = DockSample(visible:true, bounds:shelf)
    require(measured.centeredShelf(on:display, reserved:84) == shelf, "Ignored a measured pinned row")
    require(measured.centeredShelf(on:display, reserved:99) == nil, "Used a stale height after a drag")
    require(DockSample(visible:true, bounds:display).centeredShelf(on:display,reserved:nil) == nil,
            "A display-sized window displaced the widget")
    require(DockSample(visible:true, bounds:shelf.offsetBy(dx:30,dy:0)).centeredShelf(on:display,reserved:nil) == nil,
            "A misplaced row displaced the widget")
    let squeeze = CGRect(x:0,y:5,width:display.width-16-shelf.height,height:shelf.height)
    require(reference.widgetFrame(shelf:squeeze,visible:display,left:false,overflowed:true) == nil,
            "An overflowed widget must wait for Tempo’s eight-point clearance")
    require(reference.widgetFrame(shelf:squeeze,visible:display,left:false) != nil,
            "A visible widget should use the available space")
    let deferred = DockRelease(original:58,released:2)
    require(deferred.waiting(for:58,at:2.2), "Stale preference should not undo a drag")
    require(!deferred.waiting(for:63,at:2.01), "Accept new setting without a fixed delay")
    require(!deferred.waiting(for:58,at:2.4), "Cancelled drag must restore the original size")

    // Test a stale preference, both drag directions, and the handoff at release.
    // The expected edges are from the system list, independent of the estimator.
    let ends: [(start: CGFloat, distance: CGFloat, saved: CGFloat, right: CGFloat)] =
        [(60, 54, 118, 1075), (118, -64, 58, 912), (58, 16, 78, 966), (103, -32, 75, 958)]
    for (initial, dy, saved, right) in ends {
        var gesture = DockDivider()
        var d = DockMetrics(size: initial, count: 5)
        let original = d.estimatedShelf(on: display, visible: display)
        let origin = NSPoint(x: d.dividerX(original), y: original.midY)
        func move(_ delta: CGFloat, pressed: Bool) -> CGFloat? {
            let row = d.estimatedShelf(on: display, visible: display)
            return gesture.update(NSPoint(x: origin.x, y: origin.y+delta), down: pressed,
                                  visible: true, dock: d, shelf: row, preference: initial)
        }
        _ = move(0, pressed: false)
        require(move(0, pressed: true) == initial, "A press alone must not change the size")
        d.iconSize = move(dy, pressed: true)!
        require(d.iconSize == saved && move(dy, pressed: true) == saved, "Divider pitch or pause drift")
        let before = d.widgetFrame(shelf: d.estimatedShelf(on: display, visible: display), visible: display, left: false)!
        require(before.minX == right+8, "Measured clearance during resize")
        _ = move(dy, pressed: false)
        d.iconSize = saved
        require(!gesture.active && d.widgetFrame(shelf: d.estimatedShelf(on: display, visible: display), visible: display, left: false)! == before, "Panel jumped on release")
    }
    var miss = DockDivider()
    let outside = NSPoint(x: reference.dividerX(shelf)-6.4, y: shelf.midY)
    _ = miss.update(outside, down: false, visible: true, dock: reference, shelf: shelf, preference: 58)
    require(miss.update(outside, down: true, visible: true, dock: reference, shelf: shelf, preference: 58) == nil,
            "Press beside the separator incorrectly captured a drag")
    var events = ResizeSamples()
    for index in 0..<300 {
        for i in 0..<8 { events.submit(CGFloat(index*8+i)) }
        require(events.take() == CGFloat(index*8+7) && events.take() == nil, "Only the freshest resize can be committed")
    }
    print("Live width, divider drag, release handoff and display samples passed")
}
