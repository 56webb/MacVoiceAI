import Foundation
import Combine
import AppKit

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var showFloatingHUD: Bool = false
    @Published public var liveText: String = ""
    @Published public var statusMessage: String = "準備就緒"

    public let speechEngine = SpeechEngine.shared
    public let hotKeyManager = HotKeyManager.shared
    public let textInjector = TextInjector.shared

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

    public func stopDictation() {
        guard speechEngine.isRecording else { return }
        statusMessage = "正在輸入..."

        Task { @MainActor in
            let rawTranscript = await self.speechEngine.stopRecording()
            let finalText = !rawTranscript.isEmpty ? rawTranscript : self.liveText

            // 立即隱藏 HUD 浮動視窗，無縫歸還畫面
            self.showFloatingHUD = false
            self.statusMessage = "準備就緒"

            guard !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }

            // 100% 注入目標應用程式之游標處（AX 直接注入 + 備援獨立 Cmd+V）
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
