import SwiftUI
import AppKit

public struct MenuBarView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared
    @ObservedObject var llmClient: LocalLLMClient = .shared
    @ObservedObject var clipboardManager: ClipboardManager = .shared

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                appState.toggleDictation()
            } label: {
                HStack {
                    Image(systemName: speechEngine.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        .foregroundColor(speechEngine.isRecording ? .red : .accentColor)
                    Text(speechEngine.isRecording ? "停止語音輸入" : "開始語音輸入 (\(appState.hotKeyManager.hotkeyDescription))")
                }
            }

            Button {
                clipboardManager.toggleClipboardWindow()
            } label: {
                HStack {
                    Image(systemName: "doc.on.clipboard.fill")
                    Text("開啟智慧剪貼簿 (\(appState.hotKeyManager.clipboardHotkeyDescription))")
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

            // 模式快速切換
            Text("輸入模式")
                .font(.caption)
                .foregroundColor(.secondary)

            ForEach(ProcessingMode.allCases) { mode in
                Button {
                    appState.currentMode = mode
                } label: {
                    HStack {
                        Image(systemName: mode.icon)
                        Text(mode.rawValue)
                        Spacer()
                        if appState.currentMode == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            Button {
                openSettingsWindow()
            } label: {
                Label("偏好設定與詞庫...", systemImage: "gearshape")
            }

            Button {
                openHistoryWindow()
            } label: {
                Label("辨識歷史與修正學習...", systemImage: "clock.arrow.circlepath")
            }

            Divider()

            Button("結束 MacVoiceAI") {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    private static var settingsWindow: NSWindow?
    private static var historyWindow: NSWindow?

    private func openSettingsWindow() {
        if Self.settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 540),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MacVoiceAI - 偏好設定與智慧詞庫"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView())
            Self.settingsWindow = window
        }

        Self.settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func openHistoryWindow() {
        if Self.historyWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "MacVoiceAI - 辨識歷史與智慧修正學習"
            window.center()
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: HistoryView())
            Self.historyWindow = window
        }

        Self.historyWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
