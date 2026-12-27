import SwiftUI
import AppKit
import ApplicationServices

// MARK: - MacVoiceAI × PromptKey 完整設定視窗控制器

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "一般與情境"
    case promptKey = "PromptKey 提示詞"
    case voiceAI = "VoiceAI 聽寫"
    case modelLearning = "本機模型與學習"
    case permissions = "系統權限與關於"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .promptKey: return "sparkles"
        case .voiceAI: return "mic.fill"
        case .modelLearning: return "brain.head.profile"
        case .permissions: return "checkmark.shield.fill"
        }
    }
}

@MainActor
public final class SettingsWindowController: NSObject, ObservableObject, NSWindowDelegate {
    public static let shared = SettingsWindowController()

    @Published public var selectedTab: SettingsTab = .general
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    public func open(tab: SettingsTab? = nil) {
        if let tab {
            selectedTab = tab
        }

        if window == nil {
            let rootView = SettingsRootView(controller: self)
            let hosting = NSHostingController(rootView: rootView)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "MacVoiceAI × PromptKey 設定"
            win.titlebarAppearsTransparent = true
            win.isOpaque = false
            win.backgroundColor = NSColor(VoicePalette.charcoal)
            win.appearance = NSAppearance(named: .darkAqua)
            win.minSize = NSSize(width: 700, height: 500)
            win.maxSize = NSSize(width: 1080, height: 820)
            win.contentViewController = hosting
            win.delegate = self
            win.isReleasedWhenClosed = false
            win.center()
            self.window = win
        }

        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        window?.makeKeyAndOrderFront(nil)
    }

    public func resetPromptKeyWindowGeometry() {
        UserDefaults.standard.removeObject(forKey: "promptKeyWindowWidth")
        UserDefaults.standard.removeObject(forKey: "promptKeyWindowHeight")
        UserDefaults.standard.removeObject(forKey: "promptKeyInputHeight")
        PromptKeyWindowController.shared.keywordInputHeight = 52.0
    }
}

// MARK: - 設定主介面（側邊欄＋分頁內容）

private struct SettingsRootView: View {
    @ObservedObject var controller: SettingsWindowController
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared
    @ObservedObject var hotKeyManager: HotKeyManager = .shared
    @ObservedObject var localLLM: LocalLLMClient = .shared
    @ObservedObject var promptKey: PromptKeyClient = .shared

