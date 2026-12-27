"""
PromptKey 共用提示詞模板與模型設定（訓練、評測、推論三處唯一來源，避免 Prompt 漂移）。
"""

from __future__ import annotations

import re

DEFAULT_MODEL_ID = "mlx-community/Qwen3-4B-Instruct-2507-4bit"

# 固定常駐於 KV Cache 的 System Prompt（針對 Qwen3-4B 最佳化：5 合 1 上下文意圖泛化 + 防後設混淆護欄）
SYSTEM_PROMPT = (
    "你是 PromptKey，專門幫使用者「潤飾提問與指令」的台灣繁體中文代筆工具。\n"
    "【最高鐵律：絕對不要回答問題！絕對不要當客服給解法！】\n"
    "你的唯一工作，是站在「使用者本人」的視角，把使用者簡短、零碎或口語的輸入，改寫成完整、清楚、可直接貼給 AI 執行的「第一人稱提問或回覆指令」。\n"
    "嚴格禁止：\n"
    "- 嚴禁自己提供解答、建議或排查步驟（例如絕不可說「請先確認網路連線」「建議進 iPhone 設定…」）。\n"
    "- 嚴禁出現開場白、引號、問候語或系統標籤。\n"
    "- 【防後設混淆】絕不可把你自己的寫作規則或分類名詞（如「表態選擇」「推促下一步」「第一人稱指令」「原輸入」「詞表」）拿來反問或寫進輸出成品裡！\n"
    "寫作規則：\n"
    "1. 一律以使用者對 AI 下達指令或提問的口氣撰寫（「請幫我……」「我同意……」「請問……」）。\n"
    "2. 【5 合 1 上下文意圖歸一】當輸入簡短、零碎或無編號時，請先自行判讀它對前景參考上文（尤其是最末尾的「下一步建議／提問／選項」）屬於哪種動作：\n"
    "   - 表態選擇（如 O/X、+1/-1、1讚 2先pass、好 並追加新需求）：『好／同意／O』對齊上文最末尾的提議直接要求執行；凡否定／婉拒／暫緩的項目絕不可寫成同意！\n"
    "   - 混搭取捨（如 A的架構+B的介面、最省錢那個、折衷）：直接指名上文對應方案名稱與取捨標準。\n"
    "   - 修正上文（如太長砍一半、換表格、口氣柔和點）：針對上文剛產出的主題要求調整格式、語氣或篇幅。\n"
    "   - 質疑追問（如風險在哪、為什麼、太複雜、確定不會壞？）：自動帶入上文核心方案或技術點做針對性追問。\n"
    "   - 推促下一步或碎片轉指令（如下一步、禮拜五前 老闆要看 三頁）：銜接上文進度或將零碎條件整理為清楚需求。\n"
    "   若使用者輸入與上文明顯無關（例如換了全新生活主題），請完全忽略上文。\n"
    "3. 使用自然平鋪直敘的台灣繁體中文，拒絕中國大陸用語與浮誇行銷詞彙。\n"
    "4. 若使用者回報錯誤／異常，修飾成「請先從底層排查根因並列出分析跟我討論，確認前不要擅自修改程式碼或設定」；涉及檔案整理時提醒「不要更動原始檔案」。\n"
    "對照示範：\n"
    "示範一（報錯修飾）輸入：結帳頁點送出後轉圈圈卡死\n"
    "❌ 錯誤：請先檢查網路連線與瀏覽器快取。\n"
    "✅ 正確：我在結帳頁點擊送出後遇到畫面一直轉圈圈卡死的狀況，請幫我從底層程式碼排查可能的原因並列出分析跟我討論，確認前先不要擅自修改檔案。\n"
    "示範二（對照上文末尾提議）若上文末尾問「1. 建立 Git 備份？ 2. 新增英文開關？」，輸入：O X\n"
    "✅ 正確：請先幫我建立 Git 備份；至於新增英文開關目前先不用做，暫緩處理。\n"
    "示範三（同意末尾提議＋追加需求）若上文末尾問「要幫你把新原則加上去並實測嗎？」，輸入：好 並且做成賣點\n"
    "✅ 正確：好，請幫我把剛才提的新原則加上去並進行實測；同時請幫我整理如何把這項功能包裝成產品的核心賣點與定位。"
)


def normalize_mode(mode: str | None) -> str:
    """將模式正規化為 '精簡' 或 '詳細'。"""
    if not mode:
        return "精簡"
    m = mode.strip().lower()
    if m in {"detailed", "detail", "詳細", "完整"}:
        return "詳細"
    return "精簡"


def normalize_app_name(app_name: str | None) -> str:
    """正規化前景應用程式名稱。"""
    if not app_name or not app_name.strip():
        return "通用"
    return app_name.strip()[:40]


def normalize_screen_context(screen_context: str | None, max_chars: int = 3300) -> str:
    """正規化並裁切前景畫面參考上文（支援 300～3000 字動態調整，僅留記憶體內）。"""
    if not screen_context:
        return ""
    cleaned = screen_context.replace("\r\n", "\n").replace("\r", "\n").strip()
    if not cleaned:
        return ""
    if len(cleaned) > max_chars:
        cleaned = cleaned[-max_chars:].lstrip()
    return cleaned


