import AppKit
import Foundation
import Combine
import UniformTypeIdentifiers

/// 剪貼簿項目來源類型
public enum ClipboardSourceType: String, Codable, CaseIterable {
    case voice = "語音輸入"
    case manual = "手動複製"
    case customFavorite = "自訂最愛"

    public var icon: String {
        switch self {
        case .voice: return "mic.fill"
        case .manual: return "doc.on.clipboard.fill"
        case .customFavorite: return "star.fill"
        }
    }
}

/// 剪貼簿單一條目資料模型
public struct ClipboardEntry: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID = UUID()
    public var content: String
    public var sourceType: ClipboardSourceType
    public var timestamp: Date = Date()
    public var isFavorite: Bool = false
    public var characterCount: Int { content.count }

    public init(id: UUID = UUID(), content: String, sourceType: ClipboardSourceType, timestamp: Date = Date(), isFavorite: Bool = false) {
        self.id = id
        self.content = content
        self.sourceType = sourceType
        self.timestamp = timestamp
        self.isFavorite = isFavorite
    }
}

/// 最愛匯出檔格式
private struct FavoritesFilePayload: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var favorites: [ClipboardEntry]
}

/// 智慧剪貼簿管理員（支援語音紀錄、常規複製監聽、常用最愛庫與自動持久化）
@MainActor
public final class ClipboardManager: ObservableObject {
    public static let shared = ClipboardManager()

    @Published public var voiceEntries: [ClipboardEntry] = []
    @Published public var manualEntries: [ClipboardEntry] = []
    @Published public var favoriteEntries: [ClipboardEntry] = []
    @Published public var isClipboardWindowVisible: Bool = false
    @Published public var selectedIndex: Int = 0
    /// 目前預覽中的條目（nil = 關閉預覽）
    @Published public var previewEntry: ClipboardEntry? = nil
    @Published public var importExportMessage: String? = nil

    public var onPasteCurrentSelection: (() -> Void)?
    public var onRequestMoveDown: (() -> Void)?
    public var onRequestMoveUp: (() -> Void)?
    /// 數字鍵 1–9（傳入 1...9）
    public var onPasteByNumber: ((Int) -> Void)?
    public var onRequestPreviewSelection: (() -> Void)?

    private var lastChangeCount: Int
    private var lastInjectedText: String = ""
    private var timer: Timer?
    private let maxEntriesPerCategory: Int = 20
    private let fileURL: URL

    private init() {
        self.lastChangeCount = NSPasteboard.general.changeCount

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacVoiceAI", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("clipboard_history.json")

        loadHistory()
        startMonitoring()
    }

    /// 整合所有記錄（最愛維持自訂順序置頂，其餘依時間）
    public var allEntries: [ClipboardEntry] {
        var combined: [ClipboardEntry] = []
        var seenIDs = Set<UUID>()

        for item in favoriteEntries {
            combined.append(item)
            seenIDs.insert(item.id)
        }
        let rest = (voiceEntries + manualEntries)
            .filter { !seenIDs.contains($0.id) }
            .sorted(by: { $0.timestamp > $1.timestamp })
        combined.append(contentsOf: rest)
        return combined
    }

    // MARK: - 記錄

    public func recordVoiceText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let first = voiceEntries.first, first.content == trimmed { return }

        lastInjectedText = trimmed
        let entry = ClipboardEntry(content: trimmed, sourceType: .voice)
        voiceEntries.insert(entry, at: 0)

        if voiceEntries.count > maxEntriesPerCategory {
            voiceEntries = Array(voiceEntries.prefix(maxEntriesPerCategory))
        }

