import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import Vision
import ScreenCaptureKit

// MARK: - 畫面感知上下文資料結構

/// 上下文擷取來源層級
public enum ScreenContextSource: String, Equatable, Sendable {
    case antigravityTranscript = "L0 AGY 對話"
    case accessibilitySelection = "L1 選取文字"
    case accessibilityFocused = "L1 焦點文字"
    case accessibilityWindow = "L1 視窗文字"
    case visionOCR = "L2 畫面 OCR"
    case blockedApp = "隱私保護略過"
    case permissionNeeded = "需螢幕錄製權限"
    case none = "無可用上文"

    public var hasUsableContext: Bool {
        switch self {
        case .antigravityTranscript, .accessibilitySelection, .accessibilityFocused, .accessibilityWindow, .visionOCR:
            return true
        case .blockedApp, .permissionNeeded, .none:
            return false
        }
    }

    public var shortBadge: String {
        switch self {
        case .antigravityTranscript: return "L0 AGY 純文"
        case .accessibilitySelection: return "L1 選取"
        case .accessibilityFocused: return "L1 焦點"
        case .accessibilityWindow: return "L1 視窗"
        case .visionOCR: return "L2 主欄 OCR"
        case .blockedApp: return "隱私略過"
        case .permissionNeeded: return "需螢幕錄製"
        case .none: return "無上文"
        }
    }
}

/// 單次喚醒擷取到的記憶體內暫存上文（關窗即釋放，絕不落盤或寫入學習資料庫）
public struct ScreenContextSnapshot: Equatable, Sendable {
    public let appName: String
    public let bundleID: String
    public let windowTitle: String
    public let text: String
    public let source: ScreenContextSource
    public let elapsedMs: Int
    public let maskedSecretsCount: Int
    public let capturedAt: Date

    public var hasText: Bool {
        source.hasUsableContext && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 供 UI 預覽用的單行摘要
    public var previewExcerpt: String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ⏎ ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.count <= 140 {
            return singleLine
        }
        return "…" + String(singleLine.suffix(138))
    }

    /// 供送往本地 MLX 引擎的精簡上下文 payload（附加視窗標題提高辨識度）
    public var payloadForEngine: String {
        guard hasText else { return "" }
        let title = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty && !text.contains(title) {
            return "視窗：\(String(title.prefix(60)))\n\(text)"
        }
        return text
    }
}

// MARK: - 敏感資訊遮蔽與隱私黑名單（100% 本地記憶體內脫敏）

public enum ScreenContextSanitizer {
    /// 預設不擷取的高敏感隱私軟體（密碼管理器、鑰匙圈等）
    public static let blockedBundleIDs: Set<String> = [
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.dashlane.Dashlane",
        "com.lastpass.LastPass",
        "com.apple.systempreferences",
        "com.apple.SecurityAgent"
    ]

