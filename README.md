<div align="center">

# MacVoiceAI × PromptKey

**100% Local Offline Voice Dictation, Real-Time Prompt Expansion & Smart Clipboard for Apple Silicon macOS**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20%28Sonoma%29-000000?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%20%7C%20M2%20%7C%20M3%20%7C%20M4-333333?style=flat-square&logo=apple&logoColor=white)](https://github.com/56webb/MacVoiceAI)
[![Engine](https://img.shields.io/badge/Engine-Apple%20MLX%20%2B%20Qwen3--4B-0A84FF?style=flat-square)](https://github.com/ml-explore/mlx-lm)
[![Zero Ollama](https://img.shields.io/badge/Ollama-Not%20Required%20%28Optional%29-2EA043?style=flat-square)](#-進階開發者參考)
[![License](https://img.shields.io/badge/License-Source--Available%20Non--Commercial-D97706?style=flat-square)](./LICENSE)

[實機展示](#-實機展示) · [三大核心模組](#-三大核心模組) · [系統架構](#-系統架構) · [快速安裝與建置](#-快速安裝與建置) · [API 與進階參考](#-進階開發者參考) · [隱私承諾](#-隱私與資安承諾) · [授權規則](#-使用規則與授權條款)

</div>

---

## Overview / 專案簡介

**MacVoiceAI** is a native SwiftUI + Apple MLX productivity suite built exclusively for Apple Silicon Macs. It combines three 100% local, privacy-first workflows in a single lightweight menu bar application—powered by a shared `Qwen3-4B-Instruct-2507-4bit` Metal inference daemon with **zero cloud dependency and no Ollama required**:

- **PromptKey (`⌥ Option + K`)**: A resizable Spotlight-style floating HUD that reads your active foreground window context (via Accessibility, native text reader, or Vision OCR) and expands terse keywords—even `O X` or `too long, cut in half`—into high-precision, structured prompts in ~200ms, pasting straight back with `Tab`.
- **VoiceAI (`⌥ Option + V`)**: Local speech-to-text dictation paired with built-in MLX 4B post-processing (Light Polish, Business Tone, Bullet Points, English Translation) and optional Ollama backend support.
- **Smart Clipboard (`⌥ Option + /`)**: Instant frosted-glass clipboard history with keyboard-first search and paste.

**MacVoiceAI** 是專為 Apple Silicon Mac（M1–M4）打造的原生 SwiftUI × Apple MLX 本地生產力套件。將「即時關鍵字提示詞引擎（**PromptKey**）」、「離線語音聽寫與 4B 潤飾（**VoiceAI**）」以及「**智慧剪貼簿**」整合於單一輕量常駐 App 中。全套核心推論共享同一個本機 `Qwen3-4B-Instruct-2507-4bit` Metal 引擎——**免連雲端、免裝 Ollama，0 額外記憶體重複佔用**，讓你在安靜辦公室打幾個關鍵字、或方便說話時直接口述，都能以毫秒級延遲產出高品質道地台灣繁體中文內容。

---

## 📸 實機展示

### 1. 領域專家手動鎖定 ＋ 不貼入幽靈補完晶片（`⌘1～3`）
僅輸入兩個字「按鈕」，系統即結合前景畫面與 **UI 專家規則**展開完整設計指令；底部黃色「幽靈補完晶片」即時提示可補強維度（按 `⌘1～3` 一鍵套用重算，未點擊時按 `Tab` 貼出**絕不包含提示文字**）。

<p align="center">
  <img src="./docs/images/promptkey-ui-expert.jpg" alt="PromptKey UI 專家模式與幽靈補完晶片" width="880" />
</p>

### 2. L0 毫秒級畫面感知 ＋ 程式專家模式
透過 66ms 本機上文擷取與**程式專家**規範，自動補齊基準量測、風險分級與「確認前不擅自修改程式碼」等工程護欄。

<p align="center">
  <img src="./docs/images/promptkey-code-expert-l0.jpg" alt="PromptKey 程式專家與 L0 畫面感知" width="880" />
</p>

### 3. 一鍵切換「精簡版 / 詳細條列版」（`⇧ Shift + Tab`）
按下 `⇧ Tab` 即可即時切換為結構化 1/2/3 條列規格輸出，搭配 L2 主欄 Vision OCR 精準擷取前景內容。

<p align="center">
  <img src="./docs/images/promptkey-detailed-mode.jpg" alt="PromptKey 詳細條列版輸出" width="880" />
</p>

### 實戰轉換效果對照（Before → After）

| 使用情境 | 你輸入／口述的內容 | MacVoiceAI 本地 4B 即時輸出 |
| :--- | :--- | :--- |
| **關鍵字展開（除錯）** | `mac 變頓 查原因 別改設定` | 我在 Mac 上遇到變頓的狀況，請幫我從底層程式碼、系統日誌與近期更新紀錄交叉排查可能的根因，並列出詳細分析讓我討論確認，確認前不擅自修改任何設定或檔案。 |
| **看懂畫面極簡回覆** | （上文有 2 個方案）`O X` | 第 1 項我同意執行，請依建議進行；第 2 項暫時先不採用，請維持現狀。 |
| **語音順稿（VoiceAI）** | `嗯那個明天下午3點半要跟王經理開會討論 MacVoiceAI v2.3 的上線進度然後預算大概是 15000 元這樣子` | 明天下午3點半要跟王經理開會討論 MacVoiceAI v2.3 的上線進度，預算約15000元。 |
| **語音商務書信（VoiceAI）** | `幫我跟林小姐說一下這禮拜五下午兩點合約要先簽好不然下週一沒辦法撥款` | 敬請轉告林小姐，本週五下午兩時需先行完成合約簽署，否則將於下週一無法辦理撥款事宜。 |

---

## 🧩 三大核心模組

### 1. PromptKey 速寫提示詞（`⌥ Option + K`）
- **三層本地畫面感知（L0 / L1 / L2）與防串台保護**：
  - **L1（5～15ms）**：透過 macOS Accessibility API 直讀反白文字與焦點欄位。
  - **L0（~20ms）**：專屬對話純文直讀，嚴格隔離工作目錄，多視窗活躍時自動以主欄 2-gram OCR 指紋核對鎖定眼前視窗。
  - **L2（~150ms）**：ScreenCaptureKit 單一視窗擷取 ＋ Apple Vision Neural Engine OCR，自動濾除左右側欄與工具列雜訊。
  - 支援 **300～3,000 字即時滑桿**（頭 25%＋尾 75% 長文保留）與「5 合 1 上下文意圖泛化」（支援 `O X`、`1讚 2先pass`、`最省錢那個`、`太長砍一半 換表格`、`下一步`）。
- **7 大領域專家與互動式補完**：內建除錯、程式開發、UI 設計、AI 生圖、AI 修圖、AI 影片、文案研究 7 大台灣繁中專家規則，支援頂部下拉選單手動鎖定、底部 `⌘1～3` 幽靈晶片，以及生圖／修圖／影片專屬「**＋ 視覺參數列**」（單選互斥比例、鏡頭、布光、構圖）。
- **流暢桌面體驗**：8 方向自由縮放並記憶尺寸（`540×380`～`1180×860`）、多行輸入框拖曳調高、誤觸關閉自動保留草稿（`⌘K` 或 `Tab` 貼出才清空）、完整注音／倉頡組字保護（`hasMarkedText`）。

### 2. VoiceAI 語音聽寫與 4B 潤飾（`⌥ Option + V`）
- **雙模式觸發**：支援「點按切換（Toggle）」與「長按說話（Push-to-Talk）」，並可於原生 5 分頁設定頁切換辨識語言。
- **預設內建 MLX 4B 潤飾（完全免裝 Ollama）**：直接複用常駐於 GPU 記憶體的 `Qwen3-4B`（透過獨立端點 `POST /api/polish`），**0 額外記憶體、免冷啟動**；支援 4 種風格：
  - `智慧順稿`（去贅字、修正標點、防缺字與數字保留檢查）
  - `商務專業`（正式得體書信語氣、嚴禁捏造未提及日期與數字）
  - `條列要點`（濃縮為 `• ` 條列清單）
  - `翻譯英文`（保留專有名詞與技術術語）
- **保留 Ollama 選配**：進階用戶仍可在設定頁（`⌘ ,`）一鍵切換為自訂本機 Ollama 模型。

### 3. 智慧剪貼簿與原生設定中心（`⌥ Option + /`、`⌘ ,`）
- **毛玻璃剪貼簿面板**：自動記錄文字與語音潤飾歷史，支援鍵盤上下選取與 `Enter` 一鍵貼回。
- **5 分頁原生設定視窗（`⌘ ,`）**：集中管理情境模式（辦公室靜音／完整雙開／純語音）、PromptKey 參數、VoiceAI 引擎切換、本機模型休眠策略（5～60 分鐘自動卸載回 **0 MB RAM**）與系統權限狀態。

---

## 🏗️ 系統架構

```mermaid
flowchart LR
    subgraph App["MacVoiceAI.app (SwiftUI 原生桌面應用)"]
        HK["全域快捷鍵管理器<br/>⌥K / ⌥V / ⌥/"]
        PKUI["PromptKey 懸浮面板<br/>草稿保留 / 專家選單 / 幽靈晶片"]
        VUI["VoiceAI 語音聽寫 HUD<br/>原生語音辨識 + 4 種潤飾模式"]
        SC["三層畫面感知引擎<br/>L1 AX / L0 純文 / L2 Vision OCR"]
        LLM["LocalLLMClient<br/>預設內建 MLX 4B / 選配 Ollama"]
    end

    subgraph Daemon["PromptKeyEngine (127.0.0.1:18421 · Python uv .venv)"]
        API["FastAPI 本地伺服端<br/>SSE 串流 + Token 級即時中斷"]
        GPU["單一 Metal GPU 安全鎖<br/>MLX Qwen3-4B-Instruct-2507-4bit"]
        KV["雙層 KV Cache<br/>System 前綴 + 單次畫面 Session"]
        DB["SQLite FTS5 個人記憶庫<br/>冪等去重 + 背景增量 LoRA"]
    end

    HK --> PKUI
    HK --> VUI
    PKUI --> SC
    SC -->|"記憶體內脫敏上文"| PKUI
    PKUI -->|"POST /api/predict (SSE)"| API
    VUI --> LLM
    LLM -->|"POST /api/polish (獨立推論)"| API
    API --> GPU
    GPU <--> KV
    API <--> DB
```

---

## 🛠️ 快速安裝與建置

### 環境需求

| 項目 | 最低需求 | 建議配置 |
| :--- | :--- | :--- |
| **硬體架構** | Apple Silicon（M1 / M2 / M3 / M4） | 16 GB Unified Memory 以上 |
| **作業系統** | macOS 14.0 (Sonoma) | macOS 15+ |
| **開發工具** | Xcode Command Line Tools、[`uv`](https://docs.astral.sh/uv/) | Python 3.11 或 3.12（由 `uv` 自動管理） |
| **磁碟空間** | 約 3.0 GB（首次啟動自動下載 `Qwen3-4B-Instruct-2507-4bit` 權重） | 預留 5 GB 以上 |
| **Ollama** | **不需要**（內建 MLX 4B 即開即用） | 僅自訂其他本地模型時選配 |

### Step 1：複製專案並建立獨立 Python MLX 環境（使用 `uv`）

```bash
git clone https://github.com/56webb/MacVoiceAI.git
cd MacVoiceAI/PromptKeyEngine

# 使用 uv 建立隔離虛擬環境並依 pyproject.toml 安裝依賴（不汙染系統 Python）
uv venv .venv --python 3.12
source .venv/bin/activate
uv pip install -e .
```

### Step 2：編譯、打包並啟動 `MacVoiceAI.app`

```bash
# 回到專案根目錄
cd ..

# 編譯 Release 版本並封裝為 .app（腳本會自動完成編譯、封裝與簽署）
bash ./scripts/bundle_app.sh
open ./MacVoiceAI.app
```

> 首次喚出 PromptKey 或語音潤飾時，本機引擎會自動從 Hugging Face 下載 `mlx-community/Qwen3-4B-Instruct-2507-4bit`（約 2.5 GB）至本機快取，下載完成後即可 100% 離線運作。

### Step 3：首次啟動 macOS 權限設定

前往 **系統設定 → 隱私權與安全性**，依實際需要勾選對應權限：

| 系統權限 | 必要程度 | 影響功能（未授權時之行為） |
| :--- | :---: | :--- |
| **輔助使用（Accessibility）** | **必開** | 按 `Tab` 自動貼回原視窗、全域快捷鍵監聽與 L1 焦點文字擷取 |
| **螢幕錄製（Screen Recording）** | 建議開啟 | L2 單一視窗截圖 ＋ Apple Vision OCR（若不開仍可使用純關鍵字模式） |
| **麥克風與語音辨識** | 按需開啟 | 僅在使用 VoiceAI 語音聽寫（`⌥ Option + V`）時需要 |

---

## 📚 進階開發者參考

<details>
<summary><strong>⌨️ 完整快捷鍵速查表（點擊展開）</strong></summary>

#### 全域快捷鍵（統一 `⌥ Option` 修飾鍵家族）
| 快捷鍵 | 功能 |
| :--- | :--- |
| `⌥ Option + K` | 喚醒／收合 PromptKey 速寫提示詞面板 |
| `⌥ Option + V` | 啟動／結束 VoiceAI 語音聽寫（可於設定頁切換為長按模式） |
| `⌥ Option + /` | 喚醒智慧剪貼簿歷史面板 |
| `⌘ ,` | 開啟原生 5 分頁設定視窗 |

#### PromptKey 面板內操作
| 快捷鍵 | 功能 |
| :--- | :--- |
| `Tab` | 一鍵貼回原本前景視窗並清空草稿 |
| `⇧ Shift + Tab` | 即時切換「精簡版」與「詳細條列版」 |
| `⌘ 1` / `⌘ 2` / `⌘ 3` | 一鍵套用底部幽靈補完晶片並立即重算（支援數字鍵盤） |
| `⌘ E` | 單次開關前景畫面感知上文 |
| `⌘ ↵` | 進入微調編輯模式（微調後再按 `⌘ ↵` 貼出並記錄高權重學習） |
| `⌘ K` | 一鍵清空目前草稿 |
| `Esc` | 收合視窗（**保留打到一半的草稿**，下次喚醒直接續寫） |

</details>

<details>
<summary><strong>🔌 本地 MLX 推論引擎 HTTP API 規格（<code>127.0.0.1:18421</code>）</strong></summary>

所有端點僅監聽本機迴路位址 `127.0.0.1`，不對外網開放：

| Method | Endpoint | 用途說明 |
| :--- | :--- | :--- |
| `GET` | `/api/health` | 查詢模型載入狀態、GPU 記憶體佔用（MB）、休眠倒數與記憶庫統計 |
| `POST` | `/api/predict` | PromptKey 即時關鍵字展開（Server-Sent Events 串流，支援 `screen_context` 與 `domain_override`） |
| `POST` | `/api/polish` | VoiceAI 語音潤飾專用端點（複用已載入 4B 模型，獨立推論、不汙染 PromptKey KV Cache） |
| `POST` | `/api/cancel` | 立即發送 Token 級中斷訊號，停止進行中的舊生成 |
| `POST` | `/api/context/prepare` | 預先計算畫面感知上文之 Session KV Cache（背景暖機） |
| `POST` | `/api/context/clear` | 關閉浮動視窗時即刻清除記憶體中的 Session KV Cache |
| `POST` | `/api/feedback` | 寫入使用者最終貼上／微調紀錄（支援 `idempotency_key` 與 10 分鐘時間窗雙重冪等去重） |
| `POST` | `/api/unload` | 手動立即卸載 GPU 模型並釋放 Unified Memory 至 0 MB |

</details>

<details>
<summary><strong>❓ 常見問題 FAQ（點擊展開）</strong></summary>

- **Q：沒有安裝 Ollama 可以使用這個專案嗎？**  
  **可以，100% 完整可用！** PromptKey 提示詞引擎與 VoiceAI 語音潤飾皆預設直接使用內建 Apple MLX `Qwen3-4B` 引擎，完全不需要安裝 Ollama。Ollama 僅保留作為進階用戶的選配後端。
- **Q：常駐在背景會不會很吃記憶體或拖慢 Mac？**  
  推論載入時約佔 `2.26 GB` Unified Memory；內建閒置自動卸載機制（預設 15 分鐘，可在設定頁調整為 5～60 分鐘），休眠後即刻釋放至 **0 MB RAM**，下次喚醒自動重新載入。
- **Q：畫面感知會不會把我的聊天紀錄拿去訓練或混入其他視窗？**  
  不會。畫面感知上文僅存於單次開啟的記憶體與 GPU Session KV Cache，**關閉浮動視窗即刻清空**，且系統會標記 `used_screen_context = true` 將其排除於 FTS5 通用記憶與 LoRA 訓練集之外；多視窗同時開啟時亦會透過主欄指紋核對防止串台。

</details>

---

## 🔒 隱私與資安承諾

- **100% 本地離線執行**：模型推論、Vision OCR、語音辨識與 SQLite 回饋資料庫皆於本機完成，絕不將螢幕畫面或個人文字上傳至任何雲端伺服器。
- **敏感視窗自動黑名單**：系統自動略過 1Password、Bitwarden、Keychain Access、系統設定等密碼與安全管理視窗，不執行任何擷取。
- **記憶體內即時脫敏**：上文送入本地推論前，會先於記憶體內自動遮蔽常見金鑰格式、JWT、Bearer Token、Email、信用卡號與手機號碼。
- **零殘留上文隔離**：畫面感知內容隨視窗關閉立即銷毀，絕不汙染個人長期記憶庫或增量微調資料集。

---

## 📜 使用規則與授權條款

本專案採用 **Source-Available 個人與非商業授權**，完整條文請詳閱 [LICENSE](./LICENSE)：

| 類別 | 具體規則 |
| :--- | :--- |
| **✅ 允許事項** | 個人免費下載、本機編譯與日常使用；閱讀原始碼、研究 MLX / SwiftUI / Vision OCR 架構與個人非商業修改；透過 GitHub Issues 或 Pull Request 參與社群回報與改進。 |
| **❌ 禁止事項** | 未經作者書面授權，禁止任何形式之商業販售、付費重打包分發（`.app` / `.dmg`）、改作為付費 SaaS / API 服務、企業商業發行，或移除 [LICENSE](./LICENSE) 與原作者版權標示。 |

> 如需企業導入、客製化整合或商業授權洽談，請透過 GitHub 專案頁面聯繫作者（`56webb`）。

---

## License & Disclaimer (English)

This project is released under a **Source-Available Personal & Non-Commercial License** (see [LICENSE](./LICENSE) for full terms).

- **Permitted**: Free personal use, local compilation, educational research, non-commercial personal modification, and community issue/PR contributions.
- **Prohibited (without prior written consent)**: Commercial sale, paid redistribution or repackaging (`.app` / `.dmg`), offering this software or derivative works as a paid SaaS/API service, or removing copyright notices and the [LICENSE](./LICENSE) file.

**Disclaimer**: This software is provided **"AS IS"**, without warranty of any kind, express or implied, including but not limited to fitness for a particular purpose or compatibility with specific macOS/hardware versions. Users are responsible for maintaining their own local data and backups. For commercial licensing or enterprise inquiries, please contact the author (`56webb`) via GitHub.
