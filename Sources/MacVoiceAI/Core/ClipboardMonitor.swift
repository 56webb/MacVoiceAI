import AppKit
import Foundation
import Combine

public enum ClipboardSourceType: String, Codable, CaseIterable {
    case voice = "語音輸入"
    case manual = "手動複製"

    public var icon: String {
        switch self {
        case .voice: return "mic.fill"
        case .manual: return "doc.on.clipboard.fill"
        }
    }
}

public struct ClipboardEntry: Identifiable, Codable, Equatable {
    public var id: UUID = UUID()
    public var content: String
    public var sourceType: ClipboardSourceType
    public var timestamp: Date = Date()
    public var characterCount: Int { content.count }

    public init(id: UUID = UUID(), content: String, sourceType: ClipboardSourceType, timestamp: Date = Date()) {
        self.id = id
        self.content = content
        self.sourceType = sourceType
        self.timestamp = timestamp
    }
}

@MainActor
public final class ClipboardManager: ObservableObject {
    public static let shared = ClipboardManager()

    @Published public var voiceEntries: [ClipboardEntry] = []
    @Published public var manualEntries: [ClipboardEntry] = []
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
        (voiceEntries + manualEntries).sorted(by: { $0.timestamp > $1.timestamp })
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

    public func pasteEntry(_ entry: ClipboardEntry) {
        lastInjectedText = entry.content
        hideClipboardWindow()
        TextInjector.shared.inject(text: entry.content)
    }

    public func deleteEntry(id: UUID) {
        voiceEntries.removeAll { $0.id == id }
        manualEntries.removeAll { $0.id == id }
        saveHistory()
    }

    public func clearAll() {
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
        }

        if let decoded = try? JSONDecoder().decode(HistoryWrapper.self, from: data) {
            self.voiceEntries = Array(decoded.voice.prefix(maxEntriesPerCategory))
            self.manualEntries = Array(decoded.manual.prefix(maxEntriesPerCategory))
        }
    }

    private func saveHistory() {
        struct HistoryWrapper: Codable {
            var voice: [ClipboardEntry]
            var manual: [ClipboardEntry]
        }
        let wrapper = HistoryWrapper(voice: voiceEntries, manual: manualEntries)
        if let data = try? JSONEncoder().encode(wrapper) {
            try? data.write(to: fileURL)
        }
    }
}
