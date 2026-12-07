import Carbon
import Foundation

@MainActor
final class GlobalHotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    private static weak var sharedInstance: GlobalHotKeyManager?

    /// 注册全局快捷键（默认 Control + Option + H），无需辅助功能或输入监控权限
    func register(
        keyCode: UInt32 = UInt32(kVK_ANSI_H),
        modifiers: UInt32 = UInt32(controlKey | optionKey),
        onTrigger: @escaping () -> Void
    ) {
        unregister()
        self.onTrigger = onTrigger
        Self.sharedInstance = self

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, _, _ in
            Task { @MainActor in
                GlobalHotKeyManager.sharedInstance?.onTrigger?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x434C4252), id: 1) // 'CLBR'
        RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        onTrigger = nil
    }
}
