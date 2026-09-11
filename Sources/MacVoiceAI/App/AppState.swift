import Foundation
import Combine
import AppKit

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var showFloatingHUD: Bool = false
    @Published public var liveText: String = ""
    @Published public var statusMessage: String = "準備就緒"

    // 本地 LLaMA 裝置端模型設定（預設關閉，優先保證純文字直錄零延遲）
    @Published public var isAIEnabled: Bool = false
    @Published public var aiMode: AIMode = .polish

    public let speechEngine = SpeechEngine.shared
    public let hotKeyManager = HotKeyManager.shared
    public let textInjector = TextInjector.shared
    public let localLLM = LocalLLMClient.shared

    private var cancellables = Set<AnyCancellable>()

    private init() {
        setupBindings()
    }

    private func setupBindings() {
        // 語音即時轉錄文字流同步
        speechEngine.onTranscriptUpdate = { [weak self] text in
            Task { @MainActor [weak self] in
                self?.liveText = text
            }
        }

        // 全域快捷鍵監聽
        hotKeyManager.onHotKeyPressed = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.speechEngine.isRecording {
                    self.stopDictation()
                } else if self.hotKeyManager.triggerMode == .pushToTalk {
                    self.startDictation()
                } else {
                    self.toggleDictation()
                }
            }
        }

        hotKeyManager.onHotKeyReleased = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.hotKeyManager.triggerMode == .pushToTalk && self.speechEngine.isRecording {
                    self.stopDictation()
                }
            }
        }

        // 剪貼簿快捷鍵監聽 (⇧⌘V)
        hotKeyManager.onClipboardHotKeyPressed = {
            Task { @MainActor in
                ClipboardManager.shared.toggleClipboardWindow()
            }
        }
    }

    public func toggleDictation() {
        if speechEngine.isRecording {
            stopDictation()
        } else {
            startDictation()
        }
    }

    public func startDictation() {
        guard !speechEngine.isRecording else { return }

        // 1. 立即捕捉當前前台輸入框目標
        textInjector.captureTargetApp()

        self.liveText = ""
        self.statusMessage = "正在聆聽... 請說話"

        do {
            try speechEngine.startRecording()
            showFloatingHUD = true
        } catch {
            self.statusMessage = error.localizedDescription
            self.showFloatingHUD = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !self.speechEngine.isRecording {
                    self.showFloatingHUD = false
                    self.statusMessage = "準備就緒"
                }
            }
        }
    }

    public func copyCurrentTextToClipboard() {
        let textToCopy = !liveText.isEmpty ? liveText : speechEngine.liveTranscription
        let trimmed = textToCopy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(trimmed, forType: .string)
        ClipboardManager.shared.recordVoiceText(trimmed)
        self.statusMessage = "✅ 已成功複製！隨時可按 ⌘V 貼上"
    }

    public func stopDictation() {
        guard speechEngine.isRecording else { return }
        statusMessage = "正在完成..."

        Task { @MainActor in
            let rawTranscript = await self.speechEngine.stopRecording()
            let baseText = !rawTranscript.isEmpty ? rawTranscript : self.liveText
            var finalText = baseText.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !finalText.isEmpty else {
                self.statusMessage = "⚠️ 未收到清晰語音（請確認麥克風設定）"
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !self.speechEngine.isRecording {
                    self.showFloatingHUD = false
                    self.statusMessage = "準備就緒"
                }
                return
            }

            // 1. 核心底線：無條件第一時間 100% 寫入系統剪貼簿與智慧剪貼簿歷史（原音文字立刻入庫）
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(finalText, forType: .string)
            ClipboardManager.shared.recordVoiceText(finalText)
            print("📋 [AppState] 原音文字已第一時間寫入剪貼簿: \(finalText)")

            // 2. 若使用者有手動開啟 AI 潤飾且模型可用，才進行本機微調
            if self.isAIEnabled && self.localLLM.isLLMAvailable {
                self.statusMessage = "🤖 本地 LLaMA (\(self.localLLM.selectedModel)) 潤飾中..."
                if let polished = try? await self.localLLM.processText(text: finalText, mode: self.aiMode) {
                    finalText = polished
                    self.liveText = polished
                    pb.clearContents()
                    pb.setString(finalText, forType: .string)
                    ClipboardManager.shared.recordVoiceText(finalText)
                    print("📋 [AppState] 潤飾完成更新至剪貼簿: \(finalText)")
                }
            }

            // 3. 立即隱藏 HUD 浮動視窗，無縫歸還畫面
            self.showFloatingHUD = false
            self.statusMessage = "準備就緒"

            // 4. 自動注入目標應用程式之游標處（AX 直接注入 + 備援獨立 Cmd+V）
            self.textInjector.inject(text: finalText) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.liveText = ""
                }
            }
        }
    }

    public func cancelDictation() {
        speechEngine.cancelRecording()
        showFloatingHUD = false
        statusMessage = "已取消"
        liveText = ""
    }
}
