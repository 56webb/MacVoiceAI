import SwiftUI
import AppKit

@MainActor
public struct MenuBarView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared
    @ObservedObject var hotKeyManager: HotKeyManager = .shared

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                appState.toggleDictation()
            } label: {
                HStack {
                    Image(systemName: speechEngine.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        .foregroundColor(speechEngine.isRecording ? .red : .accentColor)
                    Text(speechEngine.isRecording ? "停止語音輸入" : "開始語音輸入 (\(hotKeyManager.hotkeyDescription))")
                }
            }

            Button {
                ClipboardManager.shared.toggleClipboardWindow()
            } label: {
                HStack {
                    Image(systemName: "doc.on.clipboard.fill")
                        .foregroundColor(.cyan)
                    Text("開啟智慧剪貼簿 (\(hotKeyManager.clipboardHotkeyDescription))")
                }
            }

            Divider()

            // 辨識語言切換
            Text("辨識語言")
                .font(.caption)
                .foregroundColor(.secondary)

            ForEach(RecognitionLanguage.allCases) { lang in
                Button {
                    speechEngine.selectedLanguage = lang
                } label: {
                    HStack {
                        Text(lang.flag)
                        Text(lang.rawValue)
                        Spacer()
                        if speechEngine.selectedLanguage == lang {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            // 本地 LLaMA 裝置端模型設定
            HStack {
                Text("本地端側模型 (Ollama)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Circle()
                    .fill(appState.localLLM.isLLMAvailable ? Color.green : Color.red)
                    .frame(width: 7, height: 7)
                Text(appState.localLLM.isLLMAvailable ? "已連線" : "未連線")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(appState.localLLM.isLLMAvailable ? .green : .secondary)
            }

            Button {
                appState.isAIEnabled.toggle()
            } label: {
                HStack {
                    Image(systemName: appState.isAIEnabled ? "checkmark.square.fill" : "square")
                        .foregroundColor(appState.isAIEnabled ? .accentColor : .secondary)
                    Text("啟用本地 AI 智慧潤飾")
                }
            }

            if appState.isAIEnabled && appState.localLLM.isLLMAvailable {
                // 潤飾風格選單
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
                    HStack {
                        Image(systemName: appState.aiMode.icon)
                        Text("潤飾風格: \(appState.aiMode.shortName)")
                    }
                }

                // 本地模型切換
                if !appState.localLLM.availableModels.isEmpty {
                    Menu {
                        ForEach(appState.localLLM.availableModels, id: \.self) { modelName in
                            Button {
                                appState.localLLM.selectedModel = modelName
                            } label: {
                                HStack {
                                    Text(modelName)
                                    if appState.localLLM.selectedModel == modelName {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "cpu.fill")
                            Text("模型: \(appState.localLLM.selectedModel)")
                        }
                    }
                }
            }

            Button {
                appState.localLLM.checkAvailability()
            } label: {
                Label("重新偵測本地端側模型...", systemImage: "arrow.clockwise")
            }

            Divider()

            // 快捷鍵設置
            Text("語音輸入快捷鍵")
                .font(.caption)
                .foregroundColor(.secondary)

            ForEach(PresetVoiceHotKey.allCases) { hotkey in
                Button {
                    hotKeyManager.selectedVoiceHotKey = hotkey
                } label: {
                    HStack {
                        Text(hotkey.rawValue)
                        Spacer()
                        if hotKeyManager.selectedVoiceHotKey == hotkey {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            // 輔助使用權限引導
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            } label: {
                Label("檢查系統輔助使用權限...", systemImage: "hand.raised.fill")
            }

            Divider()

            Button("結束 MacVoiceAI") {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
