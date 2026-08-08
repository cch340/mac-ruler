import AppKit
import Carbon.HIToolbox

/// System-wide hotkeys via Carbon's `RegisterEventHotKey`.
///
/// Deliberately not a `CGEventTap` or an `NSEvent` keyboard monitor: both of those
/// require Accessibility permission, and a focus tool shouldn't demand keylogger-
/// grade access just to toggle itself. Carbon hotkeys need no permission at all.
final class HotKeyManager {

    struct Shortcut {
        var keyCode: UInt32
        var modifiers: UInt32

        static func optionCommand(_ keyCode: Int) -> Shortcut {
            Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(cmdKey | optionKey))
        }

        static func optionCommandShift(_ keyCode: Int) -> Shortcut {
            Shortcut(keyCode: UInt32(keyCode), modifiers: UInt32(cmdKey | optionKey | shiftKey))
        }
    }

    private static let signature: OSType = 0x4D52554C // 'MRUL'

    private var handlers: [UInt32: () -> Void] = [:]
    private var registered: [EventHotKeyRef?] = []
    private var eventHandler: EventHandlerRef?
    private var nextID: UInt32 = 1

    init() {
        installEventHandler()
    }

    deinit {
        for ref in registered {
            if let ref { UnregisterEventHotKey(ref) }
        }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    private func installEventHandler() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        // Must be a capture-free closure so it converts to a C function pointer;
        // `self` travels through the userData pointer instead.
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }

            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotKeyManager.signature else { return noErr }

            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            DispatchQueue.main.async { manager.handlers[id]?() }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    @discardableResult
    func register(_ shortcut: Shortcut, handler: @escaping () -> Void) -> Bool {
        let id = nextID
        nextID += 1

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        // Another app may already own the combination; that's not fatal.
        guard status == noErr else { return false }

        handlers[id] = handler
        registered.append(ref)
        return true
    }
}
