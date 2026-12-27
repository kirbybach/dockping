import AppKit

func checkChatAttention() {
    let id = "22222222-2222-4222-8222-222222222222"
    let other = "11111111-1111-4111-8111-111111111111"
    func sample(_ phase: ChatPhase, _ key: String, _ turn: String = "first") -> ChatSnapshot {
        ChatSnapshot(rows:[ChatRow(source:.local,id:key,title:"Sample",phase:phase,timestamp:0,turn:turn)])
    }
    let ask = sample(.input,id)
    var alert = ChatAttention()
    for phase in ChatPhase.allCases where !phase.needsYou {
        require(!alert.observe(sample(phase,id),at:1,visible:false,reduced:false), "An ordinary update popped up")
    }
    require(alert.observe(ask,at:2,visible:false,reduced:false), "Missed a new reply request")
    require(alert.visibility(at:2) == 0 && alert.visibility(at:2.11) > 0.49 &&
            alert.visibility(at:2.23) == 1 && alert.lift(at:2.12,height:80) == 0,"Jump before reveal")
    for hz in [60,120] {
        for height: CGFloat in [36,68,81,128,150] {
            var peaks: [CGFloat] = []
            var previous: CGFloat = 0
            var rising = false
            for frame in 0...hz*2 {
                let now = 2 + Double(frame)/Double(hz)
                let offset = alert.lift(at:now,height:height)
                require(offset >= 0 && offset <= height*0.621,"Icon escaped bounce bounds")
                if offset < previous && rising { peaks.append(previous); rising = false }
                if offset > previous { rising = true }
                previous = offset
            }
            require(peaks.count == 3 && peaks[0] > height*0.60 && peaks[1] < peaks[0]*0.31 &&
                    peaks[2] < peaks[1]*0.30 && previous == 0,"Unexpected bounce profile")
        }
    }
    require(!alert.animating(at:3.2) && alert.visibility(at:4) == 1, "Display clock ran for the entire hold")
    let hint = ChatSnapshot(rows:ChatSnapshot.including(prompts:[.input],in:[]),controlsAvailable:true)
    require(!alert.observe(hint,at:4,visible:true,reduced:false) &&
            !alert.observe(ask,at:5,visible:true,reduced:false), "Duplicate prompt caused another bounce")
    require(!alert.expire(at:6.9,hovering:false,reduced:false) &&
            !alert.expire(at:7.1,hovering:true,reduced:false) &&
            alert.expire(at:7.2,hovering:false,reduced:false), "Incorrect expiry or hover hold")
    require(!alert.observe(ask,at:8,visible:false,reduced:false) && alert.visibility(at:8) == 0,
            "An unanswered question kept reappearing")
    require(alert.observe(sample(.input,other),at:9,visible:true,reduced:false) &&
            alert.visibility(at:9) == 1 && alert.lift(at:9.25,height:80) > 45,"Visible widget dipped or missed next chat")
    alert.dismiss(at:9.3,reduced:false)
    require(!alert.observe(sample(.input,other),at:9.7,visible:false,reduced:false) &&
            !alert.animating(at:9.7), "Click did not acknowledge prompt")
    require(alert.observe(sample(.input,other,"second"),at:10,visible:false,reduced:false),"Missed new turn")
    alert.observe(sample(.thinking,other),at:10.06,visible:true,reduced:false)
    require(alert.visibility(at:10.5) == 0 && alert.lift(at:10.5,height:80) == 0, "Answered request left an icon")
    require(alert.observe(sample(.approval,id),at:12,visible:false,reduced:true) &&
            alert.lift(at:12.25,height:80) == 0 && !alert.animating(at:12.3) &&
            alert.visibility(at:12.3) == 1, "Reduce Motion did not suppress bounce")
    alert.observe(ChatSnapshot(),at:13,visible:true,reduced:false)
    var unavailable = hint
    unavailable.controlsAvailable = false
    require(!alert.observe(unavailable,at:14,visible:false,reduced:false) &&
            alert.observe(hint,at:15,visible:false,reduced:false), "Unknown controls manufactured or suppressed a request")
}

