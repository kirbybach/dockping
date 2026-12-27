#if NATIVE_CHECKS
import AppKit

func runNativeChecks() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.finishLaunching()
    checkSettingsPanel()
    checkFreshProfile()
    checkResizeSetup()
    let transient = ChatSummary(frame: .zero)
    var transitions = [Bool]()
    transient.onVisibility = { transitions.append($0) }
    transient.visibilityChanged(true)
    transient.visibilityChanged(false)
    require(transitions == [true, false], "Short Dock reveal missed a synchronous visibility change")
    checkUsageDuringDrag()
    checkHeadlineClick()
    checkCoverageBadge()
    checkCompactWidths()
    checkSidebar()
    checkIconFlight()
}

private func checkSettingsPanel() {
    MainActor.assumeIsolated {
        let options = Options()
        for welcome in [true, false] {
            let window = PreferencesWindow(model: options, welcome: welcome)
            let panel = window.panel
            panel.contentView?.layoutSubtreeIfNeeded()
            require(panel.canBecomeKey && !panel.hidesOnDeactivate, "Settings cannot receive focus")
            require(panel.frame.width >= 460 && panel.frame.height > 380, "Collapsed preferences panel")
            require(panel.collectionBehavior.contains(.moveToActiveSpace), "Settings stranded on another Space")
            panel.close()
        }
    }
    print("Welcome and Settings panel sizes, focus and Space behavior passed")
}

private func checkFreshProfile() {
    MainActor.assumeIsolated {
        let suite = "DockPing.fresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        require(defaults.data(forKey: Options.key) == nil, "Expected a new profile")
        let model = Options(defaults: defaults)
        model.refreshSizing(access: false)
        let window = PreferencesWindow(model: model, welcome: true)
        defer { window.panel.close() }
        window.panel.contentView?.layoutSubtreeIfNeeded()
        let initial = model.settings
        require(!initial.enabled && !model.consent && !initial.accessibility && !initial.hideTitles,
                "Welcome must wait for Start and explicit system access")
        require(initial.sidebar && initial.questions && initial.controls, "Missing first-run checks")
        model.settings.enabled = true
        let started = Options(defaults: defaults)
        let s = started.settings
        require(s.enabled && s.questions && s.controls && s.sidebar && !s.hideTitles,
                "Clean start lost activity checks on relaunch")
        let id = UUID().uuidString
        let active = sampleRow("Test", .recent, id)
        let signal = ChatLink(active.destination)!
        let sample = ChatSnapshot.sampled(local: [active], window: .init(state: .connected,
            rows: [], prompts: [.thinking], controlsAvailable: true, generating: [signal]),
            dismissed: [], sidebar: s.sidebar, requests: s.questions, controls: s.controls,
            questionsAvailable: true, privateTitles: s.hideTitles)
        require(sample.direct?.destination == active.destination && sample.detail == "Thinking",
                "Default preferences failed to identify a selected chat with a Stop control")
        started.settings.sidebar = false
        started.settings.questions = false
        let saved = Options(defaults: defaults).settings
        require(!saved.sidebar && !saved.questions && saved.controls, "Reopening overwrote opt-outs")
    }
    print("Fresh profile, start, relaunch, selected chat detection and saved opt-outs passed")
}

