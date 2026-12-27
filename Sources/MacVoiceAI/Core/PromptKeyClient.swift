import Foundation
import AppKit
import Combine

/// PromptKey 展開風格模式
public enum PromptKeyStyleMode: String, CaseIterable, Identifiable {
    case concise = "精簡"
    case detailed = "詳細"

    public var id: String { rawValue }

    public var toggled: PromptKeyStyleMode {
        self == .concise ? .detailed : .concise
    }

    public var badgeText: String {
        switch self {
        case .concise: return "精簡版"
        case .detailed: return "詳細條列版"
        }
    }
}

/// PromptKey 本地引擎運作狀態
public enum PromptKeyEngineState: Equatable {
    case stopped
    case starting
    case ready
    case loadingModel
    case generating
    case sleeping
    case error(String)

    public var label: String {
        switch self {
        case .stopped: return "已關閉（0 MB）"
        case .starting: return "引擎啟動中…"
        case .ready: return "本地引擎就緒"
        case .loadingModel: return "喚醒模型中…"
        case .generating: return "即時展開中…"
        case .sleeping: return "閒置休眠中（0 MB）"
        case .error(let msg): return "異常：\(msg)"
        }
    }
}

public struct PromptKeyTrainingInfo: Codable, Equatable {
    public var running: Bool
    public var last_result: String?
    public var last_error: String?
    public var started_at: String?
    public var finished_at: String?
}

public struct PromptKeyHealth: Codable, Equatable {
    public var status: String
    public var model_id: String
    public var model_loaded: Bool
    public var is_loading: Bool
    public var active_adapter: String
    public var loaded_adapter: String?
    public var available_adapters: [String]
    public var gpu_memory_mb: Double
    public var idle_seconds: Double
    public var idle_timeout_sec: Int
    public var feedback_total: Int
    public var feedback_untrained: Int
    public var feedback_edited: Int
    public var training: PromptKeyTrainingInfo
}

/// 管理 PromptKey 本地 Python MLX 推論 Daemon、250ms 防抖 SSE 串流、即時 Abort 與回饋學習。
@MainActor
public final class PromptKeyClient: ObservableObject {
    public static let shared = PromptKeyClient()

