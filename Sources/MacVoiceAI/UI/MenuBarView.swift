import SwiftUI
import AppKit
import ApplicationServices

@MainActor
public struct MenuBarView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared
    @ObservedObject var hotKeyManager: HotKeyManager = .shared
    @ObservedObject var localLLM: LocalLLMClient = .shared

    private var accessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    public var body: some View {
        // 主要操作
        Button {
            appState.toggleDictation()
        } label: {
            Label(menuPrimaryTitle, systemImage: menuPrimaryIcon)
        }
        .keyboardShortcut(.space, modifiers: .option)

        Button {
            ClipboardManager.shared.toggleClipboardWindow()
        } label: {
            Label("智慧剪貼簿", systemImage: "doc.on.clipboard.fill")
        }

        Text("語音 \(hotKeyManager.hotkeyDescription)  ·  剪貼簿 \(hotKeyManager.clipboardHotkeyDescription)")
            .font(.caption2)

        Divider()

        // 辨識語言（收合為子選單，避免主選單過長）
        Menu {
            ForEach(RecognitionLanguage.allCases) { lang in
                Button {
                    speechEngine.selectedLanguage = lang
                } label: {
                    HStack {
                        Text("\(lang.flag) \(lang.rawValue)")
                        if speechEngine.selectedLanguage == lang {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Label(
                "語言：\(speechEngine.selectedLanguage.flag) \(shortLanguageName)",
                systemImage: "globe"
            )
        }

        // 觸發方式（先前有實作但沒有入口）
        Menu {
            ForEach(TriggerMode.allCases) { mode in
                Button {
                    hotKeyManager.triggerMode = mode
                } label: {
                    HStack {
                        Text(mode.menuLabel)
                        if hotKeyManager.triggerMode == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Label(
                "觸發：\(hotKeyManager.triggerMode.shortLabel)",
                systemImage: hotKeyManager.triggerMode == .pushToTalk ? "hand.point.up.left.fill" : "switch.2"
            )
        }

        // 快捷鍵
        Menu {
            ForEach(PresetVoiceHotKey.allCases) { hotkey in
                Button {
                    hotKeyManager.selectedVoiceHotKey = hotkey
                } label: {
                    HStack {
                        Text(hotkey.rawValue)
                        if hotKeyManager.selectedVoiceHotKey == hotkey {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Label("語音快捷鍵：\(hotKeyManager.hotkeyDescription)", systemImage: "keyboard")
        }

        Divider()

        // 本機 AI
        Button {
            appState.isAIEnabled.toggle()
        } label: {
            Label(
                appState.isAIEnabled ? "AI 潤飾：開" : "AI 潤飾：關",
                systemImage: appState.isAIEnabled ? "checkmark.circle.fill" : "circle"
            )
        }

        if appState.isAIEnabled {
            Menu {
                ForEach(AIMode.allCases) { mode in
                    Button {
                        appState.aiMode = mode
                    } label: {
                        HStack {
                            Text(mode.rawValue)
                            if appState.aiMode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Label("潤飾風格：\(appState.aiMode.shortName)", systemImage: appState.aiMode.icon)
            }

            if !localLLM.availableModels.isEmpty {
                Menu {
                    ForEach(localLLM.availableModels, id: \.self) { modelName in
                        Button {
                            localLLM.selectedModel = modelName
                        } label: {
                            HStack {
                                Text(modelName)
                                if localLLM.selectedModel == modelName {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("模型：\(localLLM.selectedModel)", systemImage: "cpu")
                }
            }

            Button {
                localLLM.checkAvailability()
            } label: {
                Label(
                    localLLM.isLLMAvailable ? "Ollama 已連線（重新偵測）" : "重新偵測 Ollama…",
                    systemImage: localLLM.isLLMAvailable ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle"
                )
            }
        }

        Divider()

        // 權限狀態一眼可見
        Button {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        } label: {
            Label(
                accessibilityGranted ? "輔助使用：已授權" : "輔助使用：未授權（點此開啟）",
                systemImage: accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
            )
        }

        Button {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        } label: {
            Label(
                speechEngine.permissionAuthorized ? "麥克風／語音辨識：就緒" : "麥克風／語音辨識：需授權",
                systemImage: speechEngine.permissionAuthorized ? "mic.fill" : "mic.slash.fill"
            )
        }

        Divider()

        Button("結束 MacVoiceAI") {
            NSApplication.shared.terminate(nil)
        }
    }

    private var shortLanguageName: String {
        switch speechEngine.selectedLanguage {
        case .traditionalChinese: return "繁中"
        case .japanese: return "日語"
        case .english: return "English"
        case .french: return "Français"
        }
    }

    private var menuPrimaryTitle: String {
        if appState.isReviewing { return "貼上目前文字" }
        if speechEngine.isRecording { return "停止並進入修改" }
        return "開始語音輸入"
    }

    private var menuPrimaryIcon: String {
        if appState.isReviewing { return "arrow.down.doc.fill" }
        if speechEngine.isRecording { return "stop.circle.fill" }
        return "mic.circle.fill"
    }
}

private extension TriggerMode {
    var shortLabel: String {
        switch self {
        case .toggle: return "按一下開關"
        case .pushToTalk: return "長按說話"
        }
    }

    var menuLabel: String {
        switch self {
        case .toggle: return "按一下開始／再按一次貼上"
        case .pushToTalk: return "按住說話，放開即貼上"
        }
    }
}
