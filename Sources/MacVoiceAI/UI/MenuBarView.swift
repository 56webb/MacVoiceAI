import SwiftUI
import AppKit

public struct MenuBarView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared
    @ObservedObject var llmClient: LocalLLMClient = .shared
    @ObservedObject var clipboardManager: ClipboardManager = .shared

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 快速錄音觸發按鈕
            Button {
                appState.toggleDictation()
            } label: {
                HStack {
                    Image(systemName: speechEngine.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        .foregroundColor(speechEngine.isRecording ? .red : .accentColor)
                    Text(speechEngine.isRecording ? "停止語音輸入" : "開始語音輸入 (\(appState.hotKeyManager.hotkeyDescription))")
                }
            }

            // 快速剪貼簿開關按鈕
            Button {
                clipboardManager.toggleClipboardWindow()
            } label: {
                HStack {
                    Image(systemName: "doc.on.clipboard.fill")
                    Text("開啟智慧剪貼簿 (\(appState.hotKeyManager.clipboardHotkeyDescription))")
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

            // 功能視窗按鈕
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

            // 離開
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
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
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
