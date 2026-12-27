"""
PromptKey 本地短期記憶與回饋儲存庫（SQLite + FTS5 中文 Bigram 檢索）。

用途：
1. 記錄使用者每次按 Tab 貼出（或微調修改後貼出）的 (前景App, 模式, 關鍵字, 模型預測, 最終版本)。
2. 透過 FTS5 + 中文雙字元切片（Bigram）在毫秒內檢索 1～2 筆最相似的近期真實偏好，
   達到「今天改一次，下次馬上學會」的即時短期進化效果。
3. 累積足夠回饋後供增量 LoRA 重訓使用。
"""

from __future__ import annotations

import re
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


# 高頻泛用停用詞：避免只重疊一個 "app" / "幫我" / "問題" 就誤召回無關舊記憶
_MEMORY_STOP_TERMS = {
    "app", "ios", "mac", "ai", "api", "bug", "ui", "ux",
    "幫我", "請幫", "請問", "問題", "這個", "目前", "現在",
    "可以", "怎麼", "如何", "一下", "一下", "有點", "一個",
    "我的", "沒有", "不能", "無法", "畫面", "功能", "設定",
}


def _to_cjk_bigrams(text: str) -> str:
    """將中英混排關鍵字轉換為利於 SQLite FTS5 精準命中的字詞 + 中文 Bigram 序列。"""
    text = text.strip().lower()
    if not text:
        return ""
    tokens: list[str] = []
    # 擷取英文/數字詞彙
    tokens.extend(re.findall(r"[a-z0-9_]+", text))
    # 擷取連續中文片段並切為 2-gram（單字也保留以利極短關鍵字命中）
    for seg in re.findall(r"[\u4e00-\u9fff]+", text):
        if len(seg) == 1:
            tokens.append(seg)
        else:
            for i in range(len(seg) - 1):
                tokens.append(seg[i : i + 2])
    # 去重保序
    return " ".join(dict.fromkeys(tokens))


