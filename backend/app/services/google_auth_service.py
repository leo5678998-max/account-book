import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import time
import urllib.parse
from typing import Any, Dict, List, Optional, Tuple

import requests
from fastapi import HTTPException, Request
from sqlalchemy.orm import Session

from ..models import Account, User
from .accounting_service import get_setting, save_setting
from .auth_service import _get_jwt_secret, create_access_token, hash_password

# ==============================================================================
# 領域常數定義 (Domain Constants) - 消除魔法字串
# ==============================================================================
GOOGLE_AUTH_ENDPOINT = "https://accounts.google.com/o/oauth2/v2/auth"
GOOGLE_TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token"
GOOGLE_USERINFO_ENDPOINT = "https://openidconnect.googleapis.com/v1/userinfo"
GOOGLE_TOKENINFO_ENDPOINT = "https://oauth2.googleapis.com/tokeninfo"

GOOGLE_LOGIN_SCOPES = ("openid", "email", "profile")
OAUTH_STATE_MODE_IOS_LOGIN = "ios_google_login"
OAUTH_STATE_TTL_SECONDS = 600

IOS_CALLBACK_SCHEME = "heroaccountbook"
IOS_OAUTH_CALLBACK_BASE = f"{IOS_CALLBACK_SCHEME}://oauth-callback"
GOOGLE_CALLBACK_PATH = "/api/auth/google/callback"

SETTING_GOOGLE_CLIENT_ID = "GOOGLE_CLIENT_ID"
SETTING_GOOGLE_CLIENT_SECRET = "GOOGLE_CLIENT_SECRET"
SETTING_IMAP_EMAIL = "IMAP_EMAIL"

ACTION_LOGIN_EXISTING = "LOGIN_EXISTING"
ACTION_BIND_EXISTING = "BIND_EXISTING"
ACTION_CREATE_NEW = "CREATE_NEW"
ACTION_REJECT = "REJECT"

MAX_USERNAME_LENGTH = 50
DEFAULT_NEW_ACCOUNT_NAME = "日常支出總帳"
DEFAULT_ACCOUNT_TYPE = "SAVINGS"
UPGRADEABLE_DISPLAY_NAMES = ("預設管理員", "訪客體驗帳本", "Guest 訪客")


