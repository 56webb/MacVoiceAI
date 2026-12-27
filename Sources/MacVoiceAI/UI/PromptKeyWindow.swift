import AppKit
import SwiftUI

// MARK: - 圖片／修圖／影片專用「＋ 視覺參數列」模型（單選互斥＋複選反點撤銷）

public struct VisualParamChip: Identifiable, Equatable, Sendable {
    public let id: String
    public let group: String
    public let label: String
    public let promptFragment: String
    public let isExclusive: Bool
}

public enum VisualParamCatalog {
    public static let groups: [(title: String, chips: [VisualParamChip])] = [
        ("比例", [
            VisualParamChip(id: "ratio_16_9", group: "比例", label: "16:9", promptFragment: "畫幅比例 16:9 橫式構圖", isExclusive: true),
            VisualParamChip(id: "ratio_9_16", group: "比例", label: "9:16", promptFragment: "畫幅比例 9:16 直式構圖", isExclusive: true),
            VisualParamChip(id: "ratio_1_1", group: "比例", label: "1:1", promptFragment: "畫幅比例 1:1 正方形構圖", isExclusive: true),
            VisualParamChip(id: "ratio_4_3", group: "比例", label: "4:3", promptFragment: "畫幅比例 4:3", isExclusive: true)
        ]),
        ("鏡頭", [
            VisualParamChip(id: "lens_35mm", group: "鏡頭", label: "35mm 底片", promptFragment: "35mm 底片攝影自然顆粒感與克制電影調色", isExclusive: false),
            VisualParamChip(id: "lens_85mm", group: "鏡頭", label: "85mm 淺景深", promptFragment: "85mm 人像鏡頭 f/2.0 淺景深主體突出", isExclusive: false),
            VisualParamChip(id: "lens_macro", group: "鏡頭", label: "微距特寫", promptFragment: "微距特寫清晰呈現真實材質細節", isExclusive: false),
            VisualParamChip(id: "lens_top", group: "鏡頭", label: "俯拍平鋪", promptFragment: "垂直俯拍平鋪構圖整齊平衡", isExclusive: false)
        ]),
        ("布光", [
            VisualParamChip(id: "light_studio", group: "布光", label: "三點棚拍柔光", promptFragment: "採用三點棚拍柔光箱布光，自然陰影不塑膠", isExclusive: false),
            VisualParamChip(id: "light_golden", group: "布光", label: "黃金時刻側光", promptFragment: "日落黃金時刻溫暖自然側光與細膩輪廓光", isExclusive: false),
            VisualParamChip(id: "light_cinema", group: "布光", label: "電影暗調光影", promptFragment: "明確單向戲劇光影與深邃電影暗調對比", isExclusive: false),
            VisualParamChip(id: "light_window", group: "布光", label: "自然窗光", promptFragment: "柔和自然窗光與真實色溫層次", isExclusive: false)
        ]),
        ("構圖", [
            VisualParamChip(id: "comp_space", group: "構圖", label: "大面積留白", promptFragment: "畫面刻意保留大面積乾淨留白給標題或文案", isExclusive: false),
            VisualParamChip(id: "comp_commercial", group: "構圖", label: "極簡商業攝影", promptFragment: "極簡高級商業攝影風格、真實材質紋理", isExclusive: false),
            VisualParamChip(id: "comp_lockface", group: "構圖", label: "鎖定五官不變", promptFragment: "嚴格保留原人物五官髮型姿勢與原圖構圖不變", isExclusive: false),
            VisualParamChip(id: "comp_clean", group: "構圖", label: "無文字浮水印", promptFragment: "畫面乾淨不要出現亂碼文字與浮水印", isExclusive: false)
        ])
    ]

    public static var allChips: [VisualParamChip] {
        groups.flatMap(\.chips)
    }
}

// MARK: - PromptKey 浮動面板控制器（Spotlight 風格，支援多螢幕、全螢幕 Space 與注音組字保護）

@MainActor
public final class PromptKeyWindowController: NSObject, ObservableObject, NSWindowDelegate {
    public static let shared = PromptKeyWindowController()

    private var panel: PromptKeyPanel?
    private var lastShownAt: Date = .distantPast
    public private(set) var isVisible: Bool = false

    /// 目前鎖定的目標前景 App（由喚醒瞬間捕獲）
    @Published public var targetAppName: String = "目標視窗"
    @Published public var keywords: String = ""
    @Published public var isEditingPrediction: Bool = false
    @Published public var editablePrediction: String = ""
    @Published public var focusRequestToken: Int = 0

    /// 單次喚醒的本地畫面感知上下文（L1 輔助使用 + L2 Vision OCR；純記憶體，關窗即釋放）
    @Published public var screenContext: ScreenContextSnapshot? = nil
    @Published public var isCapturingContext: Bool = false
    @Published public var isScreenContextActive: Bool = true
    @Published public var showContextPreview: Bool = false

    /// 跨領域專家偵測與缺漏「幽靈補完提示膠囊」（僅供畫面參考，貼上時絕不包含）
    @Published public var activeDomainCoach: DomainCoachResult? = nil
    /// 圖片／修圖／影片領域專用的「＋ 視覺參數」已選項目 ID（點一下加入、再點撤銷，同群組單選互斥）
    @Published public var selectedVisualParamIDs: [String] = []
    @Published public var isVisualParamDrawerOpen: Bool = false
    /// 關鍵字輸入區高度（可透過下方拖拉條於 38～220pt 自由調整並自動記住）
    @Published public var keywordInputHeight: CGFloat {
        didSet {
            let clamped = min(max(keywordInputHeight, 38), 220)
            if keywordInputHeight != clamped {
                keywordInputHeight = clamped
                return
            }
            UserDefaults.standard.set(Double(clamped), forKey: "promptKeyInputHeight")
        }
    }

    private var contextCaptureTask: Task<Void, Never>?
    private var capturedTargetPID: pid_t = 0
    private var capturedTargetBundleID: String = ""
    /// 記錄目前保留草稿原本對應的 App，若跨 App 喚醒則自動以新視窗重算，避免舊預測錯配
    private var draftAppName: String = ""
    /// 冪等去重狀態：避免連點「複製」或先複製再貼上時重複寫入剪貼簿歷史與回饋庫
    private var lastCopiedText: String = ""
    private var lastCopiedAt: Date = .distantPast
    private var currentDraftIdempotencyKey: String = UUID().uuidString

    private var activeScreenContextPayload: String? {
        guard isScreenContextActive, let snap = screenContext, snap.hasText else {
            return nil
        }
        return snap.payloadForEngine
    }

