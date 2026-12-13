import json
import uuid
from typing import List, Dict, Any, Optional
from fastapi import HTTPException
from sqlalchemy.orm import Session

from ..models import Account
from ..schemas import (
    PaymentMethodItem,
    OnboardingCompleteRequest,
    OnboardingStateResponse,
)
from .accounting_service import (
    get_setting,
    save_setting,
    get_default_debit_account,
    execute_auto_salary_credits,
)
from .secret_crypto import is_masked_or_encrypted_placeholder

# ==============================================================================
# 領域常數定義 (Domain Constants) - 消除魔法字串
# ==============================================================================
SETTING_ONBOARDING_COMPLETED = "ONBOARDING_COMPLETED"
SETTING_APP_USAGE_MODE = "APP_USAGE_MODE"
SETTING_PAYMENT_METHODS = "PAYMENT_METHOD_MAPPINGS"
SETTING_MONTHLY_SALARY = "MONTHLY_SALARY"
SETTING_SALARY_PAY_DAY = "SALARY_PAY_DAY"
SETTING_AUTO_SALARY_ENABLED = "AUTO_SALARY_INCOME_ENABLED"
SETTING_SALARY_ACCOUNT_ID = "SALARY_ACCOUNT_ID"
SETTING_GEMINI_API_KEY = "GEMINI_API_KEY"
SETTING_IMAP_EMAIL = "IMAP_EMAIL"
SETTING_IMAP_APP_PASSWORD = "IMAP_APP_PASSWORD"
SETTING_IMAP_SERVER = "IMAP_SERVER"
SETTING_ID_CARD_PASSWORD = "ID_CARD_PASSWORD"
SETTING_DBS_PDF_PASSWORD = "DBS_PDF_PASSWORD"
SETTING_INVOICE_MCP_ENABLED = "INVOICE_MCP_ENABLED"
SETTING_INVOICE_MCP_URL = "INVOICE_MCP_URL"
SETTING_INVOICE_MCP_TOKEN = "INVOICE_MCP_TOKEN"
SETTING_INVOICE_CASH_ACCOUNT_ID = "INVOICE_CASH_ACCOUNT_ID"
SETTING_INVOICE_LAST_SYNCED_AT = "INVOICE_LAST_SYNCED_AT"
DEFAULT_INVOICE_MCP_URL = "https://mdata-mcp.invos.com.tw/invoice/mcp"
DEFAULT_IMAP_SERVER = "imap.gmail.com"

APP_MODE_EXPENSE_ONLY = "EXPENSE_ONLY"
APP_MODE_FULL_ASSET = "FULL_ASSET"
VALID_APP_MODES = (APP_MODE_EXPENSE_ONLY, APP_MODE_FULL_ASSET)

ACCOUNT_TYPE_SAVINGS = "SAVINGS"
ACCOUNT_TYPE_CASH = "CASH"
ACCOUNT_TYPE_CREDIT = "CREDIT"

DEFAULT_VIRTUAL_LEDGER_NAME = "日常支出總帳"
DEFAULT_ICON_NAME = "creditcard.fill"
TRUTHY_STRINGS = ("true", "1", "yes")

DEFAULT_PAYMENT_TEMPLATES: List[Dict[str, Any]] = [
    {
        "id": "pm_cash",
        "name": "現金",
        "icon": "banknote.fill",
        "keywords": ["現金", "cash"],
        "prefer_cash_account": True,
        "is_default": True,
    },
    {
        "id": "pm_linepay",
        "name": "LINE Pay",
        "icon": "qrcode.viewfinder",
        "keywords": ["line pay", "linepay"],
        "prefer_cash_account": False,
        "is_default": False,
    },
    {
        "id": "pm_applepay",
        "name": "Apple Pay",
        "icon": "creditcard.and.123",
        "keywords": ["apple pay", "applepay"],
        "prefer_cash_account": False,
        "is_default": False,
    },
    {
        "id": "pm_jkopay",
        "name": "街口支付",
        "icon": "wave.3.right.circle.fill",
        "keywords": ["街口", "jkopay"],
        "prefer_cash_account": False,
        "is_default": False,
    },
    {
        "id": "pm_creditcard",
        "name": "實體刷卡",
        "icon": "creditcard.fill",
        "keywords": ["刷卡", "信用卡"],
        "prefer_cash_account": False,
        "is_default": False,
    },
]


