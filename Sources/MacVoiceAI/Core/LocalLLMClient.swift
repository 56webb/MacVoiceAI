import Foundation

public enum ProcessingMode: String, CaseIterable, Identifiable, Codable {
    case raw = "直錄模式"
    case polish = "AI 潤飾"
    case command = "AI 語音指令"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .raw: return "bolt.fill"
        case .polish: return "wand.and.stars"
        case .command: return "terminal.fill"
        }
    }

    public var description: String {
        switch self {
        case .raw: return "0 延遲原生輸出 + 智慧詞庫替換"
        case .polish: return "去除贅字冗詞、智慧斷句與專業潤飾"
        case .command: return "將語音當作 Prompt 執行本機 LLM 指令"
        }
    }
}

public final class LocalLLMClient: ObservableObject {
    public static let shared = LocalLLMClient()

    @Published public var baseURL: String = "http://localhost:11434"
    @Published public var selectedModel: String = "qwen2.5:latest"
    @Published public var availableModels: [String] = ["qwen2.5:latest", "llama3.2:latest", "gemma2:latest"]
    @Published public var isLLMAvailable: Bool = false
    @Published public var isProcessing: Bool = false

    @Published public var polishSystemPrompt: String = """
    你是一位極速中文文字速記與專業潤飾專家。
    【絕對核心原則】
    1. 嚴禁輸出任何 <think> 標籤或思考過程！不要有任何開場白、結尾、解釋或引號。
    2. 一律使用「繁體中文（台灣習慣用語）」，不得輸出簡體字。
    3. 移除語音轉錄中的口語贅字（如「那個、嗯、就是說、然後、其實」），補上標準繁體中文標點符號。
    4. 僅直接輸出潤飾後的純文字。
    """

    @Published public var commandSystemPrompt: String = """
    你是一位極速執行生產力指令的 AI 助理。
    【絕對核心原則】
    1. 嚴禁輸出任何 <think> 標籤或思考過程！
    2. 直接執行指示並輸出最終答案，不要有任何「好的」、「以下是」等客套話。
    3. 一律使用「繁體中文（台灣習慣用語）」（除非指令明確要求翻譯為其他語言）。
    4. 僅直接輸出純文字結果。
    """

    private init() {
        checkAvailability()
    }

    public func checkAvailability() {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 2.0

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let models = json["models"] as? [[String: Any]] {
                    let names = models.compactMap { $0["name"] as? String }
                    if !names.isEmpty {
                        self?.availableModels = names
                        if !(self?.availableModels.contains(self?.selectedModel ?? "") ?? false) {
                            self?.selectedModel = names.first ?? ""
                        }
                    }
                    self?.isLLMAvailable = true
                } else {
                    self?.isLLMAvailable = false
                }
            }
        }.resume()
    }

    public func processText(text: String, mode: ProcessingMode) async throws -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }

        if mode == .raw || !isLLMAvailable {
            return text
        }

        let systemPrompt = (mode == .polish) ? polishSystemPrompt : commandSystemPrompt

        guard let url = URL(string: "\(baseURL)/api/generate") else {
            return text
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10.0

        // 優化生成參數：限制 token 數量以達到極速響應、低溫確定性輸出
        let payload: [String: Any] = [
            "model": selectedModel,
            "prompt": text,
            "system": systemPrompt,
            "stream": false,
            "options": [
                "temperature": 0.1,
                "num_predict": 300,
                "top_p": 0.9
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        await MainActor.run { self.isProcessing = true }
        defer {
            Task { @MainActor in self.isProcessing = false }
        }

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResp = response as? HTTPURLResponse, httpResp.statusCode == 200 else {
            return text
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rawResponse = json["response"] as? String {
            return sanitizeAndConvertToTraditional(rawResponse)
        }

        return text
    }

    /// 清理思考標籤 (<think>...</think>)、移除雜質並保證 100% 轉為繁體中文
    private func sanitizeAndConvertToTraditional(_ input: String) -> String {
        var cleanText = input

        // 1. 強制移除 <think> ... </think> 思考區塊 (針對 DeepSeek-R1 等 Reasoning 模型)
        cleanText = cleanText.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
        cleanText = cleanText.replacingOccurrences(of: "</?think>", with: "", options: .regularExpression)

        // 2. 移除前後引號與 Markdown 程式碼標記
        cleanText = cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanText.hasPrefix("```") && cleanText.hasSuffix("```") {
            let lines = cleanText.components(separatedBy: "\n")
            if lines.count >= 2 {
                cleanText = lines.dropFirst().dropLast().joined(separator: "\n")
            }
        }

        // 3. macOS 原生簡體強制轉繁體中文 (台灣習慣)
        let mutableString = NSMutableString(string: cleanText)
        CFStringTransform(mutableString, nil, "Simplified-Traditional" as CFString, false)
        cleanText = mutableString as String

        return cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