    private override init() {
        let savedInputH = UserDefaults.standard.double(forKey: "promptKeyInputHeight")
        self.keywordInputHeight = (38.0...220.0).contains(savedInputH) ? CGFloat(savedInputH) : 52.0
        super.init()
    }

    public func toggleWindow() {
        guard HotKeyManager.shared.isPromptKeyEnabled else { return }
        if isVisible {
            hideWindow()
        } else {
            showWindow()
        }
    }

    public func showWindow() {
        guard HotKeyManager.shared.isPromptKeyEnabled else { return }

        // 若語音 HUD 或剪貼簿開著，先收合避免重疊打架
        if AppState.shared.showFloatingHUD && !AppState.shared.speechEngine.isRecording {
            AppState.shared.cancelDictation()
        }
        if ClipboardManager.shared.isClipboardWindowVisible {
            ClipboardManager.shared.hideClipboardWindow()
        }

        // 1. 先在搶焦點之前鎖定目標前景 App
        TextInjector.shared.captureTargetApp()
        let capturedApp = TextInjector.shared.targetApp
        let captured = TextInjector.shared.targetAppName
        self.targetAppName = captured.isEmpty ? "目標視窗" : captured
        self.capturedTargetPID = capturedApp?.processIdentifier ?? 0
        self.capturedTargetBundleID = capturedApp?.bundleIdentifier ?? ""

        // 立即於背景起跑 L1（AX）+ L2（Vision OCR）畫面擷取，趁使用者打字前預先準備完畢
        self.isScreenContextActive = PromptKeyClient.shared.isScreenContextDefaultEnabled
        self.screenContext = nil
        self.showContextPreview = false
        self.contextCaptureTask?.cancel()
        if self.isScreenContextActive && self.capturedTargetPID > 0 {
            self.startScreenContextCapture(
                pid: self.capturedTargetPID,
                appName: self.targetAppName,
                bundleID: self.capturedTargetBundleID
            )
        } else {
            self.isCapturingContext = false
        }

        // 確保本地引擎在線
        PromptKeyClient.shared.startDaemonIfNeeded()

        // 2. 初始化可自由拖拉縮放面板（自動讀取上次記住的寬高，預設 680×468，範圍 540×380 ～ 1180×860）
        if panel == nil {
            let view = PromptKeyPanelView(controller: self)
            let hosting = NSHostingController(rootView: view)
            if #available(macOS 13.0, *) {
                // 避免 NSHostingController 反搶使用者手動縮放視窗的尺寸
                hosting.sizingOptions = []
            }

            let savedW = UserDefaults.standard.double(forKey: "promptKeyWindowWidth")
            let savedH = UserDefaults.standard.double(forKey: "promptKeyWindowHeight")
            let initialW = (540.0...1180.0).contains(savedW) ? savedW : 680.0
            let initialH = (380.0...860.0).contains(savedH) ? savedH : 468.0

            let p = PromptKeyPanel(
                contentRect: NSRect(x: 0, y: 0, width: initialW, height: initialH),
                styleMask: [.titled, .fullSizeContentView, .resizable],
                backing: .buffered,
                defer: false
            )
            p.contentViewController = hosting
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.standardWindowButton(.closeButton)?.isHidden = true
            p.standardWindowButton(.miniaturizeButton)?.isHidden = true
            p.standardWindowButton(.zoomButton)?.isHidden = true
            p.minSize = NSSize(width: 540, height: 380)
            p.maxSize = NSSize(width: 1180, height: 860)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .floating
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.delegate = self
            p.onEscapePressed = { [weak self] in
                self?.handleEscapeKey()
            }
            p.onCommandReturnPressed = { [weak self] in
                self?.handleCommandReturn()
            }
            p.onToggleScreenContext = { [weak self] in
                self?.toggleScreenContextForSession()
            }
            p.onApplyCoachingChipIndex = { [weak self] idx in
                self?.applyCoachingChip(at: idx)
            }
            p.onClearDraft = { [weak self] in
                self?.clearDraft()
            }
            p.onOpenSettings = { [weak self] in
                self?.hideWindow()
                SettingsWindowController.shared.open(tab: .promptKey)
            }
            self.panel = p
        }

        // 3. 定位於「目前滑鼠所在螢幕」的中上方黃金視覺區（類 Spotlight）
        let mouseLoc = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main
        if let screen = targetScreen, let panel = panel {
            let vis = screen.visibleFrame
            let w = panel.frame.width
            let h = panel.frame.height
            let x = vis.midX - w / 2
            let y = vis.minY + vis.height * 0.56 - h / 2
            panel.setFrameOrigin(NSPoint(x: x, y: max(vis.minY + 40, min(y, vis.maxY - h - 24))))
        }

