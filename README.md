# MacVoiceAI 🎙️ `v2.2.3`
> 專為 macOS 打造的極致流暢語音輸入法、端側 AI 助手與智慧剪貼簿。

結合 macOS 原生 `SFSpeechRecognizer` 即時串流語音辨識、Double-Bezel 高級黑曜石毛玻璃 HUD、32 軌靈動流體聲浪、雙軌（AppleScript + CGEvent）游標精準文字注入、本機端側 Ollama/LLaMA 模型潤飾，以及強大的智慧剪貼簿管理。

---

## ⚡ 核心快捷鍵速查

| 功能 | 全域快捷鍵 | 操作說明 |
| :--- | :---: | :--- |
| **語音輸入** | **`⌥ Option + Space`** | 按一下開始說話，說完**再次按下**即刻貼入游標處（亦可點擊 HUD 上的「完成」） |
| **智慧剪貼簿** | **`⌥ Option + ⇧ Shift + ?`** (`⌥⇧?`) | 喚起深色毛玻璃面板，支援鍵盤 `↑` `↓` 選擇，按 **`Enter`** 直接貼入游標 |
| **取消 / 收合** | **`ESC`** | 隨時取消當前語音輸入或收合剪貼簿，並自動將焦點歸還目標文字框 |

---

## 🌟 功能亮點

1. **全新頂級視覺 HUD (媲美 Wispr Flow / Apple Intelligence)**：
   - 寬達 **620 × 360** 的大氣舒適畫布，文字畫布提供 155pt 以上寬敞空間，長句一覽無遺絕不截斷。
   - **發光呼吸游標** + **焦點自動錨點捲動**：說到哪焦點就看到哪，完全隱藏生硬原生滾動條。
   - **32 軌靈動流體聲浪 (Fluid Voice Aura)**：隨分貝呈現流體霓虹漸層躍動。
2. **零搶焦點與雙軌精準注入**：
   - HUD 嚴格遵守 `canBecomeKey: false`，呼出時絕不搶走目標輸入框焦點。
   - 採用 AppleScript System Events + CGEvent 雙軌貼上技術（延遲 150ms 游標焦點喚醒），解決跨應用程式貼空問題。
3. **智慧剪貼簿與常用 ⭐ 最愛庫**：
   - 快捷鍵 **`⌥ Option + ⇧ Shift + ?`** 隨時喚起。
   - 支援鍵盤 `↑` `↓` 上下移動高亮，按 `Enter` 瞬間貼出。
   - 支援 ⭐ 最愛置頂（無上限），可手動新增公司統編、地址或常用 Prompt。
4. **本機端側模型 (Ollama) 智慧潤飾**：
   - 支援連接本機端側 Ollama（`http://localhost:11434`），提供智慧順稿、商務風格、重點條列等離線潤飾。
   - 前置原音剪貼簿保障，確保原汁原味語音 100% 寫入剪貼簿。

---

## 🚀 快速啟動

### 1. 直接執行應用程式
專案已打包完成，您可以直接打開：
```bash
open /Users/chang/Desktop/MacVoiceAI/MacVoiceAI.app
```
或手動將 `/Users/chang/Desktop/MacVoiceAI/MacVoiceAI.app` 拖曳至您的 `/Applications`（應用程式）資料夾。

### 2. 系統權限設定（初次啟動需要）
啟動後請依 macOS 系統提示授權：
1. **麥克風**：用於即時收音。
2. **語音辨識**：用於呼叫 Apple 原生語音辨識服務。
3. **輔助使用 (Accessibility)**：用於自動模擬 `Command + V` 貼上文字至前台焦點視窗。
   - 可在狀態列選單點選「偏好設定」->「輔助使用權限」進行檢查與授權。

---

## 🛠️ 開發與建置

若您未來需要修改原始碼或重新建置：
```bash
cd /Users/chang/Desktop/MacVoiceAI

# 重新編譯並打包 .app
./scripts/bundle_app.sh
```

---

## 💡 本機 LLM (Ollama) 啟用指南（可選）

若您想要使用「AI 潤飾」或「AI 語音指令」功能：
1. 確保已安裝並啟動 [Ollama](https://ollama.com)。
2. 下載推薦模型（如 Qwen2.5 或 Llama 3）：
   ```bash
   ollama run qwen2.5
   ```
3. 在 MacVoiceAI 的 Menu Bar 點選「偏好設定」->「本機 LLM」，確認狀態顯示為「連線成功 ✓」即可切換模式使用！
