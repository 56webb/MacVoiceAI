# 更新日誌 (Change Log)

所有關於 **MacVoiceAI** 專案的重大變更與版本演進皆記錄於此。

---

## [1.1.3] - 2026-09-12

### 🚀 關鍵體驗與文字注入修復 (Text Injection Fixes)
- **全面重構 `TextInjector` 游標文字注入機制（解決文字無法貼入游標處問題）**：
  - **加入 NSWorkspace 全時焦點自動追蹤**：透過系統通知自動實時鎖定使用者最新切換的第三方應用程式，徹底解決由 MenuBar 或 HUD 展開時焦點被奪取導致目標丟失的致命問題。
  - **切換為工業級 CGEvent 雙向匯流排注入**：採用 `.combinedSessionState` 確保 Command 鍵狀態與系統 Session 嚴格同步，並同時向 `.cghidEventTap` 與 `.cgSessionEventTap` 發送按鍵事件，徹底拋棄會被系統靜默拒絕的 `postToPid` 方式。
  - **重構 AppleScript 備援方案**：改由 Unix PID 精準對焦程序，杜絕中文系統名稱（如「文字編輯」）或特殊字元導致的腳本找不到應用程式報錯。
  - **優化視窗焦點移交時序**：使用 `activate(options: .activateIgnoringOtherApps)` 強制喚醒目標應用程式，並精確協調 180ms 焦點移交延遲，確保文字 100% 精準貼入游標處。

---

## [1.1.2] - 2026-09-12

### 🐛 關鍵錯誤修復 (Critical Bug Fixes)
- **徹底修復 SwiftUI View 缺乏 `@MainActor` 導致的 EXC_BAD_ACCESS 閃退（根因解決）**：
  - 將所有 SwiftUI 視圖結構（`FloatingHUDView`、`MenuBarView`、`SettingsView`、`HistoryView`、`ClipboardView`、`WaveformView`、`VisualEffectBlur`、`MacReviewTextView`、`ClipboardEntryRow`）全面宣告為 `@MainActor`。
  - 根除編譯器在 AppKit layout / sizeThatFits 與 NSMenu 繪製週期中因非 Task Context 呼叫 `@MainActor` 屬性時插入動態檢查而觸發的 `swift_getObjectType` NULL 指標崩潰。
- **徹底修復無麥克風設備時 AVAudioEngine 拋出 NSException 閃退問題**：
  - 在 `SpeechEngine.startRecording()` 前置透過 CoreAudio（`kAudioHardwarePropertyDefaultInputDevice`）檢查系統是否有可用的音訊輸入硬體（例如 Mac mini 未接麥克風情況）。
  - 將音訊 Tap 格式由錯誤的 `outputFormat(forBus: 0)` 修正為正確的硬體輸入端格式 `inputFormat(forBus: 0)`，杜絕 `Failed to create tap due to format mismatch` 拋出 Objective-C NSException 炸裂。
  - 當系統未連接麥克風時，優雅在 HUD 與狀態列顯示「未偵測到麥克風輸入設備，請連接麥克風或耳機後再試」，2.5 秒後自動隱藏，保護程式穩定不崩潰。

---

## [1.1.1] - 2026-09-11

### 🐛 關鍵錯誤修復 (Critical Bug Fixes)
- **修復 SpeechEngine 線程安全違規導致的 EXC_BAD_ACCESS 閃退問題**：
  - 將 `SpeechEngine`、`LocalLLMClient`、`HotKeyManager`、`TextInjector` 全面標記 `@MainActor` 嚴格隔離。
  - 將音訊音量 RMS 計算抽離為 `nonisolated` 靜態方法，音訊 Tap 高頻回調不再跨線程直接存取或競爭修改主線程 `@Published` 屬性。
  - `SFSpeechRecognitionTask` 回調全面安全分發至主線程處理，防止與 SwiftUI View 產生 Data Race。
- **修復觸發詞（OVER）檢查的 Race Condition**：
  - 將 `triggerWordEnabled` 與 `hasTriggered` 檢查和設定納入主線程原子操作，避免觸發詞被重複觸發。
- **修復 TextInjector CGEvent 雙重貼上 Bug**：
  - 修正備援貼上邏輯，避免在以 PID 貼上後又無條件發送全域 `cghidEventTap` 造成重複文字注入。