# ==============================================================================
# 純商業邏輯運算函式 (Pure Business Logic - 與資料庫 Session 完全解耦)
# ==============================================================================
def normalize_app_mode(raw_mode: Optional[str]) -> str:
    """純邏輯：驗證並正規化記帳模式字串，非法輸入拋出 ValueError"""
    cleaned = (raw_mode or "").strip().upper()
    if cleaned not in VALID_APP_MODES:
        raise ValueError(f"不支援的記帳模式: '{raw_mode}'，僅支援 {VALID_APP_MODES}")
    return cleaned


def build_default_payment_methods(
    account_dicts: List[Dict[str, Any]],
    fallback_account_id: int
) -> List[Dict[str, Any]]:
    """
    純邏輯：根據使用者現有帳戶清單產生預設支付方式對應表。
    現金優先綁定 CASH 類型或名稱含「現金/錢包」之帳戶，其餘綁定預設扣款帳戶。
    """
    cash_acc_id = fallback_account_id
    for acc in account_dicts:
        acc_type = str(acc.get("account_type") or "").upper()
        acc_name = str(acc.get("name") or "")
        if acc_type == ACCOUNT_TYPE_CASH or "現金" in acc_name or "錢包" in acc_name:
            cash_acc_id = int(acc["id"])
            break

    acc_name_map = {int(a["id"]): str(a.get("name") or "") for a in account_dicts}
    items: List[Dict[str, Any]] = []
    for tpl in DEFAULT_PAYMENT_TEMPLATES:
        target_id = cash_acc_id if tpl.get("prefer_cash_account") else fallback_account_id
        items.append({
            "id": tpl["id"],
            "name": tpl["name"],
            "icon": tpl["icon"],
            "account_id": target_id,
            "account_name": acc_name_map.get(target_id),
            "keywords": list(tpl["keywords"]),
            "deduct_immediately": True,
            "is_default": bool(tpl.get("is_default", False)),
        })
    return items


def sanitize_payment_methods_payload(
    raw_items: List[Dict[str, Any]],
    valid_account_map: Dict[int, str],
    fallback_account_id: int
) -> List[Dict[str, Any]]:
    """
    純邏輯：清理並驗證前端傳入之支付方式映射清單。
    - 去除空白名稱與重複關鍵字
    - 若指定之 account_id 不屬於該使用者，自動回退至 fallback_account_id
    - 確保至少有一筆預設支付方式 (is_default=True)
    """
    cleaned_list: List[Dict[str, Any]] = []
    has_default = False

    for idx, item in enumerate(raw_items):
        name = str(item.get("name") or "").strip()
        if not name:
            continue

        raw_id = str(item.get("id") or "").strip()
        pm_id = raw_id if raw_id else f"pm_{uuid.uuid4().hex[:8]}"
        icon = str(item.get("icon") or DEFAULT_ICON_NAME).strip() or DEFAULT_ICON_NAME

        try:
            acc_id = int(item.get("account_id", fallback_account_id))
        except (TypeError, ValueError):
            acc_id = fallback_account_id

        if acc_id not in valid_account_map:
            acc_id = fallback_account_id

        raw_keywords = item.get("keywords") or []
        keywords: List[str] = []
        seen_kw = set()
        for kw in raw_keywords:
            kw_clean = str(kw).strip()
            if kw_clean and kw_clean.lower() not in seen_kw:
                seen_kw.add(kw_clean.lower())
                keywords.append(kw_clean)

        is_def = bool(item.get("is_default", False))
        if is_def:
            if has_default:
                is_def = False
            else:
                has_default = True

        cleaned_list.append({
            "id": pm_id,
            "name": name,
            "icon": icon,
            "account_id": acc_id,
            "account_name": valid_account_map.get(acc_id),
            "keywords": keywords,
            "deduct_immediately": bool(item.get("deduct_immediately", True)),
            "is_default": is_def,
        })

    if cleaned_list and not has_default:
        cleaned_list[0]["is_default"] = True

    return cleaned_list


GENERIC_WALLET_KEYWORDS = frozenset({
    "apple pay", "applepay", "line pay", "linepay", "街口", "jkopay",
    "刷卡", "信用卡", "實體刷卡", "感應支付", "行動支付", "現金", "cash",
})


def is_generic_wallet_token(token: Optional[str]) -> bool:
    """純邏輯：判斷命中的支付規則關鍵字是否屬於泛用錢包/通用刷卡字眼（而非特定銀行或卡片）。"""
    return (token or "").strip().lower() in GENERIC_WALLET_KEYWORDS


