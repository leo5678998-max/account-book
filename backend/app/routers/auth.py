import os
from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import RedirectResponse
from sqlalchemy.orm import Session

from ..core.database import get_db
from ..models import User, Account
from ..schemas import (
    UserRegister,
    UserLogin,
    UserProfileUpdate,
    UserResponse,
    TokenResponse,
    GoogleIdTokenLoginRequest,
    SecurityModeUpdateRequest,
)
from ..services.accounting_service import save_setting
from ..services.auth_service import (
    SETTING_STRICT_MULTI_USER_AUTH,
    _get_jwt_secret,
    create_guest_user_session,
    hash_password,
    verify_password,
    create_access_token,
    decode_access_token,
    get_current_user,
    is_strict_multi_user_auth_enabled,
)
from ..services.google_auth_service import (
    authenticate_or_bind_google_user,
    build_google_authorize_url,
    build_ios_deep_link_redirect,
    create_signed_oauth_state,
    exchange_google_code_for_profile,
    get_google_oauth_client_credentials,
    is_google_login_configured,
    resolve_public_callback_uri,
    verify_google_id_token_profile,
    verify_signed_oauth_state,
)
from ..services.rate_limiter import (
    AUTH_MAX_REQUESTS,
    AUTH_WINDOW_SECONDS,
    BUCKET_AUTH,
    enforce_rate_limit,
)

router = APIRouter(prefix="/api/auth", tags=["Authentication"])

# 是否開放外網使用者公開註冊帳號 (預設關閉；全面改用 Google OAuth 登入建帳)
ALLOW_REGISTRATION = os.getenv("ALLOW_REGISTRATION", "false").lower() in ("true", "1")
# 是否開放建立隔離之雲端臨時 Guest 訪客體驗帳號 (公開多人模式預設關閉，僅開放 Google OAuth)
ALLOW_GUEST_LOGIN = os.getenv("ALLOW_GUEST_LOGIN", "false").lower() in ("true", "1", "yes")
# 是否開放傳統帳號密碼登入端點 (公開多人模式預設關閉，僅開放 Google OAuth)
ALLOW_PASSWORD_LOGIN = os.getenv("ALLOW_PASSWORD_LOGIN", "false").lower() in ("true", "1", "yes")


@router.get("/config")
def get_auth_config(request: Request, db: Session = Depends(get_db)):
    """取得認證相關公開配置（公開註冊、訪客體驗、密碼登入、Google 登入就緒狀態與回調網址）"""
    return {
        "allow_registration": ALLOW_REGISTRATION,
        "allow_guest_login": ALLOW_GUEST_LOGIN,
        "allow_password_login": ALLOW_PASSWORD_LOGIN,
        "google_login_configured": is_google_login_configured(db),
        "strict_multi_user_auth": is_strict_multi_user_auth_enabled(db),
        "google_callback_uri": resolve_public_callback_uri(request),
    }


@router.post("/guest", response_model=TokenResponse)
def login_as_guest(request: Request, db: Session = Depends(get_db)):
    """建立獨立隔離的雲端 Guest 訪客帳本並核發 JWT（日後可透過 Google 綁定直接升級為正式帳號）"""
    enforce_rate_limit(request, BUCKET_AUTH, AUTH_MAX_REQUESTS, AUTH_WINDOW_SECONDS)
    if not ALLOW_GUEST_LOGIN:
        raise HTTPException(status_code=403, detail="目前系統已關閉 Guest 訪客模式，請使用 Google 帳號登入")
    guest_user, token = create_guest_user_session(db)
    return TokenResponse(
        access_token=token,
        user=UserResponse.from_orm(guest_user),
    )


