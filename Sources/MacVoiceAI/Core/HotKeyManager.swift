import AppKit
import Carbon

public enum PresetVoiceHotKey: String, CaseIterable, Identifiable {
    case optionSpace = "⌥ Option + Space"
    case controlSpace = "⌃ Control + Space"
    case cmdShiftSpace = "⇧⌘ Command + Shift + Space"
    case cmdOptionV = "⌥⌘ Command + Option + V"

    public var id: String { rawValue }

    public var keyCode: UInt32 {
        switch self {
        case .optionSpace, .controlSpace, .cmdShiftSpace:
            return UInt32(kVK_Space)
        case .cmdOptionV:
            return UInt32(kVK_ANSI_V)
        }
    }

    public var modifiers: UInt32 {
        switch self {
        case .optionSpace:
            return UInt32(optionKey)
        case .controlSpace:
            return UInt32(controlKey)
        case .cmdShiftSpace:
            return UInt32(cmdKey | shiftKey)
        case .cmdOptionV:
            return UInt32(cmdKey | optionKey)
        }
    }
}

public enum PresetClipboardHotKey: String, CaseIterable, Identifiable {
    case cmdU = "⌘ Command + U"
    case cmdI = "⌘ Command + I"
    case cmdO = "⌘ Command + O"
    case cmdP = "⌘ Command + P"
    case cmdJ = "⌘ Command + J"
    case cmdK = "⌘ Command + K"
    case cmdL = "⌘ Command + L"
    case cmdShiftV = "⇧⌘ Command + Shift + V"
    case cmdOptionC = "⌥⌘ Command + Option + C"

    public var id: String { rawValue }

    public var keyCode: UInt32 {
        switch self {
        case .cmdU: return UInt32(kVK_ANSI_U)
        case .cmdI: return UInt32(kVK_ANSI_I)
        case .cmdO: return UInt32(kVK_ANSI_O)
        case .cmdP: return UInt32(kVK_ANSI_P)
        case .cmdJ: return UInt32(kVK_ANSI_J)
        case .cmdK: return UInt32(kVK_ANSI_K)
        case .cmdL: return UInt32(kVK_ANSI_L)
        case .cmdShiftV: return UInt32(kVK_ANSI_V)
        case .cmdOptionC: return UInt32(kVK_ANSI_C)
        }
    }

    public var modifiers: UInt32 {
        switch self {
        case .cmdU, .cmdI, .cmdO, .cmdP, .cmdJ, .cmdK, .cmdL:
            return UInt32(cmdKey)
        case .cmdShiftV:
            return UInt32(cmdKey | shiftKey)
        case .cmdOptionC:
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

    @Published public var triggerMode: TriggerMode = .toggle
    @Published public var selectedVoiceHotKey: PresetVoiceHotKey = .optionSpace {
        didSet {
            hotkeyDescription = selectedVoiceHotKey.rawValue
            registerCarbonHotKeys()
        }
    }
    @Published public var selectedClipboardHotKey: PresetClipboardHotKey = .cmdShiftV {
        didSet {
            clipboardHotkeyDescription = selectedClipboardHotKey.rawValue
            registerCarbonHotKeys()
        }
    }

    @Published public var hotkeyDescription: String = "⌥ Option + Space"
    @Published public var clipboardHotkeyDescription: String = "⇧⌘ Command + Shift + V"

    public var onHotKeyPressed: (() -> Void)?
    public var onHotKeyReleased: (() -> Void)?
    public var onClipboardHotKeyPressed: (() -> Void)?

    private var voiceHotKeyRef: EventHotKeyRef?
    private var clipboardHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    private init() {
        registerCarbonHotKeys()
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

    /// 使用 GetEventDispatcherTarget 註冊系統級雙全域快捷鍵
    public func registerCarbonHotKeys() {
        unregisterCarbonHotKeys()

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
            if hotKeyID.id == 1001 { // 語音輸入熱鍵
                if eventKind == UInt32(kEventHotKeyPressed) {
                    Task { @MainActor in
                        HotKeyManager.shared.onHotKeyPressed?()
                    }
                } else if eventKind == UInt32(kEventHotKeyReleased) {
                    Task { @MainActor in
                        HotKeyManager.shared.onHotKeyReleased?()
                    }
                }
            } else if hotKeyID.id == 1002 { // 剪貼簿熱鍵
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

        // 1. 註冊語音輸入熱鍵 (ID: 1001)
        let voiceHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1001)
        RegisterEventHotKey(
            selectedVoiceHotKey.keyCode,
            selectedVoiceHotKey.modifiers,
            voiceHotKeyID,
            target,
            0,
            &voiceHotKeyRef
        )

        // 2. 註冊剪貼簿面板熱鍵 (ID: 1002)
        let clipboardHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1002)
        RegisterEventHotKey(
            selectedClipboardHotKey.keyCode,
            selectedClipboardHotKey.modifiers,
            clipboardHotKeyID,
            target,
            0,
            &clipboardHotKeyRef
        )
    }

    public func unregisterCarbonHotKeys() {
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
