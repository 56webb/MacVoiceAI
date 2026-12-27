#!/usr/bin/env python3
"""
Phase 4：PromptKey 本地即時 MLX 串流推論引擎（mlx_daemon.py）。

核心設計（針對 Mac M4 16GB 零卡頓最佳化）：
1. KV Cache 前綴常駐：預先計算 System Prompt 的 KV Cache，每次打字只算短關鍵字，TTFT < 100ms。
2. Token 級即時中斷（Abort）：新請求抵達立即發送 cancel_event，舊生成在當前 token (~10ms) 內立刻停止，絕不排隊卡頓。
3. Metal GPU 單執行緒安全鎖：確保多請求快速打字切換時不會同時操作 MLX GPU 導致崩潰。
4. 閒置自動卸載（Idle Auto-Unload）：預設 15 分鐘無呼叫自動釋放模型記憶體，避免拖慢整台 Mac。
5. 雙軌持續進化：整合 SQLite FTS5 短期個人記憶檢索 + 一鍵背景增量 LoRA 重訓 + Adapter 版本切換／回滾。
"""

from __future__ import annotations

import argparse
import asyncio
import copy
import gc
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any, AsyncGenerator

import uvicorn
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse
from pydantic import BaseModel, Field

ENGINE_ROOT = Path(__file__).resolve().parent.parent
if str(ENGINE_ROOT) not in sys.path:
    sys.path.insert(0, str(ENGINE_ROOT))

from domain_coach import get_domain_coach  # noqa: E402
from server.feedback_store import FeedbackStore  # noqa: E402
from shared_prompts import (  # noqa: E402
    DEFAULT_MODEL_ID,
    SYSTEM_PROMPT,
    build_messages,
    build_screen_context_block,
    is_screen_context_relevant,
    normalize_app_name,
    normalize_mode,
)

# 零延遲單字元簡轉繁安全保護表（防止本地小模型偶發吐出個別簡體字）
_S2T_CHAR_MAP = str.maketrans(
    "这们来为发对会过还进动时实现问错误设该请帮优码页点击钮显隐畅体构检"
    "数库权测验简详标写读编运载开关风语调处确认仅规计论评报复归类软网"
    "终资务统图画备选键词级单据项态线环节续应让给从与并无产说讲机脑变"
    "盘档夹录条逻辑异响输出",
    "這們來為發對會過還進動時實現問錯誤設該請幫優碼頁點擊鈕顯隱暢體構檢"
    "數庫權測驗簡詳標寫讀編運載開關風語調處確認僅規計論評報複歸類軟網"
    "終資務統圖畫備選鍵詞級單據項態線環節續應讓給從與並無產說講機腦變"
    "盤檔夾錄條邏輯異響輸出",
)


def _normalize_tw_piece(piece: str) -> str:
    return piece.translate(_S2T_CHAR_MAP)


class PredictRequest(BaseModel):
    keywords: str = Field(..., min_length=1, max_length=1000)
    mode: str = Field(default="精簡")
    app_name: str = Field(default="通用")
    use_memory: bool = Field(default=True)
    screen_context: str | None = Field(default=None, max_length=3600)
    domain_override: str | None = Field(default=None, max_length=40)


class ContextPrepareRequest(BaseModel):
    screen_context: str = Field(..., min_length=1, max_length=3600)


class FeedbackRequest(BaseModel):
    keywords: str = Field(..., min_length=1, max_length=1000)
    mode: str = Field(default="精簡")
    app_name: str = Field(default="通用")
    predicted_text: str = Field(default="")
    final_text: str = Field(..., min_length=1, max_length=2500)
    used_screen_context: bool = Field(default=False)
    idempotency_key: str | None = Field(default=None, max_length=128)


class AdapterSelectRequest(BaseModel):
    version: str = Field(..., description="版本名稱，例如 'v1'、'v2' 或 'base'（停用 LoRA）")


class IdleConfigRequest(BaseModel):
    idle_timeout_sec: int = Field(..., ge=60, le=7200)


