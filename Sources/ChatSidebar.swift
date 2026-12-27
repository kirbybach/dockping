import AppKit
import ApplicationServices

/// Watch for structural changes only. Never retain the elements delivered by
/// the other app, or subscribe to text or value changes. Registration happens
/// on the chat worker. Delivery and teardown share the main run loop.
final class ChatWindowSignals {
    private let observer: AXObserver
    private var invalidate: (() -> Void)?

    init?(pid: pid_t) {
        guard AXIsProcessTrusted() else { return nil }
        var result: AXObserver?
        guard AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            let signals = Unmanaged<ChatWindowSignals>.fromOpaque(context).takeUnretainedValue()
            signals.invalidate?()
        }, &result) == .success, let result else { return nil }
        observer = result
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.06)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        let names = [kAXCreatedNotification, kAXSheetCreatedNotification, kAXWindowCreatedNotification,
                     kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification,
                     kAXApplicationActivatedNotification, kAXLayoutChangedNotification]
        // Without creation notifications we keep the normal scanning path.
        for name in names {
            let status = AXObserverAddNotification(observer, application, name as CFString, ref)
            if name == kAXCreatedNotification && status != .success { return nil }
        }
    }

    func start(invalidate: @escaping () -> Void) {
        self.invalidate = invalidate
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    deinit {
        if invalidate != nil {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }
}

/// Only explicit, standalone status labels qualify. A title mentioning
/// "approval" or an ordinary idle row must never manufacture a request.
enum SidebarLabels {
    static func phase(_ text: String) -> ChatPhase? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
            .lowercased()
        switch key {
        case "needs approval", "approval needed", "waiting for approval", "approval required",
             "pending approval", "awaiting approval", "waiting on approval", "waitingonapproval",
             "needs your approval", "requires approval", "permission requested": return .approval
        case "needs input", "waiting for input", "needs your input", "waiting for your response",
             "waiting on user input", "waitingonuserinput", "needs your reply", "needs your attention",
             "waiting for you", "waiting for user input", "needs attention", "action required": return .input
        case "thinking", "in progress", "inprogress", "generating reply", "working on a response", "working", "running", "generating", "responding",
             "generating response", "working on it", "chat in progress", "response in progress": return .thinking
        case "done", "completed", "finished", "reply ready", "response ready", "turn complete": return .done
        case "unread", "unread reply", "new response", "unread response": return .unread
        case "stopped", "interrupted", "cancelled", "canceled": return .interrupted
        case "failed", "response failed", "error": return .failed
        default:
            guard key.hasPrefix("thinking ") || key.hasPrefix("working ") else { return nil }
            return key.range(of: #"^(thinking|working) (for )?([0-9]+m )?[0-9]+(s|m| seconds?| minutes?)$"#,
                             options: .regularExpression) == nil ? nil : .thinking
        }
    }

    static func parse(labels: [String], url: URL? = nil, progress: Bool = false) -> ChatRow? {
        var title: String?
        var phases: [ChatPhase] = []
        let link = ChatLink(url)
        for original in labels {
            let fragments = original.components(separatedBy: .newlines)
            for line in fragments {
                var value = ChatRow.cleanTitle(line)
                guard !value.isEmpty, value.count < 160 else { continue }
                if let state = phase(value) { phases.append(state); continue }
                // VoiceOver sometimes joins a button's name and state with punctuation.
                for delimiter in [", ", " · ", " — ", " • "] {
                    if let part = value.range(of: delimiter, options: .backwards),
                       let state = phase(String(value[part.upperBound...])) {
                        // A title such as "Budget, approval required" has no
                        // independent request signal. Require a separate label.
                        if state.needsYou { break }
                        phases.append(state)
                        value = String(value[..<part.lowerBound])
                        break
                    }
                }
                guard !["more", "options", "chat", "chat options", "open chat", "open conversation",
                        "conversation", "pinned", "codex", "chatgpt", "today", "yesterday", "now", "just now"]
                        .contains(value.lowercased()),
                      value.range(of: #"^\d+\s*(s|m|h|d|w|mo|y)( ago)?$"#, options: .regularExpression) == nil else { continue }
                if title == nil { title = value }
            }
        }
        if progress { phases.append(.thinking) }
        guard let title, !title.isEmpty, let state = phases.min(by: { $0.rawValue < $1.rawValue }) else { return nil }
        return ChatRow(source: .sidebar, id: link?.id ?? title, title: title, phase: state, timestamp: 0, turn: "", link: link)
    }
}

/// Read-only. Locate a sidebar by role before reading any row text. Do not
/// descend into a main landmark, a document, an editor or a conversation.
/// Returning no observations is preferable to guessing from app activity.
struct ChatSidebar {
    struct Sample {
        var state: SidebarState
        var rows: [ChatRow] = []
        var prompts = Set<ChatPhase>()
        var controlsAvailable = false
        var generating = [ChatLink]()

        // Keep the control and its selected chat in the same window. Never
        // use a different window's selection, a recent title or a cached row.
        mutating func observeWindow(_ phase: ChatPhase?, selection: [ChatLink?]) {
            guard let phase else { return }
            prompts.insert(phase)
            guard phase == .thinking, selection.count == 1, let link = selection[0],
                  !generating.contains(link) else { return }
            generating.append(link)
        }
    }

    private struct Node {
        let role: String
        let subrole: String
        let children: [AXUIElement]
        let labels: [String]
        let url: URL?
        let selected: Bool
    }

    private let application: AXUIElement
    private let deadline: Double
    init(pid: pid_t) {
        application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.06)
        deadline = CACurrentMediaTime()+0.45
    }

    private func node(_ element: AXUIElement, inside: Bool) -> Node? {
        guard CACurrentMediaTime() < deadline else { return nil }
        var attributes = ["AXRole", "AXSubrole", "AXVisibleChildren", "AXChildren"]
        if inside { attributes += ["AXTitle","AXDescription","AXHelp","AXURL","AXSelected"] }
        var data: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributes as CFArray, [], &data) == .success,
              let array = data as? [Any], array.count == attributes.count,
              let role = array[0] as? String else { return nil }
        let children = (array[2] as? [AXUIElement]) ?? (array[3] as? [AXUIElement]) ?? []
        let subrole = array[1] as? String ?? ""
        var labels: [String] = inside ? array[4...6].compactMap { $0 as? String } : []
        if inside && role == "AXStaticText" && labels.isEmpty {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
               let label = value as? String { labels.append(label) }
        }
        return Node(role: role, subrole: subrole, children: children, labels: labels,
                    url: inside ? array[7] as? URL : nil,
                    selected: inside && array[8] as? Bool == true)
    }

    private func isSidebar(_ item: Node, element: AXUIElement) -> Bool {
        if item.subrole == "AXSidebar" || item.role == "AXSidebar" { return true }
        guard ["AXLandmarkNavigation", "AXLandmarkComplementary"].contains(item.subrole) ||
              ["AXGroup","AXList","AXOutline","AXNavigation"].contains(item.role) else { return false }
        var data: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, ["AXTitle","AXDescription","AXIdentifier"] as CFArray,
                                                       [], &data) == .success, let values = data as? [Any] else { return false }
        let names = values.compactMap { ($0 as? String)?.lowercased() }
        return names.contains { ["sidebar","chat sidebar","chat history","chats","conversations",
                                  "recent chats","chatgpt sidebar","history sidebar","chatgpt navigation",
                                  "sidebar navigation","thread list","threads"].contains($0) }
            || item.subrole == "AXLandmarkNavigation" && names.allSatisfy(\.isEmpty)
    }

    private func findSidebar(_ window: AXUIElement) -> [AXUIElement]? {
        var queue = [window]
        var index = 0
        while index < queue.count && index < 110 && CACurrentMediaTime() < deadline {
            let element = queue[index]
            index += 1
            guard let item = node(element, inside: false),
                  !["AXLandmarkMain", "AXDocumentArticle", "AXLandmarkSearch", "AXApplicationDialog"].contains(item.subrole)
            else { continue }
            if isSidebar(item, element: element) { return item.children }
            if ["AXWindow", "AXGroup", "AXSplitGroup", "AXScrollArea", "AXWebArea", "AXList", "AXOutline"].contains(item.role) {
                queue.append(contentsOf: item.children.prefix(32))
            }
        }
        return nil
    }

    private func rows(in elements: [AXUIElement], selection: inout [ChatLink?]) -> [ChatRow] {
        var result = [ChatRow]()
        var count = 0
        func visit(_ element: AXUIElement, depth: Int) {
            guard count < 280, depth < 18, result.count < 32, let item = node(element, inside: true) else { return }
            count += 1
            if ["AXLink","AXRow","AXButton","AXCell","AXListItem"].contains(item.role) || item.subrole == "AXListItem" {
                var labels = item.labels
                var url = item.url
                var running = false
                var selected = item.selected
                var conflictingLinks = false
                var remaining = Array(item.children.prefix(16))
                var i = 0
                while i < remaining.count && i < 20 && count < 280 {
                    let child = remaining[i]
                    i += 1
                    guard let part = node(child, inside: true) else { continue }
                    count += 1
                    guard ["AXStaticText","AXImage","AXGroup","AXLink","AXButton","AXProgressIndicator","AXCell"].contains(part.role) else { continue }
                    if part.role == "AXProgressIndicator" { running = true }
                    if part.role == "AXLink" && part.selected { selected = true }
                    if let other = ChatLink(part.url), let first = ChatLink(url), first.id != other.id {
                        conflictingLinks = true
                    }
                    if url == nil { url = part.url }
                    labels.append(contentsOf: part.labels)
                    remaining.append(contentsOf: part.children.prefix(8))
                }
                if selected { selection.append(conflictingLinks ? nil : ChatLink(url)) }
                if let row = SidebarLabels.parse(labels: labels, url: url, progress: running) { result.append(row) }
            } else if ["AXGroup","AXList","AXOutline","AXScrollArea","AXTable","AXNavigation","AXSplitGroup"].contains(item.role) {
                for child in item.children.prefix(60) { visit(child, depth: depth+1) }
            }
        }
        for item in elements.prefix(60) { visit(item, depth: 0) }
        return result
    }

    func read(sidebar: Bool = true, controls: Bool = false, privateTitles: Bool = false) -> Sample {
        guard sidebar || controls else { return Sample(state: .off) }
        guard AXIsProcessTrusted() else { return Sample(state: .noPermission) }
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AXUIElement] else { return Sample(state: .unavailable) }
        var sample = Sample(state: sidebar ? .unavailable : .off)
        var phases = [Int: ChatPhase]()
        if controls {
            sample.controlsAvailable = !list.isEmpty
            let limit = CACurrentMediaTime() + 0.20
            for (index, window) in list.prefix(3).enumerated() where CACurrentMediaTime() < limit {
                phases[index] = PromptControls().read(window: window, deadline: limit)
            }
        }
        for (index, window) in list.prefix(3).enumerated() {
            var selection = [ChatLink?]()
            if sidebar, let nodes = findSidebar(window), !nodes.isEmpty {
                sample.state = .connected
                for row in rows(in: nodes, selection: &selection) {
                    if privateTitles {
                        // Never retain a fallback title as an identifier.
                        sample.rows.append(ChatRow(source: .sidebar, id: row.linkedID ?? "row-\(sample.rows.count)",
                            title: "ChatGPT", phase: row.phase, timestamp: 0, turn: "", link: row.link))
                    } else { sample.rows.append(row) }
                }
            }
            sample.observeWindow(phases[index], selection: selection)
        }
        return sample
    }
}
