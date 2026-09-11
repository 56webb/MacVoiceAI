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
        VStack(spacing: 12) {
            if appState.isReviewingAI {
                aiReviewContentView
            } else if appState.isPendingPaste {
                pendingPasteContentView
            } else {
                liveRecordingContentView
            }
        }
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

    // MARK: - 辨識完成待貼上視圖（滑鼠點一下貼到游標處）
    private var pendingPasteContentView: some View {
        VStack(spacing: 12) {
            // 頂部狀態列
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 10, height: 10)
                        .shadow(color: .green, radius: 5)
                    Text("語音已就緒")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(.green)
                }

                Spacer()

                Text("\(appState.readyTextToPaste.count) 字")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(6)

                Button {
                    appState.startDictation()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10))
                        Text("重新錄音")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.8))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.15))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }

            // 文字內容卡片（支援直接點選卡片貼入）
            Button(action: {
                appState.confirmAndInject()
            }) {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView {
                        Text(appState.readyTextToPaste)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .lineSpacing(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(minHeight: 52, maxHeight: 120)

                    HStack {
                        Spacer()
                        Text("💡 提示：您可直接在目標輸入框點一下滑鼠，或點擊此處貼上")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.cyan.opacity(0.85))
                            .padding(.trailing, 8)
                            .padding(.bottom, 4)
                    }
                }
                .background(Color.black.opacity(0.35))
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.cyan.opacity(0.3), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            // 底部操作列
            HStack(spacing: 8) {
                Button(action: {
                    appState.cancelDictation()
                }) {
                    Text("取消 (ESC)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)

                Button(action: {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(appState.readyTextToPaste, forType: .string)
                    appState.statusMessage = "已複製到剪貼簿！"
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                        Text("複製")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)

                Spacer()

                // 核心大按鈕：滑鼠點一下貼到游標上
                Button(action: {
                    appState.confirmAndInject()
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "cursorarrow.click.2")
                            .font(.system(size: 13, weight: .bold))
                        Text("滑鼠點一下貼入游標 (↵)")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(
                            colors: [Color.green.opacity(0.9), Color.cyan.opacity(0.9)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(8)
                    .shadow(color: Color.green.opacity(0.3), radius: 6, x: 0, y: 2)
                }
                .buttonStyle(.plain)
            }
        }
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
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.yellow)
                    Text("說「OVER」或按 ↵ Enter 自動送出")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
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
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .heavy))
                        Text("完成 (↵)")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.white)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - AI 潤飾審閱與直接編輯視圖
    private var aiReviewContentView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .foregroundColor(.cyan)
                    Text("AI 潤飾成果（可直接編輯修改）")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                }

                Spacer()

                HStack(spacing: 8) {
                    Text("\(appState.editableText.count) 字")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.cyan)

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
            }

            if !appState.originalVoiceText.isEmpty {
                HStack(spacing: 4) {
                    Text("🎙️ 原始：")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.5))
                    Text(appState.originalVoiceText)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                }
                .padding(.horizontal, 4)
            }

            ZStack(alignment: .topLeading) {
                MacReviewTextView(text: $appState.editableText) {
                    appState.confirmAIPaste()
                }
                .frame(minHeight: 85, maxHeight: 150)
                .padding(4)
            }
            .background(Color.black.opacity(0.45))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.cyan.opacity(0.5), lineWidth: 1)
            )

            HStack(spacing: 8) {
                Button {
                    appState.retryAIPolish()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("重試 AI")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(appState.editableText, forType: .string)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                        Text("僅複製")
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.12))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    appState.cancelDictation()
                } label: {
                    Text("取消 (ESC)")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button {
                    appState.confirmAIPaste()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text("貼入游標處 (⌘↵)")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [Color.cyan, Color.white],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(7)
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

@MainActor
struct MacReviewTextView: NSViewRepresentable {
    @Binding var text: String
    var onCommit: () -> Void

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

        let textView = CustomNSTextView()
        textView.delegate = context.coordinator
        textView.onCommitShortcut = onCommit
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.font = .systemFont(ofSize: 15, weight: .medium)
        textView.textColor = .white
        textView.insertionPointColor = .cyan
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.string = text
        textView.isEditable = true
        textView.isSelectable = true

        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 440, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? CustomNSTextView else { return }
        if textView.string != text && !context.coordinator.isEditing {
            textView.string = text
        }
    }

    class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacReviewTextView
        var isEditing = false

        init(_ parent: MacReviewTextView) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            isEditing = true
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func textDidEndEditing(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            isEditing = false
        }
    }
}

private final class CustomNSTextView: NSTextView {
    var onCommitShortcut: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // ⌘ + Enter 觸發確認送出
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {
            onCommitShortcut?()
            return
        }
        super.keyDown(with: event)
    }
}
