import AppKit
import Carbon

public enum PresetVoiceHotKey: String, CaseIterable, Identifiable {
    case controlSpace = "⌃ Control + Space"
    case optionSpace = "⌥ Option + Space"
    case cmdShiftSpace = "⇧⌘ Command + Shift + Space"
    case cmdOptionV = "⌥⌘ Command + Option + V"

    public var id: String { rawValue }

    public var keyCode: UInt32 {
        switch self {
        case .controlSpace, .optionSpace, .cmdShiftSpace:
            return UInt32(kVK_Space)
        case .cmdOptionV:
            return UInt32(kVK_ANSI_V)
        }
    }

    public var modifiers: UInt32 {
        switch self {
        case .controlSpace:
            return UInt32(controlKey)
        case .optionSpace:
            return UInt32(optionKey)
        case .cmdShiftSpace:
            return UInt32(cmdKey | shiftKey)
        case .cmdOptionV:
            return UInt32(cmdKey | optionKey)
        }
    }
}

public enum TriggerMode: String, CaseIterable, Identifiable {
    case toggle = "按一下切換開關 (Toggle)"
    case pushToTalk = "長按說話，放開送出 (Push-to-Talk)"

    public var id: String { rawValue }
}

@MainActor
public final class HotKeyManager: ObservableObject {
    public static let shared = HotKeyManager()

    @Published public var triggerMode: TriggerMode {
        didSet {
            UserDefaults.standard.set(triggerMode.rawValue, forKey: "triggerMode")
        }
    }

    @Published public var selectedVoiceHotKey: PresetVoiceHotKey {
        didSet {
            hotkeyDescription = selectedVoiceHotKey.rawValue
            UserDefaults.standard.set(selectedVoiceHotKey.rawValue, forKey: "selectedVoiceHotKey")
            registerCarbonHotKey()
        }
    }

    @Published public var hotkeyDescription: String = "⌥ Option + Space"
    @Published public var clipboardHotkeyDescription: String = "⌥⇧?"

    public var onHotKeyPressed: (() -> Void)?
    public var onHotKeyReleased: (() -> Void)?
    public var onClipboardHotKeyPressed: (() -> Void)?

    private var voiceHotKeyRef: EventHotKeyRef?
    private var clipboardHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    private init() {
        let saved = UserDefaults.standard.string(forKey: "selectedVoiceHotKey")
        let key = saved.flatMap(PresetVoiceHotKey.init) ?? .optionSpace
        let savedMode = UserDefaults.standard.string(forKey: "triggerMode")
        self.triggerMode = savedMode.flatMap(TriggerMode.init) ?? .toggle
        self.selectedVoiceHotKey = key
        self.hotkeyDescription = key.rawValue
        registerCarbonHotKey()
    }

    deinit {
        if let voiceHotKeyRef = voiceHotKeyRef {
            UnregisterEventHotKey(voiceHotKeyRef)
        }
        if let clipboardHotKeyRef = clipboardHotKeyRef {
            UnregisterEventHotKey(clipboardHotKeyRef)
        }
        if let eventHandler = eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    /// 使用 GetEventDispatcherTarget 註冊系統級全域快捷鍵
    public func registerCarbonHotKey() {
        unregisterCarbonHotKey()

        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]

        let handlerCallback: EventHandlerUPP = { (_, event, _) -> OSStatus in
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

            guard status == noErr else { return noErr }

            let eventKind = GetEventKind(event)
            if hotKeyID.id == 1001 {
                if eventKind == UInt32(kEventHotKeyPressed) {
                    Task { @MainActor in
                        HotKeyManager.shared.onHotKeyPressed?()
                    }
                } else if eventKind == UInt32(kEventHotKeyReleased) {
                    Task { @MainActor in
                        HotKeyManager.shared.onHotKeyReleased?()
                    }
                }
            } else if hotKeyID.id == 1002 {
                if eventKind == UInt32(kEventHotKeyPressed) {
                    Task { @MainActor in
                        HotKeyManager.shared.onClipboardHotKeyPressed?()
                    }
                }
            }

            return noErr
        }

        let target = GetEventDispatcherTarget()

        InstallEventHandler(
            target,
            handlerCallback,
            eventTypes.count,
            &eventTypes,
            nil,
            &eventHandler
        )

        // 1. 語音輸入快捷鍵 (預設 ⌥ Option + Space)
        let voiceHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1001)
        RegisterEventHotKey(
            selectedVoiceHotKey.keyCode,
            selectedVoiceHotKey.modifiers,
            voiceHotKeyID,
            target,
            0,
            &voiceHotKeyRef
        )

        // 2. 智慧剪貼簿快捷鍵 (預設 OPT + SHIFT + ?)
        let clipboardHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1002)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_Slash),
            UInt32(optionKey | shiftKey),
            clipboardHotKeyID,
            target,
            0,
            &clipboardHotKeyRef
        )
    }

    public func unregisterCarbonHotKey() {
        if let voiceHotKeyRef = voiceHotKeyRef {
            UnregisterEventHotKey(voiceHotKeyRef)
            self.voiceHotKeyRef = nil
        }
        if let clipboardHotKeyRef = clipboardHotKeyRef {
            UnregisterEventHotKey(clipboardHotKeyRef)
            self.clipboardHotKeyRef = nil
        }
        if let eventHandler = eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }
}