func checkOverlappingRequests() {
    let a = ChatRow(source:.local, id:UUID().uuidString, title:"Alpha",phase:.input,
                    timestamp:1,turn:"1",pendingIDs:["call_1"])
    let b = ChatRow(source:.local, id:UUID().uuidString, title:"Beta",phase:.approval,
                    timestamp:2,turn:"2")
    let mixed = ChatSnapshot(rows:ChatSnapshot.ordered([a,b]),localAvailable:true)
    var alert = ChatAttention()
    func check(_ rows:[ChatRow], title:String, bounce:Bool, time:Double) {
        let next = alert.presentation(ChatSnapshot(rows:ChatSnapshot.ordered(rows),localAvailable:true))
        require(next.headline == title && next.direct?.title == title,"Misdirected popup")
        require(alert.observe(next,at:time,visible:false,reduced:false) == bounce,"Unexpected bounce for \(title)")
    }
    check([a],title:"Alpha",bounce:true,time:1)
    check([a,b],title:"Beta",bounce:true,time:2)
    check([a],title:"Alpha",bounce:false,time:3)
    var approvalOverQuestion = a
    approvalOverQuestion.phase = .approval
    check([approvalOverQuestion],title:"Alpha",bounce:true,time:3.1)
    check([a],title:"Alpha",bounce:false,time:3.2)
    var later = a
    later.pendingIDs.insert("call_2")
    check([later],title:"Alpha",bounce:true,time:4)
    later.pendingIDs.remove("call_1")
    check([later],title:"Alpha",bounce:false,time:5)
    later.pendingIDs = ["call_3"]
    check([later],title:"Alpha",bounce:true,time:6)
    alert = ChatAttention()
    check([b],title:"Beta",bounce:true,time:7)
    check([a,b],title:"Alpha",bounce:true,time:8)
    check([a,b],title:"Alpha",bounce:false,time:9)
    check([b],title:"Beta",bounce:false,time:10)

    var nav = ChatAttention()
    let work = sampleRow("Beta", .thinking, UUID().uuidString, time: 3)
    let done = sampleRow("Finished", .done, UUID().uuidString, time: 4)
    let all = ChatSnapshot(rows: [b, a, work, done], localAvailable: true)
    for (step, expected) in [b, a, work, b, a, work].enumerated() {
        let shown = nav.presentation(all)
        require(shown.direct == expected && shown.attention == 2 && shown.rows.count == 4,
                "Click rotation lost its destination or cleared a request")
        let bounce = nav.observe(shown, at: Double(step), visible: true, reduced: false)
        require(bounce == (step < 2), "Rotation repeated or suppressed a request alert")
        require(nav.presentation(all).direct == expected, "Refresh undid a click")
        nav.didOpen(expected)
    }
    require(all.rows == [b, a, work, done], "Widget changed menu order")
    require(nav.presentation(mixed, requestsOnly: true).direct == b, "Request cycle did not wrap")
    nav.didOpen(b)
    require(nav.presentation(all, requestsOnly: true).direct == a, "Shortcut ignored the last click")
    nav.didOpen(a)
    require(nav.presentation(all).direct == work, "Shortcut did not advance the widget")
    require(nav.presentation(all, requestsOnly: true).direct == b, "Quiet mode showed running work")
    let changed = ChatSnapshot(rows: [b, later, work])
    require(nav.presentation(changed).direct == later, "New question hidden by earlier visit")
    let newQuestion = nav.presentation(changed)
    require(nav.observe(newQuestion, at: 10, visible: true, reduced: false),
            "New question failed to alert")
    nav.didOpen(later)
    let newTurn = ChatRow(source: .local, id: b.id, title: b.title, phase: .approval,
                          timestamp: 5, turn: "third")
    require(nav.presentation(ChatSnapshot(rows: [newTurn, later, work])).direct == newTurn,
            "A new turn inherited the previous visit")
    let empty = nav.presentation(ChatSnapshot())
    nav.observe(empty, at: 11, visible: true, reduced: false)
    require(empty.direct == nil && nav.presentation(mixed).direct == b,
            "A cleared snapshot retained stale visits")
    let unknown = ChatSnapshot(rows: ChatSnapshot.including(prompts:[.approval],in:[]))
    require(nav.presentation(unknown).direct == nil, "Unidentified prompt received a destination")
    let one = ChatSnapshot(rows: [work, done])
    nav.didOpen(work)
    require(nav.presentation(one).direct == work, "History displaced the only active chat")
    var recent = work
    recent.phase = .recent
    let idle = ChatSnapshot(rows: [done, recent], privateTitles: true)
    nav.didOpen(done)
    let next = nav.presentation(idle)
    require(next.direct == recent && next.headline == "ChatGPT", "Idle rotation or privacy failed")
    nav.didOpen(recent)
    require(nav.presentation(idle).direct == done, "Recent chat cycle did not wrap")
    var unread = done
    unread.phase = .unread
    nav.didOpen(unread)
    var read = unread
    read.phase = .recent
    require(nav.presentation(ChatSnapshot(rows: [read, recent])).direct == recent,
            "Clearing unread immediately resurfaced the opened conversation")
    let catalog = ChatRow(source: .catalog, id: work.id.lowercased(), title: work.title,
                          phase: .thinking, timestamp: 42, turn: "42", link: ChatLink(work.destination))
    nav.didOpen(work)
    var other = done
    other.phase = .thinking
    require(nav.presentation(ChatSnapshot(rows: [catalog, other])).direct == other,
            "Switching data sources forgot the opened chat")
    func idleCatalog(_ stamp: Double) -> ChatRow {
        ChatRow(source: .catalog, id: catalog.id, title: catalog.title, phase: .recent,
                timestamp: stamp, turn: String(stamp), link: catalog.link)
    }
    nav.didOpen(idleCatalog(45))
    require(nav.presentation(ChatSnapshot(rows: [idleCatalog(46), done])).direct == idleCatalog(46),
            "New catalog activity inherited a visit to an older reply")
}