        // 保留上次誤關／失焦前打到一半的草稿；若切換到不同 App 喚醒則清除舊預測並以新目標 App 自動重算
        isEditingPrediction = false
        editablePrediction = ""
        refreshDomainCoach()
        let trimmedDraft = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDraft.isEmpty {
            let switchedApp = !draftAppName.isEmpty && draftAppName != targetAppName
            if switchedApp {
                draftAppName = targetAppName
                PromptKeyClient.shared.predictedText = ""
                PromptKeyClient.shared.schedulePredict(
                    keywords: trimmedDraft,
                    appName: targetAppName,
                    screenContext: activeScreenContextPayload,
                    immediate: true
                )
            } else if PromptKeyClient.shared.predictedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                PromptKeyClient.shared.schedulePredict(
                    keywords: trimmedDraft,
                    appName: targetAppName,
                    screenContext: activeScreenContextPayload,
                    immediate: true
                )
            }
        }

        isVisible = true
        lastShownAt = Date()
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel?.makeKeyAndOrderFront(nil)
        focusRequestToken &+= 1

        // 若是從 Menu Bar 點擊喚起，選單收合時偶爾會短暫觸發 resignKey，下一拍重新確保前景焦點
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.isVisible else { return }
            self.panel?.makeKeyAndOrderFront(nil)
            self.focusRequestToken &+= 1
        }
    }

    public func hideWindow() {
        contextCaptureTask?.cancel()
        contextCaptureTask = nil
        isCapturingContext = false
        screenContext = nil
        showContextPreview = false
        activeDomainCoach = nil
        PromptKeyClient.shared.cancelPrediction()
        PromptKeyClient.shared.clearScreenContextCache()
        isVisible = false
        isEditingPrediction = false
        panel?.orderOut(nil)
    }

    // MARK: - 領域專家偵測與不貼入幽靈補完膠囊（⌘1~3）

    private func refreshDomainCoach() {
        let trimmed = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        let override = PromptKeyClient.shared.selectedDomainOverride
        if trimmed.isEmpty && (override == "auto" || override == "none") {
            activeDomainCoach = nil
            return
        }
        activeDomainCoach = ExpertDomainCoach.shared.analyze(
            keywords: trimmed,
            appName: targetAppName,
            screenContext: activeScreenContextPayload,
            maxChips: 3,
            domainOverride: override
        )
    }

    public var isVisualDomainActive: Bool {
        let override = PromptKeyClient.shared.selectedDomainOverride
        if ["image_gen", "image_edit", "video_gen"].contains(override) {
            return true
        }
        if let dom = activeDomainCoach?.domainID,
           ["image_gen", "image_edit", "video_gen"].contains(dom) {
            return true
        }
        return false
    }

    /// 組合使用者手動輸入的關鍵字＋已點選的視覺參數膠囊（送往引擎推論用，不弄髒輸入框原文）
    public func composedKeywordsForPrediction(_ raw: String? = nil) -> String {
        let base = (raw ?? keywords).trimmingCharacters(in: .whitespacesAndNewlines)
        guard isVisualDomainActive, !selectedVisualParamIDs.isEmpty else {
            return base
        }
        let fragments = selectedVisualParamIDs.compactMap { id in
            VisualParamCatalog.allChips.first(where: { $0.id == id })?.promptFragment
        }
        guard !fragments.isEmpty else { return base }
        let suffix = fragments.joined(separator: "，")
        return base.isEmpty ? suffix : "\(base)，\(suffix)"
    }

    /// 點選或反點取消「＋ 視覺參數」膠囊（比例群組自動互斥替換，其餘自由複選）
    public func toggleVisualParam(_ chip: VisualParamChip) {
        if let existingIdx = selectedVisualParamIDs.firstIndex(of: chip.id) {
            selectedVisualParamIDs.remove(at: existingIdx)
        } else {
            if chip.isExclusive {
                let sameGroupIDs = Set(VisualParamCatalog.allChips.filter { $0.group == chip.group }.map(\.id))
                selectedVisualParamIDs.removeAll { sameGroupIDs.contains($0) }
            }
            selectedVisualParamIDs.append(chip.id)
        }
        isEditingPrediction = false
        let composed = composedKeywordsForPrediction()
        if !composed.isEmpty {
            PromptKeyClient.shared.schedulePredict(
                keywords: composed,
                appName: targetAppName,
                screenContext: activeScreenContextPayload,
                immediate: true
            )
        }
    }

    public func clearVisualParams() {
        guard !selectedVisualParamIDs.isEmpty else { return }
        selectedVisualParamIDs.removeAll()
        let composed = composedKeywordsForPrediction()
        if !composed.isEmpty {
            PromptKeyClient.shared.schedulePredict(
                keywords: composed,
                appName: targetAppName,
                screenContext: activeScreenContextPayload,
                immediate: true
            )
        }
    }

    public func selectDomainOverride(_ domainID: String) {
        let client = PromptKeyClient.shared
        client.selectedDomainOverride = domainID
        refreshDomainCoach()
        let composed = composedKeywordsForPrediction()
        if !composed.isEmpty {
            isEditingPrediction = false
            client.schedulePredict(
                keywords: composed,
                appName: targetAppName,
                screenContext: activeScreenContextPayload,
                immediate: true
            )
        }
        focusRequestToken &+= 1
    }

    public func applyCoachingChip(at index: Int) {
        guard !isEditingPrediction,
              let chips = activeDomainCoach?.missingChips,
              index >= 0 && index < chips.count else {
            return
        }
        applyCoachingChip(chips[index], shortcutIndex: index + 1)
    }

    public func applyCoachingChip(_ chip: ExpertCoachingChip, shortcutIndex: Int? = nil) {
        let current = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = current.isEmpty ? chip.appendText : "\(current) \(chip.appendText)"
        keywords = updated
        draftAppName = targetAppName
        isEditingPrediction = false
        refreshDomainCoach()
        if let shortcutIndex {
            PromptKeyClient.shared.statusHint = "已套用 ⌘\(shortcutIndex)：\(chip.label)"
        }
        PromptKeyClient.shared.schedulePredict(
            keywords: updated,
            appName: targetAppName,
            screenContext: activeScreenContextPayload,
            immediate: true
        )
        focusRequestToken &+= 1
    }

    // MARK: - 畫面感知擷取與 ⌘E 即時切換

    private func startScreenContextCapture(pid: pid_t, appName: String, bundleID: String) {
        contextCaptureTask?.cancel()
        isCapturingContext = true

        let maxChars = PromptKeyClient.shared.screenContextMaxChars
        contextCaptureTask = Task { @MainActor [weak self] in
            let snapshot = await ScreenContextCapturer.shared.captureContext(
                pid: pid,
                appName: appName,
                bundleID: bundleID,
                maxChars: maxChars
            )
            guard let self, !Task.isCancelled, self.isVisible else { return }
            self.screenContext = snapshot
            self.isCapturingContext = false
            self.refreshDomainCoach()

            if self.isScreenContextActive && snapshot.hasText {
                // 預熱 MLX Session KV Cache（使用者還在打字，體感額外等待 = 0ms）
                PromptKeyClient.shared.prepareScreenContext(snapshot.payloadForEngine)

                // 若使用者手速極快已在 OCR 完成前輸入關鍵字，立即以新上文補算一次
                let trimmed = self.keywords.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !self.isEditingPrediction {
                    PromptKeyClient.shared.schedulePredict(
                        keywords: trimmed,
                        appName: self.targetAppName,
                        screenContext: snapshot.payloadForEngine,
                        immediate: true
                    )
                }
            }
        }
    }

    public func toggleScreenContextForSession() {
        // 若目前狀態為欠缺 L2 螢幕錄製權限，點擊膠囊直接引導授權
        if screenContext?.source == .permissionNeeded {
            ScreenContextCapturer.requestScreenRecordingPermissionAndOpenSettings()
            return
        }

        isScreenContextActive.toggle()
        let trimmed = keywords.trimmingCharacters(in: .whitespacesAndNewlines)

        if isScreenContextActive {
            if let snap = screenContext, snap.hasText {
                PromptKeyClient.shared.prepareScreenContext(snap.payloadForEngine)
                if !trimmed.isEmpty && !isEditingPrediction {
                    PromptKeyClient.shared.schedulePredict(
                        keywords: trimmed,
                        appName: targetAppName,
                        screenContext: snap.payloadForEngine,
                        immediate: true
                    )
                }
            } else if capturedTargetPID > 0 {
                startScreenContextCapture(
                    pid: capturedTargetPID,
                    appName: targetAppName,
                    bundleID: capturedTargetBundleID
                )
            }
        } else {
            showContextPreview = false
            PromptKeyClient.shared.clearScreenContextCache()
            if !trimmed.isEmpty && !isEditingPrediction {
                PromptKeyClient.shared.schedulePredict(
                    keywords: trimmed,
                    appName: targetAppName,
                    screenContext: nil,
                    immediate: true
                )
            }
        }
    }

    public func refreshScreenContext() {
        guard capturedTargetPID > 0 else { return }
        isScreenContextActive = true
        startScreenContextCapture(
            pid: capturedTargetPID,
            appName: targetAppName,
            bundleID: capturedTargetBundleID
        )
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel else { return }
        let clampedW = min(max(panel.frame.width, 540), 1180)
        let clampedH = min(max(panel.frame.height, 380), 860)
        UserDefaults.standard.set(Double(clampedW), forKey: "promptKeyWindowWidth")
        UserDefaults.standard.set(Double(clampedH), forKey: "promptKeyWindowHeight")
    }

    public func windowDidResignKey(_ notification: Notification) {
        // 剛開啟 350ms 內忽略 Menu Bar 關閉造成的瞬態失焦
        guard Date().timeIntervalSince(lastShownAt) > 0.35 else { return }
        if isVisible {
            hideWindow()
        }
    }

    // MARK: - 鍵盤流互動動作

    public func clearDraft() {
        keywords = ""
        draftAppName = ""
        lastCopiedText = ""
        lastCopiedAt = .distantPast
        currentDraftIdempotencyKey = UUID().uuidString
        selectedVisualParamIDs.removeAll()
        isVisualParamDrawerOpen = false
        editablePrediction = ""
        isEditingPrediction = false
        activeDomainCoach = nil
        PromptKeyClient.shared.cancelPrediction()
        PromptKeyClient.shared.predictedText = ""
        PromptKeyClient.shared.statusHint = ""
        focusRequestToken &+= 1
    }

    public func handleKeywordsChanged(_ newValue: String) {
        keywords = newValue
        draftAppName = newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : targetAppName
        currentDraftIdempotencyKey = UUID().uuidString
        isEditingPrediction = false
        refreshDomainCoach()
        PromptKeyClient.shared.schedulePredict(
            keywords: composedKeywordsForPrediction(newValue),
            appName: targetAppName,
            screenContext: activeScreenContextPayload
        )
    }

    public func handleImmediatePredict() {
        let composed = composedKeywordsForPrediction()
        guard !composed.isEmpty else { return }
        PromptKeyClient.shared.schedulePredict(
            keywords: composed,
            appName: targetAppName,
            screenContext: activeScreenContextPayload,
            immediate: true
        )
    }

    public func toggleStyleMode() {
        let client = PromptKeyClient.shared
        client.styleMode = client.styleMode.toggled
        let trimmed = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            isEditingPrediction = false
            client.schedulePredict(
                keywords: trimmed,
                appName: targetAppName,
                mode: client.styleMode,
                screenContext: activeScreenContextPayload,
                immediate: true
            )
        }
    }

    public func handleCommandReturn() {
        let client = PromptKeyClient.shared
        if isEditingPrediction {
            adoptAndPaste()
        } else {
            let current = client.predictedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !current.isEmpty else {
                handleImmediatePredict()
                return
            }
            editablePrediction = current
            isEditingPrediction = true
        }
    }

    public func handleEscapeKey() {
        if isEditingPrediction {
            isEditingPrediction = false
            focusRequestToken &+= 1
        } else {
            hideWindow()
        }
    }

    /// 按 Tab（或點貼上）：貼回原視窗、記錄剪貼簿並寫入本地回饋庫
    public func adoptAndPaste() {
        let client = PromptKeyClient.shared
        let rawPredicted = client.predictedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = isEditingPrediction
            ? editablePrediction.trimmingCharacters(in: .whitespacesAndNewlines)
            : rawPredicted
        let finalText = candidate.isEmpty ? keywords.trimmingCharacters(in: .whitespacesAndNewlines) : candidate
        guard !finalText.isEmpty else { return }

        let savedKeywords = keywords
        let savedMode = client.styleMode
        let savedApp = targetAppName

        // 1. 記錄至本地 SQLite FTS5 個人化學習庫（帶入 usedScreenContext 與 idempotencyKey，防重複入庫與污染）
        if !rawPredicted.isEmpty {
            client.recordFeedback(
                keywords: savedKeywords,
                mode: savedMode,
                appName: savedApp,
                predictedText: rawPredicted,
                finalText: finalText,
                usedScreenContext: client.lastUsedScreenContext,
                idempotencyKey: currentDraftIdempotencyKey
            )
        }

        // 2. 寫入剪貼簿歷史（若剛複製過相同內容則不重複記）、清空已送出草稿並收合視窗
        let isDuplicateClip = (finalText == lastCopiedText && Date().timeIntervalSince(lastCopiedAt) < 600)
        if !isDuplicateClip {
            ClipboardManager.shared.recordVoiceText(finalText)
        }
        clearDraft()
        hideWindow()

        // 3. 複用既有的雙軌 TextInjector 精準貼回原視窗
        TextInjector.shared.inject(text: finalText)
    }

    public func copyOnly() {
        let client = PromptKeyClient.shared
        let rawPredicted = client.predictedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalText = isEditingPrediction
            ? editablePrediction.trimmingCharacters(in: .whitespacesAndNewlines)
            : rawPredicted
        guard !finalText.isEmpty else { return }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(finalText, forType: .string)

        // 冪等去重：10 分鐘內重複點擊「複製」同一段文字，不再重複寫入剪貼簿歷史與回饋庫
        if finalText == lastCopiedText && Date().timeIntervalSince(lastCopiedAt) < 600 {
            client.statusHint = "已複製到剪貼簿（不重複記錄）"
            return
        }

        lastCopiedText = finalText
        lastCopiedAt = Date()
        ClipboardManager.shared.recordVoiceText(finalText)
        client.recordFeedback(
            keywords: keywords,
            mode: client.styleMode,
            appName: targetAppName,
            predictedText: rawPredicted,
            finalText: finalText,
            usedScreenContext: client.lastUsedScreenContext,
            idempotencyKey: currentDraftIdempotencyKey
        )
        client.statusHint = "已複製到剪貼簿"
    }
}

