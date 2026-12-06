"""輕量級滑動視窗請求速率限制器（Rate Limiter），保護認證、Webhook 與 AI 端點免遭暴力試探與濫用。"""

import os
import threading
import time
from collections import deque
from typing import Deque, Dict
from fastapi import HTTPException, Request

ENV_RATE_LIMITER_ENABLED = "ENABLE_RATE_LIMITING"
TRUTHY_VALUES = ("true", "1", "yes")

BUCKET_AUTH = "auth"
BUCKET_WEBHOOK = "webhook"
BUCKET_AI = "ai"

AUTH_MAX_REQUESTS = 30
AUTH_WINDOW_SECONDS = 60

WEBHOOK_MAX_REQUESTS = 120
WEBHOOK_WINDOW_SECONDS = 60

AI_MAX_REQUESTS = 20
AI_WINDOW_SECONDS = 60


class InMemoryRateLimiter:
    """純記憶體執行緒安全之滑動視窗限流器（與 FastAPI 解耦，便於單元測試）。"""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._events: Dict[str, Deque[float]] = {}

    def check_and_record(
        self,
        bucket: str,
        subject_key: str,
        max_requests: int,
        window_seconds: int,
        now_ts: float = None,
    ) -> bool:
        """若未超過限額則記錄本次請求並回傳 True；超限回傳 False。"""
        if max_requests <= 0 or window_seconds <= 0:
            return True

        now = time.monotonic() if now_ts is None else now_ts
        cutoff = now - window_seconds
        composite_key = f"{bucket}:{subject_key}"

        with self._lock:
            q = self._events.get(composite_key)
            if q is None:
                q = deque()
                self._events[composite_key] = q

            while q and q[0] <= cutoff:
                q.popleft()

            if len(q) >= max_requests:
                return False

            q.append(now)
            return True

    def reset(self) -> None:
        """清空所有限流計數紀錄（供測試或重置使用）。"""
        with self._lock:
            self._events.clear()


rate_limiter = InMemoryRateLimiter()


def extract_client_ip(request: Request) -> str:
    """安全取得來訪客戶端 IP（優先讀取反向代理 X-Forwarded-For 第一個位址）。"""
    forwarded = request.headers.get("x-forwarded-for", "").strip()
    if forwarded:
        first_ip = forwarded.split(",")[0].strip()
        if first_ip:
            return first_ip
    if request.client and request.client.host:
        return request.client.host
    return "unknown"


def enforce_rate_limit(
    request: Request,
    bucket: str,
    max_requests: int,
    window_seconds: int,
    extra_key: str = "",
) -> None:
    """FastAPI 端點防濫用檢查，超過限額時回傳 429 Too Many Requests。"""
    enabled = os.getenv(ENV_RATE_LIMITER_ENABLED, "true").strip().lower() in TRUTHY_VALUES
    if not enabled:
        return

    client_ip = extract_client_ip(request)
    subject = f"{client_ip}:{extra_key}" if extra_key else client_ip
    allowed = rate_limiter.check_and_record(
        bucket=bucket,
        subject_key=subject,
        max_requests=max_requests,
        window_seconds=window_seconds,
    )
    if not allowed:
        raise HTTPException(
            status_code=429,
            detail="請求過於頻繁，請稍候再試",
        )
