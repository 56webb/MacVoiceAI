import AppKit
import Foundation
import Combine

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

public struct ClipboardEntry: Identifiable, Codable, Equatable {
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

@MainActor
public final class ClipboardManager: ObservableObject {
    public static let shared = ClipboardManager()

    @Published public var voiceEntries: [ClipboardEntry] = []
    @Published public var manualEntries: [ClipboardEntry] = []
    @Published public var favoriteEntries: [ClipboardEntry] = [] // ⭐ 最愛群組（數量無限）
    @Published public var isClipboardWindowVisible: Bool = false

    private var lastChangeCount: Int
    private var lastInjectedText: String = ""
    private var timer: Timer?
    private let maxEntriesPerCategory: Int = 20
    private let fileURL: URL

    private init() {
        self.lastChangeCount = NSPasteboard.general.changeCount

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("MacVoiceAI", isDirectory: true)
        self.fileURL = dir.appendingPathComponent("clipboard_history.json")

        loadHistory()
        startMonitoring()
    }

    public var allEntries: [ClipboardEntry] {
        var combined: [ClipboardEntry] = []
        var seenIDs = Set<UUID>()

        for item in favoriteEntries {
            combined.append(item)
            seenIDs.insert(item.id)
        }
        for item in voiceEntries where !seenIDs.contains(item.id) {
            combined.append(item)
            seenIDs.insert(item.id)
        }
        for item in manualEntries where !seenIDs.contains(item.id) {
            combined.append(item)
            seenIDs.insert(item.id)
        }

        return combined.sorted(by: { $0.timestamp > $1.timestamp })
    }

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

    public func pasteEntry(_ entry: ClipboardEntry) {
        lastInjectedText = entry.content
        hideClipboardWindow()
        TextInjector.shared.inject(text: entry.content)
    }

    public func deleteEntry(id: UUID) {
        voiceEntries.removeAll { $0.id == id }
        manualEntries.removeAll { $0.id == id }
        favoriteEntries.removeAll { $0.id == id }
        saveHistory()
    }

    public func clearAll() {
        voiceEntries.removeAll()
        manualEntries.removeAll()
        saveHistory()
    }

    public func clearAllNonFavorites() {
        voiceEntries.removeAll()
        manualEntries.removeAll()
        saveHistory()
    }

    public func toggleClipboardWindow() {
        isClipboardWindowVisible.toggle()
        if isClipboardWindowVisible {
            TextInjector.shared.captureTargetApp()
            ClipboardWindowController.shared.showWindow()
        } else {
            ClipboardWindowController.shared.hideWindow()
        }
    }

    public func hideClipboardWindow() {
        isClipboardWindowVisible = false
        ClipboardWindowController.shared.hideWindow()
    }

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
