import AppKit
import Carbon

/// The menu and the shortcut cycle through the same actionable conversations.
/// A hint without a verified link can open ChatGPT, never a guessed chat.
struct RequestNavigator {
    private var last: String?

    mutating func next(in snapshot: ChatSnapshot) -> ChatRow? {
        let available = snapshot.requests.filter { $0.destination != nil }
        guard !available.isEmpty else {
            last = nil
            return snapshot.rows.first { $0.phase.needsYou }
        }
        let index = available.firstIndex { $0.identity == last }.map { ($0 + 1) % available.count } ?? 0
        last = available[index].identity
        return available[index]
    }

    mutating func reconcile(_ snapshot: ChatSnapshot) {
        if !snapshot.requests.contains(where: { $0.identity == last }) { last = nil }
    }
}

/// Register a single system shortcut without monitoring typed keys.
final class RequestShortcut {
    static let label = "⌃⌥⌘↩"
    private static let signature: OSType = 0x4450696E // DPin
    private var handler: EventHandlerRef?
    private var shortcut: EventHotKeyRef?
    private var held = false
    var onPress: (() -> Void)?
    var registered: Bool { shortcut != nil }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        if !enabled {
            if let shortcut { UnregisterEventHotKey(shortcut) }
            if let handler { RemoveEventHandler(handler) }
            shortcut = nil
            handler = nil
            held = false
            return true
        }
        guard !registered else { return true }
        let target = GetApplicationEventTarget()
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(target, { _, event, context in
            var id = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == RequestShortcut.signature, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<RequestShortcut>.fromOpaque(context).takeUnretainedValue()
            let pressed = GetEventKind(event) == kEventHotKeyPressed
            let trigger = pressed && !owner.held
            owner.held = pressed
            if trigger { owner.onPress?() }
            return noErr
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr,
              RegisterEventHotKey(UInt32(kVK_Return), UInt32(controlKey | optionKey | cmdKey),
                                  EventHotKeyID(signature:Self.signature, id:1), target, 0, &shortcut) == noErr else {
            setEnabled(false)
            return false
        }
        return true
    }

    deinit { setEnabled(false) }
}
