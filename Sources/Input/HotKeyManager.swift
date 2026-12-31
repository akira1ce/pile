import Carbon.HIToolbox
import Foundation

private let pileWindowHotKeyHandler: EventHandlerProcPtr = { _, event, userData in
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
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
    guard status == noErr else { return status }
    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    Task { @MainActor in
        manager.dispatch(hotKeyID.id)
    }
    return noErr
}

struct HotKeyHandlers: Sendable {
    let preset: @MainActor @Sendable (Int) -> Void
    let pile: @MainActor @Sendable () -> Void
}

@MainActor
final class HotKeyManager {
    private static let pileIdentifier: UInt32 = 0
    private static let canvasPreviousIdentifier: UInt32 = 100
    private static let canvasNextIdentifier: UInt32 = 101
    private static let canvasMovePreviousIdentifier: UInt32 = 102
    private static let canvasMoveNextIdentifier: UInt32 = 103
    private static let canvasTabPreviousIdentifier: UInt32 = 104
    private static let canvasTabNextIdentifier: UInt32 = 105
    private static let canvasToggleTabsIdentifier: UInt32 = 106
    private static let canvasCycleWidthIdentifier: UInt32 = 107
    private static let canvasFullWidthIdentifier: UInt32 = 108

    private let signature: OSType = 0x50494C45 // PILE
    private var eventHandler: EventHandlerRef?
    private var registrations: [UInt32: EventHotKeyRef] = [:]
    private var callbacks: [UInt32: @MainActor @Sendable () -> Void] = [:]

    func registerAll(count: Int, modifier: HotKeyModifier, handlers: HotKeyHandlers) -> Bool {
        unregisterLayoutHotKeys()
        guard (1...5).contains(count) else { return false }
        guard installEventHandler() else { return false }

        for number in 1...count {
            guard let keyCode = keyCode(for: number),
                  register(keyCode: keyCode, identifier: UInt32(number), modifier: modifier) else {
                unregisterLayoutHotKeys()
                return false
            }
            callbacks[UInt32(number)] = { handlers.preset(number) }
        }
        guard registerFixed(
            keyCode: UInt32(kVK_ANSI_Grave),
            identifier: Self.pileIdentifier,
            modifier: modifier,
            handler: handlers.pile
        ) else {
            unregisterLayoutHotKeys()
            return false
        }
        return true
    }

    @discardableResult
    func registerCanvasNavigation(
        modifier: HotKeyModifier,
        previous: @escaping @MainActor @Sendable () -> Void,
        next: @escaping @MainActor @Sendable () -> Void,
        movePrevious: @escaping @MainActor @Sendable () -> Void,
        moveNext: @escaping @MainActor @Sendable () -> Void,
        tabPrevious: @escaping @MainActor @Sendable () -> Void,
        tabNext: @escaping @MainActor @Sendable () -> Void,
        toggleTabs: @escaping @MainActor @Sendable () -> Void,
        cycleWidth: @escaping @MainActor @Sendable () -> Void,
        toggleFullWidth: @escaping @MainActor @Sendable () -> Void
    ) -> Bool {
        unregisterCanvasNavigation()
        guard installEventHandler() else { return false }
        let base = modifierFlags(for: modifier)
        guard registerFixed(
            keyCode: UInt32(kVK_LeftArrow),
            identifier: Self.canvasPreviousIdentifier,
            flags: base | UInt32(cmdKey),
            handler: previous
        ),
        registerFixed(
            keyCode: UInt32(kVK_RightArrow),
            identifier: Self.canvasNextIdentifier,
            flags: base | UInt32(cmdKey),
            handler: next
        ),
        registerFixed(
            keyCode: UInt32(kVK_LeftArrow),
            identifier: Self.canvasMovePreviousIdentifier,
            flags: base | UInt32(shiftKey),
            handler: movePrevious
        ),
        registerFixed(
            keyCode: UInt32(kVK_RightArrow),
            identifier: Self.canvasMoveNextIdentifier,
            flags: base | UInt32(shiftKey),
            handler: moveNext
        ),
        registerFixed(
            keyCode: UInt32(kVK_UpArrow),
            identifier: Self.canvasTabPreviousIdentifier,
            flags: base,
            handler: tabPrevious
        ),
        registerFixed(
            keyCode: UInt32(kVK_DownArrow),
            identifier: Self.canvasTabNextIdentifier,
            flags: base,
            handler: tabNext
        ),
        registerFixed(
            keyCode: UInt32(kVK_ANSI_T),
            identifier: Self.canvasToggleTabsIdentifier,
            flags: base,
            handler: toggleTabs
        ),
        registerFixed(
            keyCode: UInt32(kVK_ANSI_Period),
            identifier: Self.canvasCycleWidthIdentifier,
            flags: base,
            handler: cycleWidth
        ),
        registerFixed(
            keyCode: UInt32(kVK_ANSI_F),
            identifier: Self.canvasFullWidthIdentifier,
            flags: base | UInt32(shiftKey),
            handler: toggleFullWidth
        ) else {
            unregisterCanvasNavigation()
            return false
        }
        return true
    }

