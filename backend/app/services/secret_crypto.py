"""設定秘密欄位加密、解密與遮罩工具（確保 BYOK 金鑰與密碼於資料庫安全加密保存）。"""

import base64
import hashlib
import os
from typing import Optional
from cryptography.fernet import Fernet, InvalidToken
from sqlalchemy.orm import Session

from ..models import SystemSetting

SECRET_CIPHER_PREFIX = "enc:v1:"
SECRET_MASK_MARKER = "****"
FALLBACK_LOCAL_SEED = "hero-account-book-local-settings-seed"
SETTING_GLOBAL_JWT_SECRET = "SYSTEM_JWT_SECRET"

# 需加密儲存在 system_settings 的個人敏感欄位（WEBHOOK_TOKEN 為純查詢隨機金鑰，不納入雜湊加密以保留索引查詢）
ENCRYPTED_SETTING_KEYS = frozenset({
    "GEMINI_API_KEY",
    "IMAP_APP_PASSWORD",
    "ID_CARD_PASSWORD",
    "DBS_PDF_PASSWORD",
    "GOOGLE_CLIENT_SECRET",
    "GMAIL_CREDENTIALS_JSON",
    "INVOICE_MCP_TOKEN",
})


def is_encrypted_setting_key(key: str) -> bool:
    """純邏輯：判斷設定鍵值是否屬於需加密保存之個人敏感欄位。"""
    return (key or "").strip().upper() in ENCRYPTED_SETTING_KEYS


def build_fernet_key(seed: str) -> bytes:
    """純邏輯：從設定密鑰種子推導標準 32-byte URL-safe Base64 Fernet Key。"""
    cleaned = (seed or "").strip()
    if not cleaned:
        cleaned = FALLBACK_LOCAL_SEED
    try:
        raw = base64.urlsafe_b64decode(cleaned.encode("ascii"))
        if len(raw) == 32:
            return base64.urlsafe_b64encode(raw)
    except Exception:
        pass
    digest = hashlib.sha256(f"hero-account-book-settings:{cleaned}".encode("utf-8")).digest()
    return base64.urlsafe_b64encode(digest)


def encrypt_secret(plaintext: Optional[str], seed: str) -> str:
    """純邏輯：加密敏感設定字串；若已是加密格式則原樣回傳。"""
    if plaintext is None:
        return ""
    val = str(plaintext)
    if not val:
        return ""
    if val.startswith(SECRET_CIPHER_PREFIX):
        return val
    token = Fernet(build_fernet_key(seed)).encrypt(val.encode("utf-8")).decode("ascii")
    return f"{SECRET_CIPHER_PREFIX}{token}"


def decrypt_secret(stored_value: Optional[str], seed: str) -> str:
    """純邏輯：解密儲存字串；若為舊版明文資料（無 enc:v1: 前綴）則向下相容直接回傳。"""
    if stored_value is None:
        return ""
    val = str(stored_value)
    if not val or not val.startswith(SECRET_CIPHER_PREFIX):
        return val
    cipher_text = val[len(SECRET_CIPHER_PREFIX):].encode("ascii")
    for candidate_seed in (seed, FALLBACK_LOCAL_SEED):
        try:
            return Fernet(build_fernet_key(candidate_seed)).decrypt(cipher_text).decode("utf-8")
        except (InvalidToken, Exception):
            continue
    return ""


def mask_secret_value(raw_value: Optional[str]) -> Optional[str]:
    """純邏輯：將敏感金鑰或密碼轉為前端僅供顯示狀態之遮罩字串。"""
    if not raw_value:
        return None
    val = str(raw_value).strip()
    if not val:
        return None
    if len(val) <= 6:
        return "******"
    return f"{val[:4]}{SECRET_MASK_MARKER}{val[-2:]}"


def is_masked_or_encrypted_placeholder(raw_value: Optional[str]) -> bool:
    """純邏輯：防止前端誤將遮罩占位符或密文字串覆蓋寫回資料庫。"""
    if raw_value is None:
        return False
    val = str(raw_value).strip()
    if not val:
        return False
    return (
        val.startswith(SECRET_CIPHER_PREFIX)
        or val == "******"
        or SECRET_MASK_MARKER in val
    )


def resolve_settings_encryption_seed(db: Optional[Session] = None) -> str:
    """依序從環境變數與資料庫系統金鑰推導穩定的加解密種子。"""
    env_key = os.getenv("SETTINGS_ENCRYPTION_KEY", "").strip()
    if env_key:
        return env_key

    env_jwt = os.getenv("JWT_SECRET_KEY", "").strip()
    if env_jwt:
        return env_jwt

    if db is not None:
        item = db.query(SystemSetting).filter(SystemSetting.key == SETTING_GLOBAL_JWT_SECRET).first()
        if item and item.value:
            return item.value

    return FALLBACK_LOCAL_SEED
