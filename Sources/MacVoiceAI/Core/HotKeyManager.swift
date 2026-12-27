import AppKit
import Carbon

public enum PresetVoiceHotKey: String, CaseIterable, Identifiable {
    case optionV = "⌥ Option + V"
    case controlSpace = "⌃ Control + Space"
    case optionSpace = "⌥ Option + Space"
    case cmdShiftSpace = "⇧⌘ Command + Shift + Space"
    case cmdOptionV = "⌥⌘ Command + Option + V"

    public var id: String { rawValue }

    public var keyCode: UInt32 {
        switch self {
        case .optionV, .cmdOptionV:
            return UInt32(kVK_ANSI_V)
        case .controlSpace, .optionSpace, .cmdShiftSpace:
            return UInt32(kVK_Space)
        }
    }

    public var modifiers: UInt32 {
        switch self {
        case .optionV, .optionSpace:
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

public enum PresetPromptKeyHotKey: String, CaseIterable, Identifiable {
    case optionK = "⌥ Option + K"
    case optionReturn = "⌥ Option + Return"
    case cmdShiftK = "⇧⌘ Command + Shift + K"
    case optionShiftSpace = "⌥⇧ Option + Shift + Space"

    public var id: String { rawValue }

    public var keyCode: UInt32 {
        switch self {
        case .optionK, .cmdShiftK:
            return UInt32(kVK_ANSI_K)
        case .optionReturn:
            return UInt32(kVK_Return)
        case .optionShiftSpace:
            return UInt32(kVK_Space)
        }
    }

    public var modifiers: UInt32 {
        switch self {
        case .optionK, .optionReturn:
            return UInt32(optionKey)
        case .cmdShiftK:
            return UInt32(cmdKey | shiftKey)
        case .optionShiftSpace:
            return UInt32(optionKey | shiftKey)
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

    /// 獨立模組開關：VoiceAI 語音輸入（關閉時立即釋放語音全域快捷鍵）
    @Published public var isVoiceEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isVoiceEnabled, forKey: "isVoiceEnabled")
            registerCarbonHotKey()
            onVoiceEnabledChanged?(isVoiceEnabled)
        }
    }

    /// 獨立模組開關：PromptKey 速寫提示詞（關閉時立即釋放快捷鍵並停止本地 MLX 引擎釋放 RAM）
    @Published public var isPromptKeyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isPromptKeyEnabled, forKey: "isPromptKeyEnabled")
            registerCarbonHotKey()
            onPromptKeyEnabledChanged?(isPromptKeyEnabled)
        }
    }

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

    @Published public var selectedPromptKeyHotKey: PresetPromptKeyHotKey {
        didSet {
            promptKeyHotkeyDescription = selectedPromptKeyHotKey.rawValue
            UserDefaults.standard.set(selectedPromptKeyHotKey.rawValue, forKey: "selectedPromptKeyHotKey")
            registerCarbonHotKey()
        }
    }

    @Published public var hotkeyDescription: String = "⌥ Option + V"
    @Published public var promptKeyHotkeyDescription: String = "⌥ Option + K"
    @Published public var clipboardHotkeyDescription: String = "⌥ Option + /"

    public var onHotKeyPressed: (() -> Void)?
    public var onHotKeyReleased: (() -> Void)?
    public var onClipboardHotKeyPressed: (() -> Void)?
    public var onPromptKeyHotKeyPressed: (() -> Void)?
    public var onVoiceEnabledChanged: ((Bool) -> Void)?
    public var onPromptKeyEnabledChanged: ((Bool) -> Void)?

    private var voiceHotKeyRef: EventHotKeyRef?
    private var clipboardHotKeyRef: EventHotKeyRef?
    private var promptKeyHotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?

    /// 快捷鍵衝突檢測
    public var hasHotKeyConflict: Bool {
        isVoiceEnabled && isPromptKeyEnabled
            && selectedVoiceHotKey.keyCode == selectedPromptKeyHotKey.keyCode
            && selectedVoiceHotKey.modifiers == selectedPromptKeyHotKey.modifiers
    }

    private init() {
        let defaults = UserDefaults.standard
        let voiceEnabled = defaults.object(forKey: "isVoiceEnabled") == nil
            ? true
            : defaults.bool(forKey: "isVoiceEnabled")
        let promptKeyEnabled = defaults.object(forKey: "isPromptKeyEnabled") == nil
            ? true
            : defaults.bool(forKey: "isPromptKeyEnabled")

        let savedVoice = defaults.string(forKey: "selectedVoiceHotKey")
        let voiceKey = savedVoice.flatMap(PresetVoiceHotKey.init) ?? .optionV

        let savedPromptKey = defaults.string(forKey: "selectedPromptKeyHotKey")
        let pkKey = savedPromptKey.flatMap(PresetPromptKeyHotKey.init) ?? .optionK

        let savedMode = defaults.string(forKey: "triggerMode")

        self.isVoiceEnabled = voiceEnabled
        self.isPromptKeyEnabled = promptKeyEnabled
        self.triggerMode = savedMode.flatMap(TriggerMode.init) ?? .toggle
        self.selectedVoiceHotKey = voiceKey
        self.selectedPromptKeyHotKey = pkKey
        self.hotkeyDescription = voiceKey.rawValue
        self.promptKeyHotkeyDescription = pkKey.rawValue
        registerCarbonHotKey()
    }

    deinit {
        if let voiceHotKeyRef = voiceHotKeyRef {
            UnregisterEventHotKey(voiceHotKeyRef)
        }
        if let clipboardHotKeyRef = clipboardHotKeyRef {
            UnregisterEventHotKey(clipboardHotKeyRef)
        }
        if let promptKeyHotKeyRef = promptKeyHotKeyRef {
            UnregisterEventHotKey(promptKeyHotKeyRef)
        }
        if let eventHandler = eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    /// 使用 GetEventDispatcherTarget 註冊系統級全域快捷鍵（僅註冊已啟用的模組）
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
                        guard HotKeyManager.shared.isVoiceEnabled else { return }
                        HotKeyManager.shared.onHotKeyPressed?()
                    }
                } else if eventKind == UInt32(kEventHotKeyReleased) {
                    Task { @MainActor in
                        guard HotKeyManager.shared.isVoiceEnabled else { return }
                        HotKeyManager.shared.onHotKeyReleased?()
                    }
                }
            } else if hotKeyID.id == 1002 {
                if eventKind == UInt32(kEventHotKeyPressed) {
                    Task { @MainActor in
                        HotKeyManager.shared.onClipboardHotKeyPressed?()
                    }
                }
            } else if hotKeyID.id == 1003 {
                if eventKind == UInt32(kEventHotKeyPressed) {
                    Task { @MainActor in
                        guard HotKeyManager.shared.isPromptKeyEnabled else { return }
                        HotKeyManager.shared.onPromptKeyHotKeyPressed?()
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

        // 1. VoiceAI 語音輸入快捷鍵（僅於 VoiceAI 開啟時註冊）
        if isVoiceEnabled {
            let voiceHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1001)
            RegisterEventHotKey(
                selectedVoiceHotKey.keyCode,
                selectedVoiceHotKey.modifiers,
                voiceHotKeyID,
                target,
                0,
                &voiceHotKeyRef
            )
        }

        // 2. 智慧剪貼簿快捷鍵 (⌥ Option + /)
        let clipboardHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1002)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_Slash),
            UInt32(optionKey),
            clipboardHotKeyID,
            target,
            0,
            &clipboardHotKeyRef
        )

        // 3. PromptKey 速寫提示詞快捷鍵（僅於 PromptKey 開啟時註冊）
        if isPromptKeyEnabled {
            let promptKeyHotKeyID = EventHotKeyID(signature: OSType(0x4D564149), id: 1003)
            RegisterEventHotKey(
                selectedPromptKeyHotKey.keyCode,
                selectedPromptKeyHotKey.modifiers,
                promptKeyHotKeyID,
                target,
                0,
                &promptKeyHotKeyRef
            )
        }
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
        if let promptKeyHotKeyRef = promptKeyHotKeyRef {
            UnregisterEventHotKey(promptKeyHotKeyRef)
            self.promptKeyHotKeyRef = nil
        }
        if let eventHandler = eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }
}
