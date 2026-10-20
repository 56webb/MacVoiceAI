import Foundation

/// 語音確認指令：說「OVER」代表內容正確，直接貼上（略過修改步驟）
enum OverVoiceCommand {
    /// 是否在句尾偵測到獨立的 OVER（避免 overall / overnight 誤觸）
    static func isTriggered(in text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // 句尾：可選空白／逗號 + OVER + 可選標點
        let pattern = #"(?i)(?:^|[\s，,、；;])OVER\s*[。．.!！？?]*\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        return regex.firstMatch(in: trimmed, options: [], range: range) != nil
    }

    /// 移除句尾 OVER 指令，留下要貼上的正文
    static func stripping(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: #"(?i)[\s，,、；;]*OVER\s*[。．.!！？?]*\s*$"#) else {
            return trimmed
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        let cleaned = regex.stringByReplacingMatches(in: trimmed, options: [], range: range, withTemplate: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "，,、；;"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
