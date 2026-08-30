import Foundation
import SwiftUI
import Combine

public struct HistoryItem: Identifiable, Codable {
    public var id: UUID = UUID()
    public var rawText: String
    public var finalText: String
    public var mode: ProcessingMode
    public var timestamp: Date = Date()
    public var correctedText: String?

    public init(id: UUID = UUID(), rawText: String, finalText: String, mode: ProcessingMode, timestamp: Date = Date(), correctedText: String? = nil) {
        self.id = id
        self.rawText = rawText
        self.finalText = finalText
        self.mode = mode
        self.timestamp = timestamp
        self.correctedText = correctedText
    }
}

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var currentMode: ProcessingMode = .raw
    @Published public var showFloatingHUD: Bool = false
    @Published public var showSettings: Bool = false
    @Published public var showHistory: Bool = false
    @Published public var autoPaste: Bool = true

    // 即時語音文字與 AI 編輯審閱狀態
    @Published public var liveText: String = ""
    @Published public var originalVoiceText: String = ""
    @Published public var editableText: String = ""
    @Published public var isReviewingAI: Bool = false

    @Published public var historyItems: [HistoryItem] = []
    @Published public var statusMessage: String = "準備就緒"

    public let speechEngine = SpeechEngine.shared
    public let lexiconManager = LexiconManager.shared
    public let llmClient = LocalLLMClient.shared
    public let hotKeyManager = HotKeyManager.shared
    public let textInjector = TextInjector.shared
    public let clipboardManager = ClipboardManager.shared

    private let historyFileURL: URL
    private var cancellables = Set<AnyCancellable>()

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacVoiceAI", isDirectory: true)
        self.historyFileURL = dir.appendingPathComponent("history.json")

        loadHistory()
        setupBindings()
    }

    private func setupBindings() {
        speechEngine.onTranscriptUpdate = { [weak self] text in
            Task { @MainActor [weak self] in
                self?.liveText = text
            }
        }

        hotKeyManager.onHotKeyPressed = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.isReviewingAI {
                    self.confirmAIPaste()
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

        hotKeyManager.onClipboardHotKeyPressed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.textInjector.captureTargetApp()
                self?.clipboardManager.toggleClipboardWindow()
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

        // 關鍵：在打開 HUD 前先捕捉目前正在打字的目標 App
        textInjector.captureTargetApp()

        self.liveText = ""
        self.originalVoiceText = ""
        self.editableText = ""
        self.isReviewingAI = false

        do {
            try speechEngine.startRecording()
            showFloatingHUD = true
            statusMessage = "正在聆聽..."
        } catch {
            statusMessage = "啟動失敗: \(error.localizedDescription)"
        }
    }

    public func stopDictation() {
        guard speechEngine.isRecording else { return }
        statusMessage = "正在處理文字..."

        let rawTranscript = speechEngine.stopRecording()
        let textToProcess = !liveText.isEmpty ? liveText : rawTranscript
        self.originalVoiceText = textToProcess

        guard !textToProcess.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showFloatingHUD = false
            statusMessage = "準備就緒"
            return
        }

        Task {
            // 1. 智慧詞庫替換
            let lexiconProcessed = self.lexiconManager.applyLexicon(to: textToProcess)

            // 2. 判斷是否使用 AI 模式
            if self.currentMode != .raw && self.llmClient.isLLMAvailable {
                self.statusMessage = "AI 正在極速潤飾中..."
                var aiResult = lexiconProcessed
                if let processed = try? await self.llmClient.processText(text: lexiconProcessed, mode: self.currentMode) {
                    aiResult = processed
                }

                // AI 模式：停留在畫面上供審閱與編輯
                self.editableText = aiResult
                self.isReviewingAI = true
                self.statusMessage = "AI 潤飾完成，您可以自由修改"
            } else {
                // 直錄模式：直接貼入目標 App
                self.liveText = lexiconProcessed
                self.clipboardManager.recordVoiceText(lexiconProcessed)

                let item = HistoryItem(rawText: textToProcess, finalText: lexiconProcessed, mode: self.currentMode)
                self.historyItems.insert(item, at: 0)
                self.saveHistory()

                // 先關閉 HUD 視窗
                self.showFloatingHUD = false
                self.statusMessage = "準備就緒"

                if self.autoPaste {
                    self.textInjector.inject(text: lexiconProcessed)
                }

                self.liveText = ""
            }
        }
    }

    /// 使用者確認 AI 潤飾成果並貼入游標處
    public func confirmAIPaste() {
        let finalText = editableText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            cancelDictation()
            return
        }

        // 記錄剪貼簿與歷史
        clipboardManager.recordVoiceText(finalText)

        if !originalVoiceText.isEmpty && originalVoiceText != finalText {
            lexiconManager.learnCorrection(original: originalVoiceText, corrected: finalText)
        }

        let item = HistoryItem(rawText: originalVoiceText, finalText: finalText, mode: currentMode)
        historyItems.insert(item, at: 0)
        saveHistory()

        // 1. 立即關閉 HUD 視窗
        showFloatingHUD = false
        isReviewingAI = false
        statusMessage = "準備就緒"

        // 2. 精準激活目標 App 並貼上
        self.textInjector.inject(text: finalText) { [weak self] in
            Task { @MainActor [weak self] in
                self?.editableText = ""
                self?.originalVoiceText = ""
            }
        }
    }

    /// 重新執行 AI 潤飾
    public func retryAIPolish() {
        guard !originalVoiceText.isEmpty else { return }
        statusMessage = "正在重新潤飾..."
        Task {
            let lexiconProcessed = self.lexiconManager.applyLexicon(to: self.originalVoiceText)
            if let processed = try? await self.llmClient.processText(text: lexiconProcessed, mode: self.currentMode) {
                self.editableText = processed
                self.statusMessage = "重新潤飾完成"
            }
        }
    }

    public func cancelDictation() {
        speechEngine.cancelRecording()
        showFloatingHUD = false
        isReviewingAI = false
        statusMessage = "已取消"
        liveText = ""
        editableText = ""
        originalVoiceText = ""
    }

    public func loadHistory() {
        if FileManager.default.fileExists(atPath: historyFileURL.path),
           let data = try? Data(contentsOf: historyFileURL),
           let decoded = try? JSONDecoder().decode([HistoryItem].self, from: data) {
            self.historyItems = decoded
        }
    }

    public func saveHistory() {
        if let data = try? JSONEncoder().encode(historyItems) {
            try? data.write(to: historyFileURL)
        }
    }

    public func clearHistory() {
        historyItems.removeAll()
        saveHistory()
    }
}