def match_payment_method_detail(
    mappings: List[Dict[str, Any]],
    card_or_method_name: Optional[str] = None,
    app_name: Optional[str] = None,
    raw_text: Optional[str] = None,
) -> Optional[Dict[str, Any]]:
    """
    純邏輯：從支付方式映射表找出最精準的匹配結果與命中的關鍵字資訊。
    優先給「特定卡片／銀行／卡號規則」高分，再比較關鍵字長度，最後才是泛用錢包規則（如 Apple Pay、實體刷卡）。
    """
    if not mappings:
        return None

    candidates_exact = {
        s.strip().lower()
        for s in (card_or_method_name, app_name)
        if s and str(s).strip()
    }
    combined_haystack = " ".join(
        s.strip().lower()
        for s in (card_or_method_name, app_name, raw_text)
        if s and str(s).strip()
    )

    best_score = -1
    best_match: Optional[Dict[str, Any]] = None

    for m in mappings:
        tokens = [str(m.get("name") or "").strip().lower()]
        tokens.extend(str(k).strip().lower() for k in (m.get("keywords") or []))
        for tok in tokens:
            if not tok:
                continue
            is_exact = tok in candidates_exact
            is_in_text = bool(combined_haystack and tok in combined_haystack)
            if not is_exact and not is_in_text:
                continue
            generic = is_generic_wallet_token(tok)
            score = (0 if generic else 1000) + (100 if is_exact else 0) + len(tok)
            if score > best_score:
                best_score = score
                best_match = {
                    "account_id": int(m["account_id"]),
                    "matched_token": tok,
                    "is_generic_wallet": generic,
                }

    return best_match


def match_payment_method_account_id(
    mappings: List[Dict[str, Any]],
    card_or_method_name: Optional[str] = None,
    app_name: Optional[str] = None,
    raw_text: Optional[str] = None
) -> Optional[int]:
    """
    純邏輯：根據使用者自訂的「支付方式 ↔ 扣款帳戶映射表」匹配對應扣款帳戶 ID（保持公開簽章向下相容）。
    """
    detail = match_payment_method_detail(
        mappings=mappings,
        card_or_method_name=card_or_method_name,
        app_name=app_name,
        raw_text=raw_text,
    )
    return int(detail["account_id"]) if detail else None


# ==============================================================================
# 資料存取與領域協調服務 (Data Access & Orchestration Layer)
# ==============================================================================
def ensure_default_ledger_account(db: Session, user_id: int) -> Account:
    """
    確保使用者至少擁有一個可用扣款帳戶。
    當使用者選擇「單純記錄支出 (EXPENSE_ONLY)」且尚未建立任何銀行帳戶時，
    自動建立一個隱藏式預設總帳帳戶，滿足 Transaction.account_id 外鍵約束。
    """
    default_acc = get_default_debit_account(db, user_id=user_id)
    if default_acc:
        return default_acc

    first_acc = db.query(Account).filter(Account.user_id == user_id).first()
    if first_acc:
        return first_acc

    virtual_acc = Account(
        user_id=user_id,
        name=DEFAULT_VIRTUAL_LEDGER_NAME,
        account_type=ACCOUNT_TYPE_SAVINGS,
        balance=0.0,
        currency="TWD",
        is_dbs_default_debit=True,
    )
    db.add(virtual_acc)
    db.commit()
    db.refresh(virtual_acc)
    return virtual_acc


def get_payment_methods_raw(db: Session, user_id: int) -> List[Dict[str, Any]]:
    """讀取並補齊帳戶名稱之支付方式映射清單"""
    fallback_acc = ensure_default_ledger_account(db, user_id=user_id)
    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
    valid_map = {acc.id: acc.name for acc in user_accounts}
    acc_dicts = [
        {"id": acc.id, "name": acc.name, "account_type": acc.account_type}
        for acc in user_accounts
    ]

    saved_json = get_setting(db, SETTING_PAYMENT_METHODS, "", user_id=user_id)
    if saved_json:
        try:
            parsed = json.loads(saved_json)
            if isinstance(parsed, list) and len(parsed) > 0:
                return sanitize_payment_methods_payload(parsed, valid_map, fallback_acc.id)
        except Exception:
            pass

    return build_default_payment_methods(acc_dicts, fallback_acc.id)


