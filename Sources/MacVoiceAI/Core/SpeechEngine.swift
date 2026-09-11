import Foundation
import Speech
import AVFoundation
import Combine
import CoreAudio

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

@MainActor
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
            Task { @MainActor in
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
                Task { @MainActor in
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

    /// 檢查系統是否存在有效的音訊輸入（麥克風）設備
    public static func hasAudioInputDevice() -> Bool {
        var deviceID = AudioDeviceID(0)
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        return status == noErr && deviceID != 0
    }

    public func startRecording() throws {
        if isRecording { return }

        // 1. 硬體前置防護：若系統無音訊輸入設備（如未接麥克風的 Mac mini），提早安全攔截
        guard Self.hasAudioInputDevice() else {
            let msg = "未偵測到麥克風輸入設備，請連接麥克風或耳機後再試。"
            self.errorMessage = msg
            throw NSError(domain: "SpeechEngine", code: 101, userInfo: [NSLocalizedDescriptionKey: msg])
        }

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

        // 2. 正確取得麥克風硬體輸入端格式（而非 outputFormat），避免格式不符拋出 NSException
        let recordingFormat = inputNode.inputFormat(forBus: 0)
        guard recordingFormat.sampleRate > 0 && recordingFormat.channelCount > 0 else {
            let msg = "無法取得有效的麥克風輸入格式，請檢查音訊輸入設定。"
            self.errorMessage = msg
            throw NSError(domain: "SpeechEngine", code: 102, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.recognitionRequest?.append(buffer)
            if let level = Self.computeAudioLevel(buffer: buffer) {
                Task { @MainActor in
                    if self.isRecording {
                        self.audioLevel = level
                    }
                }
            }
        }

        audioEngine.prepare()
        try audioEngine.start()

        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            throw NSError(domain: "SpeechEngine", code: 2, userInfo: [NSLocalizedDescriptionKey: "語音辨識服務目前不可用"])
        }

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }

                if let result = result {
                    let fullText = result.bestTranscription.formattedString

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
                            self.hasTriggered = true
                            var cleaned = fullText
                            for suffix in [trigger, "over", "Over", "OVER", "オーバー", "おわり", "以上", "歐弗", "噢喂", " over", " Over", " OVER"] {
                                if cleaned.hasSuffix(suffix) {
                                    cleaned = String(cleaned.dropLast(suffix.count))
                                    break
                                }
                            }
                            self.liveTranscription = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                            self.onTranscriptUpdate?(self.liveTranscription)
                            self.onTriggerWordDetected?()
                            return
                        }
                    }

                    self.liveTranscription = fullText
                    self.onTranscriptUpdate?(fullText)
                }

                if error != nil || (result?.isFinal ?? false) {
                    if let error = error, self.isRecording {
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

    nonisolated private static func computeAudioLevel(buffer: AVAudioPCMBuffer) -> Float? {
        guard let channelData = buffer.floatChannelData?[0] else { return nil }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return nil }

        let channelDataArray = Array(UnsafeBufferPointer(start: channelData, count: frameCount))

        var sum: Float = 0
        for sample in channelDataArray {
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameCount))
        let boosted = pow(rms * 15.0, 0.6)
        return max(0.05, min(1.0, boosted))
    }
}