func checkPerformance() {
    func cached(_ age: Double = 1, hidden: Bool = true, observing: Bool = true, changed: Bool = false,
                manual: Bool = false, pending: Bool = false) -> Bool {
        ChatMonitor.canReuseWindow(age:age, hidden:hidden, observing:observing,
                                   changed:changed, manual:manual, pending:pending)
    }
    require(cached() && !cached(-1) && !cached(5) && !cached(hidden:false) && !cached(observing:false)
        && !cached(changed:true) && !cached(manual:true) && !cached(pending:true),
        "Only an unchanged, observed, hidden and recently checked chat window may skip a scan")
    let empty = ChatSnapshot()
    let alert = ChatSnapshot(rows:[ChatRow(source:.local,id:"demo",title:"Fixture",phase:.input,timestamp:0,turn:"a")])
    require(ChatMonitor.interval(for:alert,checks:true) == 1 && ChatMonitor.interval(for:empty,checks:true) < 2 &&
            ChatMonitor.interval(for:empty,checks:false) > 2, "Adaptive scheduling")
    require(!ChatMonitor.needsSidebarScan(age:1,foreground:false,manual:false,pending:false) &&
            ChatMonitor.needsSidebarScan(age:1,foreground:false,manual:false,pending:true) &&
            ChatMonitor.needsSidebarScan(age:1,foreground:true,manual:true,pending:false),"Sidebar budget")
}

func checkChatUsage() {
    let current = Date(timeIntervalSince1970:1000)
    let limits = Data("""
    {"result":{"rateLimits":{"primary":{"usedPercent":1}},
               "rateLimitsByLimitId":{"other":{"primary":{"usedPercent":99}},
               "codex":{"primary":{"usedPercent":33,"windowDurationMins":300,"resetsAt":2000},
                        "secondary":{"usedPercent":64,"windowDurationMins":10080,"resetsAt":1020}}}}}
    """.utf8)
    let tokens = Data("""
    {"result":{"summary":{"lifetimeTokens":4000000000,"currentStreakDays":7},
      "dailyUsageBuckets":[{"startDate":"2026-12-10","tokens":987},{"startDate":"2026-12-09","tokens":1000}]}}
    """.utf8)
    let sample = ChatUsage(limits:limits,activity:tokens)
    require(sample.windows.map(\.name) == ["5-hour","Weekly"],"Lost a reported window or used the wrong bucket")
    require(sample.limiting(at:current)?.remaining == 36,"Gauge must show remaining allowance")
    require(sample.limiting(at:current.addingTimeInterval(20))?.remaining == 67,"Expired window still displayed")
    require(sample.limiting(at:current.addingTimeInterval(1000)) == nil,"Assumed a reset without confirmation")
    require(sample.latest?.tokens == 987 && sample.lifetime == 4_000_000_000 && sample.streak == 7,"Activity summary mismatch")
    let one = ChatUsage(limits:Data(#"{"result":{"rateLimits":{"primary":{"usedPercent":100},"secondary":null}}}"#.utf8),activity:nil)
    require(one.windows.count == 1 && one.limiting(at:current)?.remaining == 0,"Exhausted limit treated as missing")
    let partial = ChatUsage(limits:Data(#"{"error":{"code":-1}}"#.utf8),activity:tokens)
    require(partial.available && partial.windows.isEmpty && partial.latest != nil,"Limit error hid token totals")
    for response in ["{}", "invalid", #"{"result":{"rateLimits":{"primary":null}}}"#,
                     #"{"result":{"rateLimits":{"limitId":"other","primary":{"usedPercent":1}}}}"#] {
        require(!ChatUsage(limits:Data(response.utf8),activity:nil).available,"Missing limit became a real reading")
    }
    let invalid = Data("""
    {"result":{"summary":{"lifetimeTokens":-1,"currentStreakDays":-1},
      "dailyUsageBuckets":[{"startDate":"2026-12-11","tokens":-5},{"startDate":"unknown","tokens":6}]}}
    """.utf8)
    require(!ChatUsage(limits:nil,activity:invalid).available, "Invalid usage created a reading")
    let monitor = ChatUsageMonitor()
    monitor.follow(nil)
    monitor.visibilityChanged(true)
    monitor.refresh()
    require(!monitor.busy && monitor.lastRead == nil && !monitor.value.available, "Disabled usage still active")
}
