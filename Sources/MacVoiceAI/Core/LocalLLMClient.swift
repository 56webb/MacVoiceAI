import Foundation
import Combine

public enum AIMode: String, CaseIterable, Identifiable, Codable {
    case polish = "智慧順稿（去贅字/修正標點）"
    case business = "商務專業（正式得體信件風格）"
    case bullets = "條列要點（濃縮為重點清單）"
    case translateEN = "翻譯為英文 (Translate to EN)"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .polish: return "wand.and.stars"
        case .business: return "briefcase.fill"
        case .bullets: return "list.bullet"
        case .translateEN: return "character.bubble.fill"
        }
    }

    public var shortName: String {
        switch self {
        case .polish: return "智慧潤飾"
        case .business: return "商務風格"
        case .bullets: return "重點條列"
        case .translateEN: return "英翻"
        }
    }

    /// 系統角色指令（放 system，與使用者原文分離，降低模型把原文當可刪內容）
    public var systemInstruction: String {
        switch self {
        case .polish:
            return """
            你是繁體中文（台灣）語音輸入的「輕量順稿」助手。
            任務：只做最小必要修正，完整保留所有資訊後輸出正文。

            硬性規則：
            1. 禁止刪減任何實質內容：人名、公司名、專有名詞、英文、數字、日期、金額、網址、路徑、程式碼、條列項目皆須保留。
            2. 只可刪除口頭贅字（嗯、啊、呃、那個、就是、然後、對、這樣子）與明顯重複口誤；不得為了「精簡」而改寫或摘要。
            3. 可修正明顯同音錯字、補上標點與斷句；語氣與用詞盡量貼近原文。
            4. 輸出必須是單一最終正文：不要前言、不要解釋、不要 Markdown、不要包引號。
            5. 若無法確定如何修改，原樣輸出使用者文字。
            """
        case .business:
            return """
            你是繁體中文（台灣）商務書信潤飾助手。
            將口述內容改寫為禮貌、清楚的商務語氣，但必須保留全部事實資訊（人名、數字、日期、條件、專有名詞）。
            禁止自行捏造原文未提及的日期、時間、人名或數字。只輸出潤飾後正文，不要解釋或標題。禁止刪減關鍵資訊。
            """
        case .bullets:
            return """
            你是繁體中文重點整理助手。
            將內容整理為「• 」開頭的條列，每一條保留關鍵資訊（數字、名稱、日期不得省略）。
            只輸出條列本身，不要前言或結語。
            """
        case .translateEN:
            return """
            You are a precise translator. Translate the user's Traditional Chinese (or mixed) speech transcript into fluent English.
            Preserve all proper nouns, numbers, dates, and technical terms. Output only the translation, no quotes or explanations.
            """
        }
    }

    public func userMessage(for text: String) -> String {
        switch self {
        case .polish:
            return "請順稿（完整保留資訊，只去贅字與錯字）：\n\(text)"
        case .business:
            return "請改寫為商務語氣（保留全部事實）：\n\(text)"
        case .bullets:
            return "請整理為重點條列（勿漏數字與名稱）：\n\(text)"
        case .translateEN:
            return "Translate:\n\(text)"
        }
    }
}

public enum VoiceLLMEngine: String, CaseIterable, Identifiable, Codable {
    case mlxBuiltIn = "內建 MLX 4B（免裝 Ollama）"
    case ollama = "Ollama（自訂本地模型）"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .mlxBuiltIn: return "內建 MLX 4B"
        case .ollama: return "Ollama"
        }
    }
}

@MainActor
public final class LocalLLMClient: ObservableObject {
    public static let shared = LocalLLMClient()

    private let engineStorageKey = "MacVoiceAI.voiceLLMEngine"

    @Published public var selectedEngine: VoiceLLMEngine {
        didSet {
            UserDefaults.standard.set(selectedEngine.rawValue, forKey: engineStorageKey)
            checkAvailability()
        }
    }
    @Published public var mlxBaseURL: String = "http://127.0.0.1:18421"
    @Published public var mlxModelName: String = "Qwen3-4B (MLX)"
    @Published public var baseURL: String = "http://localhost:11434"
    @Published public var isLLMAvailable: Bool = false
    @Published public var availableModels: [String] = []
    @Published public var selectedModel: String = ""
    @Published public var isProcessing: Bool = false
    @Published public var lastError: String? = nil

    public var statusSummary: String {
        switch selectedEngine {
        case .mlxBuiltIn:
            return isLLMAvailable ? "內建 MLX 4B 已就緒（免裝 Ollama）" : "內建 MLX 引擎尚未啟動"
        case .ollama:
            return isLLMAvailable ? "Ollama 已連線" : "未偵測到 Ollama 服務"
        }
    }

