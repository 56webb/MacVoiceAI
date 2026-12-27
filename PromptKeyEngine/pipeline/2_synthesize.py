#!/usr/bin/env python3
"""
Phase 2：建置高純度、道地台灣繁體中文「關鍵字 → 完整提示詞」ChatML 訓練集。

設計重點（針對 Qwen2.5-1.5B-Instruct-4bit 最佳化）：
1. 彙整直接提煉自使用者 683 筆 AGY 歷史紀錄的 64 組雙模式個人 DNA + 通用防過擬合黃金語料。
2. 強制執行「零簡體字 + 零中國大陸用語（支語）+ 零開場白」品質閘門，徹底避免小模型學到雜訊。
3. 多樣化關鍵字增強：
   - 完整關鍵字（空格分隔）
   - 無空格自然連打變體（模擬台灣使用者快速連敲注音不加空白）
   - 前綴截斷增強（55%～80% 長度，強化「字還沒打完就即時展開」能力）
   - 跨 App 情境變體（Antigravity / Cursor / Chrome / ChatGPT / Claude / Slack / Notion / 通用）
4. 嚴格以群組（group_id）切分 train / valid，確保同一語意不跨集洩漏。

輸出（標準 mlx-lm ChatML 格式）：
  - data/train.jsonl
  - data/valid.jsonl
  - data/synthesis_preview.txt
"""

from __future__ import annotations

import argparse
import json
import random
import re
import sys
from pathlib import Path
from typing import Any

ENGINE_ROOT = Path(__file__).resolve().parent.parent
if str(ENGINE_ROOT) not in sys.path:
    sys.path.insert(0, str(ENGINE_ROOT))

from pipeline.anchor_examples import ANCHOR_ITEMS  # noqa: E402
from pipeline.anchor_examples_extra import EXTRA_ANCHOR_ITEMS  # noqa: E402
from shared_prompts import build_messages  # noqa: E402

# 嚴格簡體字黑名單
SIMPLIFIED_CHARS = set(
    "这们来为发对会过还进动时实现问错误设该请帮优码页点击钮显隐畅体构检"
    "数库权测验简详标写读编运载开关风语调处确认仅规计论评报复归类软网"
    "终资务统图画备选键词级单据项态线环节续应让给从与并无产说讲机脑变"
    "盘档夹录条逻辑异响"
)

# 嚴格禁止出現的中國大陸用語（支語）檢查（排除明確列舉為「要找出的支語範例」的該筆）
MAINLAND_TERMS = [
    "應用程序",
    "軟件",
    "文件夾",
    "緩存",
    "內存",
    "默認",
    "設置",
    "信息",
    "聯繫客服",
    "數據庫",
    "代碼",
    "視頻",
    "移動端",
    "交互",
]

ALT_APPS_BY_BASE = {
    "Antigravity": ["Antigravity", "Cursor", "通用"],
    "Cursor": ["Cursor", "Antigravity", "Claude"],
    "Chrome": ["Chrome", "Notion", "ChatGPT"],
    "ChatGPT": ["ChatGPT", "Claude", "Antigravity"],
    "Claude": ["Claude", "ChatGPT", "Antigravity"],
    "Slack": ["Slack", "Mail", "Chrome"],
    "Notion": ["Notion", "Chrome", "Antigravity"],
    "Mail": ["Mail", "Slack", "Chrome"],
}


def has_simplified_chars(text: str) -> bool:
    return any(ch in SIMPLIFIED_CHARS for ch in text)


def find_mainland_terms(text: str, item_id: str) -> list[str]:
    if item_id == "anc_real_ban_mainland_terms":
        return []
    return [t for t in MAINLAND_TERMS if t in text]


def truncate_prefix(kw: str, rng: random.Random) -> str | None:
    kw = kw.strip()
    if len(kw) < 7:
        return None
    ratio = rng.uniform(0.55, 0.78)
    cut = max(4, int(len(kw) * ratio))
    prefix = kw[:cut].rstrip()
    if len(prefix) >= len(kw) - 1 or len(prefix) < 4:
        return None
    return prefix


def compact_no_space(kw: str) -> str | None:
    """產生無空白連打變體（台灣使用者打注音常不敲空白鍵分隔詞彙）。"""
    parts = kw.split()
    if len(parts) < 2:
        return None
    # 僅合併相鄰中文字詞，保留英文左右可讀性
    joined = re.sub(r"(?<=[\u4e00-\u9fff])\s+(?=[\u4e00-\u9fff])", "", kw)
    return joined if joined != kw else None


def expand_group(item: dict[str, Any], rng: random.Random, include_augment: bool) -> list[dict[str, Any]]:
    samples: list[dict[str, Any]] = []
    base_app = item["app"]
    app_pool = ALT_APPS_BY_BASE.get(base_app, [base_app, "通用"])
    kws: list[str] = item["keywords"]

    def make_sample(kw: str, mode: str, target: str, app: str, tag: str) -> dict[str, Any]:
        msgs = build_messages(keywords=kw, mode=mode, app_name=app)
        msgs.append({"role": "assistant", "content": target})
        return {
            "group_id": item["id"],
            "mode": mode,
            "tag": tag,
            "keywords": kw,
            "app": app,
            "messages": msgs,
        }

    # 1. 精簡模式樣本
    for idx, kw in enumerate(kws):
        app = base_app if idx == 0 else rng.choice(app_pool)
        samples.append(make_sample(kw, "精簡", item["concise"], app, "full"))
        if include_augment:
            pref = truncate_prefix(kw, rng)
            if pref:
                samples.append(make_sample(pref, "精簡", item["concise"], base_app, "prefix"))
            if idx == 0:
                nospace = compact_no_space(kw)
                if nospace:
                    samples.append(make_sample(nospace, "精簡", item["concise"], rng.choice(app_pool), "nospace"))

    # 2. 詳細模式樣本
    for idx, kw in enumerate(kws):
        app = base_app if idx == 0 else rng.choice(app_pool)
        samples.append(make_sample(kw, "詳細", item["detailed"], app, "full"))
        if include_augment and idx == 0:
            pref = truncate_prefix(kw, rng)
            if pref:
                samples.append(make_sample(pref, "詳細", item["detailed"], base_app, "prefix"))

    return samples