    @Published public var engineState: PromptKeyEngineState = .stopped
    @Published public var predictedText: String = ""
    @Published public var styleMode: PromptKeyStyleMode {
        didSet {
            UserDefaults.standard.set(styleMode.rawValue, forKey: "promptKeyStyleMode")
        }
    }
    @Published public var health: PromptKeyHealth? = nil
    @Published public var lastTTFTMs: Double? = nil
    @Published public var lastTokPerSec: Double? = nil
    @Published public var lastMemoryHits: Int = 0
    @Published public var lastUsedScreenContext: Bool = false
    @Published public var statusHint: String = ""
    @Published public var isScreenContextDefaultEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isScreenContextDefaultEnabled, forKey: "promptKeyScreenContextEnabled")
        }
    }
    /// 畫面感知上文字數上限（支援 300～3000 字自由調整，預設 1000 字）
    @Published public var screenContextMaxChars: Int {
        didSet {
            let clamped = min(max(screenContextMaxChars, 300), 3000)
            if screenContextMaxChars != clamped {
                screenContextMaxChars = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: "promptKeyScreenContextMaxChars")
        }
    }
    /// 專家領域模式（"auto" 自動偵測、"none" 通用模式、或七大領域 ID 手動鎖定）
    @Published public var selectedDomainOverride: String {
        didSet {
            UserDefaults.standard.set(selectedDomainOverride, forKey: "promptKeyDomainOverride")
        }
    }
    @Published public var idleTimeoutMinutes: Int {
        didSet {
            UserDefaults.standard.set(idleTimeoutMinutes, forKey: "promptKeyIdleMinutes")
            Task { await self.pushIdleConfig() }
        }
    }

    public let port: Int = 18421
    private var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    private var daemonProcess: Process?
    private var debounceTask: Task<Void, Never>?
    private var streamTask: Task<Void, Never>?
    private var healthPollTask: Task<Void, Never>?
    private var currentRequestID: UInt64 = 0
    private var isShuttingDown: Bool = false

    private init() {
        let savedStyle = UserDefaults.standard.string(forKey: "promptKeyStyleMode")
        self.styleMode = savedStyle.flatMap(PromptKeyStyleMode.init) ?? .concise
        let savedIdle = UserDefaults.standard.integer(forKey: "promptKeyIdleMinutes")
        self.idleTimeoutMinutes = savedIdle > 0 ? savedIdle : 15
        if let savedCtx = UserDefaults.standard.object(forKey: "promptKeyScreenContextEnabled") as? Bool {
            self.isScreenContextDefaultEnabled = savedCtx
        } else {
            self.isScreenContextDefaultEnabled = true
        }
        let savedMaxChars = UserDefaults.standard.integer(forKey: "promptKeyScreenContextMaxChars")
        self.screenContextMaxChars = (300...3000).contains(savedMaxChars) ? savedMaxChars : 1000
        let savedDomain = UserDefaults.standard.string(forKey: "promptKeyDomainOverride")
        self.selectedDomainOverride = (savedDomain?.isEmpty == false) ? savedDomain! : "auto"
    }

    /// 尋找 PromptKeyEngine 執行目錄（優先使用 ~/Library/Application Support，避開 macOS 桌面 TCC 阻擋）
    public func resolveEngineDirectory() -> URL? {
        var candidates: [URL] = []

        // 1. 首選：~/Library/Application Support/MacVoiceAI/PromptKeyEngine（無 TCC 阻擋，搬到 /Applications 也有效）
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(appSupport.appendingPathComponent("MacVoiceAI/PromptKeyEngine", isDirectory: true))
        }

        // 2. 與 MacVoiceAI.app 同層備援
        let bundleParent = Bundle.main.bundleURL.deletingLastPathComponent()
        candidates.append(bundleParent.appendingPathComponent("PromptKeyEngine", isDirectory: true))

        // 3. 開發模式（.build/release 或 .build/debug 往上回推）
        let execParent = Bundle.main.executableURL?.deletingLastPathComponent()
        if let ep = execParent {
            candidates.append(ep.appendingPathComponent("../../../PromptKeyEngine", isDirectory: true).standardizedFileURL)
            candidates.append(ep.appendingPathComponent("../../PromptKeyEngine", isDirectory: true).standardizedFileURL)
        }

        // 4. 目前工作目錄備援
        let cwd = FileManager.default.currentDirectoryPath
        candidates.append(URL(fileURLWithPath: cwd, isDirectory: true).appendingPathComponent("PromptKeyEngine", isDirectory: true))

        let fm = FileManager.default
        for dir in candidates {
            let py = dir.appendingPathComponent(".venv/bin/python").path
            let srv = dir.appendingPathComponent("server/mlx_daemon.py").path
            if fm.fileExists(atPath: py) && fm.fileExists(atPath: srv) {
                return dir
            }
        }
        return nil
    }

    // MARK: - Daemon 生命週期管理

    /// 若本地 MLX 推論服務尚未運行則自動啟動，並定期同步健康狀態
    public func startDaemonIfNeeded() {
        isShuttingDown = false
        if isScreenContextDefaultEnabled {
            ScreenContextCapturer.shared.warmupVisionIfNeeded()
        }

        Task { @MainActor in
            // 若服務已經在線（例如既有程序），直接接管使用
            if await self.fetchHealth() != nil {
                self.startHealthPolling()
                return
            }

            guard let engineDir = self.resolveEngineDirectory() else {
                self.engineState = .error("找不到 PromptKeyEngine 環境")
                self.statusHint = "請確認 PromptKeyEngine/.venv 已建置"
                return
            }

            if let proc = self.daemonProcess, proc.isRunning {
                return
            }

            self.engineState = .starting
            self.statusHint = "正在啟動本地 MLX 引擎…"

            let pythonURL = engineDir.appendingPathComponent(".venv/bin/python")
            let scriptURL = engineDir.appendingPathComponent("server/mlx_daemon.py")
            let logsDir = engineDir.appendingPathComponent("logs", isDirectory: true)
            try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
            let logFileURL = logsDir.appendingPathComponent("daemon.log")
            if !FileManager.default.fileExists(atPath: logFileURL.path) {
                FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
            }

            let proc = Process()
            proc.executableURL = pythonURL
            proc.currentDirectoryURL = engineDir
            proc.arguments = [
                scriptURL.path,
                "--host", "127.0.0.1",
                "--port", String(self.port),
                "--idle-timeout", String(self.idleTimeoutMinutes * 60),
                "--preload"
            ]

            var env = ProcessInfo.processInfo.environment
            env["PYTHONUNBUFFERED"] = "1"
            proc.environment = env

            if let handle = try? FileHandle(forWritingTo: logFileURL) {
                handle.seekToEndOfFile()
                proc.standardOutput = handle
                proc.standardError = handle
            }

            proc.terminationHandler = { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.daemonProcess = nil
                    if !self.isShuttingDown {
                        self.engineState = .stopped
                        self.health = nil
                    }
                }
            }

            do {
                try proc.run()
                self.daemonProcess = proc
                print("🚀 [PromptKeyClient] 已啟動本地 MLX Daemon (PID: \(proc.processIdentifier))")
            } catch {
                self.engineState = .error("無法啟動引擎")
                self.statusHint = error.localizedDescription
                return
            }

            // 輪詢等待 FastAPI 就緒（最多 20 秒）
            for _ in 0..<40 {
                if self.isShuttingDown { return }
                try? await Task.sleep(nanoseconds: 500_000_000)
                if await self.fetchHealth() != nil {
                    self.startHealthPolling()
                    return
                }
            }

            if !self.isShuttingDown {
                self.engineState = .error("啟動逾時")
                self.statusHint = "請檢視 PromptKeyEngine/logs/daemon.log"
            }
        }
    }

    /// 優雅停止本地 MLX 推論服務並立即釋放記憶體
    public func stopDaemon() {
        isShuttingDown = true
        cancelPrediction()
        healthPollTask?.cancel()
        healthPollTask = nil

        let procToStop = daemonProcess
        daemonProcess = nil
        engineState = .stopped
        health = nil
        predictedText = ""
        statusHint = ""

        // 通知服務自行優雅釋放並結束
        var req = URLRequest(url: baseURL.appendingPathComponent("api/shutdown"))
        req.httpMethod = "POST"
        req.timeoutInterval = 1.5

        Task.detached {
            _ = try? await URLSession.shared.data(for: req)
            if let proc = procToStop, proc.isRunning {
                try? await Task.sleep(nanoseconds: 400_000_000)
                if proc.isRunning {
                    proc.terminate()
                }
            }
        }
    }

    private func startHealthPolling() {
        healthPollTask?.cancel()
        healthPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, !self.isShuttingDown else { return }
                _ = await self.fetchHealth()
            }
        }
    }

    @discardableResult
    public func fetchHealth() async -> PromptKeyHealth? {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/health"))
        req.httpMethod = "GET"
        req.timeoutInterval = 2.0

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            let decoded = try JSONDecoder().decode(PromptKeyHealth.self, from: data)
            self.health = decoded
            if self.engineState != .generating {
                if decoded.is_loading {
                    self.engineState = .loadingModel
                } else if decoded.model_loaded {
                    self.engineState = .ready
                } else {
                    self.engineState = .sleeping
                }
            }
            return decoded
        } catch {
            return nil
        }
    }

    // MARK: - 250ms 防抖即時串流預測 + 毫秒級 Abort

    /// 排程預測：使用者停頓 250ms 才開始串流；若途中繼續打字立刻取消舊任務重算
    public func schedulePredict(
        keywords: String,
        appName: String,
        mode: PromptKeyStyleMode? = nil,
        screenContext: String? = nil,
        immediate: Bool = false
    ) {
        let trimmed = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMode = mode ?? styleMode
        let trimmedContext = screenContext?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveContext = (trimmedContext?.isEmpty == false) ? trimmedContext : nil

        // 立刻中斷舊的 debounce 與串流
        debounceTask?.cancel()
        streamTask?.cancel()
        currentRequestID &+= 1
        let reqID = currentRequestID

        guard !trimmed.isEmpty else {
            predictedText = ""
            lastTTFTMs = nil
            lastTokPerSec = nil
            lastMemoryHits = 0
            lastUsedScreenContext = false
            statusHint = ""
            if engineState == .generating {
                engineState = (health?.model_loaded == true) ? .ready : .sleeping
            }
            sendRemoteCancel()
            return
        }

        // 僅在需要防抖等待時預先送出遠端 cancel 節省 GPU；
        // immediate == true 時由 /api/predict 進門原子中斷舊請求，徹底消除併發 cancel 殺掉新請求的競態漏洞！
        if !immediate {
            sendRemoteCancel()
        }

        let safeKeywords = trimmed.count > 1000 ? String(trimmed.prefix(1000)) : trimmed

        debounceTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            guard let self, !Task.isCancelled, self.currentRequestID == reqID else { return }
            self.startStreamingPrediction(
                reqID: reqID,
                keywords: safeKeywords,
                appName: appName,
                mode: effectiveMode,
                screenContext: effectiveContext
            )
        }
    }

    /// 喚醒完成 L1/L2 擷取後在背景預熱 Session KV Cache，讓後續打字幾乎零延遲
    public func prepareScreenContext(_ context: String) {
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/context/prepare"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 2.0
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["screen_context": trimmed])
        Task.detached {
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    /// 關窗或暫停畫面感知時即刻清空引擎記憶體中的畫面 Session KV Cache
    public func clearScreenContextCache() {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/context/clear"))
        req.httpMethod = "POST"
        req.timeoutInterval = 1.0
        Task.detached {
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    public func cancelPrediction() {
        debounceTask?.cancel()
        debounceTask = nil
        streamTask?.cancel()
        streamTask = nil
        currentRequestID &+= 1
        if engineState == .generating {
            engineState = (health?.model_loaded == true) ? .ready : .sleeping
        }
        sendRemoteCancel()
    }

    private func sendRemoteCancel() {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/cancel"))
        req.httpMethod = "POST"
        req.timeoutInterval = 1.0
        Task.detached {
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    private func startStreamingPrediction(
        reqID: UInt64,
        keywords: String,
        appName: String,
        mode: PromptKeyStyleMode,
        screenContext: String?
    ) {
        streamTask?.cancel()
        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }

            // 確保引擎已連線；若意外斷線嘗試拉起
            if self.health == nil {
                if await self.fetchHealth() == nil {
                    self.startDaemonIfNeeded()
                    self.statusHint = "等待本地引擎啟動…"
                    for _ in 0..<16 {
                        if Task.isCancelled || self.currentRequestID != reqID { return }
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        if await self.fetchHealth() != nil { break }
                    }
                }
            }
            guard !Task.isCancelled, self.currentRequestID == reqID else { return }

            var req = URLRequest(url: self.baseURL.appendingPathComponent("api/predict"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 45

            var body: [String: Any] = [
                "keywords": keywords,
                "mode": mode.rawValue,
                "app_name": appName.isEmpty ? "通用" : appName,
                "use_memory": true
            ]
            if self.selectedDomainOverride != "auto" {
                body["domain_override"] = self.selectedDomainOverride
            }
            if let ctx = screenContext, !ctx.isEmpty {
                body["screen_context"] = ctx
            }
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)

            self.engineState = .generating
            self.statusHint = "預測中…"
            self.lastTTFTMs = nil
            self.lastTokPerSec = nil
            var hasReceivedFirstToken = false

            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                    if self.currentRequestID == reqID {
                        self.engineState = .error("推論回應異常 (HTTP \(code))")
                        self.statusHint = code == 422
                            ? "輸入字數超出上限，已自動精簡"
                            : "本地引擎暫時無法回應 (HTTP \(code))"
                    }
                    return
                }

                var currentEvent = ""
                for try await line in bytes.lines {
                    if Task.isCancelled || self.currentRequestID != reqID {
                        return
                    }
                    if line.hasPrefix("event:") {
                        currentEvent = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    } else if line.hasPrefix("data:") {
                        let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        guard let data = jsonStr.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            continue
                        }

                        switch currentEvent {
                        case "status":
                            if let state = obj["state"] as? String {
                                if state == "loading_model" {
                                    self.engineState = .loadingModel
                                    self.statusHint = (obj["message"] as? String) ?? "喚醒本地 AI 引擎中…"
                                } else if state == "generating" {
                                    self.engineState = .generating
                                    self.lastMemoryHits = (obj["memory_hits"] as? Int) ?? 0
                                    self.lastUsedScreenContext = (obj["has_screen_context"] as? Bool) ?? false
                                    var tags: [String] = []
                                    if self.lastUsedScreenContext { tags.append("參考畫面") }
                                    if self.lastMemoryHits > 0 { tags.append("記憶 ×\(self.lastMemoryHits)") }
                                    self.statusHint = tags.isEmpty ? "即時串流中…" : "已套用 " + tags.joined(separator: " · ")
                                }
                            }
                        case "token":
                            if let piece = obj["text"] as? String {
                                if !hasReceivedFirstToken {
                                    self.predictedText = piece
                                    hasReceivedFirstToken = true
                                } else {
                                    self.predictedText += piece
                                }
                            }
                        case "done":
                            if let text = obj["text"] as? String, !text.isEmpty {
                                self.predictedText = text
                            }
                            self.lastTTFTMs = obj["ttft_ms"] as? Double
                            self.lastTokPerSec = obj["tok_per_sec"] as? Double
                            self.lastMemoryHits = (obj["memory_hits"] as? Int) ?? self.lastMemoryHits
                            self.lastUsedScreenContext = (obj["has_screen_context"] as? Bool) ?? self.lastUsedScreenContext
                            self.engineState = .ready
                            if let ttft = self.lastTTFTMs, let tps = self.lastTokPerSec {
                                var suffix = ""
                                if self.lastUsedScreenContext { suffix += " · 畫面感知" }
                                if self.lastMemoryHits > 0 { suffix += " · 記憶 ×\(self.lastMemoryHits)" }
                                self.statusHint = String(format: "首字 %.0fms · %.0f tok/s%@", ttft, tps, suffix)
                            } else {
                                self.statusHint = "完成"
                            }
                            if self.health?.model_loaded != true {
                                Task { _ = await self.fetchHealth() }
                            }
                        case "cancelled":
                            return
                        case "error":
                            let msg = (obj["message"] as? String) ?? "推論失敗"
                            self.engineState = .error(msg)
                            self.statusHint = msg
                            return
                        default:
                            break
                        }
                    }
                }
            } catch {
                if !Task.isCancelled && self.currentRequestID == reqID {
                    self.engineState = .error("連線中斷")
                    self.statusHint = "請確認 PromptKey 引擎已啟動"
                }
            }
        }
    }

    // MARK: - 回饋記錄、增量學習、版本切換與釋放記憶體

    public func recordFeedback(
        keywords: String,
        mode: PromptKeyStyleMode,
        appName: String,
        predictedText: String,
        finalText: String,
        usedScreenContext: Bool = false,
        idempotencyKey: String? = nil
    ) {
        let rawKw = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        let kw = rawKw.count > 1000 ? String(rawKw.prefix(1000)) : rawKw
        let rawFinal = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = rawFinal.count > 2500 ? String(rawFinal.prefix(2500)) : rawFinal
        guard !kw.isEmpty, !final.isEmpty else { return }

        var req = URLRequest(url: baseURL.appendingPathComponent("api/feedback"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 3.0
        var payload: [String: Any] = [
            "keywords": kw,
            "mode": mode.rawValue,
            "app_name": appName.isEmpty ? "通用" : appName,
            "predicted_text": predictedText,
            "final_text": final,
            "used_screen_context": usedScreenContext
        ]
        if let key = idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            payload["idempotency_key"] = String(key.prefix(128))
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        Task { @MainActor [weak self] in
            _ = try? await URLSession.shared.data(for: req)
            _ = await self?.fetchHealth()
        }
    }

    public func unloadModelNow() {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/unload"))
        req.httpMethod = "POST"
        req.timeoutInterval = 3.0
        Task { @MainActor [weak self] in
            _ = try? await URLSession.shared.data(for: req)
            _ = await self?.fetchHealth()
        }
    }

    public func selectAdapter(_ version: String) {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/adapter/select"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 3.0
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["version": version])
        Task { @MainActor [weak self] in
            _ = try? await URLSession.shared.data(for: req)
            _ = await self?.fetchHealth()
        }
    }

    public func triggerIncrementalTraining() {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/train"))
        req.httpMethod = "POST"
        req.timeoutInterval = 5.0
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = try? await URLSession.shared.data(for: req)
            _ = await self.fetchHealth()
            // 訓練期間每 4 秒同步進度直到結束
            for _ in 0..<120 {
                guard !self.isShuttingDown else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if let h = await self.fetchHealth(), !h.training.running {
                    break
                }
            }
        }
    }

    private func pushIdleConfig() async {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/config/idle"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 2.0
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["idle_timeout_sec": idleTimeoutMinutes * 60])
        _ = try? await URLSession.shared.data(for: req)
    }
}