    @State private var permissionRefreshTick: Int = 0
    @State private var resetToast: String = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().background(VoicePalette.silver.opacity(0.14))
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    switch controller.selectedTab {
                    case .general:
                        generalTab
                    case .promptKey:
                        promptKeyTab
                    case .voiceAI:
                        voiceAITab
                    case .modelLearning:
                        modelLearningTab
                    case .permissions:
                        permissionsTab
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.black.opacity(0.22))
        }
        .frame(minWidth: 700, minHeight: 500)
        .background(VoicePalette.charcoal)
    }

    // MARK: - 左側分頁導覽列

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(VoicePalette.metal)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacVoiceAI")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(VoicePalette.silverBright)
                    Text("PromptKey v2.1")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(VoicePalette.silverDim)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 26)
            .padding(.bottom, 14)

            ForEach(SettingsTab.allCases) { tab in
                let active = controller.selectedTab == tab
                Button {
                    controller.selectedTab = tab
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 18)
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                        Spacer()
                    }
                    .foregroundColor(active ? VoicePalette.silverBright : VoicePalette.silver)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? Color.white.opacity(0.11) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            // 底部快速狀態摘要
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(promptKey.health?.model_loaded == true ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(promptKey.health?.model_loaded == true ? "本地 4B 就緒" : "引擎待命／休眠")
                        .font(.system(size: 10.5))
                        .foregroundColor(VoicePalette.silverDim)
                }
                if let h = promptKey.health, h.model_loaded {
                    Text("GPU RAM：約 \(Int(h.gpu_memory_mb.rounded())) MB")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(VoicePalette.silverDim.opacity(0.85))
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 8)
        .frame(width: 196)
        .background(Color.white.opacity(0.03))
    }

    // MARK: - 分頁 1：一般與情境模式

    private var generalTab: some View {
        Group {
            sectionHeader("情境模式快速切換", subtitle: "依目前環境一鍵切換語音聽寫與靜音提示詞模組")

            HStack(spacing: 10) {
                modePresetCard(
                    icon: "building.2.fill",
                    title: "辦公室靜音",
                    desc: "僅開 PromptKey\n不佔麥克風",
                    active: !hotKeyManager.isVoiceEnabled && hotKeyManager.isPromptKeyEnabled
                ) {
                    appState.applyOfficeMode()
                }
                modePresetCard(
                    icon: "house.fill",
                    title: "完整雙開",
                    desc: "VoiceAI + PromptKey\n全功能常駐",
                    active: hotKeyManager.isVoiceEnabled && hotKeyManager.isPromptKeyEnabled
                ) {
                    appState.applyDualMode()
                }
                modePresetCard(
                    icon: "mic.fill",
                    title: "純語音模式",
                    desc: "僅開 VoiceAI\n釋放 MLX RAM",
                    active: hotKeyManager.isVoiceEnabled && !hotKeyManager.isPromptKeyEnabled
                ) {
                    hotKeyManager.isVoiceEnabled = true
                    hotKeyManager.isPromptKeyEnabled = false
                }
            }

            settingsCard(title: "獨立模組開關") {
                Toggle("啟用 PromptKey 速寫提示詞（\(hotKeyManager.promptKeyHotkeyDescription)）", isOn: $hotKeyManager.isPromptKeyEnabled)
                Divider().background(Color.white.opacity(0.08))
                Toggle("啟用 VoiceAI 語音聽寫（\(hotKeyManager.hotkeyDescription)）", isOn: $hotKeyManager.isVoiceEnabled)
            }

            settingsCard(title: "全域快捷鍵一覽") {
                keyRow("PromptKey 速寫提示詞", hotKeyManager.promptKeyHotkeyDescription)
                Divider().background(Color.white.opacity(0.08))
                keyRow("VoiceAI 語音聽寫", hotKeyManager.hotkeyDescription)
                Divider().background(Color.white.opacity(0.08))
                keyRow("智慧剪貼簿", hotKeyManager.clipboardHotkeyDescription)

                if hotKeyManager.hasHotKeyConflict {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("偵測到 VoiceAI 與 PromptKey 快捷鍵衝突，請至各自頁籤修改。")
                            .font(.system(size: 11.5))
                            .foregroundColor(.orange)
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: - 分頁 2：PromptKey 提示詞

    private var promptKeyTab: some View {
        Group {
            sectionHeader("PromptKey 速寫提示詞設定", subtitle: "控制浮動視窗快捷鍵、展開風格、專家領域與畫面感知字數上限")

            settingsCard(title: "基本與快捷鍵") {
                HStack {
                    Text("喚醒快捷鍵")
                    Spacer()
                    Picker("", selection: $hotKeyManager.selectedPromptKeyHotKey) {
                        ForEach(PresetPromptKeyHotKey.allCases) { hk in
                            Text(hk.rawValue).tag(hk)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                Divider().background(Color.white.opacity(0.08))

                HStack {
                    Text("預設展開風格")
                    Spacer()
                    Picker("", selection: $promptKey.styleMode) {
                        ForEach(PromptKeyStyleMode.allCases) { mode in
                            Text(mode.badgeText).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                Divider().background(Color.white.opacity(0.08))

                HStack {
                    Text("專家領域模式")
                    Spacer()
                    Picker("", selection: $promptKey.selectedDomainOverride) {
                        Text("✨ 自動偵測（推薦）").tag("auto")
                        ForEach(ExpertDomainCoach.shared.allDomains) { dom in
                            Text(dom.badge).tag(dom.id)
                        }
                        Text("💬 通用模式（停用引導）").tag("none")
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
            }

            settingsCard(title: "畫面感知上文（L0 AGY 純文 / L1 選取 / L2 主欄 OCR）") {
                Toggle("喚醒時自動擷取前景畫面作為參考上文（100% 本機記憶體、關窗即清空）", isOn: $promptKey.isScreenContextDefaultEnabled)

                Divider().background(Color.white.opacity(0.08))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("上文字數上限")
                        Spacer()
                        Text("\(promptKey.screenContextMaxChars) 字")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.cyan.opacity(0.92))
                    }
                    Slider(
                        value: Binding(
                            get: { Double(promptKey.screenContextMaxChars) },
                            set: { promptKey.screenContextMaxChars = Int(($0 / 100.0).rounded()) * 100 }
                        ),
                        in: 300...3000,
                        step: 100
                    )
                    .tint(Color.cyan)
                    Text("建議 1,000 字（平衡速度與多輪脈絡）；調至 3,000 字可看更長對話，首字預熱約 0.7 秒。")
                        .font(.system(size: 11))
                        .foregroundColor(VoicePalette.silverDim)
                }
            }

            settingsCard(title: "浮動視窗尺寸與測試") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("還原浮動視窗與輸入框預設尺寸")
                        Text("若拖拉得過寬或過高，可一鍵恢復 680×468 黃金比例")
                            .font(.system(size: 11))
                            .foregroundColor(VoicePalette.silverDim)
                    }
                    Spacer()
                    Button("還原預設") {
                        controller.resetPromptKeyWindowGeometry()
                        resetToast = "已還原預設視窗尺寸，下次喚醒生效"
                    }
                    Button("立即喚醒測試") {
                        PromptKeyWindowController.shared.showWindow()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if !resetToast.isEmpty {
                    Text(resetToast)
                        .font(.system(size: 11))
                        .foregroundColor(.green)
                }
            }
        }
    }

    // MARK: - 分頁 3：VoiceAI 聽寫

    private var voiceAITab: some View {
        Group {
            sectionHeader("VoiceAI 語音聽寫設定", subtitle: "設定辨識語言、聽寫觸發手勢、快捷鍵與本機 AI 語音潤飾")

            settingsCard(title: "聽寫控制") {
                HStack {
                    Text("語音快捷鍵")
                    Spacer()
                    Picker("", selection: $hotKeyManager.selectedVoiceHotKey) {
                        ForEach(PresetVoiceHotKey.allCases) { hk in
                            Text(hk.rawValue).tag(hk)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                Divider().background(Color.white.opacity(0.08))

                HStack {
                    Text("辨識語言")
                    Spacer()
                    Picker("", selection: $speechEngine.selectedLanguage) {
                        ForEach(RecognitionLanguage.allCases) { lang in
                            Text("\(lang.flag) \(lang.rawValue)").tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                Divider().background(Color.white.opacity(0.08))

                HStack {
                    Text("觸發模式")
                    Spacer()
                    Picker("", selection: $hotKeyManager.triggerMode) {
                        ForEach(TriggerMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }
            }

            settingsCard(title: "本機 AI 語音潤飾") {
                Toggle("啟用本機 AI 語音潤飾（聽寫後自動整理標點與語句）", isOn: $appState.isAIEnabled)

                if appState.isAIEnabled {
                    Divider().background(Color.white.opacity(0.08))
                    HStack {
                        Text("推論引擎")
                        Spacer()
                        Picker("", selection: $localLLM.selectedEngine) {
                            ForEach(VoiceLLMEngine.allCases) { engine in
                                Text(engine.rawValue).tag(engine)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    Divider().background(Color.white.opacity(0.08))
                    HStack {
                        Text("潤飾風格")
                        Spacer()
                        Picker("", selection: $appState.aiMode) {
                            ForEach(AIMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    if localLLM.selectedEngine == .ollama && !localLLM.availableModels.isEmpty {
                        Divider().background(Color.white.opacity(0.08))
                        HStack {
                            Text("選用 Ollama 模型")
                            Spacer()
                            Picker("", selection: $localLLM.selectedModel) {
                                ForEach(localLLM.availableModels, id: \.self) { m in
                                    Text(m).tag(m)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 240)
                        }
                    }

                    Divider().background(Color.white.opacity(0.08))
                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(localLLM.isLLMAvailable ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(localLLM.statusSummary)
                                .font(.system(size: 12))
                                .foregroundColor(VoicePalette.silver)
                        }
                        Spacer()
                        Button("重新偵測") {
                            localLLM.checkAvailability()
                        }
                    }
                }
            }
        }
    }

    // MARK: - 分頁 4：本機模型與學習

    private var modelLearningTab: some View {
        Group {
            sectionHeader("本地 MLX 引擎與個人化學習", subtitle: "監控 Apple Silicon 記憶體佔用、休眠策略與 LoRA 個人權重版本")

            settingsCard(title: "本地引擎即時狀態") {
                if let h = promptKey.health {
                    keyRow("推論模型", h.model_id)
                    Divider().background(Color.white.opacity(0.08))
                    keyRow("運行狀態", h.model_loaded ? "🟢 已載入 GPU 記憶體（約 \(Int(h.gpu_memory_mb.rounded())) MB）" : "💤 休眠中（0 MB · 喚醒自動載入）")
                    Divider().background(Color.white.opacity(0.08))
                    keyRow("作用中權重", h.active_adapter)

                    Divider().background(Color.white.opacity(0.08))
                    HStack(spacing: 10) {
                        Button("釋放記憶體（休眠）") {
                            promptKey.unloadModelNow()
                        }
                        .disabled(!h.model_loaded)

                        Button("重新啟動引擎") {
                            promptKey.startDaemonIfNeeded()
                        }
                        Spacer()
                    }
                } else {
                    HStack {
                        Text("本地 MLX 引擎目前未連線（\(promptKey.engineState.label)）")
                            .foregroundColor(VoicePalette.silverDim)
                        Spacer()
                        Button("啟動本地引擎") {
                            promptKey.startDaemonIfNeeded()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            settingsCard(title: "電源與記憶體治理") {
                HStack {
                    Text("閒置自動卸載 RAM")
                    Spacer()
                    Picker("", selection: $promptKey.idleTimeoutMinutes) {
                        ForEach([5, 15, 30, 60], id: \.self) { mins in
                            Text("\(mins) 分鐘").tag(mins)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                Text("閒置超過設定時間將自動卸載本地模型，GPU RAM 歸零 0 MB，下次按 \(hotKeyManager.promptKeyHotkeyDescription) 會在 2 秒內重新喚醒。")
                    .font(.system(size: 11))
                    .foregroundColor(VoicePalette.silverDim)
            }

            if let h = promptKey.health {
                settingsCard(title: "個人化回饋庫與 LoRA 增量學習") {
                    HStack(spacing: 14) {
                        statPill("累積回饋", "\(h.feedback_total) 筆")
                        statPill("待學習新樣本", "\(h.feedback_untrained) 筆")
                        statPill("手動微調高權重", "\(h.feedback_edited) 筆")
                    }

                    Divider().background(Color.white.opacity(0.08))

                    HStack {
                        Text("切換個人化權重版本")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { h.active_adapter },
                            set: { promptKey.selectAdapter($0) }
                        )) {
                            ForEach(h.available_adapters, id: \.self) { ver in
                                Text(ver == "base" ? "base（原始 4B 模型）" : "\(ver)（個人化 LoRA）").tag(ver)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }

                    Divider().background(Color.white.opacity(0.08))

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.training.running ? "正在背景執行 LoRA 增量學習…" : "手動觸發增量學習")
                            if let res = h.training.last_result {
                                Text("上次結果：\(res)")
                                    .font(.system(size: 11))
                                    .foregroundColor(.green)
                            } else if let err = h.training.last_error {
                                Text("上次錯誤：\(err.prefix(80))")
                                    .font(.system(size: 11))
                                    .foregroundColor(.orange)
                            }
                        }
                        Spacer()
                        Button(h.training.running ? "訓練進行中…" : "立即執行增量學習") {
                            promptKey.triggerIncrementalTraining()
                        }
                        .disabled(h.training.running)
                    }
                }
            }
        }
    }

    // MARK: - 分頁 5：系統權限與關於

    private var permissionsTab: some View {
        let _ = permissionRefreshTick
        let axOK = AXIsProcessTrusted()
        let scrOK = ScreenContextCapturer.hasScreenRecordingPermission()
        let micOK = speechEngine.permissionAuthorized

        return Group {
            sectionHeader("系統權限檢查與隱私說明", subtitle: "確認 macOS 系統權限狀態，確保快捷鍵、自動貼上與畫面感知順暢運作")

            settingsCard(title: "macOS 系統權限") {
                permissionRow(
                    title: "輔助使用（Accessibility）",
                    desc: "用於按 Tab 自動貼回原視窗、偵測前景 App 與 L1 選取文字直讀",
                    granted: axOK
                ) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }

                Divider().background(Color.white.opacity(0.08))

                permissionRow(
                    title: "螢幕錄製（Screen Recording）",
                    desc: "用於 L2 主欄 Vision OCR 與多視窗防串台指紋核對（純本機記憶體處理）",
                    granted: scrOK
                ) {
                    ScreenContextCapturer.requestScreenRecordingPermissionAndOpenSettings()
                }

                Divider().background(Color.white.opacity(0.08))

                permissionRow(
                    title: "麥克風與語音辨識",
                    desc: "用於 VoiceAI 即時語音聽寫功能（僅開 PromptKey 時不需啟用）",
                    granted: micOK
                ) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                }

                Divider().background(Color.white.opacity(0.08))

                HStack {
                    Spacer()
                    Button("重新整理權限狀態") {
                        permissionRefreshTick &+= 1
                    }
                }
            }

            settingsCard(title: "關於 MacVoiceAI × PromptKey") {
                keyRow("版本", "v2.1（全面穩定升級＋冪等防護）")
                Divider().background(Color.white.opacity(0.08))
                keyRow("隱私架構", "100% 本機推論與記憶體內脫敏，不連外網、不留存畫面")
                Divider().background(Color.white.opacity(0.08))
                keyRow("引擎目錄", promptKey.resolveEngineDirectory()?.path ?? "~/Library/Application Support/MacVoiceAI/PromptKeyEngine")
            }
        }
    }

    // MARK: - 共用元件

    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(VoicePalette.silverBright)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundColor(VoicePalette.silverDim)
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(VoicePalette.silver)
            content()
                .font(.system(size: 12.5))
                .foregroundColor(VoicePalette.silverBright)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                )
        )
    }

    private func modePresetCard(icon: String, title: String, desc: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(active ? Color.cyan : VoicePalette.silver)
                    Spacer()
                    if active {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(Color.cyan)
                    }
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(VoicePalette.silverBright)
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundColor(VoicePalette.silverDim)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(active ? Color.cyan.opacity(0.12) : Color.white.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(active ? Color.cyan.opacity(0.45) : Color.white.opacity(0.10), lineWidth: 0.9)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func keyRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundColor(VoicePalette.silver)
            Spacer()
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(VoicePalette.silverBright)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func statPill(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(VoicePalette.silverDim)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundColor(VoicePalette.silverBright)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))
    }

    private func permissionRow(title: String, desc: String, granted: Bool, onOpen: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundColor(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundColor(VoicePalette.silverDim)
            }
            Spacer()
            Button(granted ? "已授權" : "前往開啟") {
                onOpen()
            }
            .buttonStyle(.bordered)
        }
    }
}