def save_payment_methods(
    db: Session,
    user_id: int,
    items: List[PaymentMethodItem]
) -> List[PaymentMethodItem]:
    """驗證並持久化儲存使用者的支付方式對應表"""
    fallback_acc = ensure_default_ledger_account(db, user_id=user_id)
    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
    valid_map = {acc.id: acc.name for acc in user_accounts}

    raw_dicts = [
        item.model_dump() if hasattr(item, "model_dump") else item.dict()
        for item in items
    ]
    sanitized = sanitize_payment_methods_payload(raw_dicts, valid_map, fallback_acc.id)
    save_setting(
        db,
        SETTING_PAYMENT_METHODS,
        json.dumps(sanitized, ensure_ascii=False),
        user_id=user_id,
    )
    db.commit()
    return [PaymentMethodItem(**d) for d in sanitized]


def get_onboarding_state(db: Session, user_id: int) -> OnboardingStateResponse:
    """取得使用者目前的引導完成狀態、記帳模式與支付方式對應表"""
    completed_raw = get_setting(db, SETTING_ONBOARDING_COMPLETED, "false", user_id=user_id)
    is_completed = completed_raw.strip().lower() in TRUTHY_STRINGS

    mode_raw = get_setting(db, SETTING_APP_USAGE_MODE, APP_MODE_FULL_ASSET, user_id=user_id)
    try:
        app_mode = normalize_app_mode(mode_raw)
    except ValueError:
        app_mode = APP_MODE_FULL_ASSET

    default_acc = ensure_default_ledger_account(db, user_id=user_id)
    methods_raw = get_payment_methods_raw(db, user_id=user_id)

    gemini_val = get_setting(db, SETTING_GEMINI_API_KEY, "", user_id=user_id).strip()
    imap_email_val = get_setting(db, SETTING_IMAP_EMAIL, "", user_id=user_id).strip()
    imap_pwd_val = get_setting(db, SETTING_IMAP_APP_PASSWORD, "", user_id=user_id).strip()
    id_pwd_val = get_setting(db, SETTING_ID_CARD_PASSWORD, "", user_id=user_id).strip()
    dbs_pwd_val = get_setting(db, SETTING_DBS_PDF_PASSWORD, "", user_id=user_id).strip()
    inv_enabled = get_setting(db, SETTING_INVOICE_MCP_ENABLED, "false", user_id=user_id).strip().lower() in TRUTHY_STRINGS
    inv_url = get_setting(db, SETTING_INVOICE_MCP_URL, DEFAULT_INVOICE_MCP_URL, user_id=user_id).strip() or DEFAULT_INVOICE_MCP_URL
    inv_token = get_setting(db, SETTING_INVOICE_MCP_TOKEN, "", user_id=user_id).strip()
    inv_cash_str = get_setting(db, SETTING_INVOICE_CASH_ACCOUNT_ID, "", user_id=user_id).strip()
    inv_cash_id = int(inv_cash_str) if inv_cash_str.isdigit() else None

    return OnboardingStateResponse(
        onboarding_completed=is_completed,
        app_mode=app_mode,
        default_ledger_account_id=default_acc.id,
        payment_methods=[PaymentMethodItem(**m) for m in methods_raw],
        has_gemini_api_key=bool(gemini_val),
        is_imap_configured=bool(imap_email_val and imap_pwd_val),
        imap_email=imap_email_val or None,
        has_pdf_password=bool(id_pwd_val or dbs_pwd_val),
        invoice_mcp_enabled=inv_enabled,
        has_invoice_mcp_token=bool(inv_token),
        invoice_mcp_url=inv_url,
        invoice_cash_account_id=inv_cash_id,
    )


def update_app_mode(db: Session, user_id: int, raw_mode: str) -> OnboardingStateResponse:
    """切換記帳模式（單純記錄支出 vs 詳細監控資產）"""
    try:
        mode = normalize_app_mode(raw_mode)
    except ValueError as err:
        raise HTTPException(status_code=400, detail=str(err))

    ensure_default_ledger_account(db, user_id=user_id)
    save_setting(db, SETTING_APP_USAGE_MODE, mode, user_id=user_id)
    save_setting(db, SETTING_ONBOARDING_COMPLETED, "true", user_id=user_id)
    db.commit()
    return get_onboarding_state(db, user_id=user_id)