class PolishRequest(BaseModel):
    system: str = Field(..., min_length=1, max_length=2000)
    user: str = Field(..., min_length=1, max_length=6000)
    max_tokens: int = Field(default=512, ge=32, le=2048)
    temperature: float = Field(default=0.1, ge=0.0, le=1.0)
    normalize_tw: bool = Field(default=True)


class MLXPromptEngine:
    """管理 MLX 模型生命週期、KV Cache 前綴、即時中斷與閒置記憶體釋放。"""

    def __init__(
        self,
        model_id: str,
        data_dir: Path,
        idle_timeout_sec: int = 900,
    ) -> None:
        self.model_id = model_id
        self.data_dir = data_dir
        self.adapters_root = data_dir / "adapters"
        self.adapters_root.mkdir(parents=True, exist_ok=True)
        self.idle_timeout_sec = idle_timeout_sec

        self.store = FeedbackStore(data_dir / "feedback.db")

        # 單一常駐 MLX 專用執行緒：所有 load / KV Cache / stream_generate / unload
        # 皆固定在同一 OS 執行緒上執行，徹底避免 mlx 0.33 ThreadLocalStream 跨執行緒錯誤
        self._mlx_executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="mlx-gpu")
        self._gpu_lock = threading.Lock()
        self._cancel_lock = threading.Lock()
        self._request_seq = 0
        self._active_cancel: threading.Event | None = None

        self._model: Any = None
        self._tokenizer: Any = None
        self._prefix_text: str = ""
        self._prefix_tokens: list[int] = []
        self._base_cache: list[Any] | None = None
        # 單次喚醒期間的前景畫面 Session KV Cache（關窗即刻清空，不落盤、不殘留）
        self._session_context_block: str = ""
        self._session_prefix_tokens: list[int] = []
        self._session_cache: list[Any] | None = None
        self._loaded_adapter: str = "base"
        self._last_activity = time.monotonic()
        self._is_loading = False

        # 背景增量訓練狀態
        self._train_lock = threading.Lock()
        self._training_state: dict[str, Any] = {
            "running": False,
            "last_result": None,
            "last_error": None,
            "started_at": None,
            "finished_at": None,
        }

        # 啟動閒置監控執行緒
        self._stop_watchdog = threading.Event()
        self._watchdog_thread = threading.Thread(target=self._idle_watchdog_loop, daemon=True)
        self._watchdog_thread.start()

    def _adapter_matches_model(self, adapter_dir: Path) -> bool:
        """確認 LoRA 權重確實是由目前 model_id 訓練而成，避免跨模型維度不符導致載入失敗。"""
        cfg_path = adapter_dir / "adapter_config.json"
        if not cfg_path.exists():
            return False
        try:
            cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
            trained_model = (cfg.get("model") or "").strip()
            return trained_model == self.model_id
        except Exception:
            return False

    def list_available_adapters(self) -> list[str]:
        """列出所有與目前模型相容的本地 LoRA 版本（含 'base'）。"""
        versions: list[str] = []
        if self.adapters_root.exists():
            for p in self.adapters_root.iterdir():
                if (
                    p.is_dir()
                    and (p / "adapters.safetensors").exists()
                    and self._adapter_matches_model(p)
                ):
                    versions.append(p.name)

        def _sort_key(v: str) -> tuple[int, str]:
            m = re.match(r"^v(\d+)$", v)
            return (int(m.group(1)), v) if m else (0, v)

        versions.sort(key=_sort_key, reverse=True)
        return versions + ["base"]

    def get_active_adapter_name(self) -> str:
        """讀取目前設定且與現行模型相容的預設 Adapter 版本。"""
        avail = self.list_available_adapters()
        marker = self.adapters_root / "active_version.txt"
        if marker.exists():
            ver = marker.read_text(encoding="utf-8").strip()
            if ver in avail:
                return ver
        non_base = [v for v in avail if v != "base"]
        return non_base[0] if non_base else "base"

    def select_adapter(self, version: str) -> str:
        """切換或回滾至指定 Adapter 版本，並於下次推論（或立即）重新載入。"""
        version = version.strip()
        avail = self.list_available_adapters()
        if version not in avail:
            raise ValueError(f"找不到版本 '{version}'，可用版本：{avail}")
        (self.adapters_root / "active_version.txt").write_text(version, encoding="utf-8")
        # 若目前模型已載入且版本不同，立即卸載以便以新權重熱載入
        if self._model is not None and self._loaded_adapter != version:
            self.unload_model()
        return version

    def cancel_active_generation(self) -> int:
        """立即中斷目前進行中的推論，並遞增序號。"""
        with self._cancel_lock:
            self._request_seq += 1
            if self._active_cancel is not None:
                self._active_cancel.set()
            return self._request_seq

    def _begin_request(self) -> tuple[int, threading.Event]:
        """登記新請求並立即中斷任何舊請求。"""
        ev = threading.Event()
        with self._cancel_lock:
            self._request_seq += 1
            if self._active_cancel is not None:
                self._active_cancel.set()
            self._active_cancel = ev
            return self._request_seq, ev

    def _is_stale(self, seq: int, cancel_ev: threading.Event) -> bool:
        return cancel_ev.is_set() or seq != self._request_seq

    def _ensure_loaded_locked(self) -> None:
        """需在持有 _gpu_lock 時呼叫：確保模型、LoRA 權重與 System Prompt KV Cache 已就緒。"""
        target_adapter = self.get_active_adapter_name()
        if self._model is not None and self._loaded_adapter == target_adapter:
            return

        import mlx.core as mx
        from mlx_lm import load
        from mlx_lm.models.cache import make_prompt_cache

        self._is_loading = True
        try:
            # 先釋放舊模型
            if self._model is not None:
                self._model = None
                self._tokenizer = None
                self._base_cache = None
                gc.collect()
                mx.clear_cache()

            adapter_path = None
            if target_adapter != "base":
                candidate = self.adapters_root / target_adapter
                if (candidate / "adapters.safetensors").exists():
                    adapter_path = str(candidate)

            t0 = time.perf_counter()
            if adapter_path:
                model, tokenizer = load(self.model_id, adapter_path=adapter_path)
            else:
                model, tokenizer = load(self.model_id)

            # 預先計算 System Prompt KV Cache
            prefix_text = f"<|im_start|>system\n{SYSTEM_PROMPT}<|im_end|>\n<|im_start|>user\n"
            prefix_tokens = tokenizer.encode(prefix_text, add_special_tokens=False)
            cache = make_prompt_cache(model)
            _ = model(mx.array([prefix_tokens]), cache=cache)
            mx.eval([c.state for c in cache])

            self._model = model
            self._tokenizer = tokenizer
            self._prefix_text = prefix_text
            self._prefix_tokens = prefix_tokens
            self._base_cache = cache
            self._clear_session_context_locked()
            self._loaded_adapter = target_adapter
            self._last_activity = time.monotonic()
            print(
                f"✅ [MLXDaemon] 模型載入完成 ({self.model_id} | adapter={target_adapter}) "
                f"耗時 {time.perf_counter()-t0:.2f}s | KV prefix={len(prefix_tokens)} tokens",
                flush=True,
            )
        finally:
            self._is_loading = False

    def _clear_session_context_locked(self) -> None:
        self._session_context_block = ""
        self._session_prefix_tokens = []
        self._session_cache = None

    def _prepare_session_context_locked(self, context_block: str) -> bool:
        """需在持有 _gpu_lock 且模型已載入時呼叫：基於 _base_cache 預先計算單次畫面的 Session KV Cache。"""
        if not context_block or self._model is None or self._tokenizer is None or self._base_cache is None:
            return False
        if self._session_context_block == context_block and self._session_cache is not None:
            return True

        import mlx.core as mx

        combined_tokens = self._tokenizer.encode(self._prefix_text + context_block, add_special_tokens=False)
        if combined_tokens[: len(self._prefix_tokens)] != self._prefix_tokens:
            self._clear_session_context_locked()
            return False

        delta_tokens = combined_tokens[len(self._prefix_tokens) :]
        if not delta_tokens:
            self._clear_session_context_locked()
            return False

        sess_cache = copy.deepcopy(self._base_cache)
        _ = self._model(mx.array([delta_tokens]), cache=sess_cache)
        mx.eval([c.state for c in sess_cache])

        self._session_context_block = context_block
        self._session_prefix_tokens = combined_tokens
        self._session_cache = sess_cache
        self._last_activity = time.monotonic()
        return True

    def prepare_session_context_async(self, raw_screen_context: str) -> bool:
        """喚醒浮動視窗完成 L1/L2 擷取後於背景預熱 Session KV Cache（僅在模型已在線且無活躍推論時執行）。"""
        context_block = build_screen_context_block(raw_screen_context)
        if not context_block or self._model is None:
            return False

        def _task() -> None:
            # 若已有推論請求佔用 GPU，直接讓該次推論自行順帶預熱即可，不搶資源
            if not self._gpu_lock.acquire(blocking=False):
                return
            try:
                if self._model is not None and self._base_cache is not None:
                    self._prepare_session_context_locked(context_block)
            except Exception as exc:
                print(f"⚠️ [MLXDaemon] 預熱畫面 Session KV Cache 失敗: {exc}", flush=True)
            finally:
                self._gpu_lock.release()

        self._mlx_executor.submit(_task)
        return True

    def clear_session_context(self) -> None:
        """關窗或關閉畫面感知時即刻清空 GPU RAM 內的畫面 Session KV Cache。"""
        def _task() -> None:
            with self._gpu_lock:
                self._clear_session_context_locked()

        self._mlx_executor.submit(_task)

    def warmup(self) -> None:
        fut = self._mlx_executor.submit(self._warmup_on_mlx_thread)
        fut.result()

    def _warmup_on_mlx_thread(self) -> None:
        with self._gpu_lock:
            self._ensure_loaded_locked()

    def unload_model(self) -> bool:
        """卸載模型並釋放 Unified Memory（於專用 MLX 執行緒執行）。"""
        self.cancel_active_generation()
        fut = self._mlx_executor.submit(self._unload_on_mlx_thread)
        return bool(fut.result())

    def _unload_on_mlx_thread(self) -> bool:
        with self._gpu_lock:
            if self._model is None:
                return False
            import mlx.core as mx

            self._model = None
            self._tokenizer = None
            self._base_cache = None
            self._prefix_text = ""
            self._prefix_tokens = []
            self._clear_session_context_locked()
            gc.collect()
            mx.clear_cache()
            print("💤 [MLXDaemon] 模型已卸載並釋放記憶體", flush=True)
            return True

    def _idle_watchdog_loop(self) -> None:
        while not self._stop_watchdog.wait(timeout=30.0):
            if self._model is None:
                continue
            idle_for = time.monotonic() - self._last_activity
            if idle_for >= self.idle_timeout_sec and not self._training_state["running"]:
                print(f"💤 [MLXDaemon] 閒置達 {idle_for:.0f}s，自動卸載模型釋放 RAM", flush=True)
                self.unload_model()

    def shutdown(self) -> None:
        self._stop_watchdog.set()
        try:
            self.unload_model()
        finally:
            self._mlx_executor.shutdown(wait=False)

    def health_info(self) -> dict[str, Any]:
        active_mem_mb = 0.0
        if self._model is not None:
            try:
                import mlx.core as mx

                active_mem_mb = round(mx.get_active_memory() / (1024 * 1024), 1)
            except Exception:
                active_mem_mb = 0.0

        fb_stats = self.store.stats()
        idle_for = round(time.monotonic() - self._last_activity, 1) if self._model is not None else 0.0
        return {
            "status": "ok",
            "model_id": self.model_id,
            "model_loaded": self._model is not None,
            "is_loading": self._is_loading,
            "active_adapter": self.get_active_adapter_name(),
            "loaded_adapter": self._loaded_adapter if self._model is not None else None,
            "available_adapters": self.list_available_adapters(),
            "gpu_memory_mb": active_mem_mb,
            "idle_seconds": idle_for,
            "idle_timeout_sec": self.idle_timeout_sec,
            "feedback_total": fb_stats["total"],
            "feedback_untrained": fb_stats["untrained"],
            "feedback_edited": fb_stats["edited"],
            "training": dict(self._training_state),
        }

    def trigger_incremental_training(self) -> dict[str, Any]:
        """在背景子程序啟動增量 LoRA 重訓，完成後自動熱切換至新版本。"""
        with self._train_lock:
            if self._training_state["running"]:
                return {"started": False, "message": "目前已有學習訓練正在進行中"}
            self._training_state = {
                "running": True,
                "last_result": None,
                "last_error": None,
                "started_at": time.strftime("%Y-%m-%d %H:%M:%S"),
                "finished_at": None,
            }

        def _worker() -> None:
            try:
                # 訓練前先釋放推論模型記憶體，避免 M4 16GB 同時佔雙份記憶體
                self.unload_model()
                script = ENGINE_ROOT / "pipeline" / "3_train_lora.py"
                proc = subprocess.run(
                    [
                        sys.executable,
                        str(script),
                        "--model",
                        self.model_id,
                        "--include-feedback",
                        "--skip-benchmark",
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                with self._train_lock:
                    self._training_state["running"] = False
                    self._training_state["finished_at"] = time.strftime("%Y-%m-%d %H:%M:%S")
                    if proc.returncode == 0:
                        self._training_state["last_result"] = f"已更新至 {self.get_active_adapter_name()}"
                        self._training_state["last_error"] = None
                    else:
                        self._training_state["last_result"] = None
                        self._training_state["last_error"] = (proc.stderr or proc.stdout)[-400:]
            except Exception as exc:
                with self._train_lock:
                    self._training_state["running"] = False
                    self._training_state["finished_at"] = time.strftime("%Y-%m-%d %H:%M:%S")
                    self._training_state["last_error"] = str(exc)

        threading.Thread(target=_worker, daemon=True).start()
        return {"started": True, "message": "已於背景啟動個人化增量學習"}

    async def stream_predict(
        self,
        req: PredictRequest,
        http_request: Request,
    ) -> AsyncGenerator[str, None]:
        """以 SSE 串流推送預測文字，支援客戶端斷線或新輸入時 15ms 內即時中斷。"""
        seq, cancel_ev = self._begin_request()
        loop = asyncio.get_running_loop()
        queue: asyncio.Queue[tuple[str, dict[str, Any]] | None] = asyncio.Queue()

        mode = normalize_mode(req.mode)
        app_name = normalize_app_name(req.app_name)
        keywords = req.keywords.strip()

        def _push(event_type: str, payload: dict[str, Any]) -> None:
            loop.call_soon_threadsafe(queue.put_nowait, (event_type, payload))

        def _producer() -> None:
            try:
                if self._is_stale(seq, cancel_ev):
                    _push("cancelled", {"reason": "superseded"})
                    return

                # 檢索本地短期記憶（嚴格高相關門檻，最多 1 筆低權重口氣參考）
                few_shots: list[tuple[str, str]] = []
                if req.use_memory:
                    few_shots = self.store.search_similar(
                        keywords=keywords, app_name=app_name, mode=mode, limit=1
                    )

                with self._gpu_lock:
                    if self._is_stale(seq, cancel_ev):
                        _push("cancelled", {"reason": "superseded_before_gpu"})
                        return

                    if self._model is None or self._loaded_adapter != self.get_active_adapter_name():
                        _push("status", {"state": "loading_model", "message": "喚醒本地 AI 引擎中…"})
                        self._ensure_loaded_locked()

                    if self._is_stale(seq, cancel_ev):
                        _push("cancelled", {"reason": "superseded_after_load"})
                        return

                    from mlx_lm import stream_generate
                    from mlx_lm.sample_utils import make_logits_processors, make_sampler

                    self._last_activity = time.monotonic()
                    effective_screen_ctx: str | None = None
                    screen_context_skipped = False
                    if req.screen_context and req.screen_context.strip():
                        if is_screen_context_relevant(keywords, req.screen_context, app_name=app_name):
                            effective_screen_ctx = req.screen_context
                        else:
                            screen_context_skipped = True

                    context_block = build_screen_context_block(effective_screen_ctx)
                    has_screen_context = bool(context_block)
                    session_cache_hit = False

                    # < 1ms 動態領域專家偵測：支援使用者手動指定領域（domain_override），自動模式下極短上文回覆交由 4B 原生理解
                    domain_match = get_domain_coach().analyze(
                        keywords=keywords,
                        app_name=app_name,
                        screen_context=effective_screen_ctx,
                        max_chips=3,
                        domain_override=req.domain_override,
                    )
                    is_contextual_short_reply = (
                        has_screen_context
                        and domain_match is None
                        and (req.domain_override in (None, "", "auto"))
                        and len(keywords) <= 20
                    )

                    messages = build_messages(
                        keywords=keywords,
                        mode=mode,
                        app_name=app_name,
                        few_shot_examples=few_shots if (few_shots and not is_contextual_short_reply) else None,
                        screen_context=effective_screen_ctx,
                        domain_name=domain_match.name if domain_match else None,
                        domain_rules=domain_match.expert_rules if domain_match else None,
                    )
                    full_prompt = self._tokenizer.apply_chat_template(
                        messages, tokenize=False, add_generation_prompt=True
                    )
                    full_tokens = self._tokenizer.encode(full_prompt, add_special_tokens=False)
                    sampler = make_sampler(temp=0.20, top_p=0.9)
                    logits_processors = make_logits_processors(
                        repetition_penalty=1.08,
                        repetition_context_size=64,
                    )
                    max_toks = 230 if mode == "詳細" else 135

                    if has_screen_context:
                        was_warm = (
                            self._session_context_block == context_block
                            and self._session_cache is not None
                        )
                        if self._prepare_session_context_locked(context_block):
                            session_cache_hit = was_warm

                    _push(
                        "status",
                        {
                            "state": "generating",
                            "adapter": self._loaded_adapter,
                            "memory_hits": len(few_shots),
                            "has_screen_context": has_screen_context,
                            "screen_context_skipped": screen_context_skipped,
                            "session_cache_hit": session_cache_hit,
                            "domain": domain_match.to_dict() if domain_match else None,
                        },
                    )

                    t0 = time.perf_counter()
                    first_t: float | None = None
                    collected: list[str] = []
                    gen_tokens = 0

                    if (
                        has_screen_context
                        and self._session_cache is not None
                        and full_tokens[: len(self._session_prefix_tokens)] == self._session_prefix_tokens
                    ):
                        suffix_tokens = full_tokens[len(self._session_prefix_tokens) :]
                        req_cache = copy.deepcopy(self._session_cache)
                        stream = stream_generate(
                            self._model,
                            self._tokenizer,
                            prompt=suffix_tokens,
                            max_tokens=max_toks,
                            sampler=sampler,
                            logits_processors=logits_processors,
                            prompt_cache=req_cache,
                        )
                    elif (
                        self._base_cache is not None
                        and full_tokens[: len(self._prefix_tokens)] == self._prefix_tokens
                    ):
                        suffix_tokens = full_tokens[len(self._prefix_tokens) :]
                        req_cache = copy.deepcopy(self._base_cache)
                        stream = stream_generate(
                            self._model,
                            self._tokenizer,
                            prompt=suffix_tokens,
                            max_tokens=max_toks,
                            sampler=sampler,
                            logits_processors=logits_processors,
                            prompt_cache=req_cache,
                        )
                    else:
                        stream = stream_generate(
                            self._model,
                            self._tokenizer,
                            prompt=full_tokens,
                            max_tokens=max_toks,
                            sampler=sampler,
                            logits_processors=logits_processors,
                        )

                    for resp in stream:
                        if self._is_stale(seq, cancel_ev):
                            _push("cancelled", {"reason": "aborted_mid_stream"})
                            return
                        if first_t is None:
                            first_t = time.perf_counter()
                        piece = _normalize_tw_piece(resp.text)
                        if piece:
                            collected.append(piece)
                            _push("token", {"text": piece})
                        gen_tokens = resp.generation_tokens

                    t_end = time.perf_counter()
                    self._last_activity = time.monotonic()
                    final_text = "".join(collected).strip()
                    ttft_ms = round(((first_t or t_end) - t0) * 1000.0, 1)
                    total_ms = round((t_end - t0) * 1000.0, 1)
                    gen_dur = max(0.001, t_end - (first_t or t0))
                    tps = round(
                        (max(0, gen_tokens - 1) / gen_dur)
                        if gen_tokens > 1
                        else (gen_tokens / max(0.001, t_end - t0)),
                        1,
                    )
                    _push(
                        "done",
                        {
                            "text": final_text,
                            "ttft_ms": ttft_ms,
                            "total_ms": total_ms,
                            "tokens": gen_tokens,
                            "tok_per_sec": tps,
                            "adapter": self._loaded_adapter,
                            "memory_hits": len(few_shots),
                            "has_screen_context": has_screen_context,
                            "screen_context_skipped": screen_context_skipped,
                            "session_cache_hit": session_cache_hit,
                            "domain": domain_match.to_dict() if domain_match else None,
                        },
                    )
            except Exception as exc:
                _push("error", {"message": str(exc)})
            finally:
                loop.call_soon_threadsafe(queue.put_nowait, None)

        self._mlx_executor.submit(_producer)

        try:
            while True:
                if await http_request.is_disconnected():
                    cancel_ev.set()
                    break
                try:
                    item = await asyncio.wait_for(queue.get(), timeout=0.15)
                except asyncio.TimeoutError:
                    continue
                if item is None:
                    break
                ev_type, payload = item
                yield f"event: {ev_type}\ndata: {json.dumps(payload, ensure_ascii=False)}\n\n"
        except asyncio.CancelledError:
            cancel_ev.set()
            raise

    def polish_text(self, req: PolishRequest) -> dict[str, Any]:
        """VoiceAI 語音潤飾專用端點：複用已載入的 MLX 4B 模型，獨立推論且不干擾 PromptKey KV Cache。"""
        from mlx_lm import stream_generate
        from mlx_lm.sample_utils import make_logits_processors, make_sampler

        with self._gpu_lock:
            self._ensure_loaded_locked()
            assert self._model is not None and self._tokenizer is not None

            messages = [
                {"role": "system", "content": req.system},
                {"role": "user", "content": req.user},
            ]
            full_text = self._tokenizer.apply_chat_template(
                messages,
                tokenize=False,
                add_generation_prompt=True,
            )
            full_tokens = self._tokenizer.encode(full_text)

            sampler = make_sampler(temp=req.temperature, top_p=0.85)
            logits_processors = make_logits_processors(
                repetition_penalty=1.08,
                repetition_context_size=64,
            )

            t0 = time.perf_counter()
            collected: list[str] = []
            gen_tokens = 0

            stream = stream_generate(
                self._model,
                self._tokenizer,
                prompt=full_tokens,
                max_tokens=req.max_tokens,
                sampler=sampler,
                logits_processors=logits_processors,
            )
            for resp in stream:
                piece = _normalize_tw_piece(resp.text) if req.normalize_tw else resp.text
                if piece:
                    collected.append(piece)
                gen_tokens = resp.generation_tokens

            t_end = time.perf_counter()
            self._last_activity = time.monotonic()
            final_text = "".join(collected).strip()
            total_ms = round((t_end - t0) * 1000.0, 1)
            tps = round(gen_tokens / max(0.001, t_end - t0), 1)
            return {
                "text": final_text,
                "model": self.model_id,
                "tokens": gen_tokens,
                "total_ms": total_ms,
                "tok_per_sec": tps,
            }


def create_app(engine: MLXPromptEngine) -> FastAPI:
    app = FastAPI(title="PromptKey Local MLX Engine", version="1.0.0")

    @app.get("/api/health")
    async def health() -> dict[str, Any]:
        return engine.health_info()

    @app.post("/api/predict")
    async def predict(req: PredictRequest, request: Request) -> StreamingResponse:
        return StreamingResponse(
            engine.stream_predict(req, request),
            media_type="text/event-stream",
            headers={
                "Cache-Control": "no-cache",
                "Connection": "keep-alive",
                "X-Accel-Buffering": "no",
            },
        )

    @app.post("/api/cancel")
    async def cancel() -> dict[str, Any]:
        seq = engine.cancel_active_generation()
        return {"cancelled": True, "seq": seq}

    @app.post("/api/polish")
    async def polish(req: PolishRequest) -> dict[str, Any]:
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(engine._mlx_executor, engine.polish_text, req)

    @app.post("/api/context/prepare")
    async def prepare_context(req: ContextPrepareRequest) -> dict[str, Any]:
        scheduled = engine.prepare_session_context_async(req.screen_context)
        return {"scheduled": scheduled}

    @app.post("/api/context/clear")
    async def clear_context() -> dict[str, Any]:
        engine.clear_session_context()
        return {"cleared": True}

    @app.post("/api/warmup")
    async def warmup() -> dict[str, Any]:
        engine._mlx_executor.submit(engine._warmup_on_mlx_thread)
        return {"warming_up": True}

    @app.post("/api/unload")
    async def unload() -> dict[str, Any]:
        unloaded = await asyncio.to_thread(engine.unload_model)
        return {"unloaded": unloaded}

    @app.post("/api/feedback")
    async def save_feedback(req: FeedbackRequest) -> dict[str, Any]:
        row_id = engine.store.record_feedback(
            app_name=normalize_app_name(req.app_name),
            mode=normalize_mode(req.mode),
            keywords=req.keywords,
            predicted_text=req.predicted_text,
            final_text=req.final_text,
            used_screen_context=req.used_screen_context,
            idempotency_key=req.idempotency_key,
        )
        return {"id": row_id, "stats": engine.store.stats()}

    @app.get("/api/feedback/recent")
    async def recent_feedback(limit: int = 20) -> dict[str, Any]:
        return {"items": engine.store.list_recent(limit=max(1, min(100, limit))), "stats": engine.store.stats()}

    @app.post("/api/adapter/select")
    async def select_adapter(req: AdapterSelectRequest) -> dict[str, Any]:
        try:
            ver = engine.select_adapter(req.version)
            return {"active_adapter": ver, "available_adapters": engine.list_available_adapters()}
        except ValueError as exc:
            raise HTTPException(status_code=400, detail=str(exc))

    @app.post("/api/config/idle")
    async def set_idle_timeout(req: IdleConfigRequest) -> dict[str, Any]:
        engine.idle_timeout_sec = req.idle_timeout_sec
        return {"idle_timeout_sec": engine.idle_timeout_sec}

    @app.post("/api/train")
    async def train() -> dict[str, Any]:
        return engine.trigger_incremental_training()

    @app.post("/api/shutdown")
    async def shutdown() -> JSONResponse:
        def _exit() -> None:
            time.sleep(0.15)
            engine.shutdown()
            os.kill(os.getpid(), signal.SIGTERM)

        threading.Thread(target=_exit, daemon=True).start()
        return JSONResponse({"shutting_down": True})

    return app


def main() -> None:
    parser = argparse.ArgumentParser(description="啟動 PromptKey 本地 MLX 推論服務")
    parser.add_argument("--host", type=str, default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18421)
    parser.add_argument("--model", type=str, default=DEFAULT_MODEL_ID)
    parser.add_argument("--data-dir", type=Path, default=ENGINE_ROOT / "data")
    parser.add_argument("--idle-timeout", type=int, default=900, help="閒置自動卸載秒數（預設 900s = 15 分鐘）")
    parser.add_argument("--preload", action="store_true", help="啟動時立即預載模型與 KV Cache")
    args = parser.parse_args()

    engine = MLXPromptEngine(
        model_id=args.model,
        data_dir=args.data_dir,
        idle_timeout_sec=args.idle_timeout,
    )
    if args.preload:
        engine._mlx_executor.submit(engine._warmup_on_mlx_thread)

    app = create_app(engine)
    print(f"🚀 [MLXDaemon] 監聽 http://{args.host}:{args.port} (model={args.model})", flush=True)
    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
