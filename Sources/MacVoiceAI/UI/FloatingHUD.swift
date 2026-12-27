import SwiftUI
import AppKit

// MARK: - 懸浮面板（審閱時可成為 Key 以便改字；聆聽時不搶焦點）
private final class FloatingHUDPanel: NSPanel {
    var allowsKey: Bool = false

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        AppState.shared.cancelDictation()
    }
}

// MARK: - 懸浮控制器
@MainActor
public final class FloatingHUDController: NSObject {
    public static let shared = FloatingHUDController()

    private var panel: FloatingHUDPanel?
    private var escGlobalMonitor: Any?
    private var escLocalMonitor: Any?

    private override init() {
        super.init()
    }

    public func showHUD() {
        if panel == nil {
            let contentView = FloatingHUDView()
            let hostingController = NSHostingController(rootView: contentView)

            let p = FloatingHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 340),
                styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )

            p.contentViewController = hostingController
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .floating
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.allowsKey = false

            self.panel = p
        }

        if let screen = NSScreen.main {
            let screenRect = screen.visibleFrame
            let x = screenRect.midX - 360
            let y = screenRect.minY + 100
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        if AppState.shared.isReviewing {
            setReviewMode(true)
        } else {
            panel?.allowsKey = false
            panel?.orderFrontRegardless()
        }
        startEscMonitor()
    }

    public func hideHUD() {
        stopEscMonitor()
        panel?.allowsKey = false
        panel?.orderOut(nil)
    }

    /// 審閱模式：取得鍵盤焦點以便 TextEditor 改字；離開時交回不搶焦點
    public func setReviewMode(_ enabled: Bool) {
        guard let panel else { return }
        panel.allowsKey = enabled

        if enabled {
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
            panel.makeKeyAndOrderFront(nil)
        } else if AppState.shared.showFloatingHUD {
            panel.orderFrontRegardless()
        }
    }

    private func startEscMonitor() {
        stopEscMonitor()

        let handleEsc: (NSEvent) -> Void = { event in
            guard event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
                return
            }
            Task { @MainActor in
                guard AppState.shared.showFloatingHUD else { return }
                AppState.shared.cancelDictation()
            }
        }

        escGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            handleEsc(event)
        }

        escLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53,
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
               AppState.shared.showFloatingHUD {
                AppState.shared.cancelDictation()
                return nil
            }
            return event
        }
    }

    private func stopEscMonitor() {
        if let escGlobalMonitor {
            NSEvent.removeMonitor(escGlobalMonitor)
            self.escGlobalMonitor = nil
        }
        if let escLocalMonitor {
            NSEvent.removeMonitor(escLocalMonitor)
            self.escLocalMonitor = nil
        }
    }
}

// MARK: - 語音輸入 HUD
@MainActor
public struct FloatingHUDView: View {
    @ObservedObject var appState = AppState.shared
    @ObservedObject var speechEngine = SpeechEngine.shared
    @ObservedObject var hotKeyManager = HotKeyManager.shared
    @State private var isCopied: Bool = false
    @State private var cursorVisible: Bool = true
    @FocusState private var editorFocused: Bool

    private var displayText: String {
        !appState.liveText.isEmpty ? appState.liveText : speechEngine.liveTranscription
    }