@router.post("/register", response_model=TokenResponse)
def register_user(req: UserRegister, request: Request, db: Session = Depends(get_db)):
    """註冊新使用者帳號，並初始化獨立的帳本環境"""
    enforce_rate_limit(request, BUCKET_AUTH, AUTH_MAX_REQUESTS, AUTH_WINDOW_SECONDS)
    if not ALLOW_REGISTRATION:
        raise HTTPException(
            status_code=403,
            detail="公開註冊功能已關閉以維護系統資安。若需新增帳號，請由管理者透過本機伺服器環境設定開放。"
        )

    username = (req.username or "").strip()
    password = req.password or ""

    if len(username) < 2 or len(username) > 40:
        raise HTTPException(status_code=400, detail="帳號長度須介於 2 至 40 個字元之間")
    if len(password) < 4:
        raise HTTPException(status_code=400, detail="密碼長度至少須為 4 個字元")

    existing = db.query(User).filter(User.username == username).first()
    if existing:
        raise HTTPException(status_code=400, detail="此帳號名稱已被註冊，請換一個帳號")

    display_name = (req.display_name or "").strip() or username
    new_user = User(
        username=username,
        password_hash=hash_password(password),
        display_name=display_name
    )
    db.add(new_user)
    db.commit()
    db.refresh(new_user)

    # 為新註冊的使用者自動建立一個預設活存帳戶，方便立即開始記帳
    default_acc = Account(
        user_id=new_user.id,
        name="台幣活存 (預設)",
        account_type="SAVINGS",
        balance=0.0,
        currency="TWD",
        is_dbs_default_debit=True
    )
    db.add(default_acc)
    db.commit()

    token = create_access_token(db, new_user.id, new_user.username)
    return TokenResponse(
        access_token=token,
        user=UserResponse.from_orm(new_user)
    )


@router.post("/login", response_model=TokenResponse)
def login_user(req: UserLogin, request: Request, db: Session = Depends(get_db)):
    """[相容保留 / 潛在 Dead Code] 傳統帳號密碼登入（僅當 ALLOW_PASSWORD_LOGIN=true 時開放，預設僅限 Google OAuth 登入）"""
    enforce_rate_limit(request, BUCKET_AUTH, AUTH_MAX_REQUESTS, AUTH_WINDOW_SECONDS)
    if not ALLOW_PASSWORD_LOGIN:
        raise HTTPException(status_code=403, detail="目前系統僅開放 Google 帳號登入，密碼登入已停用")

    username = (req.username or "").strip()
    password = req.password or ""

    user = db.query(User).filter(User.username == username).first()
    if not user or not verify_password(password, user.password_hash):
        raise HTTPException(status_code=401, detail="帳號或密碼錯誤")

    token = create_access_token(db, user.id, user.username)
    return TokenResponse(
        access_token=token,
        user=UserResponse.from_orm(user)
    )


@router.get("/me", response_model=UserResponse)
def get_me(current_user: User = Depends(get_current_user)):
    """取得目前登入的使用者資訊"""
    return current_user


@router.put("/profile", response_model=UserResponse)
def update_profile(
    req: UserProfileUpdate,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db)
):
    """更新顯示名稱或修改登入密碼"""
    if req.display_name is not None and req.display_name.strip():
        current_user.display_name = req.display_name.strip()

    if req.new_password:
        if len(req.new_password) < 4:
            raise HTTPException(status_code=400, detail="新密碼長度至少須為 4 個字元")
        if req.current_password and not verify_password(req.current_password, current_user.password_hash):
            raise HTTPException(status_code=400, detail="目前密碼輸入不正確")
        current_user.password_hash = hash_password(req.new_password)

    db.commit()
    db.refresh(current_user)
    return current_user



def complete_ios_google_oauth_callback(
    code: Optional[str],
    state: Optional[str],
    error: Optional[str],
    db: Session,
) -> RedirectResponse:
    """處理 Google OAuth 2.0 Web 回調並透過 Custom URL Scheme 將 JWT 傳回 iOS 原生 App"""
    if error:
        return RedirectResponse(url=build_ios_deep_link_redirect(error=f"Google 授權已取消或失敗 ({error})"))
    if not code or not state:
        return RedirectResponse(url=build_ios_deep_link_redirect(error="缺少授權碼或安全狀態參數"))

    secret = _get_jwt_secret(db)
    state_payload = verify_signed_oauth_state(secret, state)
    if not state_payload:
        return RedirectResponse(url=build_ios_deep_link_redirect(error="授權請求已逾時或簽章驗證失敗，請重新發起登入"))

    client_id, client_secret = get_google_oauth_client_credentials(db)
    if not client_id or not client_secret:
        return RedirectResponse(url=build_ios_deep_link_redirect(error="伺服器尚未設定 Google Client ID 與 Secret"))

    try:
        profile = exchange_google_code_for_profile(
            code=code,
            client_id=client_id,
            client_secret=client_secret,
            redirect_uri=str(state_payload.get("redirect_uri") or ""),
        )
        bind_uid = state_payload.get("bind_uid")
        _, jwt_token, is_new = authenticate_or_bind_google_user(
            db=db,
            google_profile=profile,
            bind_user_id=int(bind_uid) if bind_uid is not None else None,
        )
        return RedirectResponse(url=build_ios_deep_link_redirect(token=jwt_token, is_new_user=is_new))
    except HTTPException as http_err:
        return RedirectResponse(url=build_ios_deep_link_redirect(error=str(http_err.detail)))
    except Exception as err:
        return RedirectResponse(url=build_ios_deep_link_redirect(error=str(err)))