private func checkResizeSetup() {
    MainActor.assumeIsolated {
        let suite = "DockPing.onboarding.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Options(defaults: defaults)
        model.refreshSizing(access: false)
        let window = PreferencesWindow(model: model, welcome: true)
        defer { window.panel.close() }
        let host = window.panel.contentView!
        func checkLayout() {
            host.layoutSubtreeIfNeeded()
            require(host.fittingSize.width <= 464 && (380...550).contains(host.fittingSize.height),
                    "Resize setup panel does not fit")
        }
        checkLayout()
        require(defaults.data(forKey: Options.key) == nil, "Showing setup started monitoring")
        require(!model.settings.hideTitles, "Welcome should show titles by default")
        require(model.settings.controls && !model.consent, "Prompt preference should default on without granting access")
        model.settings.controls = false
        model.settings.hideTitles = true
        let saved = Options(defaults: defaults).settings
        require(saved.hideTitles && !saved.controls && !saved.enabled, "Privacy choices should persist before monitoring starts")
        model.settings.enabled = true
        checkLayout()
        require(!model.settings.accessibility, "Starting DockPing requested live resizing")
        var prompts = 0
        var changes = 0
        model.onAccessChange = { changes += 1 }
        model.enableLiveResizing { prompts += 1 }
        checkLayout()
        var expected = Settings()
        expected.enabled = true
        expected.hideTitles = true
        expected.controls = false
        expected.accessibility = true
        require(prompts == 1 && !model.consent && Options(defaults: defaults).settings == expected,
                "Resizing changed unrelated preferences or assumed permission")
        model.refreshSizing(access: true)
        checkLayout()
        require(model.consent && model.sizing != DockPanel.liveStatus, "Unmeasured Dock reported as live")
        model.measurement = { DockPanel.liveStatus }
        model.refreshSizing(access: true)
        checkLayout()
        require(changes == 1 && model.sizing == DockPanel.liveStatus, "Did not detect live sizing")
        model.settings.accessibility = false
        expected.accessibility = false
        require(Options(defaults: defaults).settings == expected, "Skipping setup lost other settings")
        model.enableLiveResizing { prompts += 1 }
        require(prompts == 1 && model.settings.accessibility, "Repeated an existing grant")
        model.measurement = { "Pointer sizing" }
        model.refreshSizing(access: false)
        require(!model.consent && changes == 2 && model.sizing != DockPanel.liveStatus, "Stale access")
    }
    print("Resize onboarding layout, opt-in, skip, relaunch, mock grant and revocation passed")
}

private func checkUsageDuringDrag() {
    let screen = CGRect(x:0,y:0,width:1470,height:956)
    let view = ChatSummary(frame:.zero)
    let panel = DockWidgetPanel(widget:view,label:"Drag test")
    for size in Array(30...120) + Array((30...120).reversed()) {
        let dock = DockMetrics(size:CGFloat(size),count:6,autoHide:false)
        let shelf = dock.estimatedShelf(on:screen,visible:screen,resizing:true)
        guard let target = dock.widgetFrame(shelf:shelf,visible:screen,left:false) else { continue }
        for enabled in [false,true] {
            view.usage = enabled ? ChatUsage.Window(usedPercent:3,windowDurationMins:10080,resetsAt:nil) : nil
            panel.present(target,resizingOn:screen)
            panel.contentView?.layoutSubtreeIfNeeded()
            require(panel.glassFrame == target && view.bounds.size == target.size, "Usage displaced glass during resize")
            panel.present(target)
            require(panel.glassFrame == target && !panel.usingResizeArea, "Release shifted widget with usage")
        }
    }
    panel.close()
    print("Dock resizing matched with and without usage at 91 sizes in both directions")
}

private func checkCoverageBadge() {
    let view = ChatSummary(frame: .zero)
    for width: CGFloat in [78, 300] {
        let box = NSRect(x: 0, y: 0, width: width, height: 78)
        func render(_ limited: Bool) -> Data {
            view.snapshot = ChatSnapshot(rows: ChatSnapshot.including(prompts: [.input], in: []),
                                         controlsAvailable: true, limited: limited)
            let image = NSImage(size: box.size)
            image.lockFocusFlipped(true)
            view.drawSummary(box, 0, 0, previewLift: 0)
            image.unlockFocus()
            return image.tiffRepresentation!
        }
        require(render(false) == render(true), "Limited coverage drew another question mark")
    }
}

