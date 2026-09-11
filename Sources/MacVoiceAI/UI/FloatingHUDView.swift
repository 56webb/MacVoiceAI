import SwiftUI

@MainActor
public struct FloatingHUDView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var speechEngine: SpeechEngine
    @ObservedObject var llmClient: LocalLLMClient

    @MainActor
    public init(appState: AppState) {
        self.appState = appState
        self.speechEngine = appState.speechEngine
        self.llmClient = appState.llmClient
    }

    public var body: some View {
        liveRecordingContentView
        .padding(14)
        .frame(width: 490)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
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

    // MARK: - 即時錄音內容視圖
    private var liveRecordingContentView: some View {
        VStack(spacing: 12) {
            // 頂部狀態列
            HStack(spacing: 8) {
                ZStack {
                    if speechEngine.isRecording {
                        Circle()
                            .fill(Color.red.opacity(0.4))
                            .frame(width: 20, height: 20)
                            .scaleEffect(CGFloat(1.0 + speechEngine.audioLevel * 0.8))
                            .animation(.easeOut(duration: 0.1), value: speechEngine.audioLevel)
                    }
                    Circle()
                        .fill(speechEngine.isRecording ? Color.red : Color.green)
                        .frame(width: 10, height: 10)
                        .shadow(color: speechEngine.isRecording ? .red : .clear, radius: 4)
                }

                Text(appState.statusMessage)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Spacer()

                // 語言快速切換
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

                // 模式標籤
                Menu {
                    ForEach(ProcessingMode.allCases) { mode in
                        Button {
                            appState.currentMode = mode
                        } label: {
                            Label(mode.rawValue, systemImage: mode.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: appState.currentMode.icon)
                            .font(.system(size: 11))
                        Text(appState.currentMode.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.2))
                    .cornerRadius(8)
                    .foregroundColor(.white)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // 偏好設定快速按鈕
                Button {
                    WindowManager.openSettingsWindow()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(5)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("開啟偏好設定與調整透明度")
            }

            // 動態音波
            if speechEngine.isRecording {
                WaveformView(audioLevel: speechEngine.audioLevel)
                    .frame(height: 38)
                    .padding(.vertical, 2)
            }

            // 即時轉錄文字流
            VStack(alignment: .leading, spacing: 6) {
                let displayText = !appState.liveText.isEmpty ? appState.liveText : speechEngine.liveTranscription

                if displayText.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 16))
                            .foregroundColor(.cyan)
                        Text(speechEngine.isRecording ? "正在聆聽 (\(speechEngine.selectedLanguage.rawValue))... 請說話" : "辨識結果將顯示於此")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.horizontal, 12)
                } else {
                    ScrollView {
                        Text(displayText)
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .lineSpacing(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .frame(minHeight: 48, maxHeight: 120)
                }
            }
            .padding(4)
            .background(Color.black.opacity(0.4))
            .cornerRadius(12)

            // 底部操作列
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.green)
                    Text("說話完畢後按快捷鍵或點擊「完成」")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.75))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.1))
                .cornerRadius(5)

                Spacer()

                Button(action: {
                    appState.cancelDictation()
                }) {
                    Text("取消 (ESC)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button(action: {
                    appState.stopDictation()
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("完成輸入 (↵)")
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
            }
        }
    }
}

@MainActor
struct WaveformView: View {
    let audioLevel: Float

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<28) { index in
                let h = calculateHeight(for: index)
                RoundedRectangle(cornerRadius: 2.5)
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
        let dynamicGain = CGFloat(audioLevel) * CGFloat(bellCurve) * 36.0
        let jitter = CGFloat.random(in: -3.0...3.0) * CGFloat(audioLevel)

        return max(5.0, min(38.0, 5.0 + dynamicGain + jitter))
    }
}

@MainActor
struct VisualEffectBlur: NSViewRepresentable {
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
