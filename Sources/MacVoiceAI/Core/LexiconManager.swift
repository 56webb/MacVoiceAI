import Foundation

public struct LexiconRule: Identifiable, Codable, Equatable {
    public var id: UUID = UUID()
    public var pattern: String
    public var replacement: String
    public var isRegex: Bool
    public var hitsCount: Int
    public var lastUsed: Date?
    public var note: String?

    public init(id: UUID = UUID(), pattern: String, replacement: String, isRegex: Bool = false, hitsCount: Int = 0, lastUsed: Date? = nil, note: String? = nil) {
        self.id = id
        self.pattern = pattern
        self.replacement = replacement
        self.isRegex = isRegex
        self.hitsCount = hitsCount
        self.lastUsed = lastUsed
        self.note = note
    }
}

@MainActor
public final class LexiconManager: ObservableObject {
    public static let shared = LexiconManager()

    @Published public var rules: [LexiconRule] = []
    @Published public var autoSpacingChineseAndEnglish: Bool = true

    private let fileURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacVoiceAI", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("lexicon_rules.json")

        loadRules()
    }

    public func loadRules() {
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([LexiconRule].self, from: data) {
            self.rules = decoded
        } else {
            // 預設規則範例（常見繁體中文錯字與符號美化）
            self.rules = [
                LexiconRule(pattern: "在次", replacement: "再次", note: "常見錯字"),
                LexiconRule(pattern: "在見", replacement: "再見", note: "常見錯字"),
                LexiconRule(pattern: "以經", replacement: "已經", note: "常見錯字"),
                LexiconRule(pattern: "因該", replacement: "應該", note: "常見錯字"),
                LexiconRule(pattern: "點點點", replacement: "……", note: "語音標點"),
                LexiconRule(pattern: "問號", replacement: "？", note: "語音標點"),
                LexiconRule(pattern: "感嘆號", replacement: "！", note: "語音標點"),
                LexiconRule(pattern: "句號", replacement: "。", note: "語音標點"),
                LexiconRule(pattern: "逗號", replacement: "，", note: "語音標點")
            ]
            saveRules()
        }
    }

    public func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            try? data.write(to: fileURL)
        }
    }

    public func addRule(pattern: String, replacement: String, isRegex: Bool = false, note: String? = nil) {
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else { return }
        
        // 若已存在則更新
        if let index = rules.firstIndex(where: { $0.pattern == trimmedPattern }) {
            rules[index].replacement = replacement
            rules[index].isRegex = isRegex
            rules[index].note = note ?? rules[index].note
        } else {
            let newRule = LexiconRule(pattern: trimmedPattern, replacement: replacement, isRegex: isRegex, note: note)
            rules.insert(newRule, at: 0)
        }
        saveRules()
    }

    public func deleteRule(id: UUID) {
        rules.removeAll { $0.id == id }
        saveRules()
    }

    /// 套用詞庫替換與排版美化
    public func applyLexicon(to text: String) -> String {
        var processed = text
        guard !processed.isEmpty else { return processed }

        for i in 0..<rules.count {
            let rule = rules[i]
            if rule.isRegex {
                if let regex = try? NSRegularExpression(pattern: rule.pattern, options: []) {
                    let range = NSRange(processed.startIndex..., in: processed)
                    let matches = regex.numberOfMatches(in: processed, range: range)
                    if matches > 0 {
                        processed = regex.stringByReplacingMatches(in: processed, range: range, withTemplate: rule.replacement)
                        rules[i].hitsCount += matches
                        rules[i].lastUsed = Date()
                    }
                }
            } else {
                if processed.contains(rule.pattern) {
                    let count = processed.components(separatedBy: rule.pattern).count - 1
                    processed = processed.replacingOccurrences(of: rule.pattern, with: rule.replacement)
                    rules[i].hitsCount += count
                    rules[i].lastUsed = Date()
                }
            }
        }

        if autoSpacingChineseAndEnglish {
            processed = addSpacingBetweenChineseAndEnglish(processed)
        }

        saveRules()
        return processed
    }

    /// 中英混排自動補空格美化（例如 "使用Mac進行" -> "使用 Mac 進行"）
    private func addSpacingBetweenChineseAndEnglish(_ text: String) -> String {
        var result = text
        // 中文接英文/數字
        result = result.replacingOccurrences(of: "([\\p{Han}])([a-zA-Z0-9])", with: "$1 $2", options: .regularExpression)
        // 英文/數字接中文
        result = result.replacingOccurrences(of: "([a-zA-Z0-9])([\\p{Han}])", with: "$1 $2", options: .regularExpression)
        return result
    }

    /// 從使用者的修正中自動學習建立規則
    public func learnCorrection(original: String, corrected: String) {
        let orig = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let corr = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !orig.isEmpty, !corr.isEmpty, orig != corr else { return }

        // 若字數相近，直接記錄整組或提取差異
        addRule(pattern: orig, replacement: corr, note: "智慧修正學習")
    }
}
