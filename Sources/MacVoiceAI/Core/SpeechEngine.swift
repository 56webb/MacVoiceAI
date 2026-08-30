import Foundation
import Speech
import AVFoundation
import Combine

public enum RecognitionLanguage: String, CaseIterable, Identifiable, Codable {
    case traditionalChinese = "繁體中文 (台灣)"
    case japanese = "日本語 (Japanese)"
    case english = "English (US)"
    case french = "Français (French)"

    public var id: String { rawValue }

    public var localeIdentifier: String {
        switch self {
        case .traditionalChinese: return "zh-TW"
        case .japanese: return "ja-JP"
        case .english: return "en-US"
        case .french: return "fr-FR"
        }
    }

    public var flag: String {
        switch self {
        case .traditionalChinese: return "🇹🇼"
        case .japanese: return "🇯🇵"
        case .english: return "🇺🇸"
        case .french: return "🇫🇷"
        }
    }
}

public final class SpeechEngine: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    public static let shared = SpeechEngine()

    @Published public var isRecording: Bool = false
    @Published public var liveTranscription: String = ""
    @Published public var audioLevel: Float = 0.0
    @Published public var permissionAuthorized: Bool = false
    @Published public var errorMessage: String? = nil

    @Published public var selectedLanguage: RecognitionLanguage = .traditionalChinese {
        didSet {
            setupRecognizer(locale: Locale(identifier: selectedLanguage.localeIdentifier))
        }
    }

    public var onTranscriptUpdate: ((String) -> Void)?
    public var onTriggerWordDetected: (() -> Void)?

    /// 觸發詞設定（說出此詞自動送出，預設 "over"）
    public var triggerWord: String = "over"
    public var triggerWordEnabled: Bool = true

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    private var hasTriggered: Bool = false

    public override init() {
        super.init()
        setupRecognizer(locale: Locale(identifier: selectedLanguage.localeIdentifier))
        checkPermissions()
    }

    public func setupRecognizer(locale: Locale) {
        speechRecognizer = SFSpeechRecognizer(locale: locale)
        speechRecognizer?.delegate = self
    }

    public func checkPermissions() {
        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            DispatchQueue.main.async {
                switch authStatus {
                case .authorized:
                    self?.checkMicrophonePermission()
                default:
                    self?.permissionAuthorized = false
                    self?.errorMessage = "語音辨識權限未開啟，請至「系統設定 > 隱私權與安全性 > 語音辨識」允許。"
                }
            }
        }
    }

    private func checkMicrophonePermission() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            self.permissionAuthorized = true
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.permissionAuthorized = granted
                    if !granted {
                        self?.errorMessage = "麥克風權限未開啟。"
                    }
                }
            }
        default:
            self.permissionAuthorized = false
            self.errorMessage = "麥克風權限未開啟。"
        }
    }

    public func startRecording() throws {
        if isRecording { return }

        if recognitionTask != nil {
            recognitionTask?.cancel()
            recognitionTask = nil
        }

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }

        hasTriggered = false

        let inputNode = audioEngine.inputNode
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        self.recognitionRequest = request
        self.liveTranscription = ""
        self.errorMessage = nil

        let recordingFormat = inputNode.outputFormat(forBus: 0)
        guard recordingFormat.sampleRate > 0 && recordingFormat.channelCount > 0 else {
            throw NSError(domain: "SpeechEngine", code: 1, userInfo: [NSLocalizedDescriptionKey: "無法取得麥克風輸入格式"])
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
            self?.calculateAudioLevel(buffer: buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            throw NSError(domain: "SpeechEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "語音辨識服務目前不可用"])
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if let result = result {
                let fullText = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    // 檢查觸發詞（支援中文、日文「以上/おわり/オーバー」、英文「OVER」）
                    if self.triggerWordEnabled && !self.hasTriggered {
                        let lowered = fullText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                        let trigger = self.triggerWord.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

                        let isEndingMatch = lowered.hasSuffix(trigger) ||
                                            lowered.hasSuffix("over") ||
                                            lowered.hasSuffix("オーバー") ||
                                            lowered.hasSuffix("おわり") ||
                                            lowered.hasSuffix("以上") ||
                                            lowered.hasSuffix("歐弗") ||
                                            lowered.hasSuffix("噢喂")

                        if isEndingMatch {
                            var cleaned = fullText
                            for suffix in [trigger, "over", "Over", "OVER", "オーバー", "おわり", "以上", "歐弗", "噢喂", " over", " Over", " OVER"] {
                                if cleaned.hasSuffix(suffix) {
                                    cleaned = String(cleaned.dropLast(suffix.count))
                                    break
                                }
                            }
                            self.liveTranscription = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                            self.onTranscriptUpdate?(self.liveTranscription)
                            self.hasTriggered = true
                            self.onTriggerWordDetected?()
                            return
                        }
                    }

                    self.liveTranscription = fullText
                    self.onTranscriptUpdate?(fullText)
                }
            }

            if error != nil || (result?.isFinal ?? false) {
                if let error = error, self.isRecording {
                    DispatchQueue.main.async {
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        }

        self.isRecording = true
    }

    public func stopRecording() -> String {
        guard isRecording else { return liveTranscription }

        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.finish()

        self.isRecording = false
        self.audioLevel = 0.0

        return liveTranscription
    }

    public func cancelRecording() {
        guard isRecording else { return }

        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil

        self.isRecording = false
        self.liveTranscription = ""
        self.audioLevel = 0.0
    }

    private func calculateAudioLevel(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let channelDataArray = Array(UnsafeBufferPointer(start: channelData, count: Int(buffer.frameLength)))

        var sum: Float = 0
        for sample in channelDataArray {
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(buffer.frameLength))
        let boosted = pow(rms * 15.0, 0.6)
        let level = max(0.05, min(1.0, boosted))

        DispatchQueue.main.async {
            self.audioLevel = level
        }
    }
}
