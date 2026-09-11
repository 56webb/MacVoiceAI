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

public enum PasteMode: String, CaseIterable, Identifiable, Codable {
    case clickToPaste = "滑鼠點一下貼到游標處 (推薦)"
    case autoPaste = "錄音結束自動貼入游標"

    public var id: String { rawValue }
}

@MainActor
public final class AppState: ObservableObject {
    public static let shared = AppState()

    @Published public var currentMode: ProcessingMode = .raw
    @Published public var showFloatingHUD: Bool = false
    @Published public var showSettings: Bool = false
    @Published public var showHistory: Bool = false
    @Published public var autoPaste: Bool = true

    // 送出模式（預設：滑鼠點一下貼到游標處）
    @Published public var pasteMode: PasteMode {
        didSet {
            UserDefaults.standard.set(pasteMode.rawValue, forKey: "pasteMode")
        }
    }
    @Published public var isPendingPaste: Bool = false
    @Published public var readyTextToPaste: String = ""

    // 觸發詞與 Enter 自動送出設定
    @Published public var triggerWordEnabled: Bool = true
    @Published public var triggerWord: String = "OVER"
    @Published public var enterToSubmitEnabled: Bool = true

    // 即時語音文字與 AI 編輯審閱狀態
    @Published public var liveText: String = ""
    @Published public var originalVoiceText: String = ""
    @Published public var editableText: String = ""
    @Published public var isReviewingAI: Bool = false

    @Published public var historyItems: [HistoryItem] = []
    @Published public var statusMessage: String = "準備就緒"

    // 浮動視窗外觀與透明度設定 (0.2 ~ 1.0)
    @Published public var hudOpacity: Double {
        didSet {
            UserDefaults.standard.set(hudOpacity, forKey: "hudOpacity")
        }
    }

    public let speechEngine = SpeechEngine.shared
    public let lexiconManager = LexiconManager.shared
    public let llmClient = LocalLLMClient.shared
    public let hotKeyManager = HotKeyManager.shared
    public let textInjector = TextInjector.shared
    public let clipboardManager = ClipboardManager.shared

    private let historyFileURL: URL
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?

    private init() {
        let savedOpacity = UserDefaults.standard.object(forKey: "hudOpacity") as? Double
        self.hudOpacity = savedOpacity ?? 0.85

        let savedPasteMode = UserDefaults.standard.string(forKey: "pasteMode")
        self.pasteMode = savedPasteMode.flatMap(PasteMode.init) ?? .clickToPaste

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacVoiceAI", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        self.historyFileURL = dir.appendingPathComponent("history.json")

        loadHistory()
        setupBindings()
    }

