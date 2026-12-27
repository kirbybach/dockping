import AppKit
import ApplicationServices

/// The delivery of a user-facing request and a tool starting are different
/// events. A long command, a Send button, or a normal composer is not a request.
enum PromptButton: Equatable {
    case approve, reject, skip, submit, stopGeneration

    init?(_ label: String) {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch name {
        case "approve", "approve once", "allow", "allow once", "allow this time",
             "allow for this session", "approve for this session", "yes, proceed",
             "always allow", "approve request", "allow command", "run once": self = .approve
        case "deny", "don't allow", "don’t allow", "decline", "reject", "deny request",
             "reject request", "no, cancel", "no, and tell codex what to do differently": self = .reject
        case "skip", "skip question", "skip all": self = .skip
        case "send", "send reply", "send answer", "submit", "submit answer", "submit answers": self = .submit
        case "stop generating", "stop generating response", "stop response", "stop streaming",
             "stop working", "stop turn", "stop agent": self = .stopGeneration
        default: return nil
        }
    }

    struct Control {
        let kind: PromptButton
        let frame: CGRect
        var group = 0
    }

    static func match(_ controls: [Control]) -> ChatPhase? {
        // Match pairs in the same action area. A reply's Send control can
        // be disabled until an option has been selected.
        func pair(_ a: PromptButton, _ b: PromptButton) -> Bool {
            controls.contains { first in
                first.kind == a && controls.contains { second in
                    guard second.kind == b, first.group == second.group else { return false }
                    let x = abs(first.frame.midX-second.frame.midX)
                    let y = abs(first.frame.midY-second.frame.midY)
                    return (y < 15 && x < 215) || (a == .approve && x < 100 && y < 95)
                }
            }
        }
        if pair(.approve, .reject) { return .approval }
        if pair(.skip, .submit) { return .input }
        if controls.contains(where: { $0.kind == .stopGeneration }) { return .thinking }
        return nil
    }
}

/// Keep this path separate from the sidebar reader. Read roles, hierarchy
/// and geometry only until a visible button is found. Never ask for AXValue,
/// text, custom content, URLs, a window title or the body of a dialog.
struct PromptControls {
    private func attributes(_ el: AXUIElement, _ names: [String]) -> [Any]? {
        var data: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, names as CFArray, [], &data) == .success,
              let result = data as? [Any], result.count == names.count else { return nil }
        return result
    }

    private func rect(_ position: Any, _ size: Any) -> CGRect? {
        guard CFGetTypeID(position as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(size as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: point, size: extent)
    }

    func read(window: AXUIElement, deadline: Double) -> ChatPhase? {
        guard let windowInfo = attributes(window, ["AXPosition","AXSize","AXMinimized"]),
              windowInfo[2] as? Bool != true, let bounds = rect(windowInfo[0], windowInfo[1]) else { return nil }
        // Visit the end of a visible conversation first, where the prompt
        // and composer usually are. Do not walk offscreen message history.
        var stack = [(window, 0, 0)]
        var controls = [PromptButton.Control]()
        var remaining = 260
        while let (next, depth, group) = stack.popLast(), remaining > 0, CACurrentMediaTime() < deadline {
            remaining -= 1
            guard depth <= 30, let row = attributes(next, ["AXRole","AXSubrole","AXHidden","AXVisibleChildren","AXChildren"]),
                  let role = row[0] as? String, row[2] as? Bool != true else { continue }
            let subrole = row[1] as? String ?? ""
            if ["AXSidebar","AXLandmarkNavigation","AXLandmarkSearch"].contains(subrole) { continue }
            if ["AXButton","AXPopUpButton","AXMenuButton","AXRadioButton"].contains(role) {
                guard let pos = attributes(next, ["AXPosition","AXSize","AXEnabled"]),
                      let frame = rect(pos[0], pos[1]), bounds.contains(CGPoint(x: frame.midX, y: frame.midY)),
                      let names = attributes(next, ["AXTitle","AXDescription"]),
                      let kind = names.lazy.compactMap({ ($0 as? String).flatMap(PromptButton.init) }).first,
                      kind == .submit || pos[2] as? Bool != false else { continue }
                guard group > 0 || kind == .stopGeneration else { continue }
                controls.append(.init(kind: kind, frame: frame, group: group))
                if PromptButton.match(controls) == .approval { return .approval }
            } else if ["AXWindow","AXSheet","AXDialog","AXGroup","AXWebArea","AXScrollArea","AXSplitGroup",
                        "AXList","AXListItem","AXRow","AXCell","AXRadioGroup","AXToolbar"].contains(role) {
                let children = row[3] as? [AXUIElement] ?? row[4] as? [AXUIElement] ?? []
                let container = ["AXGroup","AXSheet","AXDialog","AXRow","AXCell","AXToolbar","AXListItem"].contains(role)
                let parent = container ? remaining + 1 : group
                stack.append(contentsOf: children.suffix(48).map { ($0, depth+1, parent) })
            }
        }
        return PromptButton.match(controls)
    }
}

extension ChatSnapshot {
    // A visible prompt has no verified link to a specific thread. Do not
    // assign it to whichever thread happened to update most recently.
    static func including(prompts: Set<ChatPhase>, in rows: [ChatRow]) -> [ChatRow] {
        let missing = prompts.filter { phase in
            // A Stop Generation button establishes activity, never identity or a second chat.
            if phase == .thinking { return !rows.contains(where: \.running) }
            return phase.needsYou && !rows.contains { $0.possible && $0.phase == phase }
        }
        let extra = missing.map {
            ChatRow(source: .window, id: String($0.rawValue), title: "ChatGPT", phase: $0,
                    timestamp: 0, turn: "")
        }
        return ChatSnapshot.ordered(rows + extra)
    }
}