        saveHistory()
    }

    public func recordManualCopy(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if trimmed == lastInjectedText { return }
        if let first = manualEntries.first, first.content == trimmed { return }

        let entry = ClipboardEntry(content: trimmed, sourceType: .manual)
        manualEntries.insert(entry, at: 0)

        if manualEntries.count > maxEntriesPerCategory {
            manualEntries = Array(manualEntries.prefix(maxEntriesPerCategory))
        }

        saveHistory()
    }

    public func addCustomFavorite(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let entry = ClipboardEntry(content: trimmed, sourceType: .customFavorite, isFavorite: true)
        favoriteEntries.insert(entry, at: 0)
        saveHistory()
    }

    public func toggleFavorite(for entry: ClipboardEntry) {
        if let index = favoriteEntries.firstIndex(where: { $0.id == entry.id || $0.content == entry.content }) {
            favoriteEntries.remove(at: index)
            updateFavoriteFlag(content: entry.content, isFavorite: false)
        } else {
            var newFav = entry
            newFav.isFavorite = true
            favoriteEntries.insert(newFav, at: 0)
            updateFavoriteFlag(content: entry.content, isFavorite: true)
        }
        saveHistory()
    }

    private func updateFavoriteFlag(content: String, isFavorite: Bool) {
        for i in 0..<voiceEntries.count where voiceEntries[i].content == content {
            voiceEntries[i].isFavorite = isFavorite
        }
        for i in 0..<manualEntries.count where manualEntries[i].content == content {
            manualEntries[i].isFavorite = isFavorite
        }
    }

    /// 拖曳排序最愛
    public func moveFavorites(from source: IndexSet, to destination: Int) {
        favoriteEntries.move(fromOffsets: source, toOffset: destination)
        saveHistory()
    }

    public func pasteEntry(_ entry: ClipboardEntry) {
        previewEntry = nil
        lastInjectedText = entry.content
        hideClipboardWindow()
        TextInjector.shared.inject(text: entry.content)
    }

    public func deleteEntry(id: UUID) {
        voiceEntries.removeAll { $0.id == id }
        manualEntries.removeAll { $0.id == id }
        favoriteEntries.removeAll { $0.id == id }
        if previewEntry?.id == id { previewEntry = nil }
        saveHistory()
    }

    public func clearAllNonFavorites() {
        voiceEntries.removeAll()
        manualEntries.removeAll()
        saveHistory()
    }

    public func showPreview(_ entry: ClipboardEntry) {
        previewEntry = entry
    }

    public func dismissPreview() {
        previewEntry = nil
    }

    // MARK: - 匯出／匯入最愛

    @discardableResult
    public func exportFavorites() -> Bool {
        guard !favoriteEntries.isEmpty else {
            importExportMessage = "目前沒有最愛可匯出"
            return false
        }

        let panel = NSSavePanel()
        panel.title = "匯出最愛"
        panel.nameFieldStringValue = "MacVoiceAI-favorites.json"
        panel.canCreateDirectories = true
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.json]
        } else {
            panel.allowedFileTypes = ["json"]
        }

        guard panel.runModal() == .OK, let url = panel.url else { return false }

        let payload = FavoritesFilePayload(favorites: favoriteEntries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        do {
            let data = try encoder.encode(payload)
            try data.write(to: url, options: .atomic)
            importExportMessage = "已匯出 \(favoriteEntries.count) 筆最愛"
            return true
        } catch {
            importExportMessage = "匯出失敗：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    public func importFavorites() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "匯入最愛"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if #available(macOS 11.0, *) {
            panel.allowedContentTypes = [.json]
        } else {
            panel.allowedFileTypes = ["json"]
        }

        guard panel.runModal() == .OK, let url = panel.url else { return false }

        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601

            let incoming: [ClipboardEntry]
            if let payload = try? decoder.decode(FavoritesFilePayload.self, from: data) {
                incoming = payload.favorites
            } else if let bare = try? decoder.decode([ClipboardEntry].self, from: data) {
                incoming = bare
            } else {
                importExportMessage = "無法解析檔案格式"
                return false
            }

            var added = 0
            let existingContents = Set(favoriteEntries.map(\.content))
            for var item in incoming {
                let trimmed = item.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, !existingContents.contains(trimmed) else { continue }
                item.id = UUID()
                item.content = trimmed
                item.isFavorite = true
                if item.sourceType != .customFavorite && item.sourceType != .voice && item.sourceType != .manual {
                    item.sourceType = .customFavorite
                }
                favoriteEntries.append(item)
                added += 1
            }

            saveHistory()
            importExportMessage = added > 0 ? "已匯入 \(added) 筆最愛（略過重複）" : "沒有新的最愛可匯入"
            return added > 0
        } catch {
            importExportMessage = "匯入失敗：\(error.localizedDescription)"
            return false
        }
    }

    // MARK: - 視窗

    public func toggleClipboardWindow() {
        isClipboardWindowVisible.toggle()
        if isClipboardWindowVisible {
            selectedIndex = 0
            previewEntry = nil
            TextInjector.shared.captureTargetApp()
            ClipboardWindowController.shared.showWindow()
        } else {
            hideClipboardWindow()
        }
    }

    public func hideClipboardWindow() {
        isClipboardWindowVisible = false
        previewEntry = nil
        ClipboardWindowController.shared.hideWindow()
        if let app = TextInjector.shared.targetApp, !app.isTerminated {
            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: .activateIgnoringOtherApps)
            }
        }
    }

    // MARK: - 監聽與持久化

    private func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPasteboard()
            }
        }
    }

    private func checkPasteboard() {
        let currentCount = NSPasteboard.general.changeCount
        if currentCount != lastChangeCount {
            lastChangeCount = currentCount
            if let string = NSPasteboard.general.string(forType: .string) {
                recordManualCopy(string)
            }
        }
    }

    private func loadHistory() {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else { return }

        struct HistoryWrapper: Codable {
            var voice: [ClipboardEntry]
            var manual: [ClipboardEntry]
            var favorites: [ClipboardEntry]?
        }

        if let decoded = try? JSONDecoder().decode(HistoryWrapper.self, from: data) {
            self.voiceEntries = Array(decoded.voice.prefix(maxEntriesPerCategory))
            self.manualEntries = Array(decoded.manual.prefix(maxEntriesPerCategory))
            self.favoriteEntries = decoded.favorites ?? []
        }
    }

    private func saveHistory() {
        struct HistoryWrapper: Codable {
            var voice: [ClipboardEntry]
            var manual: [ClipboardEntry]
            var favorites: [ClipboardEntry]
        }
        let wrapper = HistoryWrapper(voice: voiceEntries, manual: manualEntries, favorites: favoriteEntries)
        if let data = try? JSONEncoder().encode(wrapper) {
            try? data.write(to: fileURL)
        }
    }
}
