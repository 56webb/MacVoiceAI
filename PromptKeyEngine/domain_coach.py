"""
PromptKey 跨領域提示詞專家偵測與缺漏補完引擎（domain_coach.py）。

功能：
1. 在 < 1ms 內依「關鍵字優先、前景 App 輔助」偵測使用者目前所處領域
   （除錯、AI 影片、AI 修圖、AI 生圖、UI 設計、寫程式、文案研究）。
2. 動態回傳該領域的 2 行精煉專家展開規則（不讓 System Prompt 膨脹，保留基礎 KV Cache）。
3. 篩選出使用者尚未寫到的前 3 個「幽靈補完提示膠囊」（僅在畫面顯示，按 Tab 貼上時絕不貼入）。
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

ENGINE_ROOT = Path(__file__).resolve().parent
DOMAINS_FILE = ENGINE_ROOT / "expert_domains.json"


@dataclass(frozen=True)
class CoachingChip:
    id: str
    label: str
    append_text: str

    def to_dict(self) -> dict[str, str]:
        return {
            "id": self.id,
            "label": self.label,
            "append_text": self.append_text,
        }


@dataclass(frozen=True)
class DomainMatch:
    domain_id: str
    name: str
    badge: str
    expert_rules: tuple[str, ...]
    coaching_chips: tuple[CoachingChip, ...]

    def to_dict(self) -> dict[str, Any]:
        return {
            "domain_id": self.domain_id,
            "name": self.name,
            "badge": self.badge,
            "coaching_chips": [c.to_dict() for c in self.coaching_chips],
        }


class ExpertDomainCoach:
    def __init__(self, json_path: Path = DOMAINS_FILE) -> None:
        self._domains: list[dict[str, Any]] = []
        if json_path.exists():
            data = json.loads(json_path.read_text(encoding="utf-8"))
            self._domains = list(data.get("domains", []))

    def analyze(
        self,
        keywords: str,
        app_name: str = "",
        screen_context: str | None = None,
        max_chips: int = 3,
        domain_override: str | None = None,
    ) -> DomainMatch | None:
        kw = (keywords or "").strip()
        if not kw:
            return None

        kw_lower = kw.lower()
        override = (domain_override or "").strip().lower()
        if override == "none":
            return None

        best_domain: dict[str, Any] | None = None
        if override and override != "auto":
            best_domain = next((d for d in self._domains if d.get("id") == override), None)

        if best_domain is None:
            app_lower = (app_name or "").strip().lower()
            ctx_lower = (screen_context or "").strip().lower()

            best_score: float = 0.0
            best_kw_hits: int = 0

            for dom in self._domains:
                score = 0.0
                # 1. 關鍵字命中權重最高（每個命中 +3.0，避免前景 App 誤蓋使用者真正意圖）
                kw_hits = sum(1 for t in dom.get("keyword_triggers", []) if t.lower() in kw_lower)
                score += kw_hits * 3.0

                # 2. 前景 App 僅在有微弱線索或作平手輔助（+1.2），不會壓過關鍵字領域（如在 Antigravity 裡寫修圖/影片）
                app_hints = [a.lower() for a in dom.get("app_hints", [])]
                if app_lower and any(h in app_lower or app_lower in h for h in app_hints):
                    score += 1.2

                # 3. 畫面上下文輕微輔助（最多 +0.8）
                if ctx_lower and kw_hits == 0:
                    ctx_hits = sum(1 for t in dom.get("keyword_triggers", []) if t.lower() in ctx_lower)
                    score += min(0.8, ctx_hits * 0.25)

                if score >= 1.2:
                    # 些微套用優先權打破平手（例如 debugging > coding）
                    tie_break = float(dom.get("priority", 50)) / 1000.0
                    total = score + tie_break
                    if total > best_score:
                        best_score = total
                        best_domain = dom
                        best_kw_hits = kw_hits

            if best_domain is None:
                return None

            # 有前景上文且輸入極短（<= 20 字）又未命中任何領域關鍵字（如 O X、1讚 2先pass、後面先緩緩）：
            # 不依賴詞表，直接視為自然銜接上文，不硬塞無關的程式／除錯晶片
            if ctx_lower and best_kw_hits == 0 and len(kw) <= 20:
                return None

        # 過濾掉使用者已經寫到的提示點，並依 boost_patterns 讓最切題的晶片優先浮上來（穩定排序）
        scored_uncovered: list[tuple[int, int, CoachingChip]] = []
        for idx, chip in enumerate(best_domain.get("coaching_chips", [])):
            covered_patterns = chip.get("covered_patterns", [])
            if any(p.lower() in kw_lower for p in covered_patterns):
                continue
            boost_patterns = chip.get("boost_patterns", [])
            boost_hits = sum(1 for p in boost_patterns if p.lower() in kw_lower)
            scored_uncovered.append(
                (
                    -boost_hits,
                    idx,
                    CoachingChip(
                        id=chip["id"],
                        label=chip["label"],
                        append_text=chip["append_text"],
                    ),
                )
            )
        scored_uncovered.sort(key=lambda item: (item[0], item[1]))
        uncovered = [item[2] for item in scored_uncovered[:max_chips]]

        return DomainMatch(
            domain_id=best_domain["id"],
            name=best_domain["name"],
            badge=best_domain["badge"],
            expert_rules=tuple(best_domain.get("expert_rules", [])[:2]),
            coaching_chips=tuple(uncovered),
        )


_DEFAULT_COACH: ExpertDomainCoach | None = None


def get_domain_coach() -> ExpertDomainCoach:
    global _DEFAULT_COACH
    if _DEFAULT_COACH is None:
        _DEFAULT_COACH = ExpertDomainCoach()
    return _DEFAULT_COACH
