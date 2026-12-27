import AppKit
import Carbon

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
