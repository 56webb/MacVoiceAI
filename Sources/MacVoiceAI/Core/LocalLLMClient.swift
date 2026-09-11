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

    public func systemPrompt(for text: String) -> String {
        switch self {
        case .polish:
            return """
            你是一個專業的繁體中文語音輸入順稿助手。請將使用者口述的語音轉錄文字進行微調：
            1. 保持原意不變，只輸出微調後的文字本體，嚴禁任何寒暄、前言或說明。
            2. 去除「嗯、啊、那個、然後、對」等口頭語贅字。
            3. 自動修正明顯的同音錯別字並補上正確的繁體中文標點符號（台灣用語）。
            4. 若內容中夾帶英文或專有名詞，保持大小寫與拼寫正確。
            口述文字：\(text)
            """
        case .business:
            return """
            你是一個專業的繁體中文商業溝通秘書。請將以下語音口述文字改寫為語氣得體、禮貌、條理清晰的商務風格：
            1. 只輸出潤飾後的正式商務文字，嚴禁任何解釋或引言。
            2. 繁體中文台灣商務用語。
            口述文字：\(text)
            """
        case .bullets:
            return """
            請將以下語音內容濃縮整理為簡明扼要的重點條列清單：
            1. 使用「• 」符號分點條列。
            2. 只輸出條列結果，不要輸出額外解釋。
            3. 繁體中文台灣用語。
            口述文字：\(text)
            """
        case .translateEN:
            return """
            Please translate the following spoken text accurately into fluent, natural English:
            Only output the translated text. Do not include any explanations or quotes.
            Text: \(text)
            """
        }
    }
}

@MainActor
public final class LocalLLMClient: ObservableObject {
    public static let shared = LocalLLMClient()

    @Published public var baseURL: String = "http://localhost:11434"
    @Published public var isLLMAvailable: Bool = false
    @Published public var availableModels: [String] = []
    @Published public var selectedModel: String = ""
    @Published public var isProcessing: Bool = false
    @Published public var lastError: String? = nil

    private init() {
        checkAvailability()
    }

    /// 探測本機 Ollama / 本地端側模型狀態並取得模型清單
    public func checkAvailability() {
        guard let url = URL(string: "\(baseURL)/api/tags") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0

        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            Task { @MainActor in
                guard let self = self else { return }
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let models = json["models"] as? [[String: Any]] {
                    let names = models.compactMap { $0["name"] as? String }
                    self.availableModels = names
                    self.isLLMAvailable = !names.isEmpty

                    if !names.isEmpty {
                        // 優先選擇名稱中包含 llama 的模型，其次 qwen，最後選第一個
                        if !names.contains(self.selectedModel) {
                            if let llama = names.first(where: { $0.lowercased().contains("llama") }) {
                                self.selectedModel = llama
                            } else if let qwen = names.first(where: { $0.lowercased().contains("qwen") }) {
                                self.selectedModel = qwen
                            } else {
                                self.selectedModel = names.first ?? ""
                            }
                        }
                    }
                    self.lastError = nil
                    print("🤖 [LocalLLMClient] 本地模型服務就緒，目前選用: \(self.selectedModel) (可用: \(names))")
                } else {
                    self.isLLMAvailable = false
                    self.lastError = error?.localizedDescription
                }
            }
        }.resume()
    }

    /// 呼叫本地模型進行文字潤飾
    public func processText(text: String, mode: AIMode) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text }
        guard isLLMAvailable, !selectedModel.isEmpty else { return text }

        guard let url = URL(string: "\(baseURL)/api/generate") else { return text }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 7.0 // 本地端側模型推理超時上限為 7 秒

        let prompt = mode.systemPrompt(for: trimmed)
        let payload: [String: Any] = [
            "model": selectedModel,
            "prompt": prompt,
            "stream": false,
            "options": [
                "temperature": 0.2,
                "top_p": 0.9
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        self.isProcessing = true
        defer { self.isProcessing = false }

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            return text
        }

        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let reply = json["response"] as? String {
            let cleaned = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return cleaned
            }
        }

        return text
    }
}
