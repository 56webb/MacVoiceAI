import SwiftUI
import AppKit
import ApplicationServices

@MainActor
public struct MenuBarView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared
    @ObservedObject var hotKeyManager: HotKeyManager = .shared
    @ObservedObject var localLLM: LocalLLMClient = .shared
    @ObservedObject var promptKey: PromptKeyClient = .shared

    private var accessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    private var screenRecordingGranted: Bool {
        ScreenContextCapturer.hasScreenRecordingPermission()
    }

    public var body: some View {
        // MARK: - 1. VoiceAI（語音輸入）獨立開關與設定
        Button {
            hotKeyManager.isVoiceEnabled.toggle()
        } label: {
            Label(
                hotKeyManager.isVoiceEnabled ? "VoiceAI 語音輸入：開" : "VoiceAI 語音輸入：關",
                systemImage: hotKeyManager.isVoiceEnabled ? "mic.circle.fill" : "mic.slash.circle"
            )
        }

        if hotKeyManager.isVoiceEnabled {
            Button {
                appState.toggleDictation()
            } label: {
                Label(menuPrimaryTitle, systemImage: menuPrimaryIcon)
            }

            Menu {
                // 辨識語言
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
                    Label("語言：\(speechEngine.selectedLanguage.flag) \(shortLanguageName)", systemImage: "globe")
                }

                // 觸發方式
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

                // 語音快捷鍵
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
                    Label("快捷鍵：\(hotKeyManager.hotkeyDescription)", systemImage: "keyboard")
                }

                Divider()

                // 本機 AI 語音潤飾（預設內建 MLX 4B，可選 Ollama）
                Button {
                    appState.isAIEnabled.toggle()
                } label: {
                    Label(
                        appState.isAIEnabled ? "AI 語音潤飾：開（\(localLLM.selectedEngine.shortName)）" : "AI 語音潤飾：關",
                        systemImage: appState.isAIEnabled ? "checkmark.circle.fill" : "circle"
                    )
                }

                if appState.isAIEnabled {
                    Menu {
                        ForEach(VoiceLLMEngine.allCases) { engine in
                            Button {
                                localLLM.selectedEngine = engine
                            } label: {
                                HStack {
                                    Text(engine.rawValue)
                                    if localLLM.selectedEngine == engine {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("推論引擎：\(localLLM.selectedEngine.shortName)", systemImage: "cpu")
                    }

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

                    if localLLM.selectedEngine == .ollama && !localLLM.availableModels.isEmpty {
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
                            Label("Ollama 模型：\(localLLM.selectedModel)", systemImage: "cube")
                        }
                    }

                    Button {
                        localLLM.checkAvailability()
                    } label: {
                        Label(
                            localLLM.isLLMAvailable ? "\(localLLM.selectedEngine.shortName) 已連線（重新偵測）" : "重新偵測 \(localLLM.selectedEngine.shortName)…",
                            systemImage: localLLM.isLLMAvailable ? "antenna.radiowaves.left.and.right" : "exclamationmark.triangle"
                        )
                    }
                }
            } label: {
                Label("VoiceAI 設定（\(hotKeyManager.hotkeyDescription)）", systemImage: "slider.horizontal.3")
            }
        }

        Divider()

        // MARK: - 2. PromptKey（速寫提示詞）獨立開關與本地 AI 控制
        Button {
            hotKeyManager.isPromptKeyEnabled.toggle()
        } label: {
            Label(
                hotKeyManager.isPromptKeyEnabled ? "PromptKey 速寫提示詞：開" : "PromptKey 速寫提示詞：關",
                systemImage: hotKeyManager.isPromptKeyEnabled ? "sparkles" : "sparkle"
            )
        }

        if hotKeyManager.isPromptKeyEnabled {
            Button {
                PromptKeyWindowController.shared.toggleWindow()
            } label: {
                Label("喚起 PromptKey（\(hotKeyManager.promptKeyHotkeyDescription)）", systemImage: "text.bubble.fill")
            }

            Text(promptKeyStatusLine)
                .font(.caption2)

            Menu {
                // 預設展開風格
                Menu {
                    ForEach(PromptKeyStyleMode.allCases) { mode in
                        Button {
                            promptKey.styleMode = mode
                        } label: {
                            HStack {
                                Text(mode.badgeText)
                                if promptKey.styleMode == mode {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("預設風格：\(promptKey.styleMode.badgeText)", systemImage: "text.alignleft")
                }

                // PromptKey 快捷鍵
                Menu {
                    ForEach(PresetPromptKeyHotKey.allCases) { hotkey in
                        Button {
                            hotKeyManager.selectedPromptKeyHotKey = hotkey
                        } label: {
                            HStack {
                                Text(hotkey.rawValue)
                                if hotKeyManager.selectedPromptKeyHotKey == hotkey {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("快捷鍵：\(hotKeyManager.promptKeyHotkeyDescription)", systemImage: "keyboard")
                }

                // 閒置自動休眠時間
                Menu {
                    ForEach([5, 15, 30, 60], id: \.self) { mins in
                        Button {
                            promptKey.idleTimeoutMinutes = mins
                        } label: {
                            HStack {
                                Text("\(mins) 分鐘無使用自動卸載 RAM")
                                if promptKey.idleTimeoutMinutes == mins {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("閒置休眠：\(promptKey.idleTimeoutMinutes) 分鐘", systemImage: "moon.zzz")
                }

                // 畫面感知上下文開關（L0/L1/L2）與字數上限（300～3000 字）
                Button {
                    promptKey.isScreenContextDefaultEnabled.toggle()
                } label: {
                    Label(
                        promptKey.isScreenContextDefaultEnabled
                            ? "畫面感知上文（L0/L1/L2）：開"
                            : "畫面感知上文（L0/L1/L2）：關",
                        systemImage: promptKey.isScreenContextDefaultEnabled ? "eye.fill" : "eye.slash"
                    )
                }

                Menu {
                    ForEach([300, 600, 1000, 1800, 3000], id: \.self) { limit in
                        Button {
                            promptKey.screenContextMaxChars = limit
                        } label: {
                            HStack {
                                Text(limit == 1000 ? "\(limit) 字（推薦平衡）" : "\(limit) 字")
                                if promptKey.screenContextMaxChars == limit {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("上文字數上限：\(promptKey.screenContextMaxChars) 字", systemImage: "text.word.spacing")
                }

                Divider()

                // 個人化學習與權重版本管理
                if let h = promptKey.health {
                    Text("已累積回饋 \(h.feedback_total) 筆（待學習 \(h.feedback_untrained) · 微調 \(h.feedback_edited)）")
                        .font(.caption2)

                    Button {
                        promptKey.triggerIncrementalTraining()
                    } label: {
                        Label(
                            h.training.running ? "個人化學習進行中…" : "立即執行增量學習（更新權重）",
                            systemImage: "brain.head.profile"
                        )
                    }
                    .disabled(h.training.running)

                    Menu {
                        ForEach(h.available_adapters, id: \.self) { ver in
                            Button {
                                promptKey.selectAdapter(ver)
                            } label: {
                                HStack {
                                    Text(ver == "base" ? "base（原始未微調模型）" : "\(ver)（個人化 LoRA）")
                                    if h.active_adapter == ver {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("個人權重版本：\(h.active_adapter)", systemImage: "arrow.triangle.branch")
                    }

                    Button {
                        promptKey.unloadModelNow()
                    } label: {
                        Label("立即釋放模型記憶體（休眠）", systemImage: "memorychip")
                    }
                    .disabled(!h.model_loaded)
                } else {
                    Button {
                        promptKey.startDaemonIfNeeded()
                    } label: {
                        Label("重新啟動本地 MLX 引擎", systemImage: "arrow.clockwise")
                    }
                }
            } label: {
                Label("PromptKey 設定與學習", systemImage: "brain")
            }
        }

        Divider()

        // MARK: - 3. 快速情境模式與智慧剪貼簿
        Menu {
            Button {
                appState.applyOfficeMode()
            } label: {
                HStack {
                    Text("🏢 辦公室靜音模式（僅開 PromptKey）")
                    if !hotKeyManager.isVoiceEnabled && hotKeyManager.isPromptKeyEnabled {
                        Image(systemName: "checkmark")
                    }
                }
            }

            Button {
                appState.applyDualMode()
            } label: {
                HStack {
                    Text("🏠 完整雙開模式（VoiceAI + PromptKey）")
                    if hotKeyManager.isVoiceEnabled && hotKeyManager.isPromptKeyEnabled {
                        Image(systemName: "checkmark")
                    }
                }
            }

            Button {
                hotKeyManager.isVoiceEnabled = true
                hotKeyManager.isPromptKeyEnabled = false
            } label: {
                HStack {
                    Text("🎙️ 純語音模式（僅開 VoiceAI，釋放 MLX RAM）")
                    if hotKeyManager.isVoiceEnabled && !hotKeyManager.isPromptKeyEnabled {
                        Image(systemName: "checkmark")
                    }
                }
            }
        } label: {
            Label("情境模式快速切換", systemImage: "dial.medium")
        }

        Button {
            ClipboardManager.shared.toggleClipboardWindow()
        } label: {
            Label("智慧剪貼簿（\(hotKeyManager.clipboardHotkeyDescription)）", systemImage: "doc.on.clipboard.fill")
        }

        Divider()

        // MARK: - 4. 權限狀態一眼可見
        Button {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        } label: {
            Label(
                accessibilityGranted ? "輔助使用：已授權" : "輔助使用：未授權（點此開啟）",
                systemImage: accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
            )
        }

        Button {
            ScreenContextCapturer.requestScreenRecordingPermissionAndOpenSettings()
        } label: {
            Label(
                screenRecordingGranted ? "螢幕錄製（L2 OCR）：已授權" : "螢幕錄製（L2 OCR）：未授權（點此開啟）",
                systemImage: screenRecordingGranted ? "rectangle.dashed.badge.record" : "eye.trianglebadge.exclamationmark"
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

        Button {
            SettingsWindowController.shared.open()
        } label: {
            Label("完整設定…（⌘,）", systemImage: "gearshape.fill")
        }

        Button("結束 MacVoiceAI") {
            NSApplication.shared.terminate(nil)
        }
    }

    private var promptKeyStatusLine: String {
        if let h = promptKey.health {
            if h.training.running {
                return "狀態：正在背景學習個人權重…"
            }
            if h.model_loaded {
                let mem = Int(h.gpu_memory_mb.rounded())
                return "引擎就緒 · 權重 \(h.active_adapter) · 約 \(mem) MB"
            }
            return "引擎休眠中（0 MB · 喚醒自動載入）"
        }
        return "狀態：\(promptKey.engineState.label)"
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