    private func setupBindings() {
        speechEngine.triggerWord = self.triggerWord
        speechEngine.triggerWordEnabled = self.triggerWordEnabled

        speechEngine.onTranscriptUpdate = { [weak self] text in
            Task { @MainActor [weak self] in
                self?.liveText = text
            }
        }

        // 偵測到說出 OVER 結尾詞時自動送出！
        speechEngine.onTriggerWordDetected = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.speechEngine.isRecording {
                    self.statusMessage = "偵測到「OVER」，正在自動輸入..."
                    self.stopDictation()
                }
            }
        }

        hotKeyManager.onHotKeyPressed = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if self.isReviewingAI {
                    self.confirmAIPaste()
                } else if self.isPendingPaste {
                    self.confirmAndInject()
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

    public func updateTriggerWordSettings() {
        speechEngine.triggerWord = self.triggerWord
        speechEngine.triggerWordEnabled = self.triggerWordEnabled
    }

    public func toggleDictation() {
        if speechEngine.isRecording {
            stopDictation()
        } else if isPendingPaste {
            confirmAndInject()
        } else {
            startDictation()
        }
    }

    public func startDictation() {
        guard !speechEngine.isRecording else { return }

        removeOneShotMouseClickListener()
        textInjector.captureTargetApp()

        self.liveText = ""
        self.originalVoiceText = ""
        self.editableText = ""
        self.readyTextToPaste = ""
        self.isReviewingAI = false
        self.isPendingPaste = false
        self.updateTriggerWordSettings()

        do {
            try speechEngine.startRecording()
            showFloatingHUD = true
            statusMessage = "正在聆聽...（說 OVER 或按 Enter 自動送出）"
        } catch {
            statusMessage = error.localizedDescription
            showFloatingHUD = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if !self.speechEngine.isRecording {
                    self.showFloatingHUD = false
                    self.statusMessage = "準備就緒"
                }
            }
        }
    }

    public func stopDictation() {
        guard speechEngine.isRecording else { return }
        statusMessage = "正在完成辨識..."

        Task { @MainActor in
            let rawTranscript = await self.speechEngine.stopRecording()
            let textToProcess = !rawTranscript.isEmpty ? rawTranscript : self.liveText
            self.originalVoiceText = textToProcess

            guard !textToProcess.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.statusMessage = "⚠️ 未偵測到清晰語音，請確認麥克風或再試一次"
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if !self.speechEngine.isRecording {
                    self.showFloatingHUD = false
                    self.statusMessage = "準備就緒"
                }
                return
            }

            // 1. 智慧詞庫替換
            let lexiconProcessed = self.lexiconManager.applyLexicon(to: textToProcess)

            // 2. 判斷是否使用 AI 模式
            if self.currentMode != .raw && self.llmClient.isLLMAvailable {
                self.statusMessage = "AI 正在極速潤飾中..."
                var aiResult = lexiconProcessed
                if let processed = try? await self.llmClient.processText(text: lexiconProcessed, mode: self.currentMode) {
                    aiResult = processed
                }

                self.editableText = aiResult
                self.isReviewingAI = true
                self.statusMessage = "AI 潤飾完成，可直接修改或按 Enter 貼上"
            } else {
                // 直錄模式
                self.liveText = lexiconProcessed
                self.clipboardManager.recordVoiceText(lexiconProcessed)

                let item = HistoryItem(rawText: textToProcess, finalText: lexiconProcessed, mode: self.currentMode)
                self.historyItems.insert(item, at: 0)
                self.saveHistory()

                if self.pasteMode == .clickToPaste {
                    // 滑鼠點一下貼到游標處模式：保留 HUD 視窗並啟動點擊監聽
                    self.readyTextToPaste = lexiconProcessed
                    self.isPendingPaste = true
                    self.statusMessage = "語音已就緒！滑鼠點一下貼入游標"
                    self.setupOneShotMouseClickListener()
                } else {
                    // 自動貼上模式：立即關閉 HUD 並注入文字
                    self.showFloatingHUD = false
                    self.statusMessage = "準備就緒"

                    if self.autoPaste {
                        self.textInjector.inject(text: lexiconProcessed)
                    }
                    self.liveText = ""
                }
            }
        }
    }

    /// 直錄模式下，使用者確認並貼入游標處（滑鼠點擊輸入框、點擊 HUD 按鈕或按 Enter）
    public func confirmAndInject() {
        removeOneShotMouseClickListener()
        guard isPendingPaste else { return }

        let finalText = readyTextToPaste.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            cancelDictation()
            return
        }

        isPendingPaste = false
        showFloatingHUD = false
        statusMessage = "準備就緒"

        self.textInjector.inject(text: finalText) { [weak self] in
            Task { @MainActor [weak self] in
                self?.readyTextToPaste = ""
                self?.liveText = ""
                self?.originalVoiceText = ""
            }
        }
    }

    /// 設定單次滑鼠點擊監聽：當使用者在目標輸入框點擊時自動貼上
    private func setupOneShotMouseClickListener() {
        removeOneShotMouseClickListener()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self, self.isPendingPaste else { return }

            self.globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self, self.isPendingPaste else { return }
                    // 偵測到使用者在外部目標視窗點擊滑鼠，稍候 120ms 游標定位後自動貼上
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    self.confirmAndInject()
                }
            }
        }
    }

    private func removeOneShotMouseClickListener() {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
    }

    /// 使用者確認 AI 潤飾成果並貼入游標處
    public func confirmAIPaste() {
        // 主動使焦點解除以確保輸入法與 NSTextView 完成 commit
        NSApp.keyWindow?.makeFirstResponder(nil)

        let finalText = editableText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty else {
            cancelDictation()
            return
        }

        clipboardManager.recordVoiceText(finalText)

        if !originalVoiceText.isEmpty && originalVoiceText != finalText {
            lexiconManager.learnCorrection(original: originalVoiceText, corrected: finalText)
        }

        let item = HistoryItem(rawText: originalVoiceText, finalText: finalText, mode: currentMode)
        historyItems.insert(item, at: 0)
        saveHistory()

        showFloatingHUD = false
        isReviewingAI = false
        statusMessage = "準備就緒"

        self.textInjector.inject(text: finalText) { [weak self] in
            Task { @MainActor [weak self] in
                self?.editableText = ""
                self?.originalVoiceText = ""
            }
        }
    }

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
        removeOneShotMouseClickListener()
        speechEngine.cancelRecording()
        showFloatingHUD = false
        isReviewingAI = false
        isPendingPaste = false
        statusMessage = "已取消"
        liveText = ""
        editableText = ""
        originalVoiceText = ""
        readyTextToPaste = ""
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
