# 更新日誌 (Change Log)

所有關於 **MacVoiceAI** 專案的重大變更與版本演進皆記錄於此。

---

## [2.2.15] - 2026-10-20

### 🍦 選單列圖示改為甜筒
- App 開啟後，選單列常駐圖示由麥克風改為自繪甜筒（雙球＋餅乾杯橫紋）。
- 圖示為模板色，會跟著選單列深淺變色。系統沒有甜筒 SF Symbol，故不使用內建符號。
- 錄音進行中仍暫時顯示聲浪，結束後回到甜筒。

---

## [2.2.14] - 2026-10-20

### 🐛 剪貼簿打開時按 ESC 不會關閉
- `NSPanel` 預設 `becomesKeyOnlyIfNeeded`，視窗沒有真正取得鍵盤，ESC 送到其他 App。
- 搜尋框聚焦時，系統把 ESC 當成結束輸入而吞掉。
- 改為面板可成為 key window，並在文字框之前攔截 ESC；另加本地／全域監聽作備援。
- 正在看完整預覽時，第一次 ESC 只關預覽，再按一次才關閉剪貼簿。

---

## [2.2.13] - 2026-10-20

### 🎨 語音 HUD 與剪貼簿改為灰黑銀透明
- 拿掉青綠、黃色、薄荷綠。語音面板與智慧剪貼簿共用 `VoicePalette`。
- 深色毛玻璃疊石墨黑，外框細銀線；聲浪、錄音狀態、選取列、主按鈕改為銀白／金屬銀漸層。
- 錯誤提示與最愛標記也收進同一套銀色，不再用警示黃。

---

## [2.2.12] - 2026-10-18

### 🎨 專屬 App Icon
- 新增黑曜石＋青綠聲浪麥克風圖示（`Assets/MacVoiceAI.icns`），已寫入 `.app` 的 `CFBundleIconFile`。
- `bundle_app.sh` 打包時會自動嵌入圖示。

---

## [2.2.11] - 2026-10-18

### ✨ 智慧剪貼簿：1–9 貼上、預覽、拖曳排序、匯出／匯入
- **數字鍵 1–9**：目前列表前 9 筆可一鍵貼上（搜尋框輸入時不攔截）。
- **完整預覽**：點眼睛或按 `Space` 查看全文，`↵` 貼上、`ESC` 關閉預覽。
- **最愛拖曳排序**：最愛分頁可拖曳調整順序（順序會保存）。
- **匯出／匯入最愛**：頂部選單輸出／讀入 JSON，換電腦可帶走常用句；匯入自動略過重複。

---

## [2.2.10] - 2026-10-18

### 🎨 語音視窗加寬 & 剪貼簿版面整理
- 語音 HUD 寬度由 560 → **720**，文字區加高，長句更好讀。
- 智慧剪貼簿加寬至 620，分類改為精簡標籤＋數量徽章，減少擁擠感。

---

## [2.2.9] - 2026-10-18

### ✨ 語音指令 OVER = 確認正確並直接貼上
- 錄音中說出句尾 **OVER**，視為內容正確：自動去掉 OVER、略過修改步驟，立刻貼到游標處。
- 避免誤觸：僅在獨立單字 OVER（非 overall 等）出現於句尾時觸發；同一輪錄音只觸發一次。
- HUD 提示同步更新：「說 OVER 直接貼上」。

---

## [2.2.8] - 2026-10-18

### ✨ 說完可先改字，再按 ⌥Space 貼上
- **新流程**：`⌥ Space` 開始 → 再說一次結束並進入「可修改後貼上」→ 在 HUD 內直接編輯 → 再按 `⌥ Space`（或「貼上」）才注入游標。
- 審閱階段 HUD 會暫時取得鍵盤焦點以便改字；貼上時交回目標 App。
- ESC 仍可隨時取消；長按說話模式放開後同樣先進入審閱，不直接貼上。

---

## [2.2.7] - 2026-10-18

### 🐛 ESC 取消失效 & AI 潤飾缺字
- **ESC 可關閉 HUD**：語音面板為不搶焦點設計，原先 `cancelOperation` 收不到按鍵；改在顯示期間啟用全域／本地 ESC 監聽，按 ESC 即取消。
- **AI 潤飾防缺字**：改走 Ollama `/api/chat`（system／user 分離）、強化「禁止刪減實質內容」提示詞、清掉引號／前言包裝；若輸出明顯過短或遺失數字則自動回退原文。中文場景預設優先選 Qwen。

---

## [2.2.6] - 2026-10-18

### ✨ UI/UX：讓語音輸入與設定更好上手
- **語音 HUD**：精簡版面、顯示即時字數、空白時提示快捷鍵；結束後依序顯示「整理中 → 貼上中 → 已貼上」再收合，按鈕在處理中會鎖定避免重複送出。
- **選單列重整**：語言／觸發方式／快捷鍵改為子選單；**補上「按一下開關／長按說話」觸發模式入口**；輔助使用與麥克風權限狀態一眼可見。
- **智慧剪貼簿**：空狀態改為可行動導引（含一鍵新增最愛），底部快捷鍵提示改為清楚的按鍵晶片。

---

## [2.2.5] - 2026-10-17

### 🐛 修復：說完話後游標處無法自動貼上
- **修飾鍵殘留**：`⌥ Option + Space` 結束時若 ⌥ 仍按著，`combinedSessionState` 的 Cmd+V 會變成 ⌥⌘V 而貼不上；改為等待修飾鍵釋放，並改用 `privateState` 發送乾淨 ⌘V。
- **貼上策略調整**：有輔助使用權限時優先單次 CGEvent；否則才走 AppleScript，且以目標 App 的 Unix PID 強制設為 frontmost，避免「腳本成功但貼到錯地方／沒貼上」。
- **維持單次貼上**：仍只走一條路徑，不會回到三重貼上問題。

