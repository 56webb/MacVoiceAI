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