    /// 依序套用的敏感資訊正則表（採 CJK 安全 lookaround，避免中文緊接 Email/Token 漏網）
    private static let maskRules: [(NSRegularExpression, String)] = {
        let specs: [(String, String)] = [
            // API Keys（OpenAI / Anthropic / Gemini / GitHub / Slack / AWS）
            (#"sk-(?:proj-|ant-)?[A-Za-z0-9\-_]{16,}"#, "[API_KEY]"),
            (#"AIza[0-9A-Za-z\-_]{30,}"#, "[API_KEY]"),
            (#"gh[pousr]_[A-Za-z0-9]{20,}"#, "[GH_TOKEN]"),
            (#"xox[baprs]-[A-Za-z0-9\-]{12,}"#, "[SLACK_TOKEN]"),
            (#"AKIA[0-9A-Z]{16}"#, "[AWS_KEY]"),
            // Bearer Token 與 JWT
            (#"Bearer\s+[A-Za-z0-9\-._~+/]{12,}=*"#, "Bearer [TOKEN]"),
            (#"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#, "[JWT]"),
            // 明確的密碼／金鑰指派
            (#"(?i)\b(password|passwd|pwd|api[_-]?key|secret[_-]?key|access[_-]?token|private[_-]?key)\s*[:=]\s*['\"]?[^\s'\"]{6,}['\"]?"#, "$1=[REDACTED]"),
            // Email（CJK 安全，避免中文緊接帳號時 \b 失效）
            (#"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?![A-Za-z0-9._%+-])"#, "[EMAIL]"),
            // 信用卡號（16 碼分隔）
            (#"(?<!\d)\d{4}[-\s]\d{4}[-\s]\d{4}[-\s]\d{4}(?!\d)"#, "[CARD]"),
            // 台灣手機號碼
            (#"(?<![0-9A-Za-z])09\d{2}-?\d{3}-?\d{3}(?!\d)"#, "[PHONE]"),
            // 個人家目錄路徑降敏
            (#"/Users/[^/\s]+/"#, "~/")
        ]
        return specs.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
                return nil
            }
            return (regex, replacement)
        }
    }()

    public static func isBlocked(bundleID: String, appName: String) -> Bool {
        if blockedBundleIDs.contains(bundleID) {
            return true
        }
        let lower = (bundleID + " " + appName).lowercased()
        let sensitiveKeywords = ["1password", "bitwarden", "keychain", "keepass", "lastpass", "dashlane", "密碼"]
        return sensitiveKeywords.contains { lower.contains($0) }
    }

    /// 遮蔽敏感資訊並回傳 (乾淨文字, 遮蔽筆數)
    public static func sanitize(_ raw: String) -> (text: String, maskedCount: Int) {
        var current = raw
        var totalMasked = 0

        for (regex, replacement) in maskRules {
            let ns = current as NSString
            let range = NSRange(location: 0, length: ns.length)
            let matches = regex.numberOfMatches(in: current, options: [], range: range)
            if matches > 0 {
                // 家目錄降敏不計入「機密遮蔽警告數」，避免頻繁誤報
                if replacement != "~/" {
                    totalMasked += matches
                }
                current = regex.stringByReplacingMatches(in: current, options: [], range: range, withTemplate: replacement)
            }
        }
        return (current, totalMasked)
    }

    /// 清理空白與重複噪音行，並保留最適合本地模型消化的上文窗口（支援 300～3000 字；>=700 字時採頭 25% + 尾 75% 兼顧大綱與最新結論）
    public static func trimToContextWindow(_ raw: String, maxChars: Int = 1000) -> String {
        let limit = min(max(maxChars, 300), 3000)
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // 去除連續重複行（常見於終端機進度列或 UI 重繪）
        var deduped: [String] = []
        for line in lines {
            if deduped.last != line {
                deduped.append(line)
            }
        }

        let joined = deduped.joined(separator: "\n")
        guard joined.count > limit else { return joined }

        // 當窗口 >= 700 字時，保留開頭 25% 脈絡大綱 + 尾端 75% 最新內容，避免長文只看尾巴漏掉主題
        if limit >= 700 {
            let separator = "\n…（中段略）…\n"
            let usable = max(limit - separator.count, 400)
            let headBudget = usable / 4
            let tailBudget = usable - headBudget

            var head = String(joined.prefix(headBudget))
            if let lastBreak = head.lastIndex(where: { $0 == "\n" || $0 == " " }),
               head.distance(from: lastBreak, to: head.endIndex) < 36 {
                head = String(head[..<lastBreak])
            }
            head = head.trimmingCharacters(in: .whitespacesAndNewlines)

            var tail = String(joined.suffix(tailBudget))
            if let firstBreak = tail.firstIndex(where: { $0 == "\n" || $0 == " " }),
               tail.distance(from: tail.startIndex, to: firstBreak) < 36 {
                tail = String(tail[tail.index(after: firstBreak)...])
            }
            tail = tail.trimmingCharacters(in: .whitespacesAndNewlines)

            if !head.isEmpty && !tail.isEmpty {
                return "\(head)\(separator)\(tail)"
            }
        }

        // 短窗口（< 700 字）：集中保留尾端最新上文，並對齊換行或空白邊界
        let tail = String(joined.suffix(limit))
        if let firstBreak = tail.firstIndex(where: { $0 == "\n" || $0 == " " }),
           tail.distance(from: tail.startIndex, to: firstBreak) < 36 {
            return String(tail[tail.index(after: firstBreak)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return tail.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 雙層本地畫面感知引擎（L1 AXUIElement 直讀 + L2 ScreenCaptureKit & Apple Vision OCR）

public final class ScreenContextCapturer: @unchecked Sendable {
    public static let shared = ScreenContextCapturer()

    /// 常見 Electron / Chromium 類 App：AX 焦點常只拿到空輸入框，較容易需要 L2 OCR 補齊對話／畫面
    private let electronLikeBundleHints: [String] = [
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.google.antigravity",
        "com.tinyspeck.slackmacgap",
        "com.hnc.Discord",
        "com.openai.chat",
        "com.anthropic.claudefordesktop",
        "notion.id",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.brave.Browser"
    ]

    private var hasWarmedUpVision = false

    private init() {}

    /// 啟動時在背景以極小圖片預熱 Apple Vision 模型，避免首次按 ⌥K 吃冷啟動延遲（430ms → ~160ms）
    public func warmupVisionIfNeeded() {
        guard !hasWarmedUpVision else { return }
        hasWarmedUpVision = true
        Task.detached(priority: .utility) {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: 64,
                height: 32,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let blank = ctx.makeImage() else {
                return
            }
            _ = Self.recognizeTextWithVision(cgImage: blank)
        }
    }

    /// 靜默檢查是否具備 macOS 螢幕錄製權限（絕不主動跳系統彈窗）
    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 由使用者主動點擊按鈕時呼叫：向系統登記並開啟「螢幕錄製」隱私權設定頁
    public static func requestScreenRecordingPermissionAndOpenSettings() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 非同步擷取目標前景 App 的上文：先跑 L1（5~15ms），若不足則自動降級至 L2（前景視窗截圖 + Apple Vision OCR）
    public func captureContext(
        pid: pid_t,
        appName: String,
        bundleID: String,
        maxChars: Int = 480
    ) async -> ScreenContextSnapshot {
        let started = CFAbsoluteTimeGetCurrent()

        func elapsedMs() -> Int {
            Int(((CFAbsoluteTimeGetCurrent() - started) * 1000.0).rounded())
        }

        // 0. 隱私黑名單檢查
        if ScreenContextSanitizer.isBlocked(bundleID: bundleID, appName: appName) {
            return ScreenContextSnapshot(
                appName: appName,
                bundleID: bundleID,
                windowTitle: "",
                text: "",
                source: .blockedApp,
                elapsedMs: elapsedMs(),
                maskedSecretsCount: 0,
                capturedAt: Date()
            )
        }

        // 1. L1：輔助使用樹直讀（在背景執行緒執行，不阻塞主執行緒 UI）
        let l1Result: L1AccessibilityResult = await Task.detached(priority: .userInitiated) {
            self.captureL1Accessibility(pid: pid, bundleID: bundleID, maxChars: maxChars)
        }.value

        // 若使用者有明確反白選取文字（>= 6 字），L1 直接命中，零延遲且最精準
        if l1Result.source == .accessibilitySelection && l1Result.text.count >= 6 {
            let (clean, masked) = ScreenContextSanitizer.sanitize(l1Result.text)
            let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
            return ScreenContextSnapshot(
                appName: appName,
                bundleID: bundleID,
                windowTitle: l1Result.windowTitle,
                text: trimmed,
                source: .accessibilitySelection,
                elapsedMs: elapsedMs(),
                maskedSecretsCount: masked,
                capturedAt: Date()
            )
        }

        // 1.5. L0（Antigravity 專屬防串台直讀）：嚴格隔離桌面版與 CLI 目錄，並用視窗標題／畫面指紋鎖定眼前聊天室
        let isAntigravity = bundleID.localizedCaseInsensitiveContains("antigravity")
            || appName.localizedCaseInsensitiveContains("antigravity")
        if isAntigravity {
            let l0Limit = min(max(maxChars, 300), 3000)
            let resolved = await resolveAntigravityContext(
                pid: pid,
                appName: appName,
                bundleID: bundleID,
                windowTitle: l1Result.windowTitle,
                maxChars: l0Limit
            )
            if let resolved {
                return ScreenContextSnapshot(
                    appName: appName,
                    bundleID: bundleID,
                    windowTitle: l1Result.windowTitle,
                    text: resolved.text,
                    source: resolved.source,
                    elapsedMs: elapsedMs(),
                    maskedSecretsCount: resolved.maskedCount,
                    capturedAt: Date()
                )
            }
        }

        let isElectronLike = electronLikeBundleHints.contains { bundleID.localizedCaseInsensitiveContains($0) }
        // 若是非 Electron 原生 App 且 L1 已經拿到充實的文字（>= 48 字），直接使用 L1（~10ms）
        if !isElectronLike && l1Result.source.hasUsableContext && l1Result.text.count >= 48 {
            let (clean, masked) = ScreenContextSanitizer.sanitize(l1Result.text)
            let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
            return ScreenContextSnapshot(
                appName: appName,
                bundleID: bundleID,
                windowTitle: l1Result.windowTitle,
                text: trimmed,
                source: l1Result.source,
                elapsedMs: elapsedMs(),
                maskedSecretsCount: masked,
                capturedAt: Date()
            )
        }

        // 2. L2：前景視窗截圖 + Apple Vision OCR 通用保底
        if Self.hasScreenRecordingPermission() {
            if let ocrRaw = await captureL2VisionOCR(pid: pid, bundleID: bundleID, preferredWindowTitle: l1Result.windowTitle),
               !ocrRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let (clean, masked) = ScreenContextSanitizer.sanitize(ocrRaw)
                let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
                if !trimmed.isEmpty {
                    return ScreenContextSnapshot(
                        appName: appName,
                        bundleID: bundleID,
                        windowTitle: l1Result.windowTitle,
                        text: trimmed,
                        source: .visionOCR,
                        elapsedMs: elapsedMs(),
                        maskedSecretsCount: masked,
                        capturedAt: Date()
                    )
                }
            }
        } else {
            // 若沒有螢幕錄製權限，但 L1 至少有抓到部分可用文字（>= 12 字），仍優先提供 L1 結果
            if l1Result.source.hasUsableContext && l1Result.text.count >= 12 {
                let (clean, masked) = ScreenContextSanitizer.sanitize(l1Result.text)
                let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
                return ScreenContextSnapshot(
                    appName: appName,
                    bundleID: bundleID,
                    windowTitle: l1Result.windowTitle,
                    text: trimmed,
                    source: l1Result.source,
                    elapsedMs: elapsedMs(),
                    maskedSecretsCount: masked,
                    capturedAt: Date()
                )
            }
            return ScreenContextSnapshot(
                appName: appName,
                bundleID: bundleID,
                windowTitle: l1Result.windowTitle,
                text: "",
                source: .permissionNeeded,
                elapsedMs: elapsedMs(),
                maskedSecretsCount: 0,
                capturedAt: Date()
            )
        }

        // 3. 若 L2 未抓到視窗（例如無畫面視窗），回退使用 L1 哪怕較短的結果
        if l1Result.source.hasUsableContext && !l1Result.text.isEmpty {
            let (clean, masked) = ScreenContextSanitizer.sanitize(l1Result.text)
            let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
            return ScreenContextSnapshot(
                appName: appName,
                bundleID: bundleID,
                windowTitle: l1Result.windowTitle,
                text: trimmed,
                source: l1Result.source,
                elapsedMs: elapsedMs(),
                maskedSecretsCount: masked,
                capturedAt: Date()
            )
        }

        return ScreenContextSnapshot(
            appName: appName,
            bundleID: bundleID,
            windowTitle: l1Result.windowTitle,
            text: "",
            source: .none,
            elapsedMs: elapsedMs(),
            maskedSecretsCount: 0,
            capturedAt: Date()
        )
    }

    // MARK: - L0：Antigravity (AGY) 專屬防串台對話直讀（嚴格隔離桌面版與 CLI + 視窗指紋驗證）

    public struct AntigravityTranscriptCandidate: Sendable {
        public let conversationID: String
        public let fileURL: URL
        public let modifiedAt: Date
        public let extractedText: String
        /// 用於與視窗標題／主欄畫面做指紋對齊的近期原文片段（全唯讀，不寫入任何檔案）
        public let matchCorpus: String
    }

    /// 依前景 App 嚴格隔離 AGY 產品目錄：桌面版絕不混掃 antigravity-cli/brain
    public static func antigravityBrainRoots(bundleID: String, appName: String) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let combined = "\(bundleID) \(appName)".lowercased()
        if combined.contains("ide") {
            return [
                home.appendingPathComponent(".gemini/antigravity-ide/brain", isDirectory: true),
                home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
            ]
        }
        // Antigravity 桌面版：僅唯讀掃描 ~/.gemini/antigravity/brain，徹底隔絕 antigravity-cli/brain
        return [
            home.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        ]
    }

    /// 唯讀掃描指定產品目錄下最新前 N 筆 transcript.jsonl 候選清單（絕不修改原始檔案）
    public static func collectL0AntigravityCandidates(
        roots: [URL],
        maxCandidates: Int = 5,
        maxChars: Int = 1000
    ) -> [AntigravityTranscriptCandidate] {
        let fm = FileManager.default
        var rankedFiles: [(url: URL, convID: String, mtime: Date)] = []

        for root in roots where fm.fileExists(atPath: root.path) {
            guard let convDirs = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for convDir in convDirs {
                let transcript = convDir
                    .appendingPathComponent(".system_generated/logs/transcript.jsonl")
                guard let attrs = try? fm.attributesOfItem(atPath: transcript.path),
                      let mtime = attrs[.modificationDate] as? Date else { continue }
                rankedFiles.append((url: transcript, convID: convDir.lastPathComponent, mtime: mtime))
            }
        }

        rankedFiles.sort { $0.mtime > $1.mtime }

        var results: [AntigravityTranscriptCandidate] = []
        for item in rankedFiles.prefix(maxCandidates) {
            guard let parsed = readAntigravityTranscriptTail(fileURL: item.url, maxChars: maxChars) else {
                continue
            }
            results.append(
                AntigravityTranscriptCandidate(
                    conversationID: item.convID,
                    fileURL: item.url,
                    modifiedAt: item.mtime,
                    extractedText: parsed.extracted,
                    matchCorpus: parsed.matchCorpus
                )
            )
        }
        return results
    }

    /// 供單元測試與舊呼叫相容：預設僅唯讀掃描桌面版 ~/.gemini/antigravity/brain
    public static func captureL0AntigravityTranscript(maxChars: Int = 1000) -> String? {
        let roots = antigravityBrainRoots(bundleID: "com.google.antigravity", appName: "Antigravity")
        return collectL0AntigravityCandidates(roots: roots, maxCandidates: 1, maxChars: maxChars).first?.extractedText
    }

    /// 解析單一 transcript.jsonl 尾端 128 KB（純唯讀 FileHandle），回傳清理後多輪上文與指紋比對語料
    private static func readAntigravityTranscriptTail(
        fileURL: URL,
        maxChars: Int
    ) -> (extracted: String, matchCorpus: String)? {
        let limit = min(max(maxChars, 300), 3000)
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return nil
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readLen: UInt64 = min(fileSize, 131_072)
        if fileSize > readLen {
            try? handle.seek(toOffset: fileSize - readLen)
        } else {
            try? handle.seek(toOffset: 0)
        }

        guard let tailData = try? handle.readToEnd(),
              let tailText = String(data: tailData, encoding: .utf8) else {
            return nil
        }

        var collected: [String] = []
        var corpusParts: [String] = []
        var totalChars = 0
        var hasModelReply = false
        let lines = tailText.components(separatedBy: "\n")

        for rawLine in lines.reversed() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"),
                  let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let source = obj["source"] as? String,
                  let content = obj["content"] as? String else {
                continue
            }

            if source == "MODEL", (obj["type"] as? String) == "PLANNER_RESPONSE" {
                let cleaned = stripMarkdownForContext(content)
                guard cleaned.count >= 12 else { continue }
                corpusParts.append(cleaned)
                if !hasModelReply {
                    hasModelReply = true
                    collected.append(cleaned)
                    totalChars += cleaned.count
                    if totalChars >= Int(Double(limit) * 0.85) {
                        break
                    }
                } else {
                    let tagged = "【前則 AI 回覆】\n\(cleaned)"
                    collected.append(tagged)
                    totalChars += tagged.count
                }
            } else if source == "USER", hasModelReply {
                let userClean = extractUserRequestText(content)
                guard userClean.count >= 2 else { continue }
                corpusParts.append(userClean)
                let tagged = "【你的提問】\(userClean)"
                collected.append(tagged)
                totalChars += tagged.count
            }

            if collected.count >= 6 || totalChars >= limit + 240 {
                break
            }
        }

        guard !collected.isEmpty else { return nil }
        let chronological = collected.reversed().joined(separator: "\n\n")
        let extracted = ScreenContextSanitizer.trimToContextWindow(chronological, maxChars: limit)
        let corpus = corpusParts.joined(separator: "\n")
        return (extracted, corpus)
    }

    /// 執行「產品目錄隔離 + 視窗標題／主欄畫面指紋核對」，保證多開視窗或切舊對話絕不串台
    private func resolveAntigravityContext(
        pid: pid_t,
        appName: String,
        bundleID: String,
        windowTitle: String,
        maxChars: Int
    ) async -> (text: String, source: ScreenContextSource, maskedCount: Int)? {
        let roots = Self.antigravityBrainRoots(bundleID: bundleID, appName: appName)
        let candidates: [AntigravityTranscriptCandidate] = await Task.detached(priority: .userInitiated) {
            Self.collectL0AntigravityCandidates(roots: roots, maxCandidates: 5, maxChars: maxChars)
        }.value

        // 1. 快速路徑：
        //    (A) 視窗標題含具體對話名且與最新候選吻合
        //    (B) 或桌面版目錄中只有 1 個對話在近 15 分鐘內活躍（且第 2 筆已是 2 小時前），代表非多視窗併發 → 20ms 直接走純淨 L0（免 OCR 誤字）
        let now = Date()
        let activeLast15m = candidates.filter { now.timeIntervalSince($0.modifiedAt) < 900 }
        let singleActiveDesktopChat: Bool = {
            guard activeLast15m.count == 1, let first = candidates.first else { return false }
            if candidates.count == 1 { return true }
            return now.timeIntervalSince(candidates[1].modifiedAt) > 7200 && now.timeIntervalSince(first.modifiedAt) < 900
        }()
        if let first = candidates.first,
           (activeLast15m.count == 1 && Self.windowTitleMatchesCandidate(windowTitle: windowTitle, candidate: first))
            || singleActiveDesktopChat {
            let (clean, masked) = ScreenContextSanitizer.sanitize(first.extractedText)
            let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
            if !trimmed.isEmpty {
                return (trimmed, .antigravityTranscript, masked)
            }
        }

        // 2. 畫面指紋核對路徑（多視窗併發或瀏覽舊對話時）：維持 1600px 清晰解析度避免超寬螢幕中文字糊掉
        if Self.hasScreenRecordingPermission() {
            if let ocrRaw = await captureL2VisionOCR(
                pid: pid,
                bundleID: bundleID,
                preferredWindowTitle: windowTitle,
                maxEdge: 1600.0
            ),
               !ocrRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let matched = Self.matchCandidateByScreenFingerprint(ocrText: ocrRaw, candidates: candidates) {
                    let (clean, masked) = ScreenContextSanitizer.sanitize(matched.extractedText)
                    let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
                    if !trimmed.isEmpty {
                        return (trimmed, .antigravityTranscript, masked)
                    }
                }

                // 候選皆未命中（例如你正看著幾天前的舊聊天室或程式碼分頁）→ 直接沿用此次 L2 主欄 OCR，絕不串台
                let (cleanOCR, maskedOCR) = ScreenContextSanitizer.sanitize(ocrRaw)
                let trimmedOCR = ScreenContextSanitizer.trimToContextWindow(cleanOCR, maxChars: maxChars)
                if !trimmedOCR.isEmpty {
                    return (trimmedOCR, .visionOCR, maskedOCR)
                }
            }
        }

        // 3. 無螢幕錄製權限時的保底：僅在桌面版目錄候選中，優先選視窗標題相符者，否則選最新一筆（仍 100% 隔絕 CLI）
        let fallback = candidates.first(where: { Self.windowTitleMatchesCandidate(windowTitle: windowTitle, candidate: $0) })
            ?? candidates.first
        if let chosen = fallback {
            let (clean, masked) = ScreenContextSanitizer.sanitize(chosen.extractedText)
            let trimmed = ScreenContextSanitizer.trimToContextWindow(clean, maxChars: maxChars)
            if !trimmed.isEmpty {
                return (trimmed, .antigravityTranscript, masked)
            }
        }
        return nil
    }

    /// 檢查前景視窗標題是否為具體對話名且與候選對話語料吻合
    public static func windowTitleMatchesCandidate(
        windowTitle: String,
        candidate: AntigravityTranscriptCandidate
    ) -> Bool {
        let title = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let lowerTitle = title.lowercased()
        let genericTitles: Set<String> = ["antigravity", "google antigravity", "agy"]
        if genericTitles.contains(lowerTitle) { return false }

        let corpusLower = candidate.matchCorpus.lowercased()
        let tokens = extractFingerprintTokens(from: title, minEnLen: 4, cjkGramSize: 3)
        guard !tokens.isEmpty else { return false }
        let hits = tokens.filter { corpusLower.contains($0) }.count
        return hits >= 1
    }

    /// 以主欄 OCR 文字與前 5 筆 transcript 候選做中英文 2-gram 指紋重疊比對（對單字 OCR 誤讀具備高度容錯）
    public static func matchCandidateByScreenFingerprint(
        ocrText: String,
        candidates: [AntigravityTranscriptCandidate]
    ) -> AntigravityTranscriptCandidate? {
        guard !candidates.isEmpty else { return nil }
        let ocrTokens = extractFingerprintTokens(from: ocrText, minEnLen: 3, cjkGramSize: 2)
        guard !ocrTokens.isEmpty else { return nil }

        var bestCandidate: AntigravityTranscriptCandidate?
        var bestHits = 0

        for cand in candidates {
            let corpusLower = cand.matchCorpus.lowercased()
            let hits = ocrTokens.reduce(0) { acc, tok in
                acc + (corpusLower.contains(tok) ? 1 : 0)
            }
            if hits > bestHits {
                bestHits = hits
                bestCandidate = cand
            }
        }

        // 至少命中 5 組獨立 2-gram／英文詞才認定為眼前這間聊天室
        return bestHits >= 5 ? bestCandidate : nil
    }

    /// 抽取去雜訊的中英文指紋集合（CJK n-gram + 英文技術詞）
    private static func extractFingerprintTokens(
        from text: String,
        minEnLen: Int,
        cjkGramSize: Int
    ) -> Set<String> {
        let lower = text.lowercased()
        var tokens = Set<String>()

        // 英文與數字技術識別詞
        if let enRegex = try? NSRegularExpression(pattern: "[a-z0-9_.-]{\(minEnLen),}") {
            let ns = lower as NSString
            for m in enRegex.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                let tok = ns.substring(with: m.range)
                // 排除極常見通用詞，避免誤判
                if tok != "antigravity" && tok != "http" && tok != "https" && tok != "true" && tok != "false" {
                    tokens.insert(tok)
                }
            }
        }

        // 繁體中文連續片段 n-gram
        if let cjkRegex = try? NSRegularExpression(pattern: "[\\u4e00-\\u9fff]{\(cjkGramSize),}") {
            let ns = lower as NSString
            for m in cjkRegex.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                let chunk = Array(ns.substring(with: m.range))
                if chunk.count >= cjkGramSize {
                    let step = max(1, (chunk.count - cjkGramSize) / 6 + 1)
                    var i = 0
                    while i <= chunk.count - cjkGramSize {
                        tokens.insert(String(chunk[i..<(i + cjkGramSize)]))
                        i += step
                    }
                }
            }
        }
        return tokens
    }

    /// 抽出 AGY 使用者訊息內的 <USER_REQUEST> 實際提問文字
    private static func extractUserRequestText(_ raw: String) -> String {
        if let start = raw.range(of: "<USER_REQUEST>"),
           let end = raw.range(of: "</USER_REQUEST>", range: start.upperBound..<raw.endIndex) {
            return stripMarkdownForContext(String(raw[start.upperBound..<end.lowerBound]))
        }
        // 若無標籤且混有系統上下文摘要，略過
        if raw.contains("<CONTEXT_SUMMARY>") || raw.contains("<SYSTEM_MESSAGE>") {
            return ""
        }
        return stripMarkdownForContext(raw)
    }

    /// 去除 Markdown 排版雜訊，保留乾淨的純中文與檔名／錯誤碼
    private static func stripMarkdownForContext(_ text: String) -> String {
        var s = text
        // [檔名](file://...) → 檔名
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\(file://[^)]+\)"#, with: "$1", options: .regularExpression)
        // [標題](https://...) → 標題
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\(https?://[^)]+\)"#, with: "$1", options: .regularExpression)
        // 去掉裝飾星號、標題井號與引用符號
        s = s.replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s*"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?m)^\s*>\s?"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\*\*|__|`{1,3}"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?m)^\s*---+\s*$"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - L1：macOS Accessibility (AXUIElement) 直讀

    private struct L1AccessibilityResult: Sendable {
        let windowTitle: String
        let text: String
        let source: ScreenContextSource
    }

    private func captureL1Accessibility(pid: pid_t, bundleID: String, maxChars: Int) -> L1AccessibilityResult {
        guard AXIsProcessTrusted(), pid > 0 else {
            return L1AccessibilityResult(windowTitle: "", text: "", source: .none)
        }

        let appElem = AXUIElementCreateApplication(pid)
        // 設定極短逾時（0.15s），避免目標 App 卡住時拖慢喚醒
        AXUIElementSetMessagingTimeout(appElem, 0.15)

        let focusedWindow = copyAXElement(appElem, attr: kAXFocusedWindowAttribute as CFString)
        let windowTitle = focusedWindow.flatMap { copyAXString($0, attr: kAXTitleAttribute as CFString) } ?? ""

        // 1A. 檢查目前焦點元件
        if let focusedElem = copyAXElement(appElem, attr: kAXFocusedUIElementAttribute as CFString) {
            if !isSecureTextElement(focusedElem) {
                // 優先：使用者反白選取的文字
                if let selected = copyAXString(focusedElem, attr: kAXSelectedTextAttribute as CFString)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   selected.count >= 6 {
                    return L1AccessibilityResult(
                        windowTitle: windowTitle,
                        text: String(selected.prefix(maxChars + 120)),
                        source: .accessibilitySelection
                    )
                }

                // 次優：焦點文字框／終端機／編輯器游標周邊文字
                if let value = copyAXString(focusedElem, attr: kAXValueAttribute as CFString)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   value.count >= 20 {
                    let snippet = extractAroundCursor(element: focusedElem, fullText: value, maxChars: maxChars + 120)
                    if snippet.count >= 20 {
                        return L1AccessibilityResult(
                            windowTitle: windowTitle,
                            text: snippet,
                            source: .accessibilityFocused
                        )
                    }
                }
            }
        }

        // 1B. 針對原生態彈窗／報錯面板（例如 Xcode 空間不足 Sheet、Alert 對話框）做有界快速 BFS 擷取
        if let win = focusedWindow {
            var roots: [AXUIElement] = []
            // 若視窗有展開的 Sheet（例如 Xcode 下載錯誤 Sheet），優先讀 Sheet 內容
            if let sheets = copyAXElementArray(win, attr: "AXSheets" as CFString), !sheets.isEmpty {
                roots.append(contentsOf: sheets)
            }
            roots.append(win)

            let harvested = harvestVisibleTextsBFS(roots: roots, maxNodes: 70, maxDepth: 6, timeBudgetSec: 0.03)
            if harvested.count >= 24 {
                return L1AccessibilityResult(
                    windowTitle: windowTitle,
                    text: harvested,
                    source: .accessibilityWindow
                )
            }
        }

        return L1AccessibilityResult(windowTitle: windowTitle, text: "", source: .none)
    }

    private func isSecureTextElement(_ elem: AXUIElement) -> Bool {
        let role = copyAXString(elem, attr: kAXRoleAttribute as CFString) ?? ""
        let subrole = copyAXString(elem, attr: kAXSubroleAttribute as CFString) ?? ""
        return role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    private func extractAroundCursor(element: AXUIElement, fullText: String, maxChars: Int) -> String {
        guard fullText.count > maxChars else { return fullText }

        var rangeVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeVal) == .success,
           let axVal = rangeVal,
           CFGetTypeID(axVal) == AXValueGetTypeID() {
            var cfRange = CFRange(location: 0, length: 0)
            if AXValueGetValue(axVal as! AXValue, .cfRange, &cfRange), cfRange.location >= 0 {
                let ns = fullText as NSString
                let cursor = min(cfRange.location, ns.length)
                let beforeLen = min(cursor, Int(Double(maxChars) * 0.8))
                let start = max(0, cursor - beforeLen)
                let len = min(ns.length - start, maxChars)
                return ns.substring(with: NSRange(location: start, length: len))
            }
        }
        return String(fullText.suffix(maxChars))
    }

    private func harvestVisibleTextsBFS(
        roots: [AXUIElement],
        maxNodes: Int,
        maxDepth: Int,
        timeBudgetSec: Double
    ) -> String {
        let deadline = CFAbsoluteTimeGetCurrent() + timeBudgetSec
        var queue: [(AXUIElement, Int)] = roots.map { ($0, 0) }
        var visited = 0
        var pieces: [String] = []
        var seen: Set<String> = []

        while !queue.isEmpty && visited < maxNodes && CFAbsoluteTimeGetCurrent() < deadline {
            let (node, depth) = queue.removeFirst()
            visited += 1

            if isSecureTextElement(node) { continue }
            let role = copyAXString(node, attr: kAXRoleAttribute as CFString) ?? ""

            if role == "AXStaticText" || role == "AXTextArea" || role == "AXTextField" {
                if let text = copyAXString(node, attr: kAXValueAttribute as CFString)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   text.count >= 4,
                   !seen.contains(text) {
                    seen.insert(text)
                    pieces.append(text)
                    if pieces.joined(separator: "\n").count >= 900 {
                        break
                    }
                }
            }

            if depth < maxDepth,
               let children = copyAXElementArray(node, attr: kAXChildrenAttribute as CFString) {
                for child in children.prefix(24) {
                    queue.append((child, depth + 1))
                }
            }
        }

        return pieces.joined(separator: "\n")
    }

    private func copyAXElement(_ elem: AXUIElement, attr: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(elem, attr, &value)
        guard err == .success, let v = value, CFGetTypeID(v) == AXUIElementGetTypeID() else {
            return nil
        }
        return (v as! AXUIElement)
    }

    private func copyAXElementArray(_ elem: AXUIElement, attr: CFString) -> [AXUIElement]? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(elem, attr, &value)
        guard err == .success, let arr = value as? [AXUIElement] else {
            return nil
        }
        return arr
    }

    private func copyAXString(_ elem: AXUIElement, attr: CFString) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(elem, attr, &value)
        guard err == .success, let str = value as? String else {
            return nil
        }
        return str
    }

    // MARK: - L2：前景單一視窗截圖（ScreenCaptureKit）+ Apple Vision Neural Engine OCR

    private func captureL2VisionOCR(
        pid: pid_t,
        bundleID: String,
        preferredWindowTitle: String,
        maxEdge: CGFloat = 1400.0
    ) async -> String? {
        guard #available(macOS 14.0, *) else {
            return nil
        }
        guard let cgImage = await captureTargetWindowImage(
            pid: pid,
            bundleID: bundleID,
            preferredWindowTitle: preferredWindowTitle,
            maxEdge: maxEdge
        ) else {
            return nil
        }
        return await Task.detached(priority: .userInitiated) {
            Self.recognizeTextWithVision(cgImage: cgImage)
        }.value
    }

    @available(macOS 14.0, *)
    private func captureTargetWindowImage(
        pid: pid_t,
        bundleID: String,
        preferredWindowTitle: String,
        maxEdge: CGFloat = 1400.0
    ) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let ownPID = ProcessInfo.processInfo.processIdentifier

            // 鎖定目標 App 的前景可見正常視窗（支援多程序 App，自動排除 MacVoiceAI 自身與過小工具條）
            let candidates = content.windows.filter { win in
                guard let owner = win.owningApplication else { return false }
                let matchesOwner = owner.processID == pid
                    || (!bundleID.isEmpty && owner.bundleIdentifier == bundleID)
                return matchesOwner
                    && owner.processID != ownPID
                    && win.isOnScreen
                    && win.windowLayer == 0
                    && win.frame.width >= 200
                    && win.frame.height >= 90
            }

            let targetWindow: SCWindow?
            if let top = candidates.first,
               top.frame.height < 420 && (top.title ?? "").isEmpty {
                // 最上層若是無標題的小型報錯彈窗／Sheet，優先擷取該彈窗
                targetWindow = top
            } else if !preferredWindowTitle.isEmpty,
                      let exact = candidates.first(where: { ($0.title ?? "") == preferredWindowTitle }) {
                targetWindow = exact
            } else {
                // WindowServer 回傳順序即由前到後
                targetWindow = candidates.first
            }

            guard let window = targetWindow else { return nil }

            // 單一視窗獨立擷取：即使 PromptKey 浮動視窗蓋在上方，也不會遮到目標視窗內容
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            config.showsCursor = false
            config.scalesToFit = true

            // 智慧降採樣至 maxEdge（指紋核對用 920px 壓在 ~180-300ms；一般 OCR 用 1400px 兼顧程式碼清晰度）
            let rawW = max(1.0, window.frame.width * 2.0)
            let rawH = max(1.0, window.frame.height * 2.0)
            let scale = min(1.0, maxEdge / max(rawW, rawH))
            config.width = max(320, Int((rawW * scale).rounded()))
            config.height = max(160, Int((rawH * scale).rounded()))

            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            print("⚠️ [ScreenContextCapturer] L2 視窗截圖失敗: \(error.localizedDescription)")
            return nil
        }
    }

    /// 使用 Apple 原生 Vision Framework（Neural Engine 加速）執行繁中／英文精準文字辨識，並依版面智慧過濾側欄雜訊
    public static func recognizeTextWithVision(cgImage: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.011

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            print("⚠️ [ScreenContextCapturer] Vision OCR 執行失敗: \(error.localizedDescription)")
            return nil
        }

        guard let observations = request.results, !observations.isEmpty else {
            return nil
        }

        struct OCRLine {
            let text: String
            let box: CGRect
            var midY: CGFloat { box.midY }
        }

        var items: [OCRLine] = observations.compactMap { obs in
            guard let top = obs.topCandidates(1).first else { return nil }
            let trimmed = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
            // Apple Vision .accurate 對完全正確的中英混排標題亦常給出 0.30 分級，門檻設 0.25 避免漏抓
            guard !trimmed.isEmpty, top.confidence >= 0.25 else { return nil }
            return OCRLine(text: trimmed, box: obs.boundingBox)
        }

        guard !items.isEmpty else { return nil }

        // 1. 濾除極頂端視窗標題列（y > 0.945）與底部輸入框／狀態列／模型選單（y < 0.085）
        if items.count > 6 {
            items = items.filter { !($0.midY > 0.945 && $0.text.count < 32) }
        }
        if items.count > 8 {
            items = items.filter { $0.midY >= 0.085 }
        }

        // 2. 若主內容區（x >= 0.22）已有足夠文字，自動濾除窄左側邊欄（例如對話清單／檔案樹）
        let mainPaneCount = items.filter { $0.box.minX >= 0.22 }.count
        if mainPaneCount >= 4 {
            items = items.filter { !($0.box.maxX < 0.21) }
        }

        // 3. 寬螢幕專屬保護：若中段主內容區（0.16..0.78）已有足夠文字，自動濾除最右側窄欄（例如背景工作清單／檢閱器）
        let centerPaneCount = items.filter { $0.box.minX >= 0.16 && $0.box.maxX <= 0.78 }.count
        if centerPaneCount >= 4 {
            items = items.filter { !($0.box.minX >= 0.79 && $0.box.width < 0.22) }
        }

        // 4. 依由上而下（midY 降冪）排序，同一行內僅在「水平間距 <= 0.08」時合併，避免左右兩欄文字被黏成同一行
        items.sort { a, b in
            if abs(a.midY - b.midY) > 0.014 {
                return a.midY > b.midY
            }
            return a.box.minX < b.box.minX
        }

        var mergedLines: [String] = []
        var currentRow: [OCRLine] = []

        func flushRow() {
            guard !currentRow.isEmpty else { return }
            let sortedRow = currentRow.sorted { $0.box.minX < $1.box.minX }
            var segments: [String] = []
            var currentSeg: [String] = []
            var prevMaxX: CGFloat?

            for item in sortedRow {
                if let lastMaxX = prevMaxX, (item.box.minX - lastMaxX) > 0.08 {
                    if !currentSeg.isEmpty {
                        segments.append(currentSeg.joined(separator: " "))
                        currentSeg.removeAll(keepingCapacity: true)
                    }
                }
                currentSeg.append(item.text)
                prevMaxX = max(prevMaxX ?? item.box.maxX, item.box.maxX)
            }
            if !currentSeg.isEmpty {
                segments.append(currentSeg.joined(separator: " "))
            }
            for seg in segments where !seg.isEmpty {
                mergedLines.append(seg)
            }
            currentRow.removeAll(keepingCapacity: true)
        }

        for item in items {
            if let anchor = currentRow.first, abs(anchor.midY - item.midY) <= 0.014 {
                currentRow.append(item)
            } else {
                flushRow()
                currentRow.append(item)
            }
        }
        flushRow()

        return mergedLines.joined(separator: "\n")
    }
}
