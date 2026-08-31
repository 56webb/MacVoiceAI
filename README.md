# MacVoiceAI 🎙️ `v1.1.0`
> 專為 macOS 打造的極致流暢語音輸入法與 AI 生產力助手。

結合 macOS 原生 `SFSpeechRecognizer` 即時串流語音辨識、毛玻璃動態波形 HUD、全域快捷鍵自動貼上、智慧常修字詞記憶庫，以及本機 LLM (Ollama) 去贅詞與提示詞重構功能。

---

## 🌟 功能亮點

1. **原生極速即時串流辨識**：
   - 採用 macOS 原生 `SFSpeechRecognizer` 與 `AVAudioEngine`，支援多國語言（繁中/日語/英語/法語）即時辨識。
2. **現代毛玻璃即時懸浮 HUD (Floating HUD)**：
   - 隨按隨說，動態音波視覺化即時反饋，說話同時即時預覽辨識文字流。
   - **自訂透明度**：支援 30% ~ 100% 透明度無段調整，並提供「輕透」、「平衡」、「深邃」快捷預設。
   - **HUD 快速設定**：視窗右上角隨時可點擊 `⚙️` 開啟偏好設定。
3. **全域快捷鍵與自動輸入 (Auto-Paste)**：
   - 預設快捷鍵：`Option + Space`，支援 Toggle 與 Push-to-Talk 雙模式。
   - 支援說出「**OVER**」或按 **Enter** 結束並自動貼入焦點游標處。
4. **智慧常修字詞庫與學習機制 (Correction Memory)**：
   - **自訂替換字典**：自訂同音字、英文縮寫、專有名詞對應。
   - **自動修正學習**：在「歷史紀錄」或 AI 審閱中修改文字，系統自動記錄未來學習規則。
   - **中英排版美化**：自動於中文與英文/數字之間補齊半形空格。
5. **智慧剪貼簿管理 (Clipboard Manager)**：
   - 獨立分類：語音輸入、手動複製、**⭐ 最愛群組**（數量無限 + 支援手動新增常用文字）。
6. **本地 LLM (Ollama) 生產力增強**：
   - **直錄模式 (Raw)**：0 延遲原生輸出 + 詞庫替換。
   - **AI 潤飾模式 (AI Polish)**：去除口語贅字冗詞，**重構為高品質繁體中文或結構化 Prompt（絕不擅自回答問題）**。
   - **AI 語音指令模式 (Command)**：口述指令直接由 AI 執行並貼入答案。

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
