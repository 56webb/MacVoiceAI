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
                contentRect: NSRect(x: 0, y: 0, width: 530, height: 260),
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
            let x = screenRect.midX - 265
            let y = screenRect.minY + 140
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel?.orderFrontRegardless()
    }

    public func hideHUD() {
        panel?.orderOut(nil)
    }
}

// MARK: - 懸浮視窗 SwiftUI View
@MainActor
public struct FloatingHUDView: View {
    @ObservedObject var appState = AppState.shared
    @ObservedObject var speechEngine = SpeechEngine.shared
    @State private var isCopied: Bool = false

    public var body: some View {
        VStack(spacing: 12) {
            // 頂部狀態列
            HStack(spacing: 8) {
                ZStack {
                    if speechEngine.isRecording {
                        Circle()
                            .fill(Color.red.opacity(0.4))
                            .frame(width: 18, height: 18)
                            .scaleEffect(CGFloat(1.0 + speechEngine.audioLevel * 0.8))
                            .animation(.easeOut(duration: 0.1), value: speechEngine.audioLevel)
                    }
                    Circle()
                        .fill(speechEngine.isRecording ? Color.red : Color.green)
                        .frame(width: 9, height: 9)
                        .shadow(color: speechEngine.isRecording ? .red : .clear, radius: 4)
                }

                Text(appState.statusMessage)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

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
                    HStack(spacing: 3) {
                        Text(speechEngine.selectedLanguage.flag)
                        Text(speechEngine.selectedLanguage == .traditionalChinese ? "中文" : (speechEngine.selectedLanguage == .japanese ? "日語" : (speechEngine.selectedLanguage == .english ? "EN" : "FR")))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.18))
                    .cornerRadius(8)
                    .foregroundColor(.white)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // 本地 LLaMA 模式快速切換晶片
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
                        Text(appState.isAIEnabled ? "LLaMA \(appState.aiMode.shortName)" : "直錄")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(appState.isAIEnabled ? Color.purple.opacity(0.35) : Color.white.opacity(0.18))
                    .cornerRadius(8)
                    .foregroundColor(.white)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            // 音波動畫
            if speechEngine.isRecording {
                HUDWaveformView(audioLevel: speechEngine.audioLevel)
                    .frame(height: 32)
            }

            // 即時文字流
            VStack(alignment: .leading, spacing: 4) {
                let displayText = !appState.liveText.isEmpty ? appState.liveText : speechEngine.liveTranscription

                if displayText.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 16))
                            .foregroundColor(.cyan)
                        Text("正在聆聽中... 請直接說話")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                    }
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                    .padding(.horizontal, 12)
                } else {
                    ScrollView {
                        Text(displayText)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .lineSpacing(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(minHeight: 70, maxHeight: 220)
                }
            }
            .padding(4)
            .background(Color.black.opacity(0.42))
            .cornerRadius(12)

            // 系統錯誤/安全性權限提示條
            if let err = speechEngine.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                        .font(.system(size: 11))
                    Text(err)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.yellow)
                        .lineLimit(1)
                    Spacer()
                    Button("開啟設定") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")!)
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.yellow.opacity(0.3))
                    .cornerRadius(4)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.yellow.opacity(0.15))
                .cornerRadius(6)
            }

            // 底部操作列
            HStack(spacing: 8) {
                Button(action: {
                    appState.cancelDictation()
                }) {
                    Text("取消 (ESC)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Spacer()

                // 手動快速複製按鈕
                Button(action: {
                    appState.copyCurrentTextToClipboard()
                    isCopied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        isCopied = false
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc.fill")
                            .font(.system(size: 11))
                        Text(isCopied ? "✅ 已複製！" : "📋 複製文字")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(isCopied ? Color.green.opacity(0.8) : Color.blue.opacity(0.65))
                    .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help("將目前說話的文字立即複製到系統剪貼簿")

                // 完成輸入按鈕（明確標註快捷鍵為 ⌥空白鍵）
                Button(action: {
                    appState.stopDictation()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("完成 (⌥空白鍵)")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(
                            colors: [Color.green.opacity(0.95), Color.cyan.opacity(0.95)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(8)
                    .shadow(color: Color.green.opacity(0.35), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .help("點擊或再次按下 ⌥ Option + Space 完成並將文字打入游標處")
            }
        }
        .padding(14)
        .frame(width: 530)
        .background(
            ZStack {
                HUDVisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 18)
                    .stroke(
                        LinearGradient(
                            colors: [Color.cyan.opacity(0.4), Color.purple.opacity(0.3)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
        )
        .cornerRadius(18)
        .shadow(color: Color.black.opacity(0.45), radius: 25, x: 0, y: 12)
    }
}

// MARK: - 彩色音波視圖
@MainActor
struct HUDWaveformView: View {
    let audioLevel: Float

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<28) { index in
                let h = calculateHeight(for: index)
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.1, green: 0.8, blue: 0.9),
                                Color(red: 0.6, green: 0.3, blue: 0.9),
                                Color(red: 1.0, green: 0.2, blue: 0.6)
                            ],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                    )
                    .frame(width: 4, height: h)
                    .animation(.interactiveSpring(response: 0.15, dampingFraction: 0.5, blendDuration: 0.05), value: audioLevel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func calculateHeight(for index: Int) -> CGFloat {
        let total = 28.0
        let center = total / 2.0
        let dist = abs(Double(index) - center)
        let bellCurve = exp(-pow(dist / (center * 0.55), 2.0))
        let dynamicGain = CGFloat(audioLevel) * CGFloat(bellCurve) * 30.0
        let jitter = CGFloat.random(in: -2.0...2.0) * CGFloat(audioLevel)
        return max(4.0, min(32.0, 4.0 + dynamicGain + jitter))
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