@router.get("/google/login/start")
def start_google_login(
    request: Request,
    bind_token: Optional[str] = None,
    bind_current: bool = False,
    db: Session = Depends(get_db),
):
    """啟動 iOS ASWebAuthenticationSession 專用 Google 帳號登入流程"""
    enforce_rate_limit(request, BUCKET_AUTH, AUTH_MAX_REQUESTS, AUTH_WINDOW_SECONDS)
    client_id, client_secret = get_google_oauth_client_credentials(db)
    if not client_id or not client_secret:
        return RedirectResponse(
            url=build_ios_deep_link_redirect(error="尚未於系統設定填寫 Google OAuth Client ID 與 Client Secret")
        )

    bind_user_id: Optional[int] = None
    if bind_token:
        decoded = decode_access_token(db, bind_token)
        if decoded and "sub" in decoded:
            bind_user_id = int(decoded["sub"])
    elif bind_current and not is_strict_multi_user_auth_enabled(db):
        bind_user_id = 1

    redirect_uri = resolve_public_callback_uri(request)
    secret = _get_jwt_secret(db)
    state_token = create_signed_oauth_state(
        secret=secret,
        redirect_uri=redirect_uri,
        bind_user_id=bind_user_id,
    )
    google_url = build_google_authorize_url(
        client_id=client_id,
        redirect_uri=redirect_uri,
        state_token=state_token,
    )
    return RedirectResponse(url=google_url)


@router.get("/google/login/callback")
def google_login_callback(
    code: Optional[str] = None,
    state: Optional[str] = None,
    error: Optional[str] = None,
    db: Session = Depends(get_db),
):
    """Google OAuth 登入回調端點"""
    return complete_ios_google_oauth_callback(code=code, state=state, error=error, db=db)


@router.post("/google/id-token", response_model=TokenResponse)
def login_with_google_id_token(
    req: GoogleIdTokenLoginRequest,
    request: Request,
    db: Session = Depends(get_db),
):
    """使用經驗證之 Google ID Token 直接登入或綁定帳號"""
    enforce_rate_limit(request, BUCKET_AUTH, AUTH_MAX_REQUESTS, AUTH_WINDOW_SECONDS)
    client_id, _ = get_google_oauth_client_credentials(db)
    try:
        profile = verify_google_id_token_profile(req.id_token, expected_client_id=client_id)
    except ValueError as err:
        raise HTTPException(status_code=401, detail=str(err))

    bind_uid: Optional[int] = None
    if req.bind_current:
        current = get_current_user(request, db)
        bind_uid = current.id

    user, jwt_token, _ = authenticate_or_bind_google_user(
        db=db,
        google_profile=profile,
        bind_user_id=bind_uid,
    )
    return TokenResponse(
        access_token=jwt_token,
        user=UserResponse.from_orm(user),
    )


@router.post("/security-mode")
def update_security_mode(
    req: SecurityModeUpdateRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """切換多租戶強制登入隱私鎖（僅允許主管理員 User ID = 1 修改）"""
    if current_user.id != 1:
        raise HTTPException(status_code=403, detail="僅系統主管理員可變更伺服器隱私鎖模式")
    save_setting(
        db,
        SETTING_STRICT_MULTI_USER_AUTH,
        "true" if req.strict_multi_user_auth else "false",
        user_id=1,
    )
    db.commit()
    return {
        "status": "success",
        "strict_multi_user_auth": req.strict_multi_user_auth,
    }
