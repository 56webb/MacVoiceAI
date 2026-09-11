import SwiftUI

@MainActor
public struct SettingsView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var lexiconManager: LexiconManager = .shared
    @ObservedObject var llmClient: LocalLLMClient = .shared
    @ObservedObject var hotKeyManager: HotKeyManager = .shared
    @ObservedObject var clipboardManager: ClipboardManager = .shared
    @ObservedObject var speechEngine: SpeechEngine = .shared

    @State private var selectedTab: Int = 0
    @State private var newPattern: String = ""
    @State private var newReplacement: String = ""
    @State private var newNote: String = ""
    @State private var testInput: String = ""
    @State private var testOutput: String = ""
    @State private var cursorTestText: String = ""
    @State private var accessibilityOK: Bool = false
    @State private var automationOK: Bool = false

    public var body: some View {
        TabView(selection: $selectedTab) {
            generalSettingsTab
                .tabItem { Label("一般設定", systemImage: "gearshape") }
                .tag(0)

            permissionsTab
                .tabItem { Label("系統權限", systemImage: "lock.shield") }
                .tag(1)

            clipboardSettingsTab
                .tabItem { Label("智慧剪貼簿", systemImage: "doc.on.clipboard") }
                .tag(2)

            lexiconTab
                .tabItem { Label("智慧詞庫", systemImage: "text.book.closed") }
                .tag(3)

            llmSettingsTab
                .tabItem { Label("本機 LLM", systemImage: "cpu") }
                .tag(4)
        }
        .frame(width: 600, height: 560)
        .padding()
        .onAppear { refreshPermissions() }
    }

    private func refreshPermissions() {
        accessibilityOK = TextInjector.checkAccessibilityPermission(prompt: false)
        let testScript = NSAppleScript(source: "tell application \"System Events\" to return name of first process")
        var error: NSDictionary?
        testScript?.executeAndReturnError(&error)
        automationOK = (error == nil)
    }

    // MARK: - 一般設定 Tab
    private var generalSettingsTab: some View {
        Form {
            Section("辨識語言與模式") {
                Picker("語音辨識語言", selection: $speechEngine.selectedLanguage) {
                    ForEach(RecognitionLanguage.allCases) { lang in
                        Text("\(lang.flag) \(lang.rawValue)").tag(lang)
                    }
                }

                Picker("預設處理模式", selection: $appState.currentMode) {
                    ForEach(ProcessingMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }

            Section("語音結束與自動送出") {
                Toggle("說出特定結尾詞時自動送出 (例如說「OVER」或「以上」)", isOn: $appState.triggerWordEnabled)
                    .onChange(of: appState.triggerWordEnabled) { _ in appState.updateTriggerWordSettings() }

                if appState.triggerWordEnabled {
                    HStack {
                        Text("結尾觸發詞：")
                        TextField("例如 OVER 或 結束", text: $appState.triggerWord)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: appState.triggerWord) { _ in appState.updateTriggerWordSettings() }
                        Text("（說話以該詞結尾自動送出並去除該詞）")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Toggle("按下鍵盤 ↵ Enter (Return) 鍵立即送出", isOn: $appState.enterToSubmitEnabled)

                Divider()

                Picker("文字送出方式", selection: $appState.pasteMode) {
                    ForEach(PasteMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            Section("快捷鍵設定") {
                Picker("語音輸入快捷鍵", selection: $hotKeyManager.selectedVoiceHotKey) {
                    ForEach(PresetVoiceHotKey.allCases) { hk in
                        Text(hk.rawValue).tag(hk)
                    }
                }

                Picker("快捷鍵觸發方式", selection: $hotKeyManager.triggerMode) {
                    ForEach(TriggerMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }

            Section("浮動視窗外觀與透明度") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("視窗透明度：")
                        Slider(value: $appState.hudOpacity, in: 0.3...1.0, step: 0.05)
                        Text("\(Int(appState.hudOpacity * 100))%")
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 45, alignment: .trailing)
                    }

                    HStack(spacing: 10) {
                        Text("快捷預設：")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Button("輕透 (55%)") {
                            appState.hudOpacity = 0.55
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("平衡 (85%)") {
                            appState.hudOpacity = 0.85
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("深邃 (100%)") {
                            appState.hudOpacity = 1.0
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button(action: {
                            appState.showFloatingHUD.toggle()
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: appState.showFloatingHUD ? "eye.slash.fill" : "eye.fill")
                                Text(appState.showFloatingHUD ? "關閉預覽" : "預覽 HUD")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("文字注入與排版") {
                Toggle("辨識結束後自動貼上 (Auto-Paste)", isOn: $appState.autoPaste)
                Toggle("中文與英文/數字之間自動補空格", isOn: $lexiconManager.autoSpacingChineseAndEnglish)
            }

            Section("游標注入測試區") {
                HStack {
                    TextField("點擊此處將游標停留，然後按右側測試按鈕...", text: $cursorTestText)
                        .textFieldStyle(.roundedBorder)
                    Button("測試注入文字") {
                        TextInjector.shared.inject(text: "【MacVoiceAI 游標測試成功！】")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
    }

    // MARK: - 系統權限 Tab
    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("MacVoiceAI 需要以下系統權限才能正常「自動貼上文字至游標處」")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: accessibilityOK ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(accessibilityOK ? .green : .red)
                            .font(.system(size: 18))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("① 輔助使用（Accessibility）")
                                .font(.system(size: 14, weight: .bold))
                            Text("用於模擬鍵盤按鍵（Command+V）將文字貼上至目標 App")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("開啟系統設定") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                    Text("👉 將 MacVoiceAI.app 加入清單並打開開關")
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                }
                .padding(6)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: automationOK ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(automationOK ? .green : .red)
                            .font(.system(size: 18))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("② 自動化（Automation / System Events）")
                                .font(.system(size: 14, weight: .bold))
                            Text("允許 MacVoiceAI 透過 AppleScript 控制 System Events 模擬貼上")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("開啟系統設定") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                        }
                    }

                    HStack(spacing: 10) {
                        Button("手動觸發授權彈窗") {
                            DispatchQueue.global().async {
                                let script = NSAppleScript(source: """
                                tell application "System Events"
                                    return name of first process
                                end tell
                                """)
                                var error: NSDictionary?
                                script?.executeAndReturnError(&error)
                                DispatchQueue.main.async {
                                    refreshPermissions()
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)

                        Text("👉 點擊後若系統彈出詢問框，請按「允許」")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }
                }
                .padding(6)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: appState.speechEngine.permissionAuthorized ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundColor(appState.speechEngine.permissionAuthorized ? .green : .red)
                            .font(.system(size: 18))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("③ 語音辨識 & 麥克風")
                                .font(.system(size: 14, weight: .bold))
                            Text("用於即時收音與語音辨識")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("開啟系統設定") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                        }
                    }
                }
                .padding(6)
            }

            Spacer()

            HStack {
                Spacer()
                Button {
                    refreshPermissions()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("重新檢查所有權限狀態")
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
    }

    // MARK: - 剪貼簿設定 Tab
    private var clipboardSettingsTab: some View {
        Form {
            Section("剪貼簿全域快捷鍵") {
                Picker("喚起 / 隱藏剪貼簿快捷鍵", selection: $hotKeyManager.selectedClipboardHotKey) {
                    ForEach(PresetClipboardHotKey.allCases) { hk in
                        Text(hk.rawValue).tag(hk)
                    }
                }

                HStack {
                    Text("目前容量統計：")
                    Spacer()
                    Text("語音 \(clipboardManager.voiceEntries.count)/20 筆  |  手動 \(clipboardManager.manualEntries.count)/20 筆")
                        .foregroundColor(.secondary)
                }

                HStack {
                    Button("立即開啟剪貼簿面板") {
                        clipboardManager.toggleClipboardWindow()
                    }
                    .buttonStyle(.borderedProminent)

                    Spacer()

                    Button("清空所有剪貼簿紀錄", role: .destructive) {
                        clipboardManager.clearAll()
                    }
                }
            }
        }
        .padding()
    }

    // MARK: - 智慧詞庫 Tab
    private var lexiconTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("常錯字/原詞 (如：在次)", text: $newPattern)
                    .textFieldStyle(.roundedBorder)
                Image(systemName: "arrow.right")
                    .foregroundColor(.secondary)
                TextField("修正為 (如：再次)", text: $newReplacement)
                    .textFieldStyle(.roundedBorder)
                TextField("備註", text: $newNote)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                Button("新增") {
                    lexiconManager.addRule(pattern: newPattern, replacement: newReplacement, note: newNote.isEmpty ? nil : newNote)
                    newPattern = ""
                    newReplacement = ""
                    newNote = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(newPattern.isEmpty || newReplacement.isEmpty)
            }

            List {
                ForEach(lexiconManager.rules) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(rule.pattern).fontWeight(.semibold)
                                Image(systemName: "arrow.right").font(.caption).foregroundColor(.secondary)
                                Text(rule.replacement).foregroundColor(.accentColor).fontWeight(.semibold)
                            }
                            if let note = rule.note {
                                Text(note).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if rule.hitsCount > 0 {
                            Text("已套用 \(rule.hitsCount) 次").font(.caption2).foregroundColor(.secondary)
                        }
                        Button(role: .destructive) { lexiconManager.deleteRule(id: rule.id) } label: {
                            Image(systemName: "trash").foregroundColor(.red.opacity(0.8))
                        }.buttonStyle(.plain)
                    }.padding(.vertical, 2)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            VStack(alignment: .leading, spacing: 4) {
                Text("即時詞庫效果測試：").font(.caption).foregroundColor(.secondary)
                HStack {
                    TextField("輸入測試文字...", text: $testInput)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: testInput) { newValue in testOutput = lexiconManager.applyLexicon(to: newValue) }
                    Text("輸出：").font(.caption)
                    Text(testOutput.isEmpty ? testInput : testOutput).fontWeight(.medium).foregroundColor(.green)
                }
            }
        }
        .padding()
    }

    // MARK: - 本機 LLM Tab
    private var llmSettingsTab: some View {
        Form {
            Section("Ollama / Local LLM 伺服器") {
                HStack {
                    TextField("API Base URL", text: $llmClient.baseURL).textFieldStyle(.roundedBorder)
                    Button("測試連線") { llmClient.checkAvailability() }
                }
                HStack {
                    Text("伺服器狀態：")
                    Text(llmClient.isLLMAvailable ? "連線成功 ✓" : "未偵測到本機 Ollama 服務")
                        .foregroundColor(llmClient.isLLMAvailable ? .green : .orange)
                }
                Picker("選擇處理模型", selection: $llmClient.selectedModel) {
                    ForEach(llmClient.availableModels, id: \.self) { model in Text(model).tag(model) }
                }
            }
            Section("AI 潤飾與提示詞重構（不回答問題、只潤飾原話）") {
                TextEditor(text: $llmClient.polishSystemPrompt)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 90)
                    .border(Color.secondary.opacity(0.2))
                Text("💡 此模式將您的說話重構為高品質繁體中文或結構化 Prompt，嚴禁 AI 自身回答問題。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Section("AI 語音指令提示詞（直接回答/執行指令）") {
                TextEditor(text: $llmClient.commandSystemPrompt)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(height: 80)
                    .border(Color.secondary.opacity(0.2))
            }

            Section {
                Button("恢復預設 Prompt 提示詞") {
                    llmClient.resetPromptsToDefault()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding()
    }
}