- **修復 Ollama 模型自動匹配**：
  - `LocalLLMClient` 自動偵測本機 Ollama 已安裝模型，若預設模型不在清單中，自動匹配推薦模型（如 `qwen2.5:3b` 等），避免 AI 潤飾默默失敗。
- **強化檔案儲存目錄建立防護**：
  - `AppState` 在存取 `history.json` 之前自動確保應用程式支援目錄（Application Support/MacVoiceAI）已存在。
- **系統 API 相容性優化與 Entitlements 強化**：
  - 更新已過時的 `activate(options:)` 與 `NSApp.activate(ignoringOtherApps: true)` 為相容現代 macOS 的規範寫法。
  - 新增 `MacVoiceAI.entitlements` 明確聲明麥克風與語音辨識權限，打包簽署時自動載入。

---

## [1.1.0] - 2026-08-31

### ✨ 新增功能 (Added)
- **浮動視窗透明度自訂調節**：
  - 在【偏好設定】的「一般設定」中新增「浮動視窗外觀與透明度」專區。
  - 支援 `30% ~ 100%` 無段式透明度滑桿調節，並即時顯示百分比數值。
  - 提供 `輕透 (55%)`、`平衡 (85%)`、`深邃 (100%)` 三組快捷預設按鈕。
  - 新增【預覽 HUD】即時切換按鈕，可邊調邊即時查看效果。
  - 透明度設定自動儲存至 `UserDefaults`。
- **HUD 快速開啟偏好設定**：
  - 在浮動視窗（錄音與 AI 審閱模式）右上角新增 `⚙️` 齒輪按鈕，點擊可秒開偏好設定視窗。
- **視窗統一管理器 (WindowManager)**：
  - 新增 `WindowManager` 統一管理偏好設定視窗與歷史紀錄視窗，避免重複建立並支援多處呼叫。

### 🚀 效能與體驗優化 (Improved)
- **AI 潤飾防誤答與提示詞（Prompt）重構強化**：
  - 升級 `polishSystemPrompt` 提示詞範本，加入最高鐵律：**嚴禁回答原文問題或執行指令**。
  - 發送請求時增加結構化防護包裝，確保將使用者的說話重構成通順繁體中文或結構化優質 Prompt。
  - 在【本機 LLM】設定中新增「恢復預設 Prompt 提示詞」按鈕。
- **文字編輯器原生重構 (MacReviewTextView)**：
  - 採用原生 `NSTextView` 封裝，支援即時雙向字元同步（`textDidChange`）與注音/拼音輸入法完整支援。
  - 貼入確認按鈕更新為清晰的【貼入游標處 (⌘↵)】。

### 🐛 問題修復 (Fixed)
- **修復 AI 潤飾編輯時送出舊文字的問題**：
  - 解決使用者在審閱框中打字時，按 Enter 選字或換行被全域按鍵監聽器（`localKeyMonitor`）過早攔截導致強制送出舊文字的 Bug。
  - 嚴格區隔錄音與編輯狀態：錄音時按 Enter 送出；審閱模式下按 Enter 為換行/輸入法選字，按 `⌘ + Enter` 才是確認送出。
  - 在執行送出前強制解除焦點（`makeFirstResponder(nil)`），確保輸入法與編輯器最新文字完全 Commit。

---

## [1.0.0] - 2026-08-30

### 初始發布功能
- **極速即時串流辨識**：採用 Apple 原生 `SFSpeechRecognizer` 與 `AVAudioEngine`。
- **現代毛玻璃即時懸浮 HUD**：動態音波視覺化即時反饋與文字串流。
- **全域快捷鍵與文字注入**：預設 `Option + Space`，支援 Toggle 與 Push-to-Talk 模式。
- **智慧詞庫與修正學習**：自訂替換字典、歷史紀錄學習修正、中英文自動補空格。
- **智慧剪貼簿管理**：語音紀錄、手動複製、⭐ 最愛群組（數量無限 + 自訂手動新增）。
- **多國語言切換**：繁體中文、日語、英語、法語即時快速切換。
- **本機 LLM (Ollama) 整合**：直錄模式、AI 潤飾模式、AI 語音指令模式。