class FeedbackStore:
    def __init__(self, db_path: Path) -> None:
        self.db_path = db_path
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(self.db_path), timeout=5.0)
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS feedback (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    created_at TEXT NOT NULL,
                    app_name TEXT NOT NULL,
                    mode TEXT NOT NULL,
                    keywords TEXT NOT NULL,
                    keywords_ngrams TEXT NOT NULL,
                    predicted_text TEXT NOT NULL,
                    final_text TEXT NOT NULL,
                    was_edited INTEGER NOT NULL DEFAULT 0,
                    used_for_training INTEGER NOT NULL DEFAULT 0,
                    used_screen_context INTEGER NOT NULL DEFAULT 0,
                    idempotency_key TEXT
                );

                CREATE VIRTUAL TABLE IF NOT EXISTS feedback_fts USING fts5(
                    keywords_ngrams,
                    app_name,
                    content='feedback',
                    content_rowid='id'
                );

                CREATE TRIGGER IF NOT EXISTS feedback_ai AFTER INSERT ON feedback BEGIN
                    INSERT INTO feedback_fts(rowid, keywords_ngrams, app_name)
                    VALUES (new.id, new.keywords_ngrams, new.app_name);
                END;

                CREATE TRIGGER IF NOT EXISTS feedback_ad AFTER DELETE ON feedback BEGIN
                    INSERT INTO feedback_fts(feedback_fts, rowid, keywords_ngrams, app_name)
                    VALUES('delete', old.id, old.keywords_ngrams, old.app_name);
                END;
                """
            )
            # 相容既有資料庫：無損補上 used_screen_context 與 idempotency_key 欄位（保留 100% 歷史資料流）
            cols = {row["name"] for row in conn.execute("PRAGMA table_info(feedback)").fetchall()}
            if "used_screen_context" not in cols:
                conn.execute(
                    "ALTER TABLE feedback ADD COLUMN used_screen_context INTEGER NOT NULL DEFAULT 0"
                )
            if "idempotency_key" not in cols:
                conn.execute(
                    "ALTER TABLE feedback ADD COLUMN idempotency_key TEXT"
                )
            conn.execute(
                """
                CREATE UNIQUE INDEX IF NOT EXISTS idx_feedback_idempotency_key
                ON feedback(idempotency_key)
                WHERE idempotency_key IS NOT NULL
                """
            )

    def record_feedback(
        self,
        app_name: str,
        mode: str,
        keywords: str,
        predicted_text: str,
        final_text: str,
        used_screen_context: bool = False,
        idempotency_key: str | None = None,
        dedup_window_sec: int = 600,
    ) -> int:
        kw = keywords.strip()
        pred = predicted_text.strip()
        final = final_text.strip()
        if not kw or not final:
            return -1

        was_edited = 1 if (pred and pred != final) else 0
        ngrams = _to_cjk_bigrams(kw)
        now_dt = datetime.now(timezone.utc).astimezone()
        now = now_dt.isoformat()
        ctx_flag = 1 if used_screen_context else 0
        idem = (idempotency_key or "").strip()[:128] or None

        with self._connect() as conn:
            # 冪等防護 1：相同 idempotency_key 直接回傳既有紀錄 ID，絕不重複寫入
            if idem:
                hit = conn.execute(
                    "SELECT id FROM feedback WHERE idempotency_key = ? LIMIT 1",
                    (idem,),
                ).fetchone()
                if hit:
                    return int(hit["id"])

            # 冪等防護 2：10 分鐘時間窗內相同 (mode, keywords, final_text) 視為重複送出，直接去重
            if dedup_window_sec > 0:
                recent = conn.execute(
                    """
                    SELECT id, created_at FROM feedback
                    WHERE mode = ? AND keywords = ? AND final_text = ?
                    ORDER BY id DESC
                    LIMIT 1
                    """,
                    (mode, kw, final),
                ).fetchone()
                if recent:
                    try:
                        prev_dt = datetime.fromisoformat(recent["created_at"])
                        if abs((now_dt - prev_dt).total_seconds()) <= dedup_window_sec:
                            return int(recent["id"])
                    except ValueError:
                        pass

            try:
                cur = conn.execute(
                    """
                    INSERT INTO feedback (
                        created_at, app_name, mode, keywords, keywords_ngrams,
                        predicted_text, final_text, was_edited, used_for_training,
                        used_screen_context, idempotency_key
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?)
                    """,
                    (now, app_name.strip() or "通用", mode, kw, ngrams, pred, final, was_edited, ctx_flag, idem),
                )
                return int(cur.lastrowid or -1)
            except sqlite3.IntegrityError:
                if idem:
                    hit = conn.execute(
                        "SELECT id FROM feedback WHERE idempotency_key = ? LIMIT 1",
                        (idem,),
                    ).fetchone()
                    if hit:
                        return int(hit["id"])
                return -1

    def search_similar(
        self,
        keywords: str,
        app_name: str = "",
        mode: str = "精簡",
        limit: int = 1,
    ) -> list[tuple[str, str]]:
        """以嚴格相似度檢索最多 1 筆高相關個人偏好（過濾泛用詞、低權重防舊記憶壓過本次提問）。"""
        ngrams = _to_cjk_bigrams(keywords)
        all_terms = [t for t in ngrams.split() if len(t) >= 2]
        # 剔除高頻泛用詞，只用有實質語意的詞去比對
        meaningful_terms = [t for t in all_terms if t not in _MEMORY_STOP_TERMS][:10]
        if not meaningful_terms:
            return []

        # FTS5 OR 查詢，安全加上雙引號避免保留字語法錯誤
        fts_query = " OR ".join(f'"{t}"' for t in meaningful_terms)
        try:
            with self._connect() as conn:
                rows = conn.execute(
                    """
                    SELECT f.keywords, f.final_text, f.app_name, f.mode, f.was_edited, bm25(feedback_fts) AS rank
                    FROM feedback_fts
                    JOIN feedback f ON f.id = feedback_fts.rowid
                    WHERE feedback_fts MATCH ?
                      AND COALESCE(f.used_screen_context, 0) = 0
                    ORDER BY
                        f.was_edited DESC,
                        (CASE WHEN f.mode = ? THEN 0 ELSE 1 END) ASC,
                        (CASE WHEN f.app_name = ? THEN 0 ELSE 1 END) ASC,
                        rank ASC,
                        f.id DESC
                    LIMIT ?
                    """,
                    (fts_query, mode, app_name, limit * 5),
                ).fetchall()
        except sqlite3.OperationalError:
            return []

        # 嚴格實質詞重疊度＋覆蓋率檢查：寧缺勿濫，防止不相關舊記憶干擾本次提問
        q_set = set(meaningful_terms)
        selected: list[tuple[str, str]] = []
        seen_finals: set[str] = set()
        for row in rows:
            row_kw = row["keywords"].strip()
            row_terms = {
                t for t in _to_cjk_bigrams(row_kw).split()
                if len(t) >= 2 and t not in _MEMORY_STOP_TERMS
            }
            if not row_terms:
                continue
            overlap = len(q_set & row_terms)
            min_len = max(1, min(len(q_set), len(row_terms)))
            coverage = overlap / min_len
            is_exact = row_kw.lower() == keywords.strip().lower()

            # 必須完全相符，或同時滿足「至少 2 個實質詞重疊」且「覆蓋率 >= 0.45」
            if not is_exact and (overlap < 2 or coverage < 0.45):
                continue

            ft = row["final_text"].strip()
            if ft in seen_finals:
                continue
            seen_finals.add(ft)
            selected.append((row_kw, ft))
            if len(selected) >= limit:
                break
        return selected

    def list_recent(self, limit: int = 20) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT id, created_at, app_name, mode, keywords, predicted_text, final_text, was_edited, used_for_training
                FROM feedback
                ORDER BY id DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
        return [dict(r) for r in rows]

    def stats(self) -> dict[str, int]:
        with self._connect() as conn:
            total = conn.execute("SELECT COUNT(*) FROM feedback").fetchone()[0]
            untrained = conn.execute("SELECT COUNT(*) FROM feedback WHERE used_for_training = 0").fetchone()[0]
            edited = conn.execute("SELECT COUNT(*) FROM feedback WHERE was_edited = 1").fetchone()[0]
        return {
            "total": int(total),
            "untrained": int(untrained),
            "edited": int(edited),
        }