private func checkHeadlineClick() {
    let view = ChatSummary(frame:.zero)
    view.usage = ChatUsage.Window(usedPercent:64,windowDurationMins:10080,resetsAt:nil)
    let panel = DockWidgetPanel(widget:view,label:"Test chat")
    panel.applySize(NSSize(width:308,height:76))
    panel.contentView?.layoutSubtreeIfNeeded()
    let button = view.subviews.compactMap { $0 as? HitArea }.first!
    func pointer(_ type: NSEvent.EventType, option: Bool = false, outside: Bool = false) -> NSEvent {
        let p = button.convert(NSPoint(x: outside ? -20 : button.bounds.midX, y:button.bounds.midY),to:nil)
        return NSEvent.mouseEvent(with:type, location:p, modifierFlags:option ? [.option] : [],
            timestamp:CACurrentMediaTime(),windowNumber:panel.windowNumber,context:nil,eventNumber:0,
            clickCount:1,pressure:1)!
    }
    let first = "22222222-2222-4222-8222-222222222222"
    let other = "11111111-1111-4111-8111-111111111111"
    func row(_ id: String, _ phase: ChatPhase) -> ChatRow {
        ChatRow(source:.local,id:id,title:"Same title",phase:phase,timestamp:1,turn:"demo")
    }
    let regular = SidebarLabels.parse(labels:["Test chat","Thinking"],url:URL(string:"https://chatgpt.com/c/\(first)?discard=yes#fragment"))!
    require(regular.destination?.absoluteString == "https://chatgpt.com/c/\(first)", "Unexpected sidebar destination")
    for url in ["https://chatgpt.com/c/wrong/\(first)","https://unrelated.example/c/\(first)",
                "codex://threads/new","codex://settings/\(first)","https://chatgpt.com:443/c/\(first)"] {
        require(ChatLink(URL(string:url)) == nil, "Unexpected deep link accepted")
    }
    var opened: [URL?] = []
    var lists = 0
    view.onOpen = { opened.append($0?.destination) }
    view.onShow = { lists += 1 }
    for phase in ChatPhase.allCases {
        let target = row(first,phase)
        view.snapshot = ChatSnapshot(rows:[target,row(other,.input)])
        button.mouseDown(with:pointer(.leftMouseDown))
        view.usage = ChatUsage.Window(usedPercent:Double(90-phase.rawValue),windowDurationMins:300,resetsAt:nil)
        view.snapshot = ChatSnapshot(rows:[row(other,.approval),target])
        button.mouseUp(with:pointer(.leftMouseUp))
        require(opened.last == target.destination && lists == 0, "Changed chat during a press")
    }
    view.snapshot = ChatSnapshot(rows:[regular,row(other,.input)], privateTitles:true)
    require(!button.name.contains(regular.title), "Private title leaked to the accessible label")
    require(button.accessibilityPerformPress() && opened.last == regular.destination, "VoiceOver target mismatch")
    let noLink = SidebarLabels.parse(labels:["Same title","Thinking"])!
    let running = row(first,.thinking)
    let observed = ChatRow(source:.sidebar,id:"unlinked",title:running.title,phase:.thinking,timestamp:20,turn:"sample")
    let both = ChatSnapshot.merged(local:[running],sidebar:[observed],dismissed:[])
    view.snapshot = ChatSnapshot(rows:ChatSnapshot.including(prompts:[], in:both))
    require(view.snapshot.rows == [running,observed] && view.snapshot.detail == "Thinking",
            "Reopening the sidebar displaced or double-counted a linked running chat")
    button.mouseDown(with:pointer(.leftMouseDown))
    button.mouseUp(with:pointer(.leftMouseUp))
    require(opened.last == running.destination && lists == 0, "Sidebar observation took over click")
    let two = ChatSnapshot(rows:ChatSnapshot.ordered([observed,running,row(other,.thinking)]))
    require(two.detail == "Thinking" && two.thinking > 1, "Other running chats changed the headline")
    let finished = (0..<6).map {
        ChatRow(source:.local,id:UUID().uuidString,title:"Chat \($0)",phase:.done,timestamp:Double($0),turn:"test")
    }
    view.snapshot = ChatSnapshot(rows:ChatSnapshot.ordered(finished))
    require(view.snapshot.detail == "Done" && button.name == "Chat 5, Done. Open this chat",
            "Recent history replaced the displayed chat's completion status")
    let otherChats = finished + [row(other,.thinking),row(other,.approval),row(other,.input)]
    for phase in ChatPhase.allCases {
        let current = row(first,phase)
        let single = ChatSnapshot(rows:[current])
        let mixed = ChatSnapshot(rows:[current] + otherChats)
        view.snapshot = mixed
        require(mixed.detail == current.status && button.name == "Same title, \(current.status). Open this chat",
                "Another chat affected the visible or accessible status")
        for space in stride(from:55,through:320,by:5) {
            let full = ChatSummary.fit(mixed,space:CGFloat(space),scale:1)
            let alone = ChatSummary.fit(single,space:CGFloat(space),scale:1)
            require(full == alone, "Another chat affected compact status")
        }
    }
    var pending = observed
    pending.phase = .approval
    let urgent = ChatSnapshot(rows:ChatSnapshot.merged(local:[running],sidebar:[pending],dismissed:[]))
    require(urgent.rows.first == pending && urgent.direct == nil, "An unlinked approval lost priority or borrowed a link")
    require(urgent.detail == "Check approval", "An unverified prompt appeared confirmed")
    require(ChatSnapshot.ordered([observed,row(other,.done)]).first == observed, "Recent activity hid ongoing work")
    view.snapshot = ChatSnapshot(rows:[noLink,row(other,.thinking)])
    button.mouseDown(with:pointer(.leftMouseDown))
    button.mouseUp(with:pointer(.leftMouseUp))
    require(opened.last! == nil && lists == 0, "Skipped the headline or opened a list for an unknown ID")
    let count = opened.count
    button.mouseDown(with:pointer(.leftMouseDown,option:true))
    button.mouseUp(with:pointer(.leftMouseUp))
    button.mouseDown(with:pointer(.leftMouseDown))
    button.mouseUp(with:pointer(.leftMouseUp,outside:true))
    require(opened.count == count && lists == 1, "Option-click or cancelled press triggered navigation")
    var cycle = ChatAttention()
    let queue = ChatSnapshot(rows: [running, row(other, .thinking)])
    view.snapshot = cycle.presentation(queue)
    view.onOpen = { [weak view] target in
        guard let target else { return }
        opened.append(target.destination)
        cycle.didOpen(target)
        view?.snapshot = cycle.presentation(queue)
    }
    button.mouseDown(with:pointer(.leftMouseDown))
    button.mouseUp(with:pointer(.leftMouseUp))
    require(opened.last == running.destination && view.snapshot.direct == queue.rows.last,
            "Click did not advance to the other running chat")
    require(button.accessibilityPerformPress() && opened.last == queue.rows.last?.destination &&
            view.snapshot.direct == running, "VoiceOver did not open the next chat and wrap")
    print("Headline click, status changes during press, Option-click, unknown link and VoiceOver passed")
}