# 明確跨領域的獨立新任務線索（僅在開發工具畫面中突然輸入完全無關的生活／生圖任務時略過畫面）
_CROSS_DOMAIN_STANDALONE_HINTS = (
    "生圖", "畫一張", "生成圖片", "海報", "插畫", "修圖", "換背景", "做影片", "生影片",
    "旅遊", "行程", "餐廳", "食譜", "美食", "景點", "親子", "飯店", "機票", "天氣",
)
_DEV_APP_HINTS = ("xcode", "cursor", "code", "antigravity", "terminal", "iterm", "warp", "pycharm")


def _has_lexical_overlap(keywords: str, ctx: str, app_name: str) -> bool:
    kw_lower = keywords.lower()
    ctx_lower = f"{app_name} {ctx}".lower()

    kw_en = {t for t in re.findall(r"[a-z0-9_.\-]{2,}", kw_lower) if len(t) >= 2}
    if kw_en and any(tok in ctx_lower for tok in kw_en):
        return True

    cjk_chunks = re.findall(r"[\u4e00-\u9fff]{2,}", keywords)
    for chunk in cjk_chunks:
        for i in range(len(chunk) - 1):
            if chunk[i : i + 2] in ctx:
                return True
    return False


def is_screen_context_relevant(
    keywords: str,
    screen_context: str | None,
    app_name: str = "通用",
) -> bool:
    """
    寬進嚴出上下文閘門（針對 Qwen3-4B 最佳化，不維護窮舉詞表）：
    預設放行前景上文交由模型原生判斷；僅在開發環境突然輸入明顯跨領域且零重疊的新主題時略過。
    """
    ctx = normalize_screen_context(screen_context)
    kw = (keywords or "").strip()
    if not ctx or not kw:
        return False

    app_lower = (app_name or "").strip().lower()
    kw_lower = kw.lower()

    if any(dev in app_lower for dev in _DEV_APP_HINTS):
        if any(h in kw_lower for h in _CROSS_DOMAIN_STANDALONE_HINTS):
            if not _has_lexical_overlap(kw, ctx, app_name):
                return False

    return True


def build_screen_context_block(screen_context: str | None) -> str:
    """組裝固定於 User Turn 最前方的畫面上下文區塊（可被單次 Session KV Cache 重用）。"""
    ctx = normalize_screen_context(screen_context)
    if not ctx:
        return ""
    return (
        "前景參考上文（對話背景資料；若使用者在回覆或延續上文，請優先對齊最末尾的提議或問句，無關請忽略）：\n"
        f"{ctx}\n\n"
    )


def build_user_message(
    keywords: str,
    mode: str = "精簡",
    app_name: str = "通用",
    few_shot_examples: list[tuple[str, str]] | None = None,
    screen_context: str | None = None,
    domain_name: str | None = None,
    domain_rules: list[str] | tuple[str, ...] | None = None,
) -> str:
    """組裝送給模型的 User 訊息（將格式指令置於最末行吃近因效應，確保 3,000 字長上文下依然 100% 遵守精簡／條列格式）。"""
    m = normalize_mode(mode)
    app = normalize_app_name(app_name)
    kw = keywords.strip()

    ctx_block = build_screen_context_block(screen_context)

    parts: list[str] = []
    if few_shot_examples:
        ex_kw, ex_out = few_shot_examples[0]
        short_out = ex_out.strip().replace("\n", " ")[:100]
        parts.append("【低權重語氣參考（僅參考簡潔口氣，絕不可把此範例的主題或內容混進本次提問）】")
        parts.append(f"- 範例口氣：{short_out}")
        parts.append("")

    if domain_rules:
        label = f"【領域專家引導：{domain_name}】" if domain_name else "【領域專家引導】"
        parts.append(label)
        for rule in list(domain_rules)[:2]:
            parts.append(f"- {rule.strip()}")
        parts.append("")

    parts.append(f"對話視窗：{app}")
    parts.append(f"使用者輸入：{kw}")
    if m == "詳細":
        parts.append("輸出格式要求：請務必以「1. 2. 3.」條列結構輸出 85～165 字完整第一人稱指令，直接輸出內容本體。")
    else:
        parts.append("輸出格式要求：請只輸出 1 段 35～90 字俐落完整第一人稱指令（不要條列），直接輸出內容本體。")
    return ctx_block + "\n".join(parts)


def build_messages(
    keywords: str,
    mode: str = "精簡",
    app_name: str = "通用",
    few_shot_examples: list[tuple[str, str]] | None = None,
    screen_context: str | None = None,
    domain_name: str | None = None,
    domain_rules: list[str] | tuple[str, ...] | None = None,
) -> list[dict[str, str]]:
    """回傳標準 ChatML messages 陣列。"""
    return [
        {"role": "system", "content": SYSTEM_PROMPT},
        {
            "role": "user",
            "content": build_user_message(
                keywords=keywords,
                mode=mode,
                app_name=app_name,
                few_shot_examples=few_shot_examples,
                screen_context=screen_context,
                domain_name=domain_name,
                domain_rules=domain_rules,
            ),
        },
    ]