# ==============================================================================
# 純商業邏輯運算函式 (Pure Business Logic - 零資料庫與網路 I/O 相依)
# ==============================================================================
def _b64url_encode(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def _b64url_decode(encoded: str) -> bytes:
    padding = "=" * ((4 - len(encoded) % 4) % 4)
    return base64.urlsafe_b64decode((encoded + padding).encode("ascii"))


def create_signed_oauth_state(
    secret: str,
    redirect_uri: str,
    bind_user_id: Optional[int] = None,
    ttl_seconds: int = OAUTH_STATE_TTL_SECONDS,
) -> str:
    """純邏輯：簽發防偽造之 OAuth state 權杖（含過期時間與可選綁定帳號 ID）"""
    now_ts = int(time.time())
    payload = {
        "mode": OAUTH_STATE_MODE_IOS_LOGIN,
        "redirect_uri": redirect_uri,
        "bind_uid": bind_user_id,
        "nonce": secrets.token_hex(8),
        "exp": now_ts + ttl_seconds,
    }
    p_b64 = _b64url_encode(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    sig = hmac.new(secret.encode("utf-8"), p_b64.encode("ascii"), hashlib.sha256).digest()
    return f"{p_b64}.{_b64url_encode(sig)}"


def verify_signed_oauth_state(secret: str, state_token: Optional[str]) -> Optional[Dict[str, Any]]:
    """純邏輯：驗證並解析 OAuth state 權杖，若簽章不符或過期回傳 None"""
    if not state_token or "." not in state_token:
        return None
    try:
        p_b64, s_b64 = state_token.split(".", 1)
        expected_sig = hmac.new(secret.encode("utf-8"), p_b64.encode("ascii"), hashlib.sha256).digest()
        actual_sig = _b64url_decode(s_b64)
        if not hmac.compare_digest(expected_sig, actual_sig):
            return None
        payload = json.loads(_b64url_decode(p_b64).decode("utf-8"))
        if payload.get("mode") != OAUTH_STATE_MODE_IOS_LOGIN:
            return None
        if int(payload.get("exp", 0)) < int(time.time()):
            return None
        return payload
    except Exception:
        return None


def build_google_authorize_url(client_id: str, redirect_uri: str, state_token: str) -> str:
    """純邏輯：組裝標準 Google OAuth 2.0 授權登入網址（僅要求 openid email profile 基本身分權限）"""
    params = {
        "client_id": client_id.strip(),
        "redirect_uri": redirect_uri.strip(),
        "response_type": "code",
        "scope": " ".join(GOOGLE_LOGIN_SCOPES),
        "state": state_token,
        "prompt": "select_account",
    }
    return f"{GOOGLE_AUTH_ENDPOINT}?{urllib.parse.urlencode(params)}"


def generate_unique_username(email: str, existing_usernames: List[str]) -> str:
    """純邏輯：從 Google 信箱產生不重複且符合長度上限之 username"""
    taken = {u.strip().lower() for u in existing_usernames if u}
    cleaned_email = email.strip().lower()
    if len(cleaned_email) <= MAX_USERNAME_LENGTH and cleaned_email not in taken:
        return cleaned_email

    local_part = re.sub(r"[^a-z0-9_.-]", "", cleaned_email.split("@")[0]) or "google_user"
    base = local_part[: MAX_USERNAME_LENGTH - 8]
    if base not in taken:
        return base

    for idx in range(1, 1000):
        candidate = f"{base}_{idx}"
        if candidate not in taken:
            return candidate
    return f"{base}_{secrets.token_hex(3)}"


def decide_google_user_resolution(
    google_sub: str,
    email: str,
    existing_users: List[Dict[str, Any]],
    owner_imap_email: Optional[str] = None,
    bind_user_id: Optional[int] = None,
    allow_new_user: bool = True,
) -> Dict[str, Any]:
    """
    純商業邏輯：決定 Google 登入後對應哪一位系統使用者（零資料庫相依，便於 100% 單元測試）。
    優先順序：
    1. google_sub 已綁定 -> 直接登入該使用者 (LOGIN_EXISTING)
    2. email 已存在（不分大小寫）-> 綁定 google_sub 並登入該使用者 (BIND_EXISTING)
    3. 帶有明確 bind_user_id（使用者於登入狀態點擊「綁定 Google 帳號」）且目標帳號尚未綁定其他 Google -> 綁定至該帳號 (BIND_EXISTING)
    4. 主帳號 (id=1) 尚未綁定任何 Google，且其設定之收信信箱 (IMAP_EMAIL) 與此 Google 信箱一致 -> 自動無縫綁定至主帳號 (BIND_EXISTING)
    5. 其餘新信箱 -> 若允許新使用者則建立獨立隔離新帳本 (CREATE_NEW)，否則拒絕 (REJECT)
    """
    norm_email = (email or "").strip().lower()
    norm_sub = (google_sub or "").strip()
    if not norm_sub or not norm_email:
        return {"action": ACTION_REJECT, "reason": "Google 回傳缺少帳號識別碼或信箱"}

    # 1. 比對 google_sub
    for u in existing_users:
        if u.get("google_sub") and str(u["google_sub"]).strip() == norm_sub:
            return {"action": ACTION_LOGIN_EXISTING, "target_user_id": int(u["id"])}

    # 2. 比對既有 email 或 username 等於該 email
    for u in existing_users:
        u_email = str(u.get("email") or "").strip().lower()
        u_name = str(u.get("username") or "").strip().lower()
        if u_email == norm_email or u_name == norm_email:
            return {"action": ACTION_BIND_EXISTING, "target_user_id": int(u["id"])}

    # 3. 若主帳號 (id=1) 尚未綁定 Google 且其設定之 IMAP 信箱與此 Gmail 一致，優先保護主帳號直接綁定認領
    owner = next((u for u in existing_users if int(u["id"]) == 1), None)
    norm_owner_imap = (owner_imap_email or "").strip().lower()
    if owner and not owner.get("google_sub") and not owner.get("email") and norm_owner_imap and norm_owner_imap == norm_email:
        return {"action": ACTION_BIND_EXISTING, "target_user_id": 1}

    # 4. 明確指定綁定帳號 (bind_user_id，例如 Guest 訪客一鍵綁定 Gmail 轉正升級)
    if bind_user_id is not None:
        target = next((u for u in existing_users if int(u["id"]) == int(bind_user_id)), None)
        if target:
            existing_sub = str(target.get("google_sub") or "").strip()
            if not existing_sub or existing_sub == norm_sub:
                return {"action": ACTION_BIND_EXISTING, "target_user_id": int(target["id"])}

    # 5. 建立全新獨立使用者帳本
    if allow_new_user:
        return {"action": ACTION_CREATE_NEW, "target_user_id": None}

    return {"action": ACTION_REJECT, "reason": "此伺服器目前未開放新 Google 帳號自動註冊"}


def build_ios_deep_link_redirect(
    token: Optional[str] = None,
    error: Optional[str] = None,
    is_new_user: bool = False,
) -> str:
    """純邏輯：建立喚醒 iOS 原生 ASWebAuthenticationSession 之回調 Deep Link"""
    params: Dict[str, str] = {}
    if token:
        params["token"] = token
        params["is_new_user"] = "true" if is_new_user else "false"
    if error:
        params["error"] = error
    return f"{IOS_OAUTH_CALLBACK_BASE}?{urllib.parse.urlencode(params)}"


# ==============================================================================
# 資料存取與外部 Google OAuth API 整合層 (Data Access & Integration Layer)
# ==============================================================================
def get_google_oauth_client_credentials(db: Session) -> Tuple[str, str]:
    """讀取系統層級 Google OAuth Client ID 與 Secret（優先環境變數，次之主帳號設定）"""
    client_id = (
        os.getenv(SETTING_GOOGLE_CLIENT_ID, "").strip()
        or get_setting(db, SETTING_GOOGLE_CLIENT_ID, "", user_id=1).strip()
    )
    client_secret = (
        os.getenv(SETTING_GOOGLE_CLIENT_SECRET, "").strip()
        or get_setting(db, SETTING_GOOGLE_CLIENT_SECRET, "", user_id=1).strip()
    )
    return client_id, client_secret


def is_google_login_configured(db: Session) -> bool:
    cid, csec = get_google_oauth_client_credentials(db)
    return bool(cid and csec)


def resolve_public_callback_uri(request: Request) -> str:
    """動態推導外部 HTTPS OAuth Redirect URI（相容 Fly.io X-Forwarded-Proto 反向代理）"""
    explicit_env = os.getenv("GOOGLE_LOGIN_REDIRECT_URI", "").strip()
    if explicit_env:
        return explicit_env

    proto = request.headers.get("x-forwarded-proto") or request.url.scheme or "https"
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
    if host and "localhost" not in host and "127.0.0.1" not in host:
        proto = "https"
    return f"{proto}://{host}{GOOGLE_CALLBACK_PATH}"


def exchange_google_code_for_profile(
    code: str,
    client_id: str,
    client_secret: str,
    redirect_uri: str,
) -> Dict[str, Any]:
    """以授權碼向 Google 換取 Access Token 並取得經驗證之使用者信箱與識別資訊"""
    token_resp = requests.post(
        GOOGLE_TOKEN_ENDPOINT,
        data={
            "code": code,
            "client_id": client_id,
            "client_secret": client_secret,
            "redirect_uri": redirect_uri,
            "grant_type": "authorization_code",
        },
        timeout=15,
    )
    if token_resp.status_code != 200:
        detail = token_resp.text[:200]
        raise ValueError(f"Google Token 交換失敗 ({token_resp.status_code}): {detail}")

    token_json = token_resp.json()
    access_token = token_json.get("access_token")
    if not access_token:
        raise ValueError("Google 未回傳有效 access_token")

    userinfo_resp = requests.get(
        GOOGLE_USERINFO_ENDPOINT,
        headers={"Authorization": f"Bearer {access_token}"},
        timeout=15,
    )
    if userinfo_resp.status_code != 200:
        raise ValueError("無法讀取 Google 使用者資訊")

    info = userinfo_resp.json()
    if not info.get("email_verified", True):
        raise ValueError("此 Google 帳號信箱尚未通過驗證")

    return {
        "sub": str(info.get("sub") or ""),
        "email": str(info.get("email") or "").strip().lower(),
        "name": str(info.get("name") or "").strip(),
        "picture": str(info.get("picture") or "").strip(),
    }


def verify_google_id_token_profile(id_token_str: str, expected_client_id: str = "") -> Dict[str, Any]:
    """直接向 Google TokenInfo 端點驗證原生傳入之 ID Token"""
    resp = requests.get(
        GOOGLE_TOKENINFO_ENDPOINT,
        params={"id_token": id_token_str},
        timeout=15,
    )
    if resp.status_code != 200:
        raise ValueError("無效或已過期的 Google ID Token")

    info = resp.json()
    if expected_client_id and info.get("aud") != expected_client_id:
        raise ValueError("Google ID Token 的 Client ID (aud) 與此伺服器不符")

    return {
        "sub": str(info.get("sub") or ""),
        "email": str(info.get("email") or "").strip().lower(),
        "name": str(info.get("name") or "").strip(),
        "picture": str(info.get("picture") or "").strip(),
    }


def authenticate_or_bind_google_user(
    db: Session,
    google_profile: Dict[str, Any],
    bind_user_id: Optional[int] = None,
) -> Tuple[User, str, bool]:
    """
    核心協調：根據 Google Profile 完成登入、綁定既有帳本或建立新獨立帳本，並簽發系統 JWT。
    回傳 (user, access_token, is_new_user)
    """
    all_users = db.query(User).order_by(User.id.asc()).all()
    user_dicts = [
        {
            "id": u.id,
            "username": u.username,
            "email": u.email,
            "google_sub": u.google_sub,
        }
        for u in all_users
    ]
    owner_imap = get_setting(db, SETTING_IMAP_EMAIL, "", user_id=1)
    allow_google_signup = os.getenv("ALLOW_GOOGLE_SIGNUP", "true").strip().lower() in ("true", "1", "yes")

    decision = decide_google_user_resolution(
        google_sub=google_profile.get("sub", ""),
        email=google_profile.get("email", ""),
        existing_users=user_dicts,
        owner_imap_email=owner_imap,
        bind_user_id=bind_user_id,
        allow_new_user=allow_google_signup,
    )

    action = decision["action"]
    if action == ACTION_REJECT:
        raise HTTPException(status_code=403, detail=decision.get("reason", "拒絕 Google 登入"))

    is_new = False
    if action in (ACTION_LOGIN_EXISTING, ACTION_BIND_EXISTING):
        target_id = int(decision["target_user_id"])
        user = db.query(User).filter(User.id == target_id).first()
        if not user:
            raise HTTPException(status_code=404, detail="找不到目標綁定帳號")

        if google_profile.get("sub"):
            user.google_sub = google_profile["sub"]
        if google_profile.get("email"):
            user.email = google_profile["email"]
            if not get_setting(db, SETTING_IMAP_EMAIL, "", user_id=user.id):
                save_setting(db, SETTING_IMAP_EMAIL, google_profile["email"], user_id=user.id)
        if google_profile.get("picture"):
            user.avatar_url = google_profile["picture"]
        if google_profile.get("name") and (not user.display_name or user.display_name in UPGRADEABLE_DISPLAY_NAMES):
            user.display_name = google_profile["name"]
        if getattr(user, "is_guest", False):
            user.is_guest = False
        db.commit()
        db.refresh(user)
    else:
        is_new = True
        existing_names = [u.username for u in all_users]
        new_username = generate_unique_username(google_profile["email"], existing_names)
        display_name = google_profile.get("name") or google_profile["email"].split("@")[0]

        user = User(
            username=new_username,
            password_hash=hash_password(secrets.token_urlsafe(24)),
            display_name=display_name,
            email=google_profile["email"],
            google_sub=google_profile["sub"],
            avatar_url=google_profile.get("picture") or None,
        )
        db.add(user)
        db.commit()
        db.refresh(user)

        # 為新 Google 使用者自動初始化一個獨立預設帳戶，並預設預填其 Google 信箱作為收信帳號
        default_acc = Account(
            user_id=user.id,
            name=DEFAULT_NEW_ACCOUNT_NAME,
            account_type=DEFAULT_ACCOUNT_TYPE,
            balance=0.0,
            currency="TWD",
            is_dbs_default_debit=True,
        )
        db.add(default_acc)
        save_setting(db, SETTING_IMAP_EMAIL, google_profile["email"], user_id=user.id)
        db.commit()

    jwt_token = create_access_token(db, user.id, user.username)
    return user, jwt_token, is_new
