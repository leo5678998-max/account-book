import os
import json
import time
import hmac
import base64
import hashlib
import secrets
from typing import Optional, Dict, Any
from fastapi import Depends, HTTPException, Request
from sqlalchemy import text
from sqlalchemy.orm import Session

from ..core.database import get_db, SessionLocal, Base
from ..models import User, Account, SystemSetting

GUEST_USERNAME_PREFIX = "guest_"
DEFAULT_GUEST_DISPLAY_NAME = "訪客體驗帳本"
DEFAULT_GUEST_LEDGER_NAME = "日常支出總帳"
DEFAULT_GUEST_ACCOUNT_TYPE = "SAVINGS"


def generate_guest_username(existing_usernames: list[str]) -> str:
    """純商業邏輯：產生不重複的雲端訪客帳號名稱 (guest_xxxxxxxx)"""
    taken = {str(u).strip().lower() for u in existing_usernames if u}
    for _ in range(50):
        candidate = f"{GUEST_USERNAME_PREFIX}{secrets.token_hex(4)}"
        if candidate not in taken:
            return candidate
    return f"{GUEST_USERNAME_PREFIX}{int(time.time())}"


def create_guest_user_session(db: Session) -> tuple[User, str]:
    """建立獨立隔離的雲端臨時 Guest 使用者與預設帳本帳戶，並簽發 30 天 JWT"""
    existing_names = [u.username for u in db.query(User.username).all()]
    guest_username = generate_guest_username(existing_names)

    guest_user = User(
        username=guest_username,
        password_hash=hash_password(secrets.token_urlsafe(24)),
        display_name=DEFAULT_GUEST_DISPLAY_NAME,
        is_guest=True,
    )
    db.add(guest_user)
    db.commit()
    db.refresh(guest_user)

    default_acc = Account(
        user_id=guest_user.id,
        name=DEFAULT_GUEST_LEDGER_NAME,
        account_type=DEFAULT_GUEST_ACCOUNT_TYPE,
        balance=0.0,
        currency="TWD",
        is_dbs_default_debit=True,
    )
    db.add(default_acc)
    db.commit()

    token = create_access_token(db, guest_user.id, guest_user.username)
    return guest_user, token


def hash_password(password: str) -> str:
    """使用 PBKDF2-HMAC-SHA256 與隨機鹽安全雜湊密碼"""
    salt = secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt.encode("utf-8"), 120000)
    return f"{salt}${dk.hex()}"


def verify_password(password: str, stored_hash: str) -> bool:
    """驗證密碼是否與儲存的雜湊相符"""
    if not stored_hash or "$" not in stored_hash:
        return False
    salt, expected_hex = stored_hash.split("$", 1)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt.encode("utf-8"), 120000)
    return hmac.compare_digest(dk.hex(), expected_hex)


def _get_jwt_secret(db: Session) -> str:
    """取得或自動產生系統 JWT 簽章密鑰"""
    env_secret = os.getenv("JWT_SECRET_KEY")
    if env_secret:
        return env_secret

    item = db.query(SystemSetting).filter(SystemSetting.key == "SYSTEM_JWT_SECRET").first()
    if item and item.value:
        return item.value

    new_secret = secrets.token_hex(32)
    if not item:
        item = SystemSetting(key="SYSTEM_JWT_SECRET", value=new_secret, description="JWT HMAC Signing Key", user_id=1)
        db.add(item)
    else:
        item.value = new_secret
    db.commit()
    return new_secret


def _b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def _b64url_decode(s: str) -> bytes:
    padding = "=" * ((4 - len(s) % 4) % 4)
    return base64.urlsafe_b64decode((s + padding).encode("ascii"))


