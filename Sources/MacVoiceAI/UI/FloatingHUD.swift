import SwiftUI
import AppKit

// MARK: - 專利級不奪取焦點懸浮面板 (Non-Activating Panel)
private final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        AppState.shared.cancelDictation()
    }
}

// MARK: - 懸浮控制器
@MainActor
public final class FloatingHUDController: NSObject {
    public static let shared = FloatingHUDController()

    private var panel: NSPanel?

    private override init() {
        super.init()
    }

    public func showHUD() {
        if panel == nil {
            let contentView = FloatingHUDView()
            let hostingController = NSHostingController(rootView: contentView)

            let p = FloatingHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 360),
                styleMask: [.nonactivatingPanel, .borderless],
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

            self.panel = p
        }

        if let screen = NSScreen.main {
            let screenRect = screen.visibleFrame
            let x = screenRect.midX - 310
            let y = screenRect.minY + 120
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel?.orderFrontRegardless()
    }

    public func hideHUD() {
        panel?.orderOut(nil)
    }
}

// MARK: - 頂級高奢懸浮視窗 SwiftUI View
@MainActor
public struct FloatingHUDView: View {
    @ObservedObject var appState = AppState.shared
    @ObservedObject var speechEngine = SpeechEngine.shared
    @State private var isCopied: Bool = false
    @State private var cursorVisible: Bool = true

    public var body: some View {
        VStack(spacing: 14) {
            // 頂部導航資訊列
            HStack(spacing: 10) {
                // 狀態徽章膠囊
                HStack(spacing: 7) {
                    ZStack {
                        if speechEngine.isRecording {
                            Circle()
                                .fill(Color.red.opacity(0.35))
                                .frame(width: 18, height: 18)
                                .scaleEffect(CGFloat(1.0 + speechEngine.audioLevel * 0.9))
                                .animation(.easeOut(duration: 0.1), value: speechEngine.audioLevel)
                        }
                        Circle()
                            .fill(speechEngine.isRecording ? Color.red : Color.green)
                            .frame(width: 8, height: 8)
                            .shadow(color: speechEngine.isRecording ? Color.red.opacity(0.8) : Color.clear, radius: 5)
                    }

                    Text(appState.statusMessage)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.95))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.08))
                .cornerRadius(20)
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

                Spacer()

                // 語言快速切換選單
                Menu {
                    ForEach(RecognitionLanguage.allCases) { lang in
                        Button {
                            speechEngine.selectedLanguage = lang
                        } label: {
                            Text("\(lang.flag) \(lang.rawValue)")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(speechEngine.selectedLanguage.flag)
                        Text(speechEngine.selectedLanguage == .traditionalChinese ? "中文" : (speechEngine.selectedLanguage == .japanese ? "日語" : (speechEngine.selectedLanguage == .english ? "EN" : "FR")))
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(10)
                    .foregroundColor(.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // 本地 LLaMA 模式快速切換膠囊
                Menu {
                    Button {
                        appState.isAIEnabled.toggle()
                    } label: {
                        Label(appState.isAIEnabled ? "停用 AI 潤飾 (切換為純文字直錄)" : "啟用本地 LLaMA 智慧潤飾", systemImage: appState.isAIEnabled ? "bolt.slash" : "sparkles")
                    }

                    if appState.isAIEnabled && appState.localLLM.isLLMAvailable {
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
                        Image(systemName: appState.isAIEnabled ? "sparkles" : "bolt.fill")
                            .font(.system(size: 10))
                            .foregroundColor(appState.isAIEnabled ? .purple : .yellow)
                        Text(appState.isAIEnabled ? "LLaMA \(appState.aiMode.shortName)" : "直錄")
                            .font(.system(size: 11.5, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(appState.isAIEnabled ? Color.purple.opacity(0.3) : Color.white.opacity(0.08))
                    .cornerRadius(10)
                    .foregroundColor(.white)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(appState.isAIEnabled ? Color.purple.opacity(0.5) : Color.white.opacity(0.12), lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            // 靈動流體聲浪可視化 (Fluid Voice Aura)
            if speechEngine.isRecording {
                HUDWaveformView(audioLevel: speechEngine.audioLevel)
                    .frame(height: 32)
                    .padding(.vertical, 2)
            }

            // 大幅加大之即時文字畫布（Double-Bezel 雙層結構 + 焦點末端滾動 + 呼吸發光游標）
            let displayText = !appState.liveText.isEmpty ? appState.liveText : speechEngine.liveTranscription

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14)
                    .fill(
                        LinearGradient(
                            colors: [Color.black.opacity(0.5), Color.black.opacity(0.35)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )

                if displayText.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 18))
                            .foregroundColor(.cyan)
                        Text("正在聆聽中... 請直接說話")
                            .font(.system(size: 16.5, weight: .medium, design: .rounded))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .padding(16)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(alignment: .bottom, spacing: 3) {
                                    Text(displayText)
                                        .font(.system(size: 17.5, weight: .medium, design: .rounded))
                                        .foregroundColor(.white)
                                        .lineSpacing(6)
                                        .multilineTextAlignment(.leading)

                                    // 焦點呼吸發光游標（眼睛永遠跟隨最新文字）
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(Color.cyan)
                                        .frame(width: 2.5, height: 20)
                                        .opacity(cursorVisible ? 1.0 : 0.2)
                                        .padding(.bottom, 2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                // 焦點底部錨點
                                Color.clear
                                    .frame(height: 1)
                                    .id("bottomFocusAnchor")
                            }
                            .padding(14)
                        }
                        .scrollIndicators(.hidden) // 徹底隱藏粗糙原生滾動條
                        .onChange(of: displayText) { _ in
                            withAnimation(.easeOut(duration: 0.12)) {
                                proxy.scrollTo("bottomFocusAnchor", anchor: .bottom)
                            }
                        }
                    }
                }
            }
            .frame(height: 155) // 大幅加大高度，可容納多行文字且不截斷

            // 系統錯誤/安全性權限提示條
            if let err = speechEngine.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                        .font(.system(size: 12))
                    Text(err)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.yellow)
                        .lineLimit(1)
                    Spacer()
                    Button("開啟設定") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")!)
                    }
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.yellow.opacity(0.3))
                    .cornerRadius(5)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.yellow.opacity(0.12))
                .cornerRadius(8)
            }