// MARK: - 自訂 NSPanel（處理全域 Esc 與 ⌘Return，同時尊重中文組字狀態）

private final class PromptKeyPanel: NSPanel {
    var onEscapePressed: (() -> Void)?
    var onCommandReturnPressed: (() -> Void)?
    var onToggleScreenContext: (() -> Void)?
    var onApplyCoachingChipIndex: ((Int) -> Void)?
    var onClearDraft: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var isComposingIME: Bool {
        if let tv = firstResponder as? NSTextView {
            return tv.hasMarkedText()
        }
        return false
    }

    override func cancelOperation(_ sender: Any?) {
        if !isComposingIME {
            onEscapePressed?()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isComposingIME {
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // Esc（純 Esc，非注音組字選字中）
            if event.keyCode == 53 && mods.isEmpty {
                onEscapePressed?()
                return
            }

            // ⌘ + Return（進入微調模式，或在微調模式直接確認貼出）
            if (event.keyCode == 36 || event.keyCode == 76) && mods == .command {
                onCommandReturnPressed?()
                return
            }

            // ⌘ + E（一鍵開關本次畫面感知上下文，避免無關畫面干擾）
            if event.keyCode == 14 && mods == .command {
                onToggleScreenContext?()
                return
            }

            // ⌘ + K（一鍵清空目前草稿重新開始）
            if event.keyCode == 40 && mods == .command {
                onClearDraft?()
                return
            }

            // ⌘ + ,（開啟完整設定頁面）
            if event.keyCode == 43 && mods == .command {
                onOpenSettings?()
                return
            }

            // ⌘ + 1 / 2 / 3（含主鍵盤與數字鍵盤，一鍵套用對應的專家幽靈補完提示膠囊並立即重算）
            if mods == .command {
                switch event.keyCode {
                case 18, 83:
                    onApplyCoachingChipIndex?(0)
                    return
                case 19, 84:
                    onApplyCoachingChipIndex?(1)
                    return
                case 20, 85:
                    onApplyCoachingChipIndex?(2)
                    return
                default:
                    break
                }
            }
        }
        super.sendEvent(event)
    }
}

// MARK: - 注音／倉頡組字友善的多行 AppKit NSTextView 包裝器（支援捲動、⇧↵ 換行與自由調高）

private final class PromptKeyInputTextView: NSTextView {
    var onTab: (() -> Void)?
    var onShiftTab: (() -> Void)?
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?

