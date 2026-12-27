import AppKit
import SQLite3

let chatAppID = "com.openai.codex"

enum ChatPhase: Int, CaseIterable {
    case approval, input, failed, thinking, unread, done, interrupted, unknown, recent

    var badge: String {
        switch self {
        case .approval: return "Needs approval"
        case .input: return "Needs your reply"
        case .failed: return "Failed"
        case .thinking: return "Thinking"
        case .unread: return "Unread reply"
        case .done: return "Done"
        case .interrupted: return "Stopped"
        case .unknown: return "Status unavailable"
        case .recent: return "Recent"
        }
    }

    var compactBadge: String {
        switch self {
        case .approval: return "Approval"
        case .input: return "Reply"
        case .unread: return "Unread"
        case .unknown: return "Unknown"
        default: return badge
        }
    }

    var icon: String {
        switch self {
        case .approval: return "hand.raised.fill"
        case .input: return "bubble.left.and.text.bubble.right.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .thinking: return "ellipsis.circle.fill"
        case .unread: return "circle.fill"
        case .done: return "checkmark.circle.fill"
        case .interrupted: return "stop.circle.fill"
        case .unknown: return "questionmark.circle"
        case .recent: return "clock"
        }
    }

    var needsYou: Bool { self == .approval || self == .input }
    var live: Bool { needsYou || self == .thinking }
    var finished: Bool { self == .done || self == .interrupted || self == .failed }

    static func local(status: String, completed: Bool, age: TimeInterval) -> ChatPhase {
        switch status {
        case "waitingOnApproval" where !completed: return .approval
        case "waitingOnUserInput" where !completed: return .input
        case "inProgress" where !completed && age >= -60 && age < 1800: return .thinking
        case "completed" where completed: return .done
        case "failed": return .failed
        case "interrupted": return .interrupted
        default: return .unknown
        }
    }
}

/// Only canonical, single-conversation destinations. Never forward arbitrary
/// sidebar URLs, parameters, fragments or titles to a registered URL handler.
struct ChatLink: Equatable {
    let id: String
    let url: URL

    init?(_ input: URL?) {
        guard let input, input.user == nil, input.password == nil, input.port == nil,
              let token = UUID(uuidString: input.lastPathComponent) else { return nil }
        let id = token.uuidString.lowercased()
        let base: String
        switch (input.scheme, input.host, input.path.lowercased()) {
        case ("codex", "threads", "/\(id)"): base = "codex://threads/"
        case ("https", "chatgpt.com", "/c/\(id)"): base = "https://chatgpt.com/c/"
        default: return nil
        }
        guard let clean = URL(string: base + id) else { return nil }
        self.id = id
        self.url = clean
    }
}

struct ChatRow: Equatable {
    enum Source: String { case local = "Codex", sidebar = "ChatGPT", catalog = "ChatGPT catalog", window = "Visible prompt" }
    let source: Source
    let id: String
    let title: String
    var phase: ChatPhase
    let timestamp: TimeInterval
    let turn: String
    var working = false
    var link: ChatLink?
    // Only opaque call IDs, held in memory until the matching replies arrive.
    var pendingIDs = Set<String>()
    var linkedID: String? { link?.id }
    var confirmed: Bool { source == .local || linkedID != nil }
    var request: Bool { phase.needsYou && confirmed }
    var possible: Bool { phase.needsYou && !confirmed }
    var running: Bool { phase == .thinking || working }
    var status: String {
        if possible { return phase == .approval ? "Check approval" : "Check reply" }
        return phase == .input && working ? "Reply requested · Still working" : phase.badge
    }

    var identity: String { "\(source.rawValue):\(id)" }
    var revision: String { "\(identity):\(turn):\(phase.rawValue)" }
    var destination: URL? {
        if source == .sidebar || source == .catalog { return link?.url }
        guard source == .local, UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/\(id)")
    }