private func checkCompactWidths() {
    require(ChatSummary.fit(single,space:140,scale:1).text == "Needs your reply", "Compact request lost its action")
    for phase in [ChatPhase.approval, .input] {
        let s = ChatSnapshot(rows:[sampleRow("Job",phase,id)])
        for w in 153...260 {
            let fit = ChatSummary.fit(s, space:CGFloat(w-96),scale:70/78)
            require(!fit.text.isEmpty, "Action disappeared at compact boundary")
            let length = (fit.text as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12.5*70/78,weight:.medium)]).width
            require(length + (fit.chevron ? 30 : 0) <= CGFloat(w-96), "Action clipped")
        }
    }
    for height in stride(from:32.0,through:150.0,by:2) {
        let scale = min(1.60,max(0.72,height/78))
        for space in stride(from:45.0,through:420.0,by:5) {
            for status in [68.0,94.0,134.0,209.0] {
                switch ChatSummary.usagePlacement(height:height,space:space,scale:scale,statusWidth:status) {
                case .ring(let d):
                    require(space-d-round(9*scale) >= status && d <= height,"Ring overlaid status or exceeded height")
                case .inline(let w):
                    require(space-w-round(5*scale) >= 61*scale && height >= 52,"Inline usage displaced the title")
                case .bar: break
                }
            }
        }
    }
    print("Compact labels and usage meter placements passed")
}

