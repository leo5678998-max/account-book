import json
import re
from typing import Dict, Optional, Tuple
from sqlalchemy.orm import Session

from .accounting_service import get_setting, save_setting

# ==============================================================================
# 領域常數定義 (Domain Constants)
# ==============================================================================
SETTING_MERCHANT_CATEGORY_RULES = "MERCHANT_CATEGORY_RULES"
NON_LEARNABLE_TX_TYPES = frozenset({"TRANSFER"})
IGNORED_MERCHANT_RULE_KEYS = frozenset({
    "",
    "apple pay 快速交易",
    "未知商店",
    "一般消費",
    "手動記帳",
    "line pay",
    "apple pay",
})

_INVISIBLE_CHARS_RE = re.compile(r"[\u200e\u200f\u202a-\u202e\u2066-\u2069]")
_REFUND_PREFIX_RE = re.compile(r"^\s*\[退款\]\s*")
_WHITESPACE_RE = re.compile(r"\s+")


# ==============================================================================
# 純商業邏輯函式 (Pure Business Logic - 無 DB 相依)
# ==============================================================================
def normalize_merchant_rule_key(description: Optional[str]) -> str:
    """正規化消費說明／商家名稱，作為分類記憶查找與儲存的標準鍵值。"""
    if not description or not isinstance(description, str):
        return ""
    cleaned = _INVISIBLE_CHARS_RE.sub("", description)
    cleaned = _REFUND_PREFIX_RE.sub("", cleaned)
    cleaned = _WHITESPACE_RE.sub(" ", cleaned).strip().lower()
    return cleaned


def _extract_primary_merchant(normalized_key: str) -> str:
    """從含備註格式（如「星巴克 - Apple Pay」）提取主要商家名稱。"""
    if " - " in normalized_key:
        head = normalized_key.split(" - ", 1)[0].strip()
        if head and head not in IGNORED_MERCHANT_RULE_KEYS:
            return head
    return normalized_key


def resolve_learned_category_from_rules(
    rules: Dict[str, str],
    description: Optional[str],
    merchant: Optional[str] = None,
) -> Optional[str]:
    """
    純邏輯：依使用者歷史分類記憶規則推導最匹配的消費分類。
    優先比對完整描述／商家名稱完全吻合，其次比對已記憶的商家關鍵詞包含命中（最長詞優先）。
    """
    if not rules or not isinstance(rules, dict):
        return None

    candidates = []
    for raw in (description, merchant):
        norm = normalize_merchant_rule_key(raw)
        if norm and norm not in IGNORED_MERCHANT_RULE_KEYS:
            candidates.append(norm)
            primary = _extract_primary_merchant(norm)
            if primary != norm and primary not in IGNORED_MERCHANT_RULE_KEYS:
                candidates.append(primary)

    if not candidates:
        return None

    # 1. 完全吻合優先
    for cand in candidates:
        matched_cat = rules.get(cand)
        if matched_cat and str(matched_cat).strip():
            return str(matched_cat).strip()

    # 2. 次佳：包含匹配（僅針對長度 >= 2 的有效關鍵詞，取最長詞）
    best_len = 0
    best_category: Optional[str] = None
    for rule_key, cat in rules.items():
        if not rule_key or len(rule_key) < 2 or rule_key in IGNORED_MERCHANT_RULE_KEYS:
            continue
        if not cat or not str(cat).strip():
            continue
        for cand in candidates:
            if rule_key in cand and len(rule_key) > best_len:
                best_len = len(rule_key)
                best_category = str(cat).strip()

    return best_category


def upsert_learned_category_rule(
    rules: Dict[str, str],
    description: Optional[str],
    category: Optional[str],
) -> Tuple[Dict[str, str], bool]:
    """純邏輯：寫入或更新消費分類記憶字典，忽略空白或泛用占位名稱。"""
    norm_key = normalize_merchant_rule_key(description)
    clean_cat = str(category or "").strip()
    if not norm_key or norm_key in IGNORED_MERCHANT_RULE_KEYS or not clean_cat:
        return dict(rules or {}), False

    updated = dict(rules or {})
    changed = False
    if updated.get(norm_key) != clean_cat:
        updated[norm_key] = clean_cat
        changed = True

    primary = _extract_primary_merchant(norm_key)
    if primary != norm_key and len(primary) >= 2 and primary not in IGNORED_MERCHANT_RULE_KEYS:
        if updated.get(primary) != clean_cat:
            updated[primary] = clean_cat
            changed = True

    return updated, changed


# ==============================================================================
# 資料存取服務函式 (Data Access Layer)
# ==============================================================================
def get_learned_category_rules(db: Session, user_id: int) -> Dict[str, str]:
    """讀取特定使用者的歷史消費分類記憶表。"""
    raw = get_setting(db, SETTING_MERCHANT_CATEGORY_RULES, "{}", user_id=user_id)
    if not raw:
        return {}
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            return {
                str(k): str(v)
                for k, v in parsed.items()
                if isinstance(k, str) and isinstance(v, str) and k.strip() and v.strip()
            }
    except Exception:
        pass
    return {}


def learn_category_for_description(
    db: Session,
    user_id: int,
    description: Optional[str],
    category: Optional[str],
) -> bool:
    """記住使用者替特定消費設定／修改的新分類。"""
    current = get_learned_category_rules(db, user_id=user_id)
    updated, changed = upsert_learned_category_rule(current, description, category)
    if changed:
        save_setting(
            db,
            SETTING_MERCHANT_CATEGORY_RULES,
            json.dumps(updated, ensure_ascii=False),
            user_id=user_id,
        )
    return changed


def lookup_learned_category(
    db: Session,
    user_id: int,
    description: Optional[str],
    merchant: Optional[str] = None,
) -> Optional[str]:
    """依使用者過往修改紀錄，查詢特定消費應套用之分類。"""
    rules = get_learned_category_rules(db, user_id=user_id)
    return resolve_learned_category_from_rules(rules, description=description, merchant=merchant)