    static func cleanTitle(_ raw: String) -> String {
        String(raw.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }
}

enum SidebarState: Equatable {
    case off, noPermission, unavailable, connected
}

struct ChatSnapshot: Equatable {
    var rows: [ChatRow] = []
    var localAvailable = false
    var catalogAvailable = false
    var sidebar = SidebarState.off
    var requestsAvailable = false
    var controlsAvailable = false
    var generationVisible = false
    var limited = false
    var privateTitles = false
    var requests: [ChatRow] { rows.filter(\.request) }
    var attention: Int { requests.count }
    var uncertain: Bool { rows.contains(where: \.possible) }
    var thinking: Int { rows.filter(\.running).count }
    var direct: ChatRow? {
        // Follow the headline, even when more than one chat needs attention.
        // A missing link on the first row never falls through to another chat.
        guard let row = rows.first, row.destination != nil else { return nil }
        return row
    }
    var needsAttention: Bool { attention > 0 || uncertain }
    var coverage: String {
        if !localAvailable && !catalogAvailable && sidebar != .connected { return "Status unavailable" }
        if sidebar == .unavailable || sidebar == .noPermission { return catalogAvailable ? "Sidebar unavailable" : "Codex only" }
        if !localAvailable || limited { return "Limited visibility" }
        return "No recent activity"
    }

    // The widget describes the same row its click opens. Totals belong in the menu bar.
    var headline: String { privateTitles ? "ChatGPT" : rows.first?.title ?? "ChatGPT" }
    var detail: String { rows.first?.status ?? coverage }

    // Loss of coverage is a source status. Only current evidence can
    // create a request. Reusing a previous alert here makes it self-sustaining.
    static func sampled(local: [ChatRow]?, catalog: [ChatRow]? = nil, window: ChatSidebar.Sample, dismissed: Set<String>,
                        sidebar: Bool, requests: Bool, controls: Bool,
                        questionsAvailable: Bool, privateTitles: Bool) -> ChatSnapshot {
        let connected = sidebar && window.state == .connected
        let visible = controls && window.controlsAvailable
        // A verified UUID can be present on multiple surfaces. Keep local
        // requests and turn IDs intact. Never infer a match from a title.
        var combined = local ?? []
        for chat in catalog ?? [] {
            if let i = combined.firstIndex(where: { $0.id.lowercased() == chat.id }) {
                if chat.running && combined[i].phase.finished && chat.timestamp > combined[i].timestamp {
                    combined[i] = chat
                }
            } else {
                combined.append(chat)
            }
        }
        // Preserve Tempo's explicit sidebar states and request priority.
        // A verified stop control can fill in a missing spinner for a chat.
        var observed = connected ? window.rows : []
        let generating = visible && window.prompts.contains(.thinking)
        if connected && generating {
            for link in window.generating {
                if let i = combined.firstIndex(where: { $0.id.lowercased() == link.id }) {
                    if !combined[i].phase.live { combined[i].phase = .thinking }
                } else if let i = observed.firstIndex(where: { $0.linkedID == link.id }) {
                    if !observed[i].phase.live { observed[i].phase = .thinking }
                } else {
                    observed.append(ChatRow(source: .sidebar, id: link.id, title: "ChatGPT",
                        phase: .thinking, timestamp: 0, turn: "", link: link))
                }
            }
        }
        let rows = merged(local: combined, sidebar: observed, dismissed: dismissed)
        let limited = local == nil || (requests && !questionsAvailable) ||
            (controls && !visible) || (sidebar && !connected)
        return ChatSnapshot(rows: visible && !window.prompts.isEmpty ? including(prompts: window.prompts, in: rows) : rows,
            localAvailable: local != nil, catalogAvailable: catalog != nil, sidebar: sidebar ? window.state : .off,
            requestsAvailable: questionsAvailable, controlsAvailable: visible, generationVisible: generating,
            limited: limited, privateTitles: privateTitles)
    }

    static func merged(local: [ChatRow], sidebar: [ChatRow], dismissed: Set<String>) -> [ChatRow] {
        var result = local
        for item in sidebar {
            // A title can be duplicated across accounts and surfaces, even if
            // each surface currently exposes only one matching row.
            if let verified = item.linkedID, let match = local.firstIndex(where: { $0.id.lowercased() == verified }) {
                let prior = result[match]
                if prior.source == .catalog && (item.phase.needsYou || (item.running && !prior.phase.live)) {
                    result[match].phase = item.phase
                } else if item.phase == .thinking && prior.phase.finished && item.timestamp > prior.timestamp {
                    // A new turn can reach the sidebar before local history. The
                    // first observation stays fixed across polls, so a subsequent
                    // completion wins even if the spinner is still cached.
                    result[match] = ChatRow(source: .local, id: prior.id, title: prior.title,
                        phase: .thinking, timestamp: item.timestamp, turn: item.turn)
                } else if item.phase.needsYou && prior.phase.live && item.phase.rawValue < prior.phase.rawValue {
                    result[match].phase = item.phase
                }
            } else if !result.contains(where: { $0.source == item.source && $0.id == item.id }) {
                result.append(item)
            }
        }
        return ordered(result, dismissed: dismissed)
    }