private func checkIconFlight() {
    func sample(_ phase: ChatPhase, _ key: String) -> ChatSnapshot {
        ChatSnapshot(rows:[ChatRow(source:.local,id:key,title:"Sample",phase:phase,timestamp:0,turn:"first")])
    }
    let ask = sample(.input,id)
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
        print("Skipping native bounce fixture with Reduce Motion on")
        return
    }
    // Exercise real AppKit surfaces invisibly, without moving the user's pointer.
    let view = ChatSummary(frame:.zero)
    let panel = DockWidgetPanel(widget:view,label:"Test alert")
    panel.applySize(NSSize(width:320,height:80),origin:NSPoint(x:20,y:150))
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    defer { view.stopFeedback(); panel.orderOut(nil) }
    let original = panel.glassFrame
    view.snapshot = ask
    func flights() -> [ChatIconFlight] { NSApp.windows.compactMap { $0 as? ChatIconFlight }.filter(\.isVisible) }
    for dy: CGFloat in [15,46,30,6,12,1] {
        view.setIconLift(dy)
        let active = flights()
        require(active.count == 1 && active[0].ignoresMouseEvents && !active[0].canBecomeKey &&
                !active[0].canBecomeMain && active[0].frame.minY == original.minY+dy &&
                active[0].frame.midX == original.minX+view.iconMidX && panel.glassFrame == original,
                "Icon moved the click target or left an extra surface")
    }
    view.setIconLift(0)
    require(flights().isEmpty,"Flight survived landing")
    view.setIconLift(12)
    view.snapshot = sample(.done,id)
    require(flights().isEmpty,"Flight survived completion")
    view.snapshot = ask
    view.setIconLift(10)
    view.visibilityChanged(false)
    require(flights().isEmpty,"Flight survived widget dismissal")
    print("Bounce hit area and panel cleanup passed")
}

// Exercise the real Accessibility traversal against this test process alone.
// An identically labeled control outside the sidebar must never count.
func checkSidebar() {
    guard AXIsProcessTrusted() else {
        print("Skipping native sidebar fixture because the test process lacks Accessibility")
        return
    }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 340),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "DockPing sidebar test"
    let root = NSView(frame: window.contentView!.bounds)
    window.contentView = root
    let sidebar = NSView(frame: root.bounds)
    sidebar.setAccessibilityElement(true)
    sidebar.setAccessibilityRole(.group)
    sidebar.setAccessibilityLabel("Chat history")
    root.addSubview(sidebar)
    let expected: [String: ChatPhase] = [
        "Alpha": .approval, "Beta": .thinking, "Gamma": .unread,
        "Delta": .input, "Epsilon": .done, "Zeta": .interrupted
    ]
    let labels = ["Alpha\nNeeds approval", "Beta · Thinking", "Gamma, Unread", "Delta\nNeeds input",
                  "Epsilon, Done", "Zeta, Interrupted", "Unlabeled title"]
    for (index, title) in labels.enumerated() {
        let button = NSButton(title: title, target: nil, action: nil)
        button.setAccessibilityLabel(title)
        button.frame = NSRect(x: 5, y: 20 + 40*index, width: 400, height: 32)
        sidebar.addSubview(button)
    }
    root.addSubview(NSButton(title: "Outside, Needs approval", target: nil, action: nil))
    let prompt = NSView(frame: root.bounds)
    prompt.setAccessibilityElement(true)
    prompt.setAccessibilityRole(.group)
    root.addSubview(prompt)
    for (i, title) in ["Deny","Approve"].enumerated() {
        let button = NSButton(title: title, target: nil, action: nil)
        button.frame = NSRect(x: 5+110*i, y: 3, width: 100, height: 24)
        prompt.addSubview(button)
    }
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    var sample: ChatSidebar.Sample?
    var hidden: ChatSidebar.Sample?
    DispatchQueue.global().async {
        let pid = ProcessInfo.processInfo.processIdentifier
        let result = ChatSidebar(pid: pid).read(controls: true)
        let redacted = ChatSidebar(pid: pid).read(privateTitles: true)
        DispatchQueue.main.async {
            sample = result
            hidden = redacted
        }
    }
    let deadline = Date().addingTimeInterval(2)
    while sample == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    guard let sample, sample.state == .connected else { fatalError("Native sidebar fixture unreadable \(String(describing: sample?.state))") }
    require(sample.prompts == [.approval], "Visible approval pair missed in the test window")
    require(sample.rows.count == expected.count && Set(sample.rows.map(\.title)) == Set(expected.keys),
            "Unlabeled or out-of-scope control counted as a chat")
    require(sample.rows.allSatisfy { expected[$0.title] == $0.phase }, "Incorrect sidebar status")
    require(hidden?.rows.count == expected.count && hidden?.rows.allSatisfy {
        $0.title == "ChatGPT" && $0.id.hasPrefix("row-")
    } == true, "Private sidebar exposed titles through labels or identifiers")
    print("Native sidebar labels, privacy and out-of-scope filtering passed")
}
#endif
