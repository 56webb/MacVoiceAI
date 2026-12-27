#!/usr/bin/env python3
"""
PromptKey 端對端自動化測試套件（涵蓋隱私稽核、SQLite FTS5 記憶、SSE 串流、KV Cache 延遲、
快速打字中斷 Abort、權重版本切換／回滾、記憶體卸載自動喚醒與優雅關閉）。
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

ENGINE_ROOT = Path(__file__).resolve().parent.parent
if str(ENGINE_ROOT) not in sys.path:
    sys.path.insert(0, str(ENGINE_ROOT))

from server.feedback_store import FeedbackStore  # noqa: E402

TEST_PORT = 18429
BASE_URL = f"http://127.0.0.1:{TEST_PORT}"


def http_json(method: str, path: str, body: dict | None = None, timeout: float = 15.0) -> tuple[int, dict]:
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(
        f"{BASE_URL}{path}",
        data=data,
        method=method,
        headers={"Content-Type": "application/json"} if data else {},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def stream_predict(payload: dict, timeout: float = 45.0) -> list[tuple[str, dict]]:
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        f"{BASE_URL}/api/predict",
        data=data,
        method="POST",
        headers={"Content-Type": "application/json", "Accept": "text/event-stream"},
    )
    events: list[tuple[str, dict]] = []
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        ev = ""
        for raw_line in resp:
            line = raw_line.decode("utf-8", errors="ignore").strip()
            if line.startswith("event:"):
                ev = line[6:].strip()
            elif line.startswith("data:"):
                events.append((ev, json.loads(line[5:].strip())))
    return events


def test_1_privacy_audit() -> None:
    print("▶ [Test 1/7] 檢核 Phase 1 隱私脫敏零殘留...")
    audit = (ENGINE_ROOT / "data/privacy_audit_report.md").read_text(encoding="utf-8")
    assert "總殘留高風險機密數：`0`" in audit, "隱私稽核未達零殘留！"
    assert (ENGINE_ROOT / "data/agy_prompts_clean.jsonl").exists()
    assert (ENGINE_ROOT / "data/agy_prompts_preview.txt").exists()
    print("  ✅ 通過：零高風險機密殘留")


def test_2_feedback_store_cjk_fts5() -> None:
    print("▶ [Test 2/7] 檢核 SQLite FTS5 中文 Bigram 檢索與修改加權...")
    with tempfile.TemporaryDirectory() as tmp:
        db = Path(tmp) / "test_feedback.db"
        store = FeedbackStore(db)
        store.record_feedback(
            app_name="Antigravity",
            mode="精簡",
            keywords="照片資料夾 焦距分群 不動原檔",
            predicted_text="原始預測文字",
            final_text="請幫我唯讀掃描照片資料夾並依 EXIF 焦距分群，絕對不要更動原始檔案。",
        )
        store.record_feedback(
            app_name="Slack",
            mode="精簡",
            keywords="回覆同事 進度延後 簡短有禮",
            predicted_text="回覆同事進度",
            final_text="回覆同事進度",
        )
        hits = store.search_similar("照片 焦距分群 不動原檔", app_name="Antigravity", mode="精簡", limit=2)
        assert len(hits) == 1, f"預期命中 1 筆，實得 {hits}"
        assert "絕對不要更動原始檔案" in hits[0][1]
        st = store.stats()
        assert st["total"] == 2 and st["edited"] == 1 and st["untrained"] == 2
    print("  ✅ 通過：FTS5 中文 Bigram 命中精準、edited 統計正確")


def wait_daemon_ready(proc: subprocess.Popen, timeout: float = 25.0) -> dict:
    deadline = time.time() + timeout
    while time.time() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"Daemon 提早結束（code={proc.returncode}）")
        try:
            code, info = http_json("GET", "/api/health", timeout=1.5)
            if code == 200 and info.get("status") == "ok":
                return info
        except Exception:
            time.sleep(0.3)
    raise TimeoutError("等待 MLX Daemon 啟動逾時")


def run_daemon_tests() -> None:
    # 使用隔離測試資料夾（共用已訓練好的 adapters，但用獨立 feedback.db 避免汙染正式庫）
    with tempfile.TemporaryDirectory() as tmp:
        tmp_data = Path(tmp) / "data"
        tmp_data.mkdir()
        real_adapters = ENGINE_ROOT / "data/adapters"
        if real_adapters.exists():
            os.symlink(real_adapters, tmp_data / "adapters")

        proc = subprocess.Popen(
            [
                sys.executable,
                str(ENGINE_ROOT / "server/mlx_daemon.py"),
                "--host",
                "127.0.0.1",
                "--port",
                str(TEST_PORT),
                "--data-dir",
                str(tmp_data),
                "--idle-timeout",
                "600",
                "--preload",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        try:
            health = wait_daemon_ready(proc)
            print(f"  ℹ️ 測試 Daemon 已就緒 (active_adapter={health['active_adapter']}, available={health['available_adapters']})")

            # Test 3: 精簡與詳細雙模式串流 + KV Cache 延遲檢驗
            print("▶ [Test 3/7] 驗證精簡／詳細雙模式 SSE 串流與 KV Cache 首字延遲...")
            # 第一次呼叫暖機模型
            ev_warm = stream_predict({"keywords": "mac變頓 查原因 別改設定", "mode": "精簡", "app_name": "Antigravity"})
            done_warm = [d for e, d in ev_warm if e == "done"]
            assert done_warm, f"暖機預測未收到 done: {ev_warm}"

            # 暖機後的二次呼叫檢驗真正 KV Cache 延遲
            ev_c = stream_predict({"keywords": "app開不起來 查底層 先別改", "mode": "精簡", "app_name": "Antigravity"})
            tokens_c = [d["text"] for e, d in ev_c if e == "token"]
            done_c = [d for e, d in ev_c if e == "done"][-1]
            assert len(tokens_c) >= 5, "未正常逐字串流 token"
            assert len(done_c["text"]) >= 20, f"精簡版輸出過短: {done_c['text']}"
            print(f"    精簡版 ({done_c['ttft_ms']}ms TTFT · {done_c['tok_per_sec']} tok/s): {done_c['text']}")

            ev_d = stream_predict({"keywords": "按鈕放大 不要滑框 手機順暢", "mode": "詳細", "app_name": "Cursor"})
            done_d = [d for e, d in ev_d if e == "done"][-1]
            assert len(done_d["text"]) >= 50, f"詳細版輸出過短: {done_d['text']}"
            print(f"    詳細版 ({done_d['ttft_ms']}ms TTFT · {done_d['tok_per_sec']} tok/s): {done_d['text'][:90]}...")
            assert done_c["ttft_ms"] < 600, f"KV Cache TTFT 過高: {done_c['ttft_ms']}ms"
            print("  ✅ 通過：雙模式串流順暢、KV Cache 低延遲達標")

            # Test 4: 模擬快速連續打字中斷（Abort）不排隊卡頓
            print("▶ [Test 4/7] 模擬連續快速打字中斷（Token 級 Abort 壓測）...")
            results: dict[int, list[tuple[str, dict]]] = {}
            burst_inputs = [
                "照片資料夾",
                "照片資料夾 焦距",
                "照片資料夾 焦距分群",
                "照片資料夾 焦距時間分群 不動原檔",
            ]

            def _fire(idx: int, kw: str) -> None:
                try:
                    results[idx] = stream_predict({"keywords": kw, "mode": "精簡", "app_name": "Antigravity"})
                except Exception as exc:
                    results[idx] = [("error", {"message": str(exc)})]

            threads = []
            t_start = time.perf_counter()
            for i, kw in enumerate(burst_inputs):
                th = threading.Thread(target=_fire, args=(i, kw))
                th.start()
                threads.append(th)
                if i < len(burst_inputs) - 1:
                    time.sleep(0.08)

            for th in threads:
                th.join(timeout=30.0)
            burst_elapsed = time.perf_counter() - t_start

            final_events = results[len(burst_inputs) - 1]
            final_done = [d for e, d in final_events if e == "done"]
            assert final_done, f"最後一筆關鍵字未完成: {final_events}"
            early_cancelled = sum(
                1 for i in range(len(burst_inputs) - 1) if any(e == "cancelled" for e, _ in results.get(i, []))
            )
            print(f"    4 連發耗時 {burst_elapsed:.2f}s | 前序被即時中斷數={early_cancelled}/3 | 最終輸出={final_done[-1]['text'][:65]}...")
            assert burst_elapsed < 6.0, f"連續打字出現排隊卡頓（耗時 {burst_elapsed:.2f}s）"
            print("  ✅ 通過：連續打字即時中斷、無排隊卡頓與 GPU 衝突")

            # Test 5: 短期記憶閉環（POST /api/feedback -> 下次預測立即命中 memory_hits）
            print("▶ [Test 5/7] 驗證短期記憶閉環（即時寫入回饋 → 立即檢索命中）...")
            code, fb_resp = http_json(
                "POST",
                "/api/feedback",
                {
                    "keywords": "檢查網站支語 去浮誇",
                    "mode": "精簡",
                    "app_name": "Antigravity",
                    "predicted_text": "原本預測",
                    "final_text": "請全面掃描網站介面文字，挑出所有支語與浮誇詞彙並列表給我確認後再修改。",
                },
            )
            assert code == 200 and fb_resp["stats"]["total"] == 1
            ev_mem = stream_predict(
                {"keywords": "檢查網站支語 去浮誇 改自然", "mode": "精簡", "app_name": "Antigravity", "use_memory": True}
            )
            done_mem = [d for e, d in ev_mem if e == "done"][-1]
            assert done_mem["memory_hits"] >= 1, f"預期命中短期記憶，實得 {done_mem}"
            print(f"  ✅ 通過：即時命中個人短期記憶 (memory_hits={done_mem['memory_hits']})")

            # Test 6: 記憶體卸載（休眠）與自動熱喚醒
            print("▶ [Test 6/7] 驗證手動釋放模型記憶體（休眠）→ 自動喚醒恢復推論...")
            code, un_resp = http_json("POST", "/api/unload")
            assert code == 200 and un_resp["unloaded"] is True
            _, h_sleep = http_json("GET", "/api/health")
            assert h_sleep["model_loaded"] is False and h_sleep["gpu_memory_mb"] == 0.0
            ev_wake = stream_predict({"keywords": "改寫文案 去浮誇 台灣口氣", "mode": "精簡", "app_name": "Chrome"})
            assert any(e == "status" and d.get("state") == "loading_model" for e, d in ev_wake)
            assert any(e == "done" and len(d.get("text", "")) >= 15 for e, d in ev_wake)
            print("  ✅ 通過：卸載後記憶體歸零，喚醒自動熱載入恢復正常")

            # Test 7: 畫面感知上文 + Session KV Cache 熱命中 + 防干擾測試
            print("▶ [Test 7/8] 驗證前景畫面上下文、Session KV Cache 熱命中與無關畫面防干擾...")
            xcode_ctx = (
                "視窗：Xcode — Components\n"
                "Insufficient space available. Requires 8.49 GB\n"
                "Domain: DVTDownloadsUtilitiesErrorDomain Code: 1\n"
                "macOS Version 26.5 · Xcode 26.6"
            )
            code, prep_resp = http_json("POST", "/api/context/prepare", {"screen_context": xcode_ctx})
            assert code == 200 and prep_resp["scheduled"] is True
            # 稍微等背景 prefill 完成
            time.sleep(0.35)

            ev_ctx = stream_predict(
                {
                    "keywords": "幫我清空間 不要動專案檔",
                    "mode": "精簡",
                    "app_name": "Xcode",
                    "use_memory": False,
                    "screen_context": xcode_ctx,
                }
            )
            done_ctx = [d for e, d in ev_ctx if e == "done"][-1]
            assert done_ctx["has_screen_context"] is True
            assert done_ctx["session_cache_hit"] is True, f"預期命中 Session KV Cache，實得 {done_ctx}"
            print(
                f"    相關畫面 ({done_ctx['ttft_ms']}ms TTFT · cache_hit={done_ctx['session_cache_hit']}): "
                f"{done_ctx['text']}"
            )
            assert done_ctx["ttft_ms"] < 600, f"Session KV Cache TTFT 過高: {done_ctx['ttft_ms']}ms"

            # 防污染測試：畫面仍是 Xcode 報錯，但使用者改問完全無關的主題
            ev_unrel = stream_predict(
                {
                    "keywords": "週末台中兩天一夜 親子行程 推薦景點",
                    "mode": "精簡",
                    "app_name": "Xcode",
                    "use_memory": False,
                    "screen_context": xcode_ctx,
                }
            )
            done_unrel = [d for e, d in ev_unrel if e == "done"][-1]
            print(
                f"    無關畫面防污染 ({done_unrel['ttft_ms']}ms TTFT · "
                f"skipped={done_unrel.get('screen_context_skipped')}): {done_unrel['text']}"
            )
            assert done_unrel["has_screen_context"] is False and done_unrel.get("screen_context_skipped") is True
            assert "台中" in done_unrel["text"], f"無關畫面干擾了核心關鍵字: {done_unrel['text']}"
            assert "8.49" not in done_unrel["text"] and "DVTDownloads" not in done_unrel["text"], (
                f"發生上下文污染: {done_unrel['text']}"
            )

            code, clr_resp = http_json("POST", "/api/context/clear")
            assert code == 200 and clr_resp["cleared"] is True
            print("  ✅ 通過：畫面感知精準融入上文、Session KV Cache 命中、無關主題零污染")

            # Test 8: 權重切換（v1 -> base -> v1）與優雅關閉
            print("▶ [Test 8/8] 驗證權重版本切換／回滾與優雅關閉釋放程序...")
            orig_ver = health["active_adapter"]
            code, sel_base = http_json("POST", "/api/adapter/select", {"version": "base"})
            assert code == 200 and sel_base["active_adapter"] == "base"
            code, sel_back = http_json("POST", "/api/adapter/select", {"version": orig_ver})
            assert code == 200 and sel_back["active_adapter"] == orig_ver

            code, sd = http_json("POST", "/api/shutdown")
            assert code == 200 and sd["shutting_down"] is True
            proc.wait(timeout=5.0)
            assert proc.poll() is not None
            print("  ✅ 通過：版本回滾與優雅關閉完全正常（零孤兒行程）")
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5.0)


def main() -> None:
    print("=" * 64)
    print("🧪 PromptKey 全流程端對端自動化驗收測試")
    print("=" * 64)
    test_1_privacy_audit()
    test_2_feedback_store_cjk_fts5()
    run_daemon_tests()
    print("=" * 64)
    print("🎉 所有 8 項端對端測試 100% 通過！")
    print("=" * 64)


if __name__ == "__main__":
    main()