def complete_onboarding_setup(
    db: Session,
    user_id: int,
    req: OnboardingCompleteRequest
) -> OnboardingStateResponse:
    """一次性完成初始設定精靈（記帳模式、薪資設定與支付方式對應表）"""
    try:
        mode = normalize_app_mode(req.app_mode)
    except ValueError as err:
        raise HTTPException(status_code=400, detail=str(err))

    default_acc = ensure_default_ledger_account(db, user_id=user_id)
    save_setting(db, SETTING_APP_USAGE_MODE, mode, user_id=user_id)
    save_setting(db, SETTING_ONBOARDING_COMPLETED, "true", user_id=user_id)

    if req.monthly_salary is not None and req.monthly_salary >= 0:
        save_setting(db, SETTING_MONTHLY_SALARY, str(req.monthly_salary), user_id=user_id)
    if req.salary_pay_day is not None:
        clamped_day = max(1, min(31, int(req.salary_pay_day)))
        save_setting(db, SETTING_SALARY_PAY_DAY, str(clamped_day), user_id=user_id)
    if req.salary_account_id is not None:
        save_setting(db, SETTING_SALARY_ACCOUNT_ID, str(req.salary_account_id), user_id=user_id)
    if req.auto_salary_income is not None:
        save_setting(
            db,
            SETTING_AUTO_SALARY_ENABLED,
            "true" if req.auto_salary_income else "false",
            user_id=user_id,
        )

    # AI 金鑰、Gmail IMAP 16 碼密碼與信用卡 PDF 預設解密密碼（僅於非空白時寫入，避免誤蓋既有設定）
    if req.gemini_api_key is not None and req.gemini_api_key.strip():
        save_setting(db, SETTING_GEMINI_API_KEY, req.gemini_api_key.strip(), user_id=user_id)
    if req.imap_email is not None and req.imap_email.strip():
        save_setting(db, SETTING_IMAP_EMAIL, req.imap_email.strip(), user_id=user_id)
    if req.imap_app_password is not None and req.imap_app_password.strip():
        cleaned_app_pwd = "".join(req.imap_app_password.split())
        save_setting(db, SETTING_IMAP_APP_PASSWORD, cleaned_app_pwd, user_id=user_id)
    if req.imap_server is not None and req.imap_server.strip():
        save_setting(db, SETTING_IMAP_SERVER, req.imap_server.strip(), user_id=user_id)
    if req.id_card_password is not None and req.id_card_password.strip():
        save_setting(db, SETTING_ID_CARD_PASSWORD, req.id_card_password.strip(), user_id=user_id)
    if req.dbs_pdf_password is not None and req.dbs_pdf_password.strip():
        save_setting(db, SETTING_DBS_PDF_PASSWORD, req.dbs_pdf_password.strip(), user_id=user_id)
    if req.invoice_mcp_url is not None and req.invoice_mcp_url.strip():
        save_setting(db, SETTING_INVOICE_MCP_URL, req.invoice_mcp_url.strip(), user_id=user_id)
    if req.invoice_mcp_token is not None:
        cleaned_inv_tok = req.invoice_mcp_token.strip()
        if cleaned_inv_tok and not is_masked_or_encrypted_placeholder(cleaned_inv_tok):
            save_setting(db, SETTING_INVOICE_MCP_TOKEN, cleaned_inv_tok, user_id=user_id)
            if req.invoice_mcp_enabled is None:
                save_setting(db, SETTING_INVOICE_MCP_ENABLED, "true", user_id=user_id)
    if req.invoice_mcp_enabled is not None:
        save_setting(
            db,
            SETTING_INVOICE_MCP_ENABLED,
            "true" if req.invoice_mcp_enabled else "false",
            user_id=user_id,
        )
    if req.invoice_cash_account_id is not None and req.invoice_cash_account_id > 0:
        save_setting(db, SETTING_INVOICE_CASH_ACCOUNT_ID, str(req.invoice_cash_account_id), user_id=user_id)

    if req.payment_methods is not None:
        user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
        valid_map = {acc.id: acc.name for acc in user_accounts}
        raw_dicts = [
            pm.model_dump() if hasattr(pm, "model_dump") else pm.dict()
            for pm in req.payment_methods
        ]
        sanitized = sanitize_payment_methods_payload(raw_dicts, valid_map, default_acc.id)
        save_setting(
            db,
            SETTING_PAYMENT_METHODS,
            json.dumps(sanitized, ensure_ascii=False),
            user_id=user_id,
        )

    db.commit()

    if req.auto_salary_income:
        execute_auto_salary_credits(db, user_id=user_id)

    return get_onboarding_state(db, user_id=user_id)