    override func doCommand(by commandSelector: Selector) {
        // 核心護欄：注音／倉頡組字或選字中，全部交還給 macOS 原生輸入法
        if hasMarkedText() {
            super.doCommand(by: commandSelector)
            return
        }

        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            onTab?()
            return
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            onShiftTab?()
            return
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            // Shift + Return 插入換行；純 Return 立即觸發展開預測
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                insertNewlineIgnoringFieldEditor(nil)
                return
            }
            onReturn?()
            return
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onEscape?()
            return
        }
        super.doCommand(by: commandSelector)
    }
}

private struct IMEAwareKeywordField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var focusToken: Int
    var onCommitTextChange: (String) -> Void
    var onTab: () -> Void
    var onShiftTab: () -> Void
    var onReturn: () -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let tv = PromptKeyInputTextView()
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.allowsUndo = true
        tv.font = NSFont.systemFont(ofSize: 17, weight: .medium)
        tv.textColor = NSColor(VoicePalette.silverBright)
        tv.insertionPointColor = NSColor(VoicePalette.silverBright)
        tv.textContainerInset = NSSize(width: 0, height: 4)
        tv.textContainer?.lineFragmentPadding = 2
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.delegate = context.coordinator
        tv.onTab = onTab
        tv.onShiftTab = onShiftTab
        tv.onReturn = onReturn
        tv.onEscape = onEscape
        tv.string = text

        scrollView.documentView = tv
        context.coordinator.textView = tv
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        tv.onTab = onTab
        tv.onShiftTab = onShiftTab
        tv.onReturn = onReturn
        tv.onEscape = onEscape

        // 組字期間絕不從外部覆蓋 NSTextView，避免打斷注音候選字
        if !tv.hasMarkedText() && tv.string != text {
            tv.string = text
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                tv.window?.makeFirstResponder(tv)
                let end = (tv.string as NSString).length
                tv.setSelectedRange(NSRange(location: end, length: 0))
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IMEAwareKeywordField
        weak var textView: PromptKeyInputTextView?
        var lastFocusToken: Int = -1

        init(_ parent: IMEAwareKeywordField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            // 核心護欄：注音／倉頡組字未完成前，絕不觸發防抖預測
            if tv.hasMarkedText() {
                return
            }
            let committed = tv.string
            if parent.text != committed {
                parent.text = committed
            }
            parent.onCommitTextChange(committed)
        }
    }
}

// MARK: - 毛玻璃輔助背景

private struct PromptKeyBlurBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - SwiftUI 面板視圖

private struct PromptKeyPanelView: View {
    @ObservedObject var controller: PromptKeyWindowController
    @ObservedObject var client: PromptKeyClient = .shared
    @FocusState private var isEditorFocused: Bool
    @State private var dragStartInputHeight: CGFloat? = nil
    @State private var isHoveringInputResize: Bool = false

    private var activeAdapterLabel: String {
        guard let h = client.health else { return "4B" }
        let modelTag = h.model_id.contains("4B") ? "4B" : (h.model_id.contains("3B") ? "3B" : "1.5B")
        return h.active_adapter == "base" ? modelTag : "\(modelTag)·\(h.active_adapter)"
    }