    static func ordered(_ items: [ChatRow], dismissed: Set<String> = []) -> [ChatRow] {
        func rank(_ row: ChatRow) -> Int {
            if row.request { return row.phase == .approval ? 0 : 1 }
            if row.possible { return 2 }
            // A sidebar timestamp is when we first *saw* the row. Opening
            // the sidebar must not displace a running chat we can open.
            if row.running {
                let linked = row.destination != nil
                return linked ? 3 : 4
            }
            return 5
        }
        let result = items.sorted {
            let first = rank($0), second = rank($1)
            if first != second { return first < second }
            if $0.timestamp != $1.timestamp { return $0.timestamp > $1.timestamp }
            return $0.identity < $1.identity
        }
        var recent = 0
        return result.filter { row in
            if row.phase.live { return true }
            recent += 1
            return recent <= 6 && (dismissed.isEmpty || !dismissed.contains(row.revision))
        }
    }
}

/// The optional question check returns pending call IDs for a running turn. SQLite
/// matches only envelope markers and request IDs in place. No question, response,
/// message, command or tool argument crosses the SQLite boundary.
/// These tables are versioned by the desktop app. Fail closed on schema changes.
final class LocalTurns {
    private let metadata: URL
    private let turns: URL

    // This reader belongs to the serial chat queue. A prepared statement can
    // survive multiple checks. A transaction or a result must never do so.
    private struct FileID: Equatable {
        let device: dev_t
        let inode: ino_t
        init?(_ path: String) {
            var info = stat()
            guard stat(path, &info) == 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private final class Session {
        let main: FileID
        let history: FileID
        let titles: Bool
        let requests: Bool
        var db: OpaquePointer?
        var statement: OpaquePointer?
        var question: OpaquePointer?

        init(_ main: FileID, _ history: FileID, titles: Bool, requests: Bool) {
            self.main = main
            self.history = history
            self.titles = titles
            self.requests = requests
        }
        deinit {
            sqlite3_finalize(question)
            sqlite3_finalize(statement)
            sqlite3_close(db)
        }
    }

    private var session: Session?
    func disconnect() { session = nil }

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        metadata = directory.appendingPathComponent("state_5.sqlite")
        turns = directory.appendingPathComponent("thread_history_1.sqlite")
    }

    func read(at now: TimeInterval) -> [ChatRow]? {
        var available = false
        return read(at: now, detectRequests: false, requestsAvailable: &available)
    }

