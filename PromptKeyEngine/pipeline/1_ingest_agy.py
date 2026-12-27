#!/usr/bin/env python3
"""
Phase 1：本機 Antigravity (AGY) 歷史提示詞抽取、雜訊過濾與嚴格隱私脫敏。

輸出檔案：
  - data/agy_prompts_clean.jsonl     清洗後的乾淨提示詞資料集
  - data/agy_prompts_preview.txt     人類可讀預覽檔（供人工審查）
  - data/privacy_audit_report.md     隱私脫敏與殘留機密自動稽核報告
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

# 預設掃描的 AGY 本機對話紀錄根目錄
DEFAULT_SCAN_DIRS = [
    ("antigravity", Path.home() / ".gemini/antigravity/brain"),
    ("antigravity-ide", Path.home() / ".gemini/antigravity-ide/brain"),
    ("antigravity-cli", Path.home() / ".gemini/antigravity-cli/brain"),
    ("jetski", Path.home() / ".gemini/jetski/brain"),
    ("app-support", Path.home() / "Library/Application Support/Antigravity"),
]

# 使用 CJK 相容的 Lookaround 邊界（避免中文緊接 Email/Key 時 \b 失效）
SECRET_PATTERNS: list[tuple[str, re.Pattern[str], str]] = [
    (
        "openai_or_anthropic_key",
        re.compile(r"(?<![A-Za-z0-9_\-])sk-[A-Za-z0-9_\-]{16,}(?![A-Za-z0-9_\-])"),
        "{{API_KEY}}",
    ),
    (
        "google_api_key",
        re.compile(r"(?<![A-Za-z0-9_\-])AIza[0-9A-Za-z\-_]{20,}(?![A-Za-z0-9_\-])"),
        "{{API_KEY}}",
    ),
    (
        "github_token",
        re.compile(r"(?<![A-Za-z0-9_\-])(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}(?![A-Za-z0-9_\-])"),
        "{{TOKEN}}",
    ),
    (
        "aws_access_key",
        re.compile(r"(?<![A-Za-z0-9])AKIA[0-9A-Z]{16}(?![A-Za-z0-9])"),
        "{{AWS_KEY}}",
    ),
    (
        "jwt_token",
        re.compile(
            r"(?<![A-Za-z0-9_\-])eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}(?![A-Za-z0-9_\-])"
        ),
        "{{JWT}}",
    ),
    (
        "bearer_token",
        re.compile(r"(?i)(?<![A-Za-z])Bearer\s+[A-Za-z0-9\-._~+/]+=*"),
        "Bearer {{TOKEN}}",
    ),
    (
        "generic_secret_kv",
        re.compile(
            r'(?i)(?<![A-Za-z0-9_])(api[_-]?key|secret|access[_-]?token|refresh[_-]?token|password|passwd|anon[_-]?key|service[_-]?role[_-]?key)(\s*[:=]\s*["\']?)[A-Za-z0-9_\-\.]{12,}(["\']?)'
        ),
        r"\1\2{{SECRET}}\3",
    ),
    (
        "email",
        re.compile(r"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?![A-Za-z0-9.-])"),
        "{{EMAIL}}",
    ),
    (
        "private_ip",
        re.compile(
            r"(?<!\d)(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})(?!\d)"
        ),
        "{{PRIVATE_IP}}",
    ),
    (
        "url_sensitive_query",
        re.compile(r"(?i)([?&](?:token|key|api_key|secret|auth|session|code|password)=)[^&\s]+"),
        r"\1{{REDACTED}}",
    ),
    (
        "line_oa_handle",
        re.compile(r"(chat\.line\.biz/account/)@[A-Za-z0-9_\-]+"),
        r"\1{{ACCOUNT}}",
    ),
    (
        "mac_user_home_path",
        re.compile(r"/Users/[A-Za-z0-9._\-]+/"),
        "/Users/{{USER}}/",
    ),
    (
        "nas_volume_path",
        re.compile(r"/Volumes/[A-Za-z0-9._\-]+/"),
        "/Volumes/{{VOLUME}}/",
    ),
    (
        "long_order_or_ref_id",
        re.compile(r"(?<!\d)\d{12,}(?!\d)"),
        "{{ORDER_ID}}",
    ),
]

CODE_BLOCK_RE = re.compile(r"```[\s\S]*?```", re.MULTILINE)
USER_REQ_RE = re.compile(r"<USER_REQUEST>\s*([\s\S]*?)\s*</USER_REQUEST>")
AT_FILE_REF_RE = re.compile(r"@\[[^\]]+\]")
PURE_URL_RE = re.compile(r"^https?://\S+$")

# 判定為「非真人日常提問」的雜訊特徵
PASTED_AI_REPORT_MARKERS = [
    "▸ Thought for",
    "DEBUG 報告",
    "檢查報告（",
    "複驗（",
    "測試過程中的所有測試",
    "瀏覽器工具狀態：",
    "檔案位置 專案內：",
    "已啟用 iPhone 手機裝置模擬",
    "專案交接文件：",
    "給接手 AI 的說明：",
]

AGENT_PHRASING_MARKERS = [
    "the user wants",
    "the user likes",
    "the user asked",
    "your task is to",
    "return a concise summary",
    "return the exact",
    "you are a ",
    "do not modify any files",
]


def collect_transcripts(exclude_conv_ids: set[str]) -> list[tuple[str, str, Path]]:
    """搜尋本機所有 AGY transcript 檔案，優先採用 transcript_full.jsonl。"""
    results: list[tuple[str, str, Path]] = []
    seen_paths: set[Path] = set()

    for label, base in DEFAULT_SCAN_DIRS:
        if not base.exists():
            continue
        for conv_dir in sorted(base.iterdir()):
            if not conv_dir.is_dir():
                continue
            conv_id = conv_dir.name
            if conv_id in exclude_conv_ids:
                continue
            logs_dir = conv_dir / ".system_generated" / "logs"
            full_p = logs_dir / "transcript_full.jsonl"
            short_p = logs_dir / "transcript.jsonl"
            chosen = (
                full_p
                if full_p.exists() and full_p.stat().st_size > 0
                else (short_p if short_p.exists() and short_p.stat().st_size > 0 else None)
            )
            if chosen and chosen not in seen_paths:
                seen_paths.add(chosen)
                results.append((label, conv_id, chosen))
    return results


def detect_subagent_ids(convs: list[tuple[str, str, Path]]) -> set[str]:
    """透過父對話紀錄中的 conversationId 參考，自動辨識子代理對話。"""
    subagent_ids: set[str] = set()
    p1 = re.compile(r'"conversationId"\s*:\s*"([0-9a-f\-]{36})"')
    p2 = re.compile(r'\\"conversationId\\"\s*:\s*\\"([0-9a-f\-]{36})\\"')
    for _, conv_id, path in convs:
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        if "conversationId" not in text:
            continue
        for pat in (p1, p2):
            for m in pat.finditer(text):
                cid = m.group(1)
                if cid != conv_id:
                    subagent_ids.add(cid)
    return subagent_ids


def extract_user_text(raw: str) -> str:
    """若有 <USER_REQUEST> 標籤則擷取其內部文字。"""
    m = USER_REQ_RE.search(raw)
    return m.group(1).strip() if m else raw.strip()


def sanitize_text(text: str, mask_stats: Counter[str]) -> str:
    """將程式碼塊改為 {{CODE}}，並全面遮蔽各類金鑰、Token、Email、IP 與本機路徑。"""
    code_hits = len(CODE_BLOCK_RE.findall(text))
    if code_hits:
        mask_stats["code_blocks"] += code_hits
        text = CODE_BLOCK_RE.sub("{{CODE}}", text)

    for name, pattern, repl in SECRET_PATTERNS:
        matches = pattern.findall(text)
        if matches:
            mask_stats[name] += len(matches)
            text = pattern.sub(repl, text)

    # 正規化連續空白行
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def classify_noise(text: str, conv_id: str, subagent_ids: set[str]) -> str | None:
    """若判定為雜訊或非真人提示詞，回傳原因標籤；否則回傳 None。"""
    if conv_id in subagent_ids:
        return "subagent_conversation"

    lower = text.lower()
    cjk_count = len(re.findall(r"[\u4e00-\u9fff]", text))
    if any(m in lower for m in AGENT_PHRASING_MARKERS) and cjk_count < 6:
        return "agent_phrasing"

    if text.startswith("請執行「") and ("每小時檢查" in text or "嚴格遵守以下步驟" in text):
        return "cron_automation_prompt"

    if "Trajectory ID:" in text or "Error: agent executor error" in text or text.startswith("-- 修復線上"):
        return "raw_error_or_sql_dump"

    if PURE_URL_RE.match(text.strip()):
        return "pure_url_only"

    if any(m in text for m in PASTED_AI_REPORT_MARKERS):
        return "pasted_ai_report_or_handoff"

    # 過濾直接複製貼上的超長網頁/表格/物品清單（超過 600 字且非明確提問）
    if len(text) >= 600:
        if text.count("\n") >= 15 or len(text) >= 1200:
            return "long_pasted_document"

    # 計算移除檔案引用標籤後的實質長度
    effective = AT_FILE_REF_RE.sub("", text)
    effective = re.sub(r"https?://\S+", "", effective)
    effective = re.sub(r"\{\{[A-Z_]+\}\}", "", effective).strip()
    if len(effective) < 8:
        return "too_short_followup"

    # 排除純英文且不含中文的貼上錯誤或系統輸出（保留中英夾雜）
    if cjk_count == 0 and len(text) > 120 and ("error" in lower or "exception" in lower or "http" in lower):
        return "english_log_dump"

    return None


def categorize_prompt(text: str) -> list[str]:
    """替提示詞標註領域類別，供後續抽樣平衡與分析使用。"""
    t = text.lower()
    cats: list[str] = []
    if any(k in t for k in ["bug", "報錯", "錯誤", "error", "失敗", "卡住", "沒反應", "無法", "lag", "頓", "原因", "底層", "debug", "檢查"]):
        cats.append("debug_diagnosis")
    if any(k in t for k in ["ui", "介面", "畫面", "按鈕", "圖示", "顯示", "隱藏", "放大", "滑框", "排版", "設計", "風格", "手機", "預覽", "動畫", "質感"]):
        cats.append("ui_ux")
    if any(k in t for k in ["新增", "加上", "製作", "建立", "安裝", "整合", "擴充", "功能", "登入", "權限", "後台", "同步", "打包", "skill", "部署"]):
        cats.append("feature_dev")
    if any(k in t for k in ["照片", "資料夾", "檔名", "焦距", "原檔", "資安", "整理", "還原", "index"]):
        cats.append("local_files_privacy")
    if any(k in t for k in ["文案", "語氣", "平鋪直敘", "浮誇", "改寫", "手冊", "文件", "總結", "翻譯", "報告", "簡報", "財報"]):
        cats.append("writing_summary")
    if any(k in t for k in ["行程", "機票", "直飛", "飯店", "餐廳", "景點", "巴黎", "日本", "大阪", "出國", "行李", "旅遊"]):
        cats.append("travel_planning")
    if any(k in t for k in ["討論", "提案", "計畫", "規劃", "方案", "問我問題", "先別", "先不要", "別更動", "先回答"]):
        cats.append("planning_guardrail")
    if not cats:
        cats.append("general")
    return cats


def audit_residual_secrets(records: list[dict[str, Any]]) -> dict[str, int]:
    """二次獨立掃描最終輸出，確認零殘留高風險機密。"""
    checks = {
        "residual_email": re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"),
        "residual_openai_key": re.compile(r"sk-[A-Za-z0-9_\-]{16,}"),
        "residual_google_key": re.compile(r"AIza[0-9A-Za-z\-_]{20,}"),
        "residual_github_token": re.compile(r"(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}"),
        "residual_jwt": re.compile(r"eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"),
        "residual_private_ip": re.compile(
            r"(?<!\d)(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})(?!\d)"
        ),
        "residual_real_username_path": re.compile(r"/Users/(?!\{\{USER\}\})[A-Za-z0-9._\-]+/"),
    }
    findings: dict[str, int] = {k: 0 for k in checks}
    for rec in records:
        text = rec["text"]
        for name, pat in checks.items():
            findings[name] += len(pat.findall(text))
    return findings


def main() -> None:
    parser = argparse.ArgumentParser(description="抽取並脫敏本機 AGY 歷史提示詞")
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=Path(__file__).resolve().parent.parent / "data",
        help="輸出資料夾路徑",
    )
    parser.add_argument(
        "--exclude-conv",
        action="append",
        default=["28a3c720-0e0f-463d-a199-8548c4d5764c"],
        help="欲排除的對話 ID",
    )
    args = parser.parse_args()
    out_dir: Path = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    convs = collect_transcripts(set(args.exclude_conv))
    subagent_ids = detect_subagent_ids(convs)

    mask_stats: Counter[str] = Counter()
    drop_stats: Counter[str] = Counter()
    cat_stats: Counter[str] = Counter()
    seen_hashes: set[str] = set()
    clean_records: list[dict[str, Any]] = []
    raw_user_count = 0

    for label, conv_id, path in convs:
        try:
            with path.open("r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        obj = json.loads(line)
                    except json.JSONDecodeError:
                        continue
                    if obj.get("source") != "USER_EXPLICIT" or obj.get("type") != "USER_INPUT":
                        continue
                    content = obj.get("content", "")
                    if not isinstance(content, str) or not content.strip():
                        continue

                    raw_user_count += 1
                    extracted = extract_user_text(content)
                    # 先脫敏再過濾與去重，確保絕不留存未脫敏文字
                    sanitized = sanitize_text(extracted, mask_stats)

                    drop_reason = classify_noise(sanitized, conv_id, subagent_ids)
                    if drop_reason:
                        drop_stats[drop_reason] += 1
                        continue

                    norm = re.sub(r"\s+", " ", sanitized).strip().lower()
                    h = hashlib.sha256(norm.encode("utf-8")).hexdigest()[:16]
                    if h in seen_hashes:
                        drop_stats["duplicate"] += 1
                        continue
                    seen_hashes.add(h)

                    cats = categorize_prompt(sanitized)
                    for c in cats:
                        cat_stats[c] += 1

                    clean_records.append(
                        {
                            "id": f"agy_{len(clean_records)+1:04d}",
                            "source": label,
                            "created_at": obj.get("created_at", ""),
                            "categories": cats,
                            "length": len(sanitized),
                            "text": sanitized,
                        }
                    )
        except OSError as exc:
            print(f"⚠️ 略過無法讀取檔案 {path}: {exc}")

    # 執行二次隱私殘留稽核
    residual = audit_residual_secrets(clean_records)
    total_residual = sum(residual.values())

    # 1. 寫出 JSONL
    clean_jsonl = out_dir / "agy_prompts_clean.jsonl"
    with clean_jsonl.open("w", encoding="utf-8") as f:
        for rec in clean_records:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")

    # 2. 寫出人類可讀預覽檔
    preview_txt = out_dir / "agy_prompts_preview.txt"
    with preview_txt.open("w", encoding="utf-8") as f:
        f.write(f"# PromptKey Phase 1 歷史提示詞預覽檔（共 {len(clean_records)} 筆，已完成嚴格脫敏）\n")
        f.write(f"# 產出時間: {datetime.now(timezone.utc).astimezone().isoformat()}\n")
        f.write("=" * 72 + "\n\n")
        for rec in clean_records:
            f.write(f"[{rec['id']}] ({rec['length']}字 | {','.join(rec['categories'])})\n")
            f.write(rec["text"] + "\n")
            f.write("-" * 72 + "\n")

    # 3. 寫出隱私稽核報告
    audit_md = out_dir / "privacy_audit_report.md"
    now_str = datetime.now(timezone.utc).astimezone().strftime("%Y-%m-%d %H:%M:%S %Z")
    lines = [
        "# PromptKey Phase 1 語料清洗與隱私脫敏稽核報告",
        "",
        f"- 產出時間：{now_str}",
        f"- 掃描對話資料夾總數：{len(convs)} 段（辨識並排除子代理對話 {len(subagent_ids)} 個）",
        f"- 原始使用者輸入：{raw_user_count} 筆",
        f"- **最終乾淨可用提示詞：{len(clean_records)} 筆**",
        "",
        "## 一、雜訊過濾統計",
        "",
        "| 排除原因 | 筆數 |",
        "| :--- | :---: |",
    ]
    for reason, cnt in drop_stats.most_common():
        lines.append(f"| `{reason}` | {cnt} |")

    lines += [
        "",
        "## 二、隱私脫敏遮蔽統計",
        "",
        "| 遮蔽類型 | 次數 |",
        "| :--- | :---: |",
    ]
    for k, v in mask_stats.most_common():
        lines.append(f"| `{k}` | {v} |")

    lines += [
        "",
        "## 三、二次獨立殘留掃描結果",
        "",
        f"**總殘留高風險機密數：`{total_residual}`**（{'✅ 通過零殘留稽核' if total_residual == 0 else '❌ 發現殘留，需立即修正！'}）",
        "",
        "| 檢核項目 | 殘留數 |",
        "| :--- | :---: |",
    ]
    for k, v in residual.items():
        lines.append(f"| `{k}` | {v} |")

    lines += [
        "",
        "## 四、領域分布統計（可複選）",
        "",
        "| 領域分類 | 筆數 |",
        "| :--- | :---: |",
    ]
    for k, v in cat_stats.most_common():
        lines.append(f"| `{k}` | {v} |")

    audit_md.write_text("\n".join(lines) + "\n", encoding="utf-8")

    print(f"✅ Phase 1 完成！乾淨提示詞: {len(clean_records)} 筆 | 二次殘留機密稽核: {total_residual} 筆")
    print(f"   - JSONL: {clean_jsonl}")
    print(f"   - 預覽檔: {preview_txt}")
    print(f"   - 稽核報告: {audit_md}")
    if total_residual > 0:
        raise SystemExit(f"❌ 隱私稽核未通過！發現殘留機密：{residual}")


if __name__ == "__main__":
    main()