    private var characterCount: Int {
        displayText.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    private var languageShortLabel: String {
        switch speechEngine.selectedLanguage {
        case .traditionalChinese: return "中文"
        case .japanese: return "日語"
        case .english: return "EN"
        case .french: return "FR"
        }
    }

    private var statusAccent: Color {
        if speechEngine.isRecording && !appState.isFinishing { return VoicePalette.silverBright }
        return VoicePalette.silver
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                statusBadge
                Spacer(minLength: 8)
                languageMenu
                aiModeMenu
            }

            if speechEngine.isRecording && !appState.isFinishing {
                HUDWaveformView(audioLevel: speechEngine.audioLevel)
                    .frame(height: 28)
            }

            transcriptCanvas

            if let err = speechEngine.errorMessage {
                errorBanner(err)
            }

            bottomActions
        }
        .padding(18)
        .frame(width: 720)
        .background(
            ZStack {
                HUDVisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.black.opacity(0.42))
                RoundedRectangle(cornerRadius: 18)
                    .stroke(VoicePalette.hairline, lineWidth: 1)
            }
        )
        .cornerRadius(18)
        .shadow(color: Color.black.opacity(0.5), radius: 28, x: 0, y: 14)
        .opacity(appState.statusMessage == "已貼上" ? 0.92 : 1)
        .animation(.easeOut(duration: 0.2), value: appState.isReviewing)
        .onAppear { startCursorBlink() }
        .onChange(of: appState.isReviewing) { reviewing in
            if reviewing {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    editorFocused = true
                }
            } else {
                editorFocused = false
            }
        }
    }

    // MARK: - Subviews

    private var statusBadge: some View {
        HStack(spacing: 7) {
            ZStack {
                if speechEngine.isRecording && !appState.isFinishing {
                    Circle()
                        .fill(VoicePalette.silverBright.opacity(0.28))
                        .frame(width: 16, height: 16)
                        .scaleEffect(CGFloat(1.0 + speechEngine.audioLevel * 0.85))
                        .animation(.easeOut(duration: 0.1), value: speechEngine.audioLevel)
                }
                if appState.isFinishing && !appState.statusMessage.contains("已貼上") {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                        .tint(VoicePalette.silverBright)
                } else if appState.isReviewing {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(VoicePalette.silverBright)
                } else {
                    Circle()
                        .fill(statusAccent)
                        .frame(width: 8, height: 8)
                        .shadow(color: statusAccent.opacity(0.7), radius: 4)
                }
            }
            .frame(width: 16, height: 16)

            Text(appState.statusMessage)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.95))

            if characterCount > 0 && !appState.isFinishing {
                Text("·")
                    .foregroundColor(.white.opacity(0.35))
                Text("\(characterCount) 字")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.55))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.white.opacity(appState.isReviewing ? 0.12 : 0.07))
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(VoicePalette.silver.opacity(appState.isReviewing ? 0.45 : 0.16), lineWidth: 1)
        )
    }

    private var languageMenu: some View {
        Menu {
            ForEach(RecognitionLanguage.allCases) { lang in
                Button {
                    speechEngine.selectedLanguage = lang
                } label: {
                    HStack {
                        Text("\(lang.flag) \(lang.rawValue)")
                        if speechEngine.selectedLanguage == lang {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(speechEngine.selectedLanguage.flag)
                Text(languageShortLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.08))
            .cornerRadius(9)
            .foregroundColor(.white)
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(appState.isFinishing)
    }

    private var aiModeMenu: some View {
        Menu {
            Button {
                appState.isAIEnabled.toggle()
            } label: {
                Label(
                    appState.isAIEnabled ? "關閉 AI 潤飾" : "開啟 AI 潤飾",
                    systemImage: appState.isAIEnabled ? "bolt.slash" : "sparkles"
                )
            }

            if appState.isAIEnabled && (appState.localLLM.isLLMAvailable || appState.localLLM.selectedEngine == .mlxBuiltIn) {
                Divider()
                ForEach(AIMode.allCases) { mode in
                    Button {
                        appState.aiMode = mode
                    } label: {
                        HStack {
                            Text(mode.rawValue)
                            if appState.aiMode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: appState.isAIEnabled ? "sparkles" : "text.alignleft")
                    .font(.system(size: 10))
                    .foregroundColor(appState.isAIEnabled ? VoicePalette.silverBright : .white.opacity(0.7))
                Text(appState.isAIEnabled ? appState.aiMode.shortName : "直錄")
                    .font(.system(size: 11.5, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.white.opacity(appState.isAIEnabled ? 0.16 : 0.08))
            .cornerRadius(9)
            .foregroundColor(.white)
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(VoicePalette.silver.opacity(appState.isAIEnabled ? 0.5 : 0.14), lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(appState.isFinishing)
        .help(appState.isAIEnabled ? "說完後先潤飾，你仍可修改再貼上" : "說完後可修改，再按快捷鍵貼上")
    }

    private var transcriptCanvas: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(
                    LinearGradient(
                        colors: [Color.black.opacity(0.48), Color.black.opacity(0.32)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            VoicePalette.silver.opacity(appState.isReviewing ? 0.55 : 0.16),
                            lineWidth: appState.isReviewing ? 1.5 : 1
                        )
                )

            if appState.isReviewing {
                // 可編輯文字
                TextEditor(text: $appState.liveText)
                    .font(.system(size: 16.5, weight: .medium, design: .rounded))
                    .foregroundColor(.white)
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if displayText.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 16))
                            .foregroundColor(VoicePalette.silverBright)
                        Text(appState.isFinishing ? "正在處理…" : "請開始說話")
                            .font(.system(size: 15.5, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    if !appState.isFinishing {
                        Text("說 OVER 直接貼上 · \(hotKeyManager.hotkeyDescription) 可先改字 · ESC 取消")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.35))
                    }
                }
                .padding(14)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .bottom, spacing: 3) {
                                Text(displayText)
                                    .font(.system(size: 16.5, weight: .medium, design: .rounded))
                                    .foregroundColor(.white)
                                    .lineSpacing(5)
                                    .multilineTextAlignment(.leading)

                                if speechEngine.isRecording && !appState.isFinishing {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(VoicePalette.silverBright)
                                        .frame(width: 2.5, height: 18)
                                        .opacity(cursorVisible ? 1.0 : 0.2)
                                        .padding(.bottom, 2)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Color.clear
                                .frame(height: 1)
                                .id("bottomFocusAnchor")
                        }
                        .padding(14)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: displayText) { _ in
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo("bottomFocusAnchor", anchor: .bottom)
                        }
                    }
                }
            }
        }
        .frame(height: 168)
    }

    private func errorBanner(_ err: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(VoicePalette.silverBright)
                .font(.system(size: 12))
            Text(err)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(VoicePalette.silver)
                .lineLimit(2)
            Spacer()
            Button("開啟設定") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")!)
            }
            .font(.system(size: 10.5, weight: .bold))
            .foregroundColor(VoicePalette.charcoal)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(VoicePalette.silver.opacity(0.85))
            .cornerRadius(5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(VoicePalette.silver.opacity(0.28), lineWidth: 1)
        )
        .cornerRadius(8)
    }

    private var bottomActions: some View {
        HStack(spacing: 10) {
            Button {
                appState.cancelDictation()
            } label: {
                Text("取消")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .disabled(appState.isFinishing && !appState.isReviewing)
            .opacity(appState.isFinishing && !appState.isReviewing ? 0.45 : 1)
            .help("ESC")

            Text(appState.isReviewing
                  ? "改完後按 \(hotKeyManager.hotkeyDescription)"
                  : (speechEngine.isRecording ? "OVER = 直接貼上" : "ESC"))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.35))
                .lineLimit(1)

            Spacer()

            Button {
                appState.copyCurrentTextToClipboard()
                isCopied = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    isCopied = false
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(isCopied ? "已複製" : "複製")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundColor(isCopied ? VoicePalette.silverBright : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.white.opacity(isCopied ? 0.16 : 0.08))
                .cornerRadius(8)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(VoicePalette.silver.opacity(isCopied ? 0.55 : 0.14), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (appState.isFinishing && !appState.isReviewing))
            .help("只複製到剪貼簿")

            Button {
                if appState.isReviewing {
                    appState.confirmAndPaste()
                } else if speechEngine.isRecording {
                    appState.stopDictation()
                }
            } label: {
                HStack(spacing: 6) {
                    if appState.isFinishing && !appState.statusMessage.contains("已貼上") {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(VoicePalette.silverBright)
                    } else {
                        Image(systemName: primaryActionIcon)
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    Text(primaryActionTitle)
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundColor(VoicePalette.charcoal)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(VoicePalette.metal)
                .cornerRadius(9)
                .shadow(color: Color.white.opacity(0.18), radius: 8, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(primaryActionDisabled)
            .help(primaryActionHelp)
        }
    }

    private var primaryActionTitle: String {
        if appState.statusMessage.contains("已貼上") { return "完成" }
        if appState.isFinishing { return "處理中" }
        if appState.isReviewing { return "貼上" }
        return "完成"
    }

    private var primaryActionIcon: String {
        if appState.statusMessage.contains("已貼上") { return "checkmark.circle.fill" }
        if appState.isReviewing { return "arrow.down.doc.fill" }
        return "checkmark"
    }

    private var primaryActionDisabled: Bool {
        if appState.isFinishing { return true }
        if appState.isReviewing {
            return liveTextTrimmed.isEmpty
        }
        return !speechEngine.isRecording
    }

    private var liveTextTrimmed: String {
        displayText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var primaryActionHelp: String {
        if appState.isReviewing {
            return "將目前文字貼到游標處（\(hotKeyManager.hotkeyDescription)）"
        }
        return "結束錄音並進入修改（\(hotKeyManager.hotkeyDescription)）"
    }

    private func startCursorBlink() {
        Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { _ in
            Task { @MainActor in
                self.cursorVisible.toggle()
            }
        }
    }
}

// MARK: - 聲浪
@MainActor
struct HUDWaveformView: View {
    let audioLevel: Float

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<28, id: \.self) { index in
                let h = calculateHeight(for: index)
                RoundedRectangle(cornerRadius: 2)
                    .fill(VoicePalette.waveform)
                    .frame(width: 3.2, height: h)
                    .animation(.interactiveSpring(response: 0.15, dampingFraction: 0.55, blendDuration: 0.05), value: audioLevel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func calculateHeight(for index: Int) -> CGFloat {
        let total = 28.0
        let center = total / 2.0
        let dist = abs(Double(index) - center)
        let bellCurve = exp(-pow(dist / (center * 0.6), 2.0))
        let dynamicGain = CGFloat(audioLevel) * CGFloat(bellCurve) * 32.0
        let jitter = CGFloat.random(in: -1.2...1.2) * CGFloat(audioLevel)
        return max(5.0, min(34.0, 5.0 + dynamicGain + jitter))
    }
}

// MARK: - 毛玻璃
@MainActor
struct HUDVisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