    func read(at now: TimeInterval, detectRequests: Bool, requestsAvailable: inout Bool,
              titles: Bool = true) -> [ChatRow]? {
        requestsAvailable = false
        guard let main = FileID(metadata.path), let history = FileID(turns.path) else {
            disconnect()
            return nil
        }
        if session?.main != main || session?.history != history ||
            session?.titles != titles || session?.requests != detectRequests {
            disconnect()
            let fresh = Session(main, history, titles: titles, requests: detectRequests)
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
            guard sqlite3_open_v2(metadata.path, &fresh.db, flags, nil) == SQLITE_OK else { return nil }
            sqlite3_busy_timeout(fresh.db, 35)
            let readOnly = (turns.absoluteString + "?mode=ro").replacingOccurrences(of: "'", with: "''")
            let setup = """
            PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY; PRAGMA query_only=ON;
            ATTACH DATABASE '\(readOnly)' AS history;
            PRAGMA main.cache_size=-512; PRAGMA history.cache_size=-512;
            """
            guard sqlite3_exec(fresh.db, setup, nil, nil, nil) == SQLITE_OK,
                  sqlite3_db_readonly(fresh.db, "history") == 1 else { return nil }
            session = fresh
        }
        guard let session else { return nil }
        let db = session.db
        // Both flags match a large share of the desktop database. Without
        // these hints SQLite walks every unarchived thread and sorts them
        // into a temporary table instead of seeking the last day by date.
        if session.statement == nil {
            let query = """
            SELECT t.id, \(titles ? "t.name" : "NULL"), t.updated_at, h.status, h.started_at, h.completed_at, h.turn_id
            FROM threads t JOIN history.thread_turns h ON h.thread_id=t.id
              AND h.rollout_ordinal=(SELECT MAX(k.rollout_ordinal) FROM history.thread_turns k WHERE k.thread_id=t.id)
            WHERE likely(t.archived=0) AND likely(t.source IN ('vscode','appServer')) AND t.attached_thread_parent_id IS NULL
              AND t.updated_at >= ? AND lower(t.originator) LIKE '%desktop%'
            ORDER BY t.updated_at DESC LIMIT 64
            """
            guard sqlite3_prepare_v2(db, query, -1, &session.statement, nil) == SQLITE_OK else {
                disconnect()
                return nil
            }
        }
        let statement = session.statement
        defer {
            for item in [session.question, statement].compactMap({ $0 }) {
                sqlite3_reset(item)
                sqlite3_clear_bindings(item)
            }
        }
        sqlite3_bind_double(statement, 1, now-86400)
        // An async question is itself a completed item. Only a later reply
        // to this call in this turn (or a terminal turn) can clear it.
        if detectRequests && session.question == nil {
            let sql = """
            WITH pending AS MATERIALIZED (
              SELECT item_id, rollout_ordinal FROM history.thread_items
              WHERE thread_id=?1 AND turn_id=?2 AND item_type='agentMessage'
                AND item_id GLOB 'call_?*' AND length(item_id) <= 192
                AND item_id NOT GLOB '*[^a-zA-Z0-9_-]*'
                AND CASE WHEN json_valid(item_json)
                         THEN json_array_length(item_json, '$.questions')>0 ELSE 0 END
            ), replies AS (
              SELECT rollout_ordinal, CASE WHEN json_valid(item_json) THEN
                trim(json_extract(item_json,'$.content[0].text'),char(10,13,32,9)) END AS envelope
              FROM history.thread_items WHERE thread_id=?1 AND turn_id=?2
                AND item_type='userMessage' AND rollout_ordinal>(SELECT MIN(rollout_ordinal) FROM pending)
            ), markers AS (
              SELECT rollout_ordinal, CASE WHEN envelope GLOB '<send_user_message_question_reply>*</send_user_message_question_reply>'
                THEN substr(envelope,length('<send_user_message_question_reply>')+1,
                  length(envelope)-length('<send_user_message_question_reply></send_user_message_question_reply>'))
                END AS payload FROM replies
            ), ids AS MATERIALIZED (
              SELECT m.rollout_ordinal, CASE WHEN j.type='object' THEN json_extract(j.value,'$.questionItemId') END AS token
              FROM markers m, json_each(CASE WHEN json_valid(m.payload) THEN m.payload ELSE '[]' END) j
            )
            SELECT DISTINCT q.item_id FROM pending q WHERE NOT EXISTS (
              SELECT 1 FROM ids r WHERE r.rollout_ordinal>q.rollout_ordinal
                AND CASE WHEN json_valid(r.token) THEN
                  json_extract(r.token,'$[0]')='request_user_input_async'
                  AND json_extract(r.token,'$[1]')=q.item_id ELSE 0 END
            )
            """
            _ = sqlite3_prepare_v2(db, sql, -1, &session.question, nil)
        }
        let question = session.question
        requestsAvailable = question != nil
        func text(_ i: Int32) -> String {
            sqlite3_column_text(statement, i).map { String(cString: $0) } ?? ""
        }
        var result = [ChatRow]()
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return result }
            guard step == SQLITE_ROW else { disconnect(); return nil }
            let id = text(0)
            guard UUID(uuidString: id) != nil else { continue }
            let updated = sqlite3_column_double(statement, 2)
            let ended = sqlite3_column_double(statement, 5)
            let started = sqlite3_column_double(statement, 4)
            var phase = ChatPhase.local(status: text(3), completed: ended > 0, age: now-max(updated, started))
            // An explicit unanswered question can outlast the 30-minute
            // stale-work cutoff. It still expires with the turn or day.
            var ids = Set<String>()
            if requestsAvailable, ["inProgress","waitingOnUserInput","waitingOnApproval"].contains(text(3)), ended <= 0, let question {
                sqlite3_reset(question)
                sqlite3_bind_value(question, 1, sqlite3_column_value(statement, 0))
                sqlite3_bind_value(question, 2, sqlite3_column_value(statement, 6))
                var step = sqlite3_step(question)
                while step == SQLITE_ROW {
                    if let key = sqlite3_column_text(question, 0) { ids.insert(String(cString: key)) }
                    step = sqlite3_step(question)
                }
                if step != SQLITE_DONE {
                    ids.removeAll()
                    disconnect()
                    requestsAvailable = false
                } else if !ids.isEmpty && phase != .approval { phase = .input }
            }
            let time = ended > 0 ? ended : started
            guard phase != .unknown, phase.live || now-time <= 86400 else { continue }
            let name = titles ? ChatRow.cleanTitle(text(1)) : ""
            result.append(ChatRow(source: .local, id: id, title: name.isEmpty ? "Codex chat" : name,
                                  phase: phase, timestamp: time, turn: text(6),
                                  working: phase == .input && text(3) == "inProgress", pendingIDs: ids))
        }
    }
}