            // 底部高階操作列
            HStack(spacing: 10) {
                // 取消按鈕
                Button(action: {
                    appState.cancelDictation()
                }) {
                    Text("取消 (ESC)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)

                Spacer()

                // 手動快速複製按鈕（高級黑曜石磨砂風格）
                Button(action: {
                    appState.copyCurrentTextToClipboard()
                    isCopied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        isCopied = false
                    }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(isCopied ? "✅ 已複製！" : "複製文字")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundColor(isCopied ? Color.green : .white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(isCopied ? Color.green.opacity(0.18) : Color.white.opacity(0.08))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isCopied ? Color.green.opacity(0.4) : Color.white.opacity(0.12), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("將目前說話的文字立即複製到系統剪貼簿")

                // 完成輸入主按鈕（高級微光漸層膠囊）
                Button(action: {
                    appState.stopDictation()
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("完成 (⌥空白鍵)")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(
                        LinearGradient(
                            colors: [
                                Color(red: 0.15, green: 0.9, blue: 0.7),
                                Color(red: 0.0, green: 0.75, blue: 0.95)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(9)
                    .shadow(color: Color.cyan.opacity(0.4), radius: 8, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .help("點擊或再次按下 ⌥ Option + Space 完成並將文字打入游標處")
            }
        }
        .padding(18)
        .frame(width: 620)
        .background(
            ZStack {
                HUDVisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 20)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.28),
                                Color.white.opacity(0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
        )
        .cornerRadius(20)
        .shadow(color: Color.black.opacity(0.55), radius: 35, x: 0, y: 16)
        .onAppear {
            startCursorBlink()
        }
    }

    private func startCursorBlink() {
        Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { _ in
            Task { @MainActor in
                self.cursorVisible.toggle()
            }
        }
    }
}

// MARK: - 靈動流體聲浪可視化 (Fluid Voice Aura)
@MainActor
struct HUDWaveformView: View {
    let audioLevel: Float

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<32) { index in
                let h = calculateHeight(for: index)
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.0, green: 0.8, blue: 0.95),
                                Color(red: 0.5, green: 0.4, blue: 0.95),
                                Color(red: 0.95, green: 0.3, blue: 0.6)
                            ],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 3.5, height: h)
                    .animation(.interactiveSpring(response: 0.15, dampingFraction: 0.55, blendDuration: 0.05), value: audioLevel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func calculateHeight(for index: Int) -> CGFloat {
        let total = 32.0
        let center = total / 2.0
        let dist = abs(Double(index) - center)
        let bellCurve = exp(-pow(dist / (center * 0.6), 2.0))
        let dynamicGain = CGFloat(audioLevel) * CGFloat(bellCurve) * 36.0
        let jitter = CGFloat.random(in: -1.5...1.5) * CGFloat(audioLevel)
        // 靜態時保有優雅微波（6.0pt），說話時流暢躍動
        return max(6.0, min(38.0, 6.0 + dynamicGain + jitter))
    }
}

// MARK: - 毛玻璃效果封裝
@MainActor
struct HUDVisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