---

## [2.2.4] - 2026-09-12

### 🐛 核心修復：徹底解決語音輸入自動貼上三次之問題 (Fix Triple-Paste Bug)
- **解耦 AppleScript 與 CGEvent 互斥備援機制**：
  - 原先在 AppleScript 成功執行後，仍無條件調用 `executeCleanCmdV()`。現改為 AppleScript 成功即直接完成並返回，僅在缺乏自動化權限或出錯時才啟用 CGEvent 備援。
- **消除 CGEvent 雙重 EventTap 派發**：
  - 移除了 `executeCleanCmdV()` 中同時對 `.cghidEventTap` 與 `.cgSessionEventTap` 派發按鍵事件的冗餘邏輯，鎖定單一 HID 派發，杜絕重複鍵盤事件產生。

---

## [2.2.3] - 2026-09-12

### ⚡ 快捷鍵客製化 (HotKey Customization)
- **智慧剪貼簿全域快捷鍵正式更新為 `⌥ Option + ⇧ Shift + ?` (`⌥⇧?`)**：
  - 底層對應鍵碼 `kVK_ANSI_Slash (0x2C)` 搭配 `optionKey | shiftKey`。
  - 選單列圖示與剪貼簿面板底部提示動態同步更新為 `⌥⇧?`。
  - 語音快捷鍵依然嚴格保持為 `⌥ Option + Space`，兩套快捷鍵分工明確、互不干擾。

---

## [2.2.2] - 2026-09-12

### 🎨 頂級視覺重塑與焦點跟隨 (Visual Redesign & Focus Tracking)
- **實體視窗與文字畫布大幅加大**：
  - 突破外層 AppKit `NSPanel` 寫死高度的限制，將視窗尺寸擴大至 **`620 × 360`**。
  - 文字畫布提供高達 155pt 以上的寬敞空間，長句一覽無遺絕不截斷。
  - 加入 `.scrollIndicators(.hidden)`，徹底根除粗糙生硬的原生灰色滾動條。
- **即時呼吸游標與焦點自動錨點跟隨**：
  - 在即時文字末尾加入淡青色呼吸發光游標（Pulsing Accent Cursor，0.55s 週期）。
  - 整合 `ScrollViewReader` 與底部錨點，文字湧出時以 0.12s 絲滑動畫自動向下對齊最新文字與游標。
- **UI 視覺全面現代化高級翻新 (媲美 Wispr Flow / Apple Intelligence)**：
  - 告別細碎雜訊小點，改為 **32 軌靈動流體聲浪 (Fluid Voice Aura)**。
  - 告別生硬黑方塊，改為 **Double-Bezel 雙層黑曜石畫布** 與 1px 純白微光漸層邊框。
  - 底部操作按鈕重新排版：黑曜石磨砂按鈕 + 薄荷翡翠到深湖藍高奢微光漸層主按鈕。

---

## [2.2.1] - 2026-09-12

### ⌨️ 操作手感與鍵盤導航升級 (Keyboard Navigation & UX Polish)
- **消除按鈕標籤歧義**：完成按鈕由 `完成輸入 (↵)` 改為明確的 `完成 (⌥空白鍵)`，與 `OPT + SPACE` 緊密連動。
- **剪貼簿支援鍵盤箭頭選擇 + Enter 直接貼上**：
  - 面板支援使用鍵盤 `↓` / `↑` 上下移動高亮選取條目。
  - 按下 `Enter` 鍵立即將選中文字打入游標處。
  - 按 `ESC` 退出時主動將焦點喚醒歸還給目標視窗。
- **消除語音碎片字污染手動複製歷史**：
  - 移除錄音過程中的頻繁剪貼簿寫入，只在完成時一次性寫入完整句子，徹底杜絕「測」、「測試測試」等中間字。

---

## [2.2.0] - 2026-09-12

### 📋 智慧剪貼簿全面復原 (Smart Clipboard Restoration)
- **獨立懸浮毛玻璃剪貼簿面板**：隨時喚起，支援 ESC 一鍵收合，不奪取焦點。
- **完整歷史分類與 ⭐ 最愛庫**：
  - ⭐ 最愛常用群組（數量無上限，排首位），支援手動新增統編/地址/Prompt。
  - 自動分類：全部、語音輸入（最新 20 筆）、外部複製（最新 20 筆）。
  - 點擊任一項目即透過雙軌貼上技術直接打入游標處並同步系統剪貼簿。

---

## [2.1.1] - 2026-09-12

### 🛠️ 雙軌文字注入與快捷鍵強化 (Dual-Track Injection & Fast HotKey)
- **預設快捷鍵改為 `⌥ Option + Space`**。
- **AppleScript System Events + CGEvent 雙軌貼上**：延遲 150ms 游標焦點喚醒，解決跨應用程式貼空問題。
- **前置無條件剪貼簿寫入保障**：確保說話文字第一時間 100% 寫入剪貼簿，杜絕複製失敗。

---

## [2.1.0] - 2026-09-12

### 🤖 本地端側模型連接 (Local LLM Integration)
- 連接本機 Ollama 端側伺服器（`http://localhost:11434`）。
- 支援智慧順稿、商務風格、重點條列等離線潤飾模式。

---

## [2.0.0] - 2026-09-12

### ⚡ 極致純粹化大重構 (The Clean Rebuild)
- 刪除 8 個臃腫累贅檔案，重構為極簡單一懸浮毛玻璃視窗架構。
- 實作 `NonActivatingPanel (canBecomeKey: false)`，徹底根絕搶焦點問題。

---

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