/// Sampling is isolated from the Dock display link. Only one read can be
/// outstanding, and a result cannot survive a process or permission change.
final class ChatMonitor {
    private let worker = DispatchQueue(label: "com.kirbybach.dockping.chat", qos: .utility)
    private let turns = LocalTurns()
    private let catalog = ChatCatalog()
    private var timer: Timer?
    private var process: pid_t?
    private var useSidebar = false
    private var checkRequests = false
    private var checkControls = false
    private var privateTitles = true
    private(set) var sampledAt: Date?
    private var generation = 0
    private var reading = false
    private var refreshRequested = false
    private var dismissed = Set<String>()
    private var previousSidebar: [String: ChatRow] = [:]
    private var lastSidebarRead: CFTimeInterval = 0
    private var lastControlsRead: CFTimeInterval = 0
    private var windowSignals: ChatWindowSignals?
    private var windowChanged = true
    private var visible = false
    private(set) var snapshot = ChatSnapshot()
    var changed: ((ChatSnapshot) -> Void)?

    func follow(_ pid: pid_t?, sidebar: Bool, requests: Bool, controls: Bool, privateTitles: Bool = true) {
        guard pid != process || sidebar != useSidebar || requests != checkRequests ||
                controls != checkControls || privateTitles != self.privateTitles else { return }
        generation += 1
        worker.async { [turns] in turns.disconnect() }
        if pid != process || sidebar != useSidebar || privateTitles != self.privateTitles { dismissed.removeAll() }
        checkRequests = requests
        checkControls = controls
        self.privateTitles = privateTitles
        sampledAt = nil
        process = pid
        useSidebar = sidebar
        previousSidebar.removeAll()
        lastSidebarRead = 0
        lastControlsRead = 0
        windowSignals = nil
        windowChanged = true
        timer?.invalidate()
        timer = nil
        publish(ChatSnapshot())
        guard let pid else { return }
        refresh()
        if sidebar || controls {
            let version = generation
            worker.async { [weak self] in
                guard let signals = ChatWindowSignals(pid: pid) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == version else { return }
                    self.windowSignals = signals
                    signals.start { [weak self] in self?.windowChanged = true }
                }
            }
        }
    }

    func visibilityChanged(_ shown: Bool) {
        guard visible != shown else { return }
        visible = shown
        guard shown, process != nil, useSidebar || checkControls else { return }
        let stamp = CACurrentMediaTime()
        if windowChanged || (useSidebar && stamp-lastSidebarRead >= 1) ||
            (checkControls && stamp-lastControlsRead >= 1) {
            windowChanged = true
            refresh()
        }
    }

    static func interval(for snapshot: ChatSnapshot, checks: Bool) -> TimeInterval {
        if snapshot.needsAttention || snapshot.thinking > 0 { return 1.0 }
        return checks ? 1.45 : 3.0
    }

    private func schedule(after elapsed: TimeInterval) {
        guard process != nil else { return }
        timer?.invalidate()
        let interval = Self.interval(for: snapshot, checks: checkRequests || checkControls || useSidebar)
        let timer = Timer(timeInterval: max(0.25,interval-elapsed), repeats: false) { [weak self] _ in self?.refresh(manual:false) }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func clearFinished() {
        dismissed.formUnion(snapshot.rows.filter { $0.phase.finished }.map(\.revision))
        var next = snapshot
        next.rows.removeAll { $0.phase.finished }
        publish(next)
    }

    private func publish(_ value: ChatSnapshot) {
        if snapshot == value { return }
        snapshot = value
        changed?(value)
    }

    /// The optional sidebar can require hundreds of cross-process calls.
    /// Keep local turns and visible prompt controls on the fast path. Reuse
    /// previously sanitized row labels only between successful sidebar scans.
    static func needsSidebarScan(age:Double, foreground:Bool, manual:Bool, pending:Bool) -> Bool {
        manual || pending || age < 0 || age >= (foreground ? 1.90 : 3.90)
    }

    // Local turns and explicit requests stay on their normal schedule. While
    // hidden, coalesce window changes into that same tick. Recheck even a
    // quiet window periodically in case an embedded control omitted an event.
    static func canReuseWindow(age: Double, hidden: Bool, observing: Bool, changed: Bool,
                               manual: Bool, pending: Bool) -> Bool {
        hidden && observing && !changed && !manual && !pending && age >= 0 && age < 4.90
    }

    func refresh(manual:Bool = true) {
        guard let pid = process else { return }
        guard !reading else {
            if manual { refreshRequested = true }
            return
        }
        refreshRequested = false
        timer?.invalidate()
        timer = nil
        reading = true
        let version = generation, enabled = useSidebar, requests = checkRequests, controls = checkControls
        let hide = privateTitles
        let stamp = CACurrentMediaTime()
        let dirty = windowChanged
        windowChanged = false
        func quiet(_ last: Double) -> Bool {
            last > 0 && Self.canReuseWindow(age:stamp-last, hidden:!visible, observing:windowSignals != nil,
                                            changed:dirty, manual:manual, pending:snapshot.needsAttention)
        }
        let skipControls = controls && !snapshot.generationVisible && snapshot.controlsAvailable && quiet(lastControlsRead) &&
            !snapshot.rows.contains { $0.source == .window }
        let skipSidebar = enabled && !snapshot.generationVisible && snapshot.sidebar == .connected &&
            (quiet(lastSidebarRead) || (!dirty && !Self.needsSidebarScan(age:stamp-lastSidebarRead,
                foreground:NSRunningApplication(processIdentifier:pid)?.isActive == true,
                manual:manual, pending:snapshot.needsAttention)))
        let cached = skipSidebar ? Array(previousSidebar.values) : []
        worker.async { [weak self, turns, catalog] in
            let now = Date().timeIntervalSince1970
            var available = false
            let local = turns.read(at: now, detectRequests: requests, requestsAvailable: &available, titles: !hide)
            let catalogRows = catalog.read(at: now, titles: !hide)
            let questionCheck = available
            let canReuse = (skipSidebar || skipControls) && LiveDockRow.permitted &&
                local?.contains(where: { $0.phase.needsYou }) == false
            let reuse = canReuse && skipSidebar
            let reuseControls = canReuse && skipControls
            let sidebar: ChatSidebar.Sample = {
                var result = (enabled && !reuse) || (controls && !reuseControls)
                    ? ChatSidebar(pid:pid).read(sidebar:enabled && !reuse,controls:controls && !reuseControls,privateTitles:hide)
                    : ChatSidebar.Sample(state:.off)
                if reuseControls && result.state != .noPermission { result.controlsAvailable = true }
                if reuse && result.state != .noPermission {
                    result.state = .connected
                    result.rows = cached
                }
                return result
            }()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.reading = false
                guard self.generation == version else { self.refresh(); return }
                self.sampledAt = Date()
                if enabled && !reuse { self.lastSidebarRead = stamp }
                if controls && !reuseControls { self.lastControlsRead = stamp }
                var current = [String:ChatRow]()
                for (index, row) in sidebar.rows.enumerated() {
                    if let old = self.previousSidebar[row.id], old.phase == row.phase, old.link == row.link, old.title == row.title {
                        current[row.id] = old
                    } else {
                        current[row.id] = ChatRow(source: .sidebar, id: row.id, title: row.title,
                            phase: row.phase, timestamp: now-Double(index)/100, turn: String(now), link: row.link)
                    }
                }
                self.previousSidebar = current
                var sample = sidebar
                sample.rows = Array(current.values)
                self.publish(ChatSnapshot.sampled(local: local, catalog: catalogRows, window: sample, dismissed: self.dismissed,
                    sidebar: enabled, requests: requests, controls: controls,
                    questionsAvailable: questionCheck, privateTitles: hide))
                if self.refreshRequested { self.refresh() }
                else { self.schedule(after: Date().timeIntervalSince1970-now) }
            }
        }
    }
}
