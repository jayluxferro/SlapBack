import AppKit
import Carbon

final class GlobalHotkey {
    private var eventHandler: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private(set) var isRegistered = false
    var onToggle: (() -> Void)?

    private static let signature: OSType = 0x534C4150 // "SLAP"
    private static let hotKeyIdentifier: UInt32 = 1

    /// Register Ctrl+Shift+S as global hotkey (idempotent).
    @discardableResult
    func register() -> Bool {
        unregister()

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIdentifier)
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let handlerBlock: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var pressedID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &pressedID
            )
            guard status == noErr,
                  pressedID.signature == GlobalHotkey.signature,
                  pressedID.id == GlobalHotkey.hotKeyIdentifier else {
                return OSStatus(eventNotHandledErr)
            }
            let hotkey = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
            hotkey.onToggle?()
            return noErr
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            handlerBlock,
            1,
            &eventType,
            selfPtr,
            &eventHandler
        )
        guard installStatus == noErr else {
            unregister()
            return false
        }

        let modifiers: UInt32 = UInt32(controlKey | shiftKey)
        let regStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_S),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        guard regStatus == noErr else {
            unregister()
            return false
        }

        isRegistered = true
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        isRegistered = false
    }

    deinit {
        unregister()
    }
}