    private init() {
        if let saved = UserDefaults.standard.string(forKey: engineStorageKey),
           let parsed = VoiceLLMEngine(rawValue: saved) {
            self.selectedEngine = parsed
        } else {
            self.selectedEngine = .mlxBuiltIn
        }
        checkAvailability()
    }

    /// 探測本機語音潤飾引擎（內建 MLX 4B 或 Ollama）狀態
    public func checkAvailability() {
        switch selectedEngine {
        case .mlxBuiltIn:
            checkMLXAvailability()
        case .ollama:
            checkOllamaAvailability()
        }
    }

    private func checkMLXAvailability() {
        guard let url = URL(string: "\(mlxBaseURL)/api/health") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            Task { @MainActor in
                guard let self = self, self.selectedEngine == .mlxBuiltIn else { return }
                if let http = response as? HTTPURLResponse, http.statusCode == 200,
                   let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    self.isLLMAvailable = true
                    if let modelId = json["model_id"] as? String, !modelId.isEmpty {
                        self.mlxModelName = modelId.components(separatedBy: "/").last ?? modelId
                    }
                    self.lastError = nil
                    print("🤖 [LocalLLMClient] 內建 MLX 4B 潤飾引擎就緒: \(self.mlxModelName)")
                } else {
                    self.isLLMAvailable = false
                    self.lastError = error?.localizedDescription
                }
            }
        }.resume()
    }

    private func checkOllamaAvailability() {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            Task { @MainActor in
                guard let self = self, self.selectedEngine == .ollama else { return }
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let models = json["models"] as? [[String: Any]] {
                    let names = models.compactMap { $0["name"] as? String }
                    self.availableModels = names
                    self.isLLMAvailable = !names.isEmpty

                    if !names.isEmpty {
                        // 中文順稿優先 Qwen，其次 Llama
                        if !names.contains(self.selectedModel) {
                            if let qwen = names.first(where: { $0.lowercased().contains("qwen") }) {
                                self.selectedModel = qwen
                            } else if let llama = names.first(where: { $0.lowercased().contains("llama") }) {
                                self.selectedModel = llama
                            } else {
                                self.selectedModel = names.first ?? ""
                            }
                        }
                    }
                    self.lastError = nil
                    print("🤖 [LocalLLMClient] Ollama 模型服務就緒，目前選用: \(self.selectedModel) (可用: \(names))")
                } else {
                    self.isLLMAvailable = false
                    self.lastError = error?.localizedDescription
                }
            }
        }.resume()
    }

    /// 呼叫本地模型進行文字潤飾（含防缺字防護）
    public func processText(text: String, mode: AIMode) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }

        switch selectedEngine {
        case .mlxBuiltIn:
            // 即使啟動初期尚未完成健康檢查，仍嘗試直連本機 MLX daemon
            if let mlxResult = try? await requestMLXPolish(text: trimmed, mode: mode) {
                self.isLLMAvailable = true
                return sanitizeAndGuard(original: trimmed, result: mlxResult, mode: mode)
            }
            return text

        case .ollama:
            guard isLLMAvailable, !selectedModel.isEmpty else { return text }

            // 優先 chat API（system/user 分離，較不易吃掉原文）
            if let chatResult = try? await requestChat(text: trimmed, mode: mode) {
                let safe = sanitizeAndGuard(original: trimmed, result: chatResult, mode: mode)
                if safe != trimmed || mode == .translateEN || mode == .bullets || mode == .business {
                    return safe
                }
                // polish 若判定不安全會回傳原文；直接採用
                return safe
            }

            // 備援 generate API
            if let genResult = try? await requestGenerate(text: trimmed, mode: mode) {
                return sanitizeAndGuard(original: trimmed, result: genResult, mode: mode)
            }

            return text
        }
    }

    // MARK: - API

    private func requestMLXPolish(text: String, mode: AIMode) async throws -> String {
        guard let url = URL(string: "\(mlxBaseURL)/api/polish") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 45.0

        let payload: [String: Any] = [
            "system": mode.systemInstruction,
            "user": mode.userMessage(for: text),
            "max_tokens": min(2048, max(512, text.count * 3)),
            "temperature": 0.1,
            "normalize_tw": mode != .translateEN
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        isProcessing = true
        defer { isProcessing = false }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["text"] as? String else {
            throw URLError(.cannotParseResponse)
        }

        return content
    }

    private func requestChat(text: String, mode: AIMode) async throws -> String {
        guard let url = URL(string: "\(baseURL)/api/chat") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 45.0

        let payload: [String: Any] = [
            "model": selectedModel,
            "stream": false,
            "messages": [
                ["role": "system", "content": mode.systemInstruction],
                ["role": "user", "content": mode.userMessage(for: text)]
            ],
            "options": [
                "temperature": 0.1,
                "top_p": 0.85,
                "repeat_penalty": 1.1,
                "num_predict": max(512, text.count * 3)
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        isProcessing = true
        defer { isProcessing = false }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw URLError(.cannotParseResponse)
        }

        return content
    }

    private func requestGenerate(text: String, mode: AIMode) async throws -> String {
        guard let url = URL(string: "\(baseURL)/api/generate") else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 45.0

        let prompt = """
        \(mode.systemInstruction)

        \(mode.userMessage(for: text))
        """

        let payload: [String: Any] = [
            "model": selectedModel,
            "prompt": prompt,
            "stream": false,
            "options": [
                "temperature": 0.1,
                "top_p": 0.85,
                "repeat_penalty": 1.1,
                "num_predict": max(512, text.count * 3)
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        isProcessing = true
        defer { isProcessing = false }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reply = json["response"] as? String else {
            throw URLError(.cannotParseResponse)
        }

        return reply
    }

    // MARK: - 防缺字／清整

    /// 清掉模型常見包裝，並在「疑似刪太多字」時回退原文
    private func sanitizeAndGuard(original: String, result: String, mode: AIMode) -> String {
        var cleaned = stripModelWrappers(result)
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            print("⚠️ [LocalLLM] 輸出为空，回退原文")
            return original
        }

        // 翻譯允許長度差異較大；條列通常會變短但仍應保留關鍵資訊
        switch mode {
        case .translateEN:
            return cleaned

        case .bullets:
            // 條列過短才回退（少於原文 25%）
            if cleaned.count < max(8, original.count / 4) {
                print("⚠️ [LocalLLM] 條列結果過短 (\(cleaned.count)/\(original.count))，回退原文")
                return original
            }
            return cleaned

        case .business, .polish:
            // 順稿／商務：若少於原文 70% 字元，高度可疑為缺字 → 回退
            let ratio = Double(cleaned.count) / Double(max(original.count, 1))
            if ratio < 0.70 {
                print("⚠️ [LocalLLM] 潤飾疑似缺字 (比例 \(String(format: "%.0f%%", ratio * 100))，\(cleaned.count)/\(original.count))，回退原文")
                return original
            }
            // 數字保留檢查：原文出現的數字序列，結果也應大致保留
            if !preservesNumericTokens(original: original, result: cleaned) {
                print("⚠️ [LocalLLM] 潤飾遺失數字資訊，回退原文")
                return original
            }
            return cleaned
        }
    }

    private func stripModelWrappers(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // 去掉 ``` 程式碼塊
        if s.hasPrefix("```") {
            s = s.replacingOccurrences(of: "```[a-zA-Z]*\\n?", with: "", options: .regularExpression)
            s = s.replacingOccurrences(of: "```", with: "")
        }

        // 去掉成對引號／中文引號整段包裹
        let quotePairs: [(Character, Character)] = [
            ("\"", "\""), ("“", "”"), ("「", "」"), ("『", "』"), ("'", "'")
        ]
        for (left, right) in quotePairs {
            if s.count >= 2, s.first == left, s.last == right {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 去掉常見前言句
        let prefixes = [
            "以下是潤飾後的文字：",
            "潤飾後：",
            "順稿結果：",
            "改寫如下：",
            "Here is the polished text:",
            "Translation:"
        ]
        for p in prefixes {
            if s.hasPrefix(p) {
                s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        return s
    }

    /// 檢查原文中的數字 token 是否大多仍出現在結果中
    private func preservesNumericTokens(original: String, result: String) -> Bool {
        let pattern = try? NSRegularExpression(pattern: #"\d+(?:[.,:/\-]\d+)*"#)
        guard let pattern else { return true }

        let range = NSRange(original.startIndex..., in: original)
        let matches = pattern.matches(in: original, range: range)
        guard !matches.isEmpty else { return true }

        var missing = 0
        for match in matches {
            guard let r = Range(match.range, in: original) else { continue }
            let token = String(original[r])
            // 過短數字（單位數）略過，避免誤判
            if token.count <= 1 { continue }
            if !result.contains(token) {
                missing += 1
            }
        }

        // 允許偶爾漏 1 個格式化差異；漏太多就判定失敗
        return missing <= 1
    }
}
