import sys
if sys.platform.startswith('win'):
    try:
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass

import os
from typing import List, Optional
from fastapi import FastAPI, Request, Depends, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, HTMLResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy.orm import Session

from .core.database import engine, Base, get_db
from .schemas import ApplePayWebhookPayload, ApplePayWebhookResponse
from . import models  # 確保所有 ORM Model 均被載入註冊
from .services.auth_service import run_schema_migrations
from .services.public_pages import render_home_page, render_privacy_page, render_terms_page
from .services.scheduler import start_scheduler, stop_scheduler
from .routers import auth, accounts, transactions, bills, stocks, recurring, settings, analytics, webhook, installments, ai_advisor, onboarding

# 初始化資料表與升級既有資料庫欄位
Base.metadata.create_all(bind=engine)
run_schema_migrations(engine)

# 領域環境設定常數
TRUTHY_ENV_VALUES = ("true", "1", "yes")
ENV_ENABLE_API_DOCS = "ENABLE_API_DOCS"
ENV_ENABLE_WEB_UI = "ENABLE_WEB_UI"
ENV_ALLOWED_CORS_ORIGINS = "ALLOWED_CORS_ORIGINS"
DEFAULT_ALLOWED_CORS_ORIGINS = (
    "https://hero-account-book-leo.fly.dev",
    "http://localhost:8000",
    "http://localhost:8080",
    "http://127.0.0.1:8000",
    "http://127.0.0.1:8080",
)


def resolve_cors_origins(raw_env: Optional[str]) -> List[str]:
    """純邏輯：解析環境變數中之 CORS 白名單網域，預設僅放行正式域名與本機開發端點。"""
    cleaned = (raw_env or "").strip()
    if not cleaned:
        return list(DEFAULT_ALLOWED_CORS_ORIGINS)
    origins = [item.strip() for item in cleaned.split(",") if item.strip()]
    return origins or list(DEFAULT_ALLOWED_CORS_ORIGINS)
HEADLESS_STATUS_PAYLOAD = {
    "status": "ok",
    "message": "Account Book API is running",
    "mode": "native-api-only"
}

# 檢查是否啟用 API 互動文件 (預設關閉以提升公網資安防護；本機若需除錯可設 ENABLE_API_DOCS=true)
ENABLE_API_DOCS = os.getenv(ENV_ENABLE_API_DOCS, "false").lower() in TRUTHY_ENV_VALUES

# 檢查是否啟用舊版網頁前端 UI (預設關閉，全面改由純原生 SwiftUI iOS App 存取 API；若需臨時啟用可設 ENABLE_WEB_UI=true)
ENABLE_WEB_UI = os.getenv(ENV_ENABLE_WEB_UI, "false").lower() in TRUTHY_ENV_VALUES

app = FastAPI(
    title="Personal Finance & Auto Bill Debit",
    description="多帳戶資產記帳、AI 智能多單據辨識 (各家信用卡/薪資單) 與自動扣款系統",
    version="2.1.0",
    docs_url="/docs" if ENABLE_API_DOCS else None,
    redoc_url="/redoc" if ENABLE_API_DOCS else None,
    openapi_url="/openapi.json" if ENABLE_API_DOCS else None,
)

# 支援跨來源存取 (CORS 白名單可由 ALLOWED_CORS_ORIGINS 覆寫，預設收緊為受信任網域)
cors_origins = resolve_cors_origins(os.getenv(ENV_ALLOWED_CORS_ORIGINS))
allow_wildcard_cors = cors_origins == ["*"]
app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_origins,
    allow_credentials=not allow_wildcard_cors,
    allow_methods=["*"],
    allow_headers=["*"],
)

# [相容保留 / 潛在 Dead Code] 舊版網頁版靜態資源目錄與 PWA 路由（預設關閉，僅於 ENABLE_WEB_UI=true 時掛載）
static_dir = os.path.join(os.path.dirname(__file__), "static")
if ENABLE_WEB_UI and os.path.exists(static_dir):
    app.mount("/static", StaticFiles(directory=static_dir), name="static")


@app.get("/")
def serve_index(request: Request):
    # [相容保留 / 潛在 Dead Code] 舊版網頁首頁入口；預設僅對瀏覽器請求提供純淨應用程式首頁，API 請求維持回傳純 JSON 狀態
    if ENABLE_WEB_UI:
        index_file = os.path.join(static_dir, "index.html")
        if os.path.exists(index_file):
            return FileResponse(
                index_file,
                headers={
                    "Cache-Control": "no-cache, no-store, must-revalidate",
                    "Pragma": "no-cache",
                    "Expires": "0"
                }
            )
    if "text/html" in request.headers.get("accept", "").lower():
        return HTMLResponse(content=render_home_page())
    return HEADLESS_STATUS_PAYLOAD


@app.get("/privacy", include_in_schema=False)
def serve_privacy_policy():
    """提供 Google OAuth 同意畫面使用之公開隱私權政策頁面"""
    return HTMLResponse(content=render_privacy_page())


@app.get("/terms", include_in_schema=False)
def serve_terms_of_service():
    """提供 Google OAuth 同意畫面使用之公開服務條款頁面"""
    return HTMLResponse(content=render_terms_page())


@app.post("/", response_model=ApplePayWebhookResponse, include_in_schema=False)
async def handle_root_post_webhook(
    request: Request,
    db: Session = Depends(get_db)
):
    """
    容錯轉發：iOS 捷徑或推播自動化若誤將請求發送至根路徑 '/' (省略了 '/api/webhook/apple-pay')，
    自動導向 Webhook 處理流程，防止 405 Method Not Allowed 導致記帳遺漏。
    """
    try:
        data = await request.json()
    except Exception:
        raise HTTPException(status_code=400, detail="請傳入有效的 JSON 格式")

    payload = ApplePayWebhookPayload(**data)
    token = request.query_params.get("token")
    return webhook.handle_apple_pay_webhook(payload=payload, request=request, token=token, db=db)


# [相容保留 / 潛在 Dead Code] 舊版 PWA Manifest 與 Service Worker 路由（預設停用，僅於 ENABLE_WEB_UI=true 時啟用）
if ENABLE_WEB_UI:
    @app.get("/manifest.json")
    @app.get("/manifest.webmanifest")
    def serve_manifest():
        manifest_file = os.path.join(static_dir, "manifest.json")
        if os.path.exists(manifest_file):
            return FileResponse(
                manifest_file,
                media_type="application/manifest+json",
                headers={"Cache-Control": "no-cache"}
            )
        return {"error": "Manifest not found"}

    @app.get("/sw.js")
    def serve_sw():
        sw_file = os.path.join(static_dir, "sw.js")
        if os.path.exists(sw_file):
            return FileResponse(
                sw_file,
                media_type="application/javascript",
                headers={
                    "Service-Worker-Allowed": "/",
                    "Cache-Control": "no-cache, no-store, must-revalidate"
                }
            )
        return {"error": "Service worker not found"}


@app.on_event("startup")
def on_startup():
    start_scheduler()


@app.on_event("shutdown")
def on_shutdown():
    stop_scheduler()


# 註冊各領域模組路由 (High Cohesion, Low Coupling)
app.include_router(auth.router)
app.include_router(accounts.router)
app.include_router(transactions.router)
app.include_router(bills.router)
app.include_router(stocks.router)
app.include_router(recurring.router)
app.include_router(settings.router)
app.include_router(analytics.router)
app.include_router(webhook.router)
app.include_router(installments.router)
app.include_router(ai_advisor.router)
app.include_router(onboarding.router)