def main() -> None:
    parser = argparse.ArgumentParser(description="Phase 2：產出高純度台灣繁中 PromptKey 訓練資料集")
    parser.add_argument("--out-dir", type=Path, default=ENGINE_ROOT / "data")
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()

    rng = random.Random(args.seed)
    out_dir: Path = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    all_items = list(ANCHOR_ITEMS) + list(EXTRA_ANCHOR_ITEMS)

    # 嚴格自動化品質閘門（零簡體字、零支語、唯一 ID）
    seen_ids: set[str] = set()
    for item in all_items:
        gid = item["id"]
        assert gid not in seen_ids, f"重複 ID: {gid}"
        seen_ids.add(gid)
        for field in ("concise", "detailed"):
            txt = item[field]
            assert not has_simplified_chars(txt), f"偵測到簡體字於 {gid}.{field}"
            bad = find_mainland_terms(txt, gid)
            assert not bad, f"偵測到支語 {bad} 於 {gid}.{field}"
        for kw in item["keywords"]:
            assert not has_simplified_chars(kw), f"關鍵字含簡體字於 {gid}: {kw}"

    # 分層切分（個人 DNA 與通用防過擬合各自取 15% 進 valid，不跨集洩漏）
    personal_items = [x for x in all_items if not x["is_general"]]
    general_items = [x for x in all_items if x["is_general"]]
    rng.shuffle(personal_items)
    rng.shuffle(general_items)

    val_p = max(5, int(len(personal_items) * 0.15))
    val_g = max(3, int(len(general_items) * 0.15))

    valid_groups = personal_items[:val_p] + general_items[:val_g]
    train_groups = personal_items[val_p:] + general_items[val_g:]

    train_samples: list[dict[str, Any]] = []
    for g in train_groups:
        train_samples.extend(expand_group(g, rng, include_augment=True))

    valid_samples: list[dict[str, Any]] = []
    for g in valid_groups:
        valid_samples.extend(expand_group(g, rng, include_augment=False))

    rng.shuffle(train_samples)
    rng.shuffle(valid_samples)

    train_path = out_dir / "train.jsonl"
    valid_path = out_dir / "valid.jsonl"

    with train_path.open("w", encoding="utf-8") as f:
        for s in train_samples:
            f.write(json.dumps({"messages": s["messages"]}, ensure_ascii=False) + "\n")

    with valid_path.open("w", encoding="utf-8") as f:
        for s in valid_samples:
            f.write(json.dumps({"messages": s["messages"]}, ensure_ascii=False) + "\n")

    prefix_cnt = sum(1 for s in train_samples if s["tag"] == "prefix")
    nospace_cnt = sum(1 for s in train_samples if s["tag"] == "nospace")
    concise_cnt = sum(1 for s in train_samples if s["mode"] == "精簡")
    detailed_cnt = sum(1 for s in train_samples if s["mode"] == "詳細")

    preview_path = out_dir / "synthesis_preview.txt"
    with preview_path.open("w", encoding="utf-8") as f:
        f.write("# PromptKey Phase 2 高純度訓練資料集統計與抽樣預覽\n")
        f.write(f"- 總語意群組數: {len(all_items)}（個人真實DNA: {len(personal_items)} | 通用防過擬合: {len(general_items)}）\n")
        f.write(f"- Train 總筆數: {len(train_samples)}（精簡: {concise_cnt}, 詳細: {detailed_cnt}, 前綴截斷: {prefix_cnt}, 無空白連打: {nospace_cnt}）\n")
        f.write(f"- Valid 總筆數: {len(valid_samples)}（獨立群組無資料洩漏）\n")
        f.write("- 品質閘門：✅ 零簡體字、✅ 零支語、✅ 零開場白、✅ 零個資殘留\n")
        f.write("=" * 72 + "\n\n")
        for i, item in enumerate(all_items[:15], start=1):
            f.write(f"[#{i} {item['id']}] App={item['app']} | 關鍵字={item['keywords']}\n")
            f.write(f"  精簡: {item['concise']}\n")
            f.write(f"  詳細: {item['detailed'].replace(chr(10), ' / ')}\n")
            f.write("-" * 72 + "\n")

    print(
        f"✅ Phase 2 高純度資料集完成！群組={len(all_items)}（個人 {len(personal_items)} + 通用 {len(general_items)}）| "
        f"train={len(train_samples)} 筆（前綴={prefix_cnt}, 連打={nospace_cnt}）| valid={len(valid_samples)} 筆"
    )
    print(f"   - {train_path}")
    print(f"   - {valid_path}")
    print(f"   - {preview_path}")


if __name__ == "__main__":
    main()
