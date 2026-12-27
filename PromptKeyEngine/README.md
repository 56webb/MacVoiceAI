# PromptKeyEngine（MacVoiceAI 本地關鍵字提示詞引擎）

本目錄提供 `MacVoiceAI` 的 **PromptKey（速寫提示詞）** 本地端 AI 推論與個人化微調引擎，100% 於本機 Apple Silicon（MLX）運行，零雲端上傳。

## 環境規則
- 使用 `uv` 建立隔離虛擬環境 `.venv`（Python 3.12），不更動系統 base Python。
- `data/` 與 `.venv/` 均已加入 `.gitignore`，個人語料、回饋庫與 LoRA 權重絕不會進入版控。

## 目錄結構
- `shared_prompts.py`：訓練、評測、推論共用的 System Prompt 與 ChatML 模板。
- `pipeline/1_ingest_agy.py`：掃描本機 AGY 對話紀錄、過濾雜訊與嚴格隱私脫敏。
- `pipeline/2_synthesize.py`：建置高純度台灣繁體中文（零簡體、零支語）訓練／驗證集。
- `pipeline/3_train_lora.py`：執行本地 MLX LoRA 微調（支援初始訓練與增量回饋學習）及 Base vs LoRA 基準評測。
- `server/feedback_store.py`：SQLite + FTS5 中文 Bigram 短期記憶儲存與檢索。
- `server/mlx_daemon.py`：FastAPI + SSE 本地推論服務（KV Cache 前綴常駐、Token 級即時中斷、閒置自動釋放 RAM）。
- `tests/test_e2e_engine.py`：7 項自動化端對端驗收測試。

## 常用指令（除錯與手動維運）
```bash
cd ./PromptKeyEngine

# 1. 重新抽取並稽核 AGY 歷史語料
.venv/bin/python pipeline/1_ingest_agy.py

# 2. 重新產出訓練集
.venv/bin/python pipeline/2_synthesize.py

# 3. 手動增量微調（納入 feedback.db 最新使用習慣）
.venv/bin/python pipeline/3_train_lora.py --include-feedback

# 4. 執行全流程端對端自動化測試
.venv/bin/python tests/test_e2e_engine.py
```
