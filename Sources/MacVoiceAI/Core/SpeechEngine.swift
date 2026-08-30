import Foundation
import Speech
import AVFoundation
import Combine

public final class SpeechEngine: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    public static let shared = SpeechEngine()

    @Published public var isRecording: Bool = false
    @Published public var liveTranscription: String = ""
    @Published public var audioLevel: Float = 0.0
    @Published public var permissionAuthorized: Bool = false
    @Published public var errorMessage: String? = nil

    public var onTranscriptUpdate: ((String) -> Void)?

    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()

    public override init() {
        super.init()
        setupRecognizer(locale: Locale(identifier: "zh-TW"))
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
                        self?.errorMessage = "麥克風權限未開啟，請至「系統設定 > 隱私權與安全性 > 麥克風」允許。"
                    }
                }
            }
        default:
            self.permissionAuthorized = false
            self.errorMessage = "麥克風權限未開啟，請至「系統設定 > 隱私權與安全性 > 麥克風」允許。"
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
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.liveTranscription = text
                    self.onTranscriptUpdate?(text)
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
        
        // 靈敏度大幅升級：採用非線性增益曲線，使說話音量反應更飽滿生動
        let boosted = pow(rms * 15.0, 0.6)
        let level = max(0.05, min(1.0, boosted))

        DispatchQueue.main.async {
            self.audioLevel = level
        }
    }
}
