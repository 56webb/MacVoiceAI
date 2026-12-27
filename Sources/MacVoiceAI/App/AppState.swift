import Foundation
import Combine
import AppKit

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var showFloatingHUD: Bool = false
    @Published public var liveText: String = ""
    @Published public var statusMessage: String = "準備就緒"
    /// 結束錄音／AI 處理中（尚未進入可編輯審閱）
    @Published public var isFinishing: Bool = false
    /// 已停止錄音，文字可修改；再按快捷鍵或「貼上」才注入游標
    @Published public var isReviewing: Bool = false

    // 本地 LLaMA 裝置端模型設定（預設關閉，優先保證純文字直錄零延遲）
    @Published public var isAIEnabled: Bool = false
    @Published public var aiMode: AIMode = .polish

    public let speechEngine = SpeechEngine.shared
    public let hotKeyManager = HotKeyManager.shared
    public let textInjector = TextInjector.shared
    public let localLLM = LocalLLMClient.shared
    public let promptKeyClient = PromptKeyClient.shared

    private var cancellables = Set<AnyCancellable>()
    /// 避免同一輪錄音因 partial 結果重複觸發 OVER
    private var overCommandHandled: Bool = false

    private init() {
        setupBindings()
    }

    private func setupBindings() {
        speechEngine.onTranscriptUpdate = { [weak self] text in
            Task { @MainActor [weak self] in
                guard let self = self, self.speechEngine.isRecording else { return }
                self.liveText = text

                // 說「OVER」＝確認正確，直接貼上（略過修改）
                if !self.overCommandHandled, !self.isFinishing, OverVoiceCommand.isTriggered(in: text) {
                    self.overCommandHandled = true
                    self.commitOverAndPaste()
                }
            }
        }

        // 快捷鍵：聆聽中→進入審閱；審閱中→貼上；否則開始
        hotKeyManager.onHotKeyPressed = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.hotKeyManager.isVoiceEnabled else { return }
                if self.isReviewing {
                    self.confirmAndPaste()
                } else if self.speechEngine.isRecording {
                    self.stopDictation()
                } else if self.isFinishing {
                    return
                } else if self.hotKeyManager.triggerMode == .pushToTalk {
                    self.startDictation()
                } else {
                    self.toggleDictation()
                }
            }
        }

        hotKeyManager.onHotKeyReleased = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self, self.hotKeyManager.isVoiceEnabled else { return }
                // 長按模式：放開後進入審閱（可改字），不直接貼上
                if self.hotKeyManager.triggerMode == .pushToTalk && self.speechEngine.isRecording {
                    self.stopDictation()
                }
            }
        }

        hotKeyManager.onClipboardHotKeyPressed = {
            Task { @MainActor in
                ClipboardManager.shared.toggleClipboardWindow()
            }
        }

        // PromptKey 全域快捷鍵
        hotKeyManager.onPromptKeyHotKeyPressed = {
            Task { @MainActor in
                PromptKeyWindowController.shared.toggleWindow()
            }
        }

        // VoiceAI 關閉時立刻中止進行中的語音輸入
        hotKeyManager.onVoiceEnabledChanged = { [weak self] enabled in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !enabled {
                    self.cancelDictation()
                }
            }
        }

        // PromptKey 開關即時管理本地 MLX 推論服務與記憶體釋放
        hotKeyManager.onPromptKeyEnabledChanged = { enabled in
            Task { @MainActor in
                if enabled {
                    PromptKeyClient.shared.startDaemonIfNeeded()
                } else {
                    PromptKeyWindowController.shared.hideWindow()
                    PromptKeyClient.shared.stopDaemon()
                }
            }
        }
    }

    public func applyOfficeMode() {
        hotKeyManager.isVoiceEnabled = false
        hotKeyManager.isPromptKeyEnabled = true
    }

    public func applyDualMode() {
        hotKeyManager.isVoiceEnabled = true
        hotKeyManager.isPromptKeyEnabled = true
    }

    public func toggleDictation() {
        guard hotKeyManager.isVoiceEnabled else { return }
        if speechEngine.isRecording {
            stopDictation()
        } else if isReviewing {
            confirmAndPaste()
        } else {
            startDictation()
        }
    }

    public func startDictation() {
        guard hotKeyManager.isVoiceEnabled else { return }
        guard !speechEngine.isRecording, !isFinishing, !isReviewing else { return }

        textInjector.captureTargetApp()

        self.liveText = ""
        self.isFinishing = false
        self.isReviewing = false
        self.overCommandHandled = false
        self.statusMessage = "聆聽中"
        FloatingHUDController.shared.setReviewMode(false)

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
        self.statusMessage = isReviewing ? "已複製 · 可繼續修改" : "已複製，可 ⌘V 貼上"
    }

    /// 停止錄音（可選 AI 潤飾）後進入可編輯審閱，不立刻貼上
    public func stopDictation() {
        guard speechEngine.isRecording, !isFinishing else { return }
        isFinishing = true
        isReviewing = false
        statusMessage = "整理中…"
        FloatingHUDController.shared.setReviewMode(false)

        Task { @MainActor in
            let rawTranscript = await self.speechEngine.stopRecording()
            let baseText = !rawTranscript.isEmpty ? rawTranscript : self.liveText
            var finalText = baseText.trimmingCharacters(in: .whitespacesAndNewlines)

            // 若停止當下才出現 OVER，同樣直接貼上
            if OverVoiceCommand.isTriggered(in: finalText) {
                finalText = OverVoiceCommand.stripping(from: finalText)
                await self.pasteImmediately(finalText, statusPrefix: "OVER")
                return
            }

            guard !finalText.isEmpty else {
                self.isFinishing = false
                self.statusMessage = "沒聽到內容，請再試一次"
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                if !self.speechEngine.isRecording && !self.isReviewing {
                    self.showFloatingHUD = false
                    self.statusMessage = "準備就緒"
                }
                return
            }

            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(finalText, forType: .string)
            ClipboardManager.shared.recordVoiceText(finalText)
            print("📋 [AppState] 原音文字已寫入剪貼簿: \(finalText)")

            if self.isAIEnabled && (self.localLLM.isLLMAvailable || self.localLLM.selectedEngine == .mlxBuiltIn) {
                self.statusMessage = "AI 潤飾中…"
                if let polished = try? await self.localLLM.processText(text: finalText, mode: self.aiMode) {
                    finalText = polished
                    pb.clearContents()
                    pb.setString(finalText, forType: .string)
                    ClipboardManager.shared.recordVoiceText(finalText)
                    print("📋 [AppState] 潤飾完成: \(finalText)")
                }
            }

            self.liveText = finalText
            self.isFinishing = false
            self.enterReviewMode()
        }
    }

    /// 偵測到語音「OVER」：內容視為正確，移除指令詞後直接貼上
    public func commitOverAndPaste() {
        guard speechEngine.isRecording, !isFinishing else { return }
        isFinishing = true
        isReviewing = false
        overCommandHandled = true
        statusMessage = "偵測到 OVER，貼上中…"
        FloatingHUDController.shared.setReviewMode(false)

        let snapshot = liveText
        Task { @MainActor in
            _ = await self.speechEngine.stopRecording()
            let source = !snapshot.isEmpty ? snapshot : self.liveText
            let finalText = OverVoiceCommand.stripping(from: source)
            await self.pasteImmediately(finalText, statusPrefix: "OVER")
        }
    }

    /// 直接貼上（略過審閱）；用於 OVER 確認
    private func pasteImmediately(_ text: String, statusPrefix: String) async {
        let finalText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            self.isFinishing = false
            self.statusMessage = "只有 OVER，沒有可貼上的內容"
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            self.showFloatingHUD = false
            self.statusMessage = "準備就緒"
            self.overCommandHandled = false
            return
        }

        self.liveText = finalText
        self.statusMessage = "\(statusPrefix) · 貼上中…"
        self.isReviewing = false
        FloatingHUDController.shared.setReviewMode(false)

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(finalText, forType: .string)
        ClipboardManager.shared.recordVoiceText(finalText)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.textInjector.inject(text: finalText) {
                continuation.resume()
            }
        }

        self.statusMessage = "已貼上"
        self.liveText = ""
        self.isFinishing = false
        self.overCommandHandled = false
        try? await Task.sleep(nanoseconds: 550_000_000)

        self.showFloatingHUD = false
        self.statusMessage = "準備就緒"
    }

    /// 進入審閱：可改字，再按 ⌥Space 或「貼上」
    public func enterReviewMode() {
        isReviewing = true
        isFinishing = false
        showFloatingHUD = true
        statusMessage = "可修改後貼上"
        FloatingHUDController.shared.setReviewMode(true)
    }

    /// 確認目前文字並貼到先前鎖定的游標處
    public func confirmAndPaste() {
        guard isReviewing, !isFinishing else { return }

        let finalText = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            statusMessage = "沒有可貼上的文字"
            return
        }

        isFinishing = true
        isReviewing = false
        statusMessage = "貼上中…"
        FloatingHUDController.shared.setReviewMode(false)

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(finalText, forType: .string)
        ClipboardManager.shared.recordVoiceText(finalText)

        Task { @MainActor in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                self.textInjector.inject(text: finalText) {
                    continuation.resume()
                }
            }

            self.statusMessage = "已貼上"
            self.liveText = ""
            self.isFinishing = false
            try? await Task.sleep(nanoseconds: 550_000_000)

            self.showFloatingHUD = false
            self.statusMessage = "準備就緒"
        }
    }

    public func cancelDictation() {
        if speechEngine.isRecording {
            speechEngine.cancelRecording()
        }
        FloatingHUDController.shared.setReviewMode(false)
        showFloatingHUD = false
        statusMessage = "已取消"
        liveText = ""
        isFinishing = false
        isReviewing = false
        overCommandHandled = false
    }
}