def create_access_token(db: Session, user_id: int, username: str, expires_days: int = 30) -> str:
    """簽發 HMAC-SHA256 存取權杖 (JWT 格式)"""
    secret = _get_jwt_secret(db)
    header = {"alg": "HS256", "typ": "JWT"}
    payload = {
        "sub": user_id,
        "username": username,
        "iat": int(time.time()),
        "exp": int(time.time()) + expires_days * 86400
    }
    h_b64 = _b64url_encode(json.dumps(header, separators=(",", ":")).encode("utf-8"))
    p_b64 = _b64url_encode(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
    signing_input = f"{h_b64}.{p_b64}".encode("ascii")
    sig = hmac.new(secret.encode("utf-8"), signing_input, hashlib.sha256).digest()
    s_b64 = _b64url_encode(sig)
    return f"{h_b64}.{p_b64}.{s_b64}"


def decode_access_token(db: Session, token: str) -> Optional[Dict[str, Any]]:
    """驗證並解碼 JWT 存取權杖"""
    try:
        parts = token.split(".")
        if len(parts) != 3:
            return None
        h_b64, p_b64, s_b64 = parts
        secret = _get_jwt_secret(db)
        signing_input = f"{h_b64}.{p_b64}".encode("ascii")
        expected_sig = hmac.new(secret.encode("utf-8"), signing_input, hashlib.sha256).digest()
        actual_sig = _b64url_decode(s_b64)
        if not hmac.compare_digest(expected_sig, actual_sig):
            return None

        payload = json.loads(_b64url_decode(p_b64).decode("utf-8"))
        if payload.get("exp", 0) < int(time.time()):
            return None
        return payload
    except Exception:
        return None


SETTING_STRICT_MULTI_USER_AUTH = "STRICT_MULTI_USER_AUTH"
GLOBAL_JWT_SECRET_KEY = "SYSTEM_JWT_SECRET"
TRUTHY_AUTH_VALUES = ("true", "1", "yes")
FALSY_AUTH_VALUES = ("false", "0", "no")
DEFAULT_STRICT_MULTI_USER_AUTH = True


def is_strict_multi_user_auth_enabled(db: Session) -> bool:
    """檢查是否啟用多租戶強制登入防護（預設啟用；開啟後未帶有效 JWT 將嚴格回傳 401，不再自動回退主帳號）"""
    env_val = os.getenv(SETTING_STRICT_MULTI_USER_AUTH, "").strip().lower()
    if env_val in TRUTHY_AUTH_VALUES:
        return True
    if env_val in FALSY_AUTH_VALUES:
        return False
    scoped_item = db.query(SystemSetting).filter(
        SystemSetting.key == f"u1:{SETTING_STRICT_MULTI_USER_AUTH}"
    ).first()
    if scoped_item and scoped_item.value:
        val = scoped_item.value.strip().lower()
        if val in TRUTHY_AUTH_VALUES:
            return True
        if val in FALSY_AUTH_VALUES:
            return False
    return DEFAULT_STRICT_MULTI_USER_AUTH


def get_current_user(request: Request, db: Session = Depends(get_db)) -> User:
    """FastAPI 依賴注入：解析 Authorization Bearer Token 並回傳當前登入使用者"""
    auth_header = request.headers.get("Authorization", "")
    token = None
    if auth_header.startswith("Bearer "):
        token = auth_header[7:].strip()
    elif request.query_params.get("token"):
        token = request.query_params.get("token")

    strict_mode = is_strict_multi_user_auth_enabled(db)

    # 個人自架環境與手機原生 App 容錯：僅在未開啟「多租戶強制登入鎖」時，允許無 Token 自動回退主帳號 (User ID 1)
    if not token or token in ("ios-local-first-token", "null", "undefined", ""):
        if strict_mode:
            raise HTTPException(status_code=401, detail="此伺服器已啟用多使用者隱私鎖，請先使用 Google 或帳號密碼登入")
        primary_user = db.query(User).filter(User.id == 1).first() or db.query(User).first()
        if primary_user:
            return primary_user
        raise HTTPException(status_code=401, detail="尚未登入，請先登入帳號")

    payload = decode_access_token(db, token)
    if not payload or "sub" not in payload:
        if strict_mode:
            raise HTTPException(status_code=401, detail="登入憑證無效或已過期，請重新登入")
        primary_user = db.query(User).filter(User.id == 1).first() or db.query(User).first()
        if primary_user:
            return primary_user
        raise HTTPException(status_code=401, detail="登入憑證無效或已過期，請重新登入")

    user_id = int(payload["sub"])
    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        if strict_mode:
            raise HTTPException(status_code=401, detail="使用者帳號不存在，請重新登入")
        primary_user = db.query(User).filter(User.id == 1).first() or db.query(User).first()
        if primary_user:
            return primary_user
        raise HTTPException(status_code=401, detail="使用者帳號不存在，請重新登入")

    return user


def _run_sqlite_schema_migrations(engine) -> None:
    """單一職責：執行 SQLite 既有資料表欄位補齊與命名空間遷移。"""
    tables_need_user_id = [
        "accounts",
        "transactions",
        "bills",
        "system_settings",
        "stock_holdings",
        "recurring_expenses",
        "installment_plans",
    ]
    with engine.begin() as conn:
        try:
            user_rows = conn.execute(text("PRAGMA table_info(users)")).fetchall()
            if user_rows:
                user_cols = [r[1] for r in user_rows]
                if "email" not in user_cols:
                    conn.execute(text("ALTER TABLE users ADD COLUMN email VARCHAR(255) NULL"))
                if "google_sub" not in user_cols:
                    conn.execute(text("ALTER TABLE users ADD COLUMN google_sub VARCHAR(255) NULL"))
                if "avatar_url" not in user_cols:
                    conn.execute(text("ALTER TABLE users ADD COLUMN avatar_url VARCHAR(512) NULL"))
                if "is_guest" not in user_cols:
                    conn.execute(text("ALTER TABLE users ADD COLUMN is_guest BOOLEAN DEFAULT 0"))
                conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS ix_users_email_unique ON users (email) WHERE email IS NOT NULL"))
                conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS ix_users_google_sub_unique ON users (google_sub) WHERE google_sub IS NOT NULL"))
        except Exception as e:
            print(f"[Migration] 升級 users 表欄位時發生警告: {e}")

        for table in tables_need_user_id:
            try:
                rows = conn.execute(text(f"PRAGMA table_info({table})")).fetchall()
                if not rows:
                    continue
                col_names = [r[1] for r in rows]
                if "user_id" not in col_names:
                    print(f"[Migration] 為資料表 {table} 新增 user_id 欄位...")
                    conn.execute(text(f"ALTER TABLE {table} ADD COLUMN user_id INTEGER DEFAULT 1"))
                    conn.execute(text(f"UPDATE {table} SET user_id = 1 WHERE user_id IS NULL"))
                else:
                    conn.execute(text(f"UPDATE {table} SET user_id = 1 WHERE user_id IS NULL"))

                if table == "recurring_expenses":
                    if "updated_at" not in col_names:
                        conn.execute(text("ALTER TABLE recurring_expenses ADD COLUMN updated_at DATETIME"))
                    if "auto_debit" not in col_names:
                        conn.execute(text("ALTER TABLE recurring_expenses ADD COLUMN auto_debit BOOLEAN DEFAULT 0"))

                if table == "transactions":
                    if "affects_balance" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN affects_balance BOOLEAN DEFAULT 1"))
                    if "related_transaction_id" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN related_transaction_id INTEGER NULL"))
                    if "is_reconciled" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN is_reconciled BOOLEAN DEFAULT 0"))
                    if "reconciled_at" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN reconciled_at DATETIME NULL"))
                    if "installment_plan_id" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN installment_plan_id INTEGER NULL"))
                    if "installment_period" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN installment_period INTEGER NULL"))
                    if "currency" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN currency VARCHAR(10) DEFAULT 'TWD'"))
                    if "original_amount" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN original_amount FLOAT NULL"))
                    if "exchange_rate" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN exchange_rate FLOAT DEFAULT 1.0"))
                    if "invoice_number" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN invoice_number VARCHAR(32) NULL"))
                    if "invoice_items_json" not in col_names:
                        conn.execute(text("ALTER TABLE transactions ADD COLUMN invoice_items_json TEXT NULL"))
                    conn.execute(text("CREATE INDEX IF NOT EXISTS ix_transactions_invoice_number ON transactions (invoice_number)"))

                if table == "bills":
                    if "credit_account_id" not in col_names:
                        conn.execute(text("ALTER TABLE bills ADD COLUMN credit_account_id INTEGER NULL"))
                    if "statement_start_date" not in col_names:
                        conn.execute(text("ALTER TABLE bills ADD COLUMN statement_start_date DATE NULL"))
                    if "statement_items_json" not in col_names:
                        conn.execute(text("ALTER TABLE bills ADD COLUMN statement_items_json TEXT NULL"))

                if table == "system_settings":
                    legacy_settings = conn.execute(
                        text("SELECT key, value, description, user_id FROM system_settings WHERE key NOT LIKE 'u%:%' AND key != 'SYSTEM_JWT_SECRET'")
                    ).fetchall()
                    for s_key, s_val, s_desc, s_uid in legacy_settings:
                        uid_val = s_uid or 1
                        scoped = f"u{uid_val}:{s_key}"
                        exists_scoped = conn.execute(
                            text("SELECT 1 FROM system_settings WHERE key = :k"),
                            {"k": scoped}
                        ).fetchone()
                        if not exists_scoped:
                            conn.execute(
                                text("INSERT INTO system_settings (user_id, key, value, description) VALUES (:u, :k, :v, :d)"),
                                {"u": uid_val, "k": scoped, "v": s_val, "d": s_desc}
                            )
            except Exception as e:
                print(f"[Migration] 檢查資料表 {table} 時發生警告: {e}")


def run_schema_migrations(engine) -> None:
    """
    自動檢查並升級現有 SQLite 資料庫結構：
    1. 為舊版單租戶資料表補上 user_id 欄位 (預設歸屬於 user_id = 1)
    2. 若無任何使用者，自動建立 id=1 預設帳號 (admin / admin123)，確保原有帳本資料無縫保留
    """
    tables_need_user_id = [
        "accounts",
        "transactions",
        "bills",
        "system_settings",
        "stock_holdings",
        "recurring_expenses",
        "installment_plans"
    ]

    # 確保新資料表如 installment_plans 存在
    Base.metadata.create_all(bind=engine)

    # SQLite 專用輕量級欄位自動遷移（PostgreSQL 等正式資料庫應改由 Alembic 遷移）
    if engine.dialect.name == "sqlite":
        _run_sqlite_schema_migrations(engine)

    # 確保至少存在 id=1 的預設擁有者帳號，讓既有資料有所歸屬
    db = SessionLocal()
    try:
        user_count = db.query(User).count()
        if user_count == 0:
            default_user = User(
                id=1,
                username="admin",
                password_hash=hash_password("admin123"),
                display_name="預設管理員"
            )
            db.add(default_user)
            db.commit()
            print("[Migration] 已自動建立預設管理員帳號: admin (預設密碼: admin123)，原有帳務資料已綁定至此帳號")
        # 確保系統加密/JWT 簽章密鑰於啟動階段即穩定就緒
        _get_jwt_secret(db)
    except Exception as e:
        print(f"[Migration] 初始化預設使用者警告: {e}")
    finally:
        db.close()