    func unregisterCanvasNavigation() {
        for identifier in [
            Self.canvasPreviousIdentifier,
            Self.canvasNextIdentifier,
            Self.canvasMovePreviousIdentifier,
            Self.canvasMoveNextIdentifier,
            Self.canvasTabPreviousIdentifier,
            Self.canvasTabNextIdentifier,
            Self.canvasToggleTabsIdentifier,
            Self.canvasCycleWidthIdentifier,
            Self.canvasFullWidthIdentifier,
        ] {
            if let reference = registrations.removeValue(forKey: identifier) {
                UnregisterEventHotKey(reference)
            }
            callbacks.removeValue(forKey: identifier)
        }
    }

    func unregisterLayoutHotKeys() {
        for reference in registrations.values {
            UnregisterEventHotKey(reference)
        }
        registrations.removeAll()
        callbacks.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }

    func unregisterAll() {
        unregisterLayoutHotKeys()
    }

    fileprivate func dispatch(_ identifier: UInt32) {
        callbacks[identifier]?()
    }

    private func registerFixed(
        keyCode: UInt32,
        identifier: UInt32,
        modifier: HotKeyModifier,
        handler: @escaping @MainActor @Sendable () -> Void
    ) -> Bool {
        registerFixed(
            keyCode: keyCode,
            identifier: identifier,
            flags: modifierFlags(for: modifier),
            handler: handler
        )
    }

    private func registerFixed(
        keyCode: UInt32,
        identifier: UInt32,
        flags: UInt32,
        handler: @escaping @MainActor @Sendable () -> Void
    ) -> Bool {
        guard register(keyCode: keyCode, identifier: identifier, flags: flags) else { return false }
        callbacks[identifier] = handler
        return true
    }

    private func register(keyCode: UInt32, identifier: UInt32, modifier: HotKeyModifier) -> Bool {
        register(keyCode: keyCode, identifier: identifier, flags: modifierFlags(for: modifier))
    }

    private func register(keyCode: UInt32, identifier: UInt32, flags: UInt32) -> Bool {
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            flags,
            EventHotKeyID(signature: signature, id: identifier),
            GetApplicationEventTarget(),
            0,
            &reference
        )
        guard status == noErr, let reference else { return false }
        registrations[identifier] = reference
        return true
    }

    private func installEventHandler() -> Bool {
        guard eventHandler == nil else { return true }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            pileWindowHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        return status == noErr
    }

    private func keyCode(for number: Int) -> UInt32? {
        switch number {
        case 1: UInt32(kVK_ANSI_1)
        case 2: UInt32(kVK_ANSI_2)
        case 3: UInt32(kVK_ANSI_3)
        case 4: UInt32(kVK_ANSI_4)
        case 5: UInt32(kVK_ANSI_5)
        default: nil
        }
    }

    private func modifierFlags(for modifier: HotKeyModifier) -> UInt32 {
        switch modifier {
        case .option: UInt32(optionKey)
        case .control: UInt32(controlKey)
        case .shift: UInt32(shiftKey)
        }
    }
}