    private var hasPrediction: Bool {
        !client.predictedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            PromptKeyBlurBackground()
            VoicePalette.charcoal.opacity(0.82)

            VStack(spacing: 0) {
                headerBar
                Divider().background(VoicePalette.silver.opacity(0.14))
                keywordInputRow
                inputResizeHandle
                if controller.isVisualDomainActive {
                    visualParamBar
                }
                screenContextBar
                Divider().background(VoicePalette.silver.opacity(0.12))
                predictionBody
                if let coach = controller.activeDomainCoach,
                   !coach.missingChips.isEmpty,
                   !controller.isEditingPrediction {
                    ghostCoachingBar(coach)
                }
                Divider().background(VoicePalette.silver.opacity(0.14))
                footerBar
            }
        }
        .frame(minWidth: 540, maxWidth: .infinity, minHeight: 380, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(VoicePalette.hairline, lineWidth: 1.1)
        )
        .overlay(alignment: .bottomTrailing) {
            // 低調右下角縮放提示圖示（不擋按鈕點擊）
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundColor(VoicePalette.silverDim.opacity(0.45))
                .padding(.trailing, 5)
                .padding(.bottom, 4)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.45), radius: 28, x: 0, y: 14)
    }

    // 頂部標題列：品牌、個人權重版本、風格切換、目標 App 徽章
    private var headerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VoicePalette.metal)
                Text("PromptKey")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(VoicePalette.silverBright)
                Text(activeAdapterLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(VoicePalette.silver)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.08)))

                // 可手動切換專家模式的互動下拉膠囊（自動偵測 / 七大領域專家 / 通用模式）
                domainModePicker
            }

            Spacer()

            // 模式切換膠囊（精簡 / 詳細）
            Button {
                controller.toggleStyleMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: client.styleMode == .detailed ? "list.number" : "text.alignleft")
                        .font(.system(size: 10.5))
                    Text(client.styleMode.badgeText)
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(VoicePalette.silverBright)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                        .overlay(Capsule().stroke(VoicePalette.silver.opacity(0.22), lineWidth: 0.7))
                )
            }
            .buttonStyle(.plain)

            // 目標前景 App 徽章
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.green.opacity(0.82))
                    .frame(width: 6, height: 6)
                Text("貼入：\(controller.targetAppName)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(VoicePalette.silver)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.06)))

            // 開啟完整設定頁快捷齒輪（⌘,）
            Button {
                controller.hideWindow()
                SettingsWindowController.shared.open(tab: .promptKey)
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(VoicePalette.silverDim)
                    .padding(5)
                    .background(Circle().fill(Color.white.opacity(0.06)))
            }
            .buttonStyle(.plain)
            .help("開啟 MacVoiceAI 完整設定（⌘,）")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    // 專家模式互動下拉選單（支援自動偵測、七大專家手動鎖定、通用模式）
    private var domainModePicker: some View {
        let isManual = client.selectedDomainOverride != "auto"
        let displayLabel: String = {
            if client.selectedDomainOverride == "none" {
                return "💬 通用模式"
            }
            if isManual {
                return "📌 \(ExpertDomainCoach.shared.badge(forDomainID: client.selectedDomainOverride))"
            }
            if let coach = controller.activeDomainCoach {
                return coach.badge
            }
            return "✨ 自動專家"
        }()

        return Menu {
            Button {
                controller.selectDomainOverride("auto")
            } label: {
                HStack {
                    Text("✨ 自動偵測（推薦）")
                    if client.selectedDomainOverride == "auto" {
                        Image(systemName: "checkmark")
                    }
                }
            }

            Divider()

            ForEach(ExpertDomainCoach.shared.allDomains) { dom in
                Button {
                    controller.selectDomainOverride(dom.id)
                } label: {
                    HStack {
                        Text(dom.badge)
                        if client.selectedDomainOverride == dom.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            Divider()

            Button {
                controller.selectDomainOverride("none")
            } label: {
                HStack {
                    Text("💬 通用模式（停用領域引導）")
                    if client.selectedDomainOverride == "none" {
                        Image(systemName: "checkmark")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(displayLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.75)
            }
            .foregroundColor(isManual ? Color.orange.opacity(0.96) : Color.yellow.opacity(0.92))
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(
                Capsule()
                    .fill(isManual ? Color.orange.opacity(0.16) : Color.yellow.opacity(0.11))
                    .overlay(
                        Capsule().stroke(
                            isManual ? Color.orange.opacity(0.45) : Color.yellow.opacity(0.28),
                            lineWidth: 0.7
                        )
                    )
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("點擊手動切換專家模式（自動偵測／七大領域／通用模式）")
    }

    // 圖片／修圖／影片專用「＋ 視覺參數列」（單選互斥＋複選反點撤銷，不干擾其他領域）
    private var visualParamBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        controller.isVisualParamDrawerOpen.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.isVisualParamDrawerOpen ? "minus.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 11))
                        Text(
                            controller.selectedVisualParamIDs.isEmpty
                                ? "＋ 視覺參數（比例／鏡頭／布光／構圖）"
                                : "視覺參數 · 已選 \(controller.selectedVisualParamIDs.count) 項"
                        )
                        .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(controller.selectedVisualParamIDs.isEmpty ? VoicePalette.silver : Color.green.opacity(0.92))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(controller.selectedVisualParamIDs.isEmpty ? Color.white.opacity(0.06) : Color.green.opacity(0.14))
                            .overlay(
                                Capsule().stroke(
                                    controller.selectedVisualParamIDs.isEmpty ? VoicePalette.silver.opacity(0.2) : Color.green.opacity(0.38),
                                    lineWidth: 0.7
                                )
                            )
                    )
                }
                .buttonStyle(.plain)

                // 已選項目快速預覽膠囊（點一下即可移除）
                if !controller.selectedVisualParamIDs.isEmpty && !controller.isVisualParamDrawerOpen {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(controller.selectedVisualParamIDs, id: \.self) { id in
                                if let chip = VisualParamCatalog.allChips.first(where: { $0.id == id }) {
                                    Button {
                                        controller.toggleVisualParam(chip)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(chip.label)
                                                .font(.system(size: 10.5, weight: .medium))
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .bold))
                                        }
                                        .foregroundColor(Color.green.opacity(0.92))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(Color.green.opacity(0.12)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                Spacer()

                if !controller.selectedVisualParamIDs.isEmpty {
                    Button {
                        controller.clearVisualParams()
                    } label: {
                        Text("清除")
                            .font(.system(size: 10.5))
                            .foregroundColor(VoicePalette.silverDim)
                    }
                    .buttonStyle(.plain)
                }
            }

            if controller.isVisualParamDrawerOpen {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(VisualParamCatalog.groups, id: \.title) { group in
                        HStack(spacing: 6) {
                            Text(group.title)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(VoicePalette.silverDim)
                                .frame(width: 26, alignment: .leading)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(group.chips) { chip in
                                        let selected = controller.selectedVisualParamIDs.contains(chip.id)
                                        Button {
                                            controller.toggleVisualParam(chip)
                                        } label: {
                                            HStack(spacing: 3) {
                                                Image(systemName: selected ? "checkmark" : "plus")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                Text(chip.label)
                                                    .font(.system(size: 10.5, weight: .medium))
                                            }
                                            .foregroundColor(selected ? Color.black : VoicePalette.silverBright)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3.5)
                                            .background(
                                                Capsule()
                                                    .fill(selected ? Color.green.opacity(0.85) : Color.white.opacity(0.07))
                                                    .overlay(
                                                        Capsule().stroke(
                                                            selected ? Color.green : VoicePalette.silver.opacity(0.2),
                                                            lineWidth: 0.7
                                                        )
                                                    )
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(VoicePalette.silver.opacity(0.16), lineWidth: 0.7)
                        )
                )
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.02))
    }

    // 關鍵字多行輸入列（支援中文輸入法組字偵測、誤關保留草稿、× 一鍵清空與可拖拉調高）
    private var keywordInputRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(VoicePalette.silverDim)
                .padding(.top, 6)

            ZStack(alignment: .topLeading) {
                if controller.keywords.isEmpty {
                    Text("輸入關鍵字（例：mac變頓 查原因；或針對上文直接回 O X / 1好 2不要）…")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundColor(VoicePalette.silverDim.opacity(0.62))
                        .padding(.top, 4)
                        .padding(.leading, 3)
                        .allowsHitTesting(false)
                }

                IMEAwareKeywordField(
                    text: $controller.keywords,
                    placeholder: "",
                    focusToken: controller.focusRequestToken,
                    onCommitTextChange: { newText in
                        controller.handleKeywordsChanged(newText)
                    },
                    onTab: {
                        controller.adoptAndPaste()
                    },
                    onShiftTab: {
                        controller.toggleStyleMode()
                    },
                    onReturn: {
                        controller.handleImmediatePredict()
                    },
                    onEscape: {
                        controller.handleEscapeKey()
                    }
                )
            }
            .frame(height: controller.keywordInputHeight)

            VStack(spacing: 6) {
                if !controller.keywords.isEmpty {
                    Button {
                        controller.clearDraft()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(VoicePalette.silverDim.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("清空目前草稿（⌘K）")
                    .padding(.top, 5)
                }

                if client.engineState == .generating || client.engineState == .loadingModel || client.engineState == .starting {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.78)
                        .padding(.top, controller.keywords.isEmpty ? 6 : 0)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(Color.white.opacity(0.03))
    }

    // 輸入區底部拖拉調高握把（拖動可於 38～220pt 自由調整並記住高度）
    private var inputResizeHandle: some View {
        ZStack {
            Rectangle()
                .fill(Color.white.opacity(isHoveringInputResize ? 0.08 : 0.02))
            Capsule()
                .fill(VoicePalette.silver.opacity(isHoveringInputResize ? 0.55 : 0.22))
                .frame(width: 40, height: 3)
        }
        .frame(height: 8)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering && !isHoveringInputResize {
                isHoveringInputResize = true
                NSCursor.resizeUpDown.push()
            } else if !hovering && isHoveringInputResize {
                isHoveringInputResize = false
                NSCursor.pop()
            }
        }
        .onDisappear {
            if isHoveringInputResize {
                isHoveringInputResize = false
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartInputHeight == nil {
                        dragStartInputHeight = controller.keywordInputHeight
                    }
                    let base = dragStartInputHeight ?? controller.keywordInputHeight
                    let next = min(max(base + value.translation.height, 38), 220)
                    controller.keywordInputHeight = next
                }
                .onEnded { _ in
                    dragStartInputHeight = nil
                }
        )
        .help("上下拖拉調整關鍵字輸入區高度（自動記住）")
    }

    // 畫面感知狀態膠囊列（顯示 L1/L2 來源、⌘E 一鍵開關、即時預覽與螢幕錄製授權引導）
    private var screenContextBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    controller.toggleScreenContextForSession()
                } label: {
                    HStack(spacing: 5) {
                        if controller.isCapturingContext {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.7)
                            Text("正在擷取前景上文（\(controller.targetAppName)）…")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(VoicePalette.silver)
                        } else if let snap = controller.screenContext {
                            switch snap.source {
                            case .permissionNeeded:
                                Image(systemName: "lock.shield")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Color.orange.opacity(0.92))
                                Text("開啟 L2 畫面 OCR 需授權「螢幕錄製」（點此設定）")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color.orange.opacity(0.95))
                            case .blockedApp:
                                Image(systemName: "hand.raised.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(VoicePalette.silverDim)
                                Text("隱私保護 App（已自動略過畫面擷取）")
                                    .font(.system(size: 11))
                                    .foregroundColor(VoicePalette.silverDim)
                            case .none:
                                Image(systemName: "eye.slash")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(VoicePalette.silverDim)
                                Text("未偵測到前景上文（純關鍵字模式）")
                                    .font(.system(size: 11))
                                    .foregroundColor(VoicePalette.silverDim)
                            default:
                                Image(systemName: controller.isScreenContextActive ? "eye.fill" : "eye.slash")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(controller.isScreenContextActive ? Color.cyan.opacity(0.92) : VoicePalette.silverDim)
                                if controller.isScreenContextActive {
                                    Text("參考畫面 · \(snap.source.shortBadge) · \(snap.text.count)字 · \(snap.elapsedMs)ms")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(VoicePalette.silverBright)
                                } else {
                                    Text("已暫停參考畫面（按 ⌘E 重新開啟）")
                                        .font(.system(size: 11))
                                        .foregroundColor(VoicePalette.silverDim)
                                }
                            }
                        } else if !controller.isScreenContextActive {
                            Image(systemName: "eye.slash")
                                .font(.system(size: 10.5))
                                .foregroundColor(VoicePalette.silverDim)
                            Text("參考畫面：關（按 ⌘E 開啟 L1/L2 擷取）")
                                .font(.system(size: 11))
                                .foregroundColor(VoicePalette.silverDim)
                        } else {
                            Image(systemName: "eye")
                                .font(.system(size: 10.5))
                                .foregroundColor(VoicePalette.silverDim)
                            Text("畫面感知待命中")
                                .font(.system(size: 11))
                                .foregroundColor(VoicePalette.silverDim)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(contextPillBackground)
                            .overlay(Capsule().stroke(contextPillBorder, lineWidth: 0.7))
                    )
                }
                .buttonStyle(.plain)

                if let snap = controller.screenContext, snap.maskedSecretsCount > 0, controller.isScreenContextActive {
                    Text("已遮蔽 \(snap.maskedSecretsCount) 筆機密")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color.green.opacity(0.88))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.12)))
                }

                Spacer()

                if let snap = controller.screenContext, snap.hasText, controller.isScreenContextActive {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            controller.showContextPreview.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: controller.showContextPreview ? "chevron.up" : "text.magnifyingglass")
                                .font(.system(size: 10))
                            Text(controller.showContextPreview ? "收合" : "預覽上文")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundColor(VoicePalette.silver)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)

                    Button {
                        controller.refreshScreenContext()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5))
                            .foregroundColor(VoicePalette.silverDim)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .help("重新擷取前景視窗上文")
                }
            }

            if controller.showContextPreview, let snap = controller.screenContext, snap.hasText {
                VStack(alignment: .leading, spacing: 6) {
                    // 300～3000 字即時滑桿控制列（放開後立即重抓並預熱 KV Cache）
                    HStack(spacing: 8) {
                        Text("上文上限：\(client.screenContextMaxChars) 字")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.cyan.opacity(0.92))
                            .frame(width: 112, alignment: .leading)

                        Slider(
                            value: Binding(
                                get: { Double(client.screenContextMaxChars) },
                                set: { client.screenContextMaxChars = Int(($0 / 100.0).rounded()) * 100 }
                            ),
                            in: 300...3000,
                            step: 100,
                            onEditingChanged: { editing in
                                if !editing {
                                    controller.refreshScreenContext()
                                }
                            }
                        )
                        .controlSize(.mini)
                        .tint(Color.cyan.opacity(0.85))

                        Text(contextSpeedLabel(for: client.screenContextMaxChars))
                            .font(.system(size: 10))
                            .foregroundColor(VoicePalette.silverDim)
                            .frame(width: 58, alignment: .trailing)
                    }

                    // 可捲動完整預覽（確認模型實際讀到的每一行上文）
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(snap.text)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(VoicePalette.silver.opacity(0.9))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 92)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.32))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.cyan.opacity(0.24), lineWidth: 0.7)
                        )
                )
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.02))
    }

    private func contextSpeedLabel(for chars: Int) -> String {
        if chars <= 600 { return "極速預熱" }
        if chars <= 1400 { return "平衡推薦" }
        return "長文脈絡"
    }

    private var contextPillBackground: Color {
        if controller.screenContext?.source == .permissionNeeded {
            return Color.orange.opacity(0.14)
        }
        if controller.isScreenContextActive && controller.screenContext?.hasText == true {
            return Color.cyan.opacity(0.13)
        }
        return Color.white.opacity(0.06)
    }

    private var contextPillBorder: Color {
        if controller.screenContext?.source == .permissionNeeded {
            return Color.orange.opacity(0.42)
        }
        if controller.isScreenContextActive && controller.screenContext?.hasText == true {
            return Color.cyan.opacity(0.36)
        }
        return VoicePalette.silver.opacity(0.16)
    }

    // 預測預覽區／微調編輯區
    private var predictionBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(controller.isEditingPrediction ? "微調編輯模式（修改後按 ⌘↵ 貼上並學習）" : "即時展開預測")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(controller.isEditingPrediction ? Color.orange.opacity(0.92) : VoicePalette.silverDim)
                Spacer()
                if !client.statusHint.isEmpty {
                    Text(client.statusHint)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(VoicePalette.silverDim)
                }
            }

            if controller.isEditingPrediction {
                TextEditor(text: $controller.editablePrediction)
                    .focused($isEditorFocused)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundColor(VoicePalette.silverBright)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.orange.opacity(0.45), lineWidth: 1)
                            )
                    )
                    .onAppear {
                        DispatchQueue.main.async {
                            isEditorFocused = true
                        }
                    }
            } else if hasPrediction {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(client.predictedText)
                        .font(.system(size: 15.5, weight: .regular))
                        .lineSpacing(5)
                        .foregroundColor(VoicePalette.silverBright)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(VoicePalette.silver.opacity(0.14), lineWidth: 0.8)
                        )
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("停頓 0.25 秒即刻串流展開你的個人風格提示詞")
                        .font(.system(size: 13.5))
                        .foregroundColor(VoicePalette.silverDim)
                    HStack(spacing: 8) {
                        quickSampleChip("mac變頓 查原因 別動設定")
                        quickSampleChip("按鈕放大 手機順暢 問我問題")
                        quickSampleChip("改寫文案 去浮誇 台灣口氣")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func quickSampleChip(_ sample: String) -> some View {
        Button {
            controller.keywords = sample
            controller.handleKeywordsChanged(sample)
        } label: {
            Text(sample)
                .font(.system(size: 11))
                .foregroundColor(VoicePalette.silver)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                        .overlay(Capsule().stroke(VoicePalette.silver.opacity(0.16), lineWidth: 0.7))
                )
        }
        .buttonStyle(.plain)
    }

    // 專家幽靈補完提示列（僅供畫面建議，按 Tab／貼上絕不貼入；點擊或按 ⌘1~3 才補進關鍵字重算）
    private func ghostCoachingBar(_ coach: DomainCoachResult) -> some View {
        HStack(spacing: 7) {
            HStack(spacing: 4) {
                Image(systemName: "lightbulb.min")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color.yellow.opacity(0.85))
                Text("補上更準（貼上不含）：")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(VoicePalette.silverDim)
            }
            .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(coach.missingChips.enumerated()), id: \.element.id) { idx, chip in
                        Button {
                            controller.applyCoachingChip(chip)
                        } label: {
                            HStack(spacing: 4) {
                                Text("⌘\(idx + 1)")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Color.yellow.opacity(0.88))
                                Text("+\(chip.label)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(VoicePalette.silverBright)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color.yellow.opacity(0.08))
                                    .overlay(Capsule().stroke(Color.yellow.opacity(0.26), lineWidth: 0.7))
                            )
                        }
                        .buttonStyle(.plain)
                        .help("點擊或按 ⌘\(idx + 1) 加入「\(chip.appendText)」（未點擊時按 Tab 貼上絕不會包含此提示）")
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.025))
    }

    // 底部快捷鍵提示與動作按鈕（保護右側複製／貼上按鈕絕不因拉窄視窗而折行）
    private var footerBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    keyHint("Tab", "貼上")
                    keyHint("⇧Tab", "精簡／詳細")
                    keyHint("⌘E", "畫面")
                    keyHint("⌘↵", controller.isEditingPrediction ? "完成貼上" : "微調")
                    keyHint("⌘K", "清空")
                    keyHint("Esc", "關閉")
                }
            }

            Button {
                controller.copyOnly()
            } label: {
                Text("複製")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(VoicePalette.silver)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(!hasPrediction)

            Button {
                controller.adoptAndPaste()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 11))
                    Text("貼上")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundColor(.black)
                .fixedSize()
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(VoicePalette.silverBright))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(!hasPrediction && controller.keywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func keyHint(_ key: String, _ desc: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(VoicePalette.silverBright)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.12)))
            Text(desc)
                .font(.system(size: 11))
                .foregroundColor(VoicePalette.silverDim)
        }
    }
}
