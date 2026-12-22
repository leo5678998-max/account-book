"""
個人發票載具同步、品項明細補齊與刷卡通知自動比對去重引擎。

三大核心職責：
1. 刷卡通知 × 載具發票自動比對去重：避免同一筆消費被同時重複扣款。
2. 補齊刷卡推播看不到的「商品明細」與精準分類（依購買品項加權重判 + 尊重使用者歷史分類記憶）。
3. 補齊「現金／非推播工具」的漏記支出（從現金／悠遊卡／指定帳戶補記）。
"""

import json
import re
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional, Tuple
from sqlalchemy.orm import Session

from ..models import Account, Transaction
from ..schemas import TransactionCreate
from .accounting_service import (
    CATEGORY_DEFAULT,
    TX_TYPE_EXPENSE,
    get_default_debit_account,
    get_setting,
    record_transaction,
    remove_transaction,
    save_setting,
)
from .category_memory_service import (
    get_learned_category_rules,
    resolve_learned_category_from_rules,
)
from .integrations.invoice_mcp_service import (
    DEFAULT_INVOICE_MCP_URL,
    InvoiceMcpClient,
    InvoiceMcpError,
    normalize_invoice_number,
)
from .onboarding_service import (
    SETTING_INVOICE_CASH_ACCOUNT_ID,
    SETTING_INVOICE_LAST_SYNCED_AT,
    SETTING_INVOICE_MCP_ENABLED,
    SETTING_INVOICE_MCP_TOKEN,
    SETTING_INVOICE_MCP_URL,
    TRUTHY_STRINGS,
    ensure_default_ledger_account,
    get_payment_methods_raw,
    match_payment_method_account_id,
)
from .webhook_service import auto_categorize_merchant


# ==============================================================================
# 領域常數定義 (Domain Constants)
# ==============================================================================
INVOICE_MATCH_WINDOW_HOURS = 36
INVOICE_MATCH_AMOUNT_TOLERANCE = 1.0
TAIWAN_UTC_OFFSET_HOURS = 8
MIN_MATCH_CONFIDENCE_SCORE = 50.0
TIGHT_TIME_PROXIMITY_SECONDS = 900
NON_CASH_POS_WINDOW_SECONDS = 7200
CASH_BACKFILL_MARKER = "[載具補記]"
SETTING_LEARNED_MERCHANT_ALIASES = "LEARNED_MERCHANT_ALIASES"
SETTING_DISMISSED_DUPLICATE_PAIRS = "DISMISSED_DUPLICATE_PAIRS"
SUSPECTED_DUP_WINDOW_HOURS = 48
SUSPECTED_DUP_LOOKBACK_DAYS = 45
SUSPECTED_DUP_AMOUNT_TOLERANCE = 1.0
MAX_DISMISSED_PAIRS = 200

GENERIC_PLACEHOLDER_DESCRIPTIONS = frozenset({
    "",
    "apple pay",
    "apple pay 快速交易",
    "line pay",
    "linepay",
    "街口支付",
    "一般消費",
    "實體刷卡",
    "刷卡消費",
    "未知商店",
    "手動記帳",
})

# 台灣發票法人名稱與門市品牌對照表（解決「悠旅生活」vs「STARBUCKS」、「統一超商」vs「7-11」等同名異稱問題）
TAIWAN_MERCHANT_ALIASES: Tuple[Tuple[str, Tuple[str, ...]], ...] = (
    ("7-eleven", ("統一超商", "統一超", "7-11", "7-eleven", "7eleven", "seven eleven", "uni-president")),
    ("全家", ("全家便利", "全家超商", "全家", "familymart", "family mart")),
    ("萊爾富", ("萊爾富", "hi-life", "hilife")),
    ("ok超商", ("來來超商", "ok便利", "ok超商", "ok mart")),
    ("全聯", ("全聯實業", "全聯福利", "全聯", "pxmart", "px mart")),
    ("家樂福", ("家福股份", "家樂福", "carrefour")),
    ("好市多", ("好市多", "costco")),
    ("大潤發", ("大潤發", "rt-mart", "rtmart")),
    ("星巴克", ("悠旅生活", "星巴克", "starbucks")),
    ("路易莎", ("路易莎", "louisa", "lu yi sha")),
    ("50嵐", ("50嵐", "五十嵐", "50 lan", "wu shi lan")),
    ("可不可", ("可不可", "kebuke")),
    ("壽司郎", ("壽司郎", "sushiro", "shou szu lang")),
    ("八方雲集", ("八方雲集", "bafang")),
    ("鬼椒", ("鬼椒",)),
    ("漢堡王", ("漢堡王", "burger king")),
    ("艾波索", ("艾波索", "aposo")),
    ("清心福全", ("清心福全", "清心")),
    ("迷客夏", ("迷客夏", "milksha")),
    ("麻古茶坊", ("麻古", "macu")),
    ("麥當勞", ("和德昌", "台灣麥當勞", "麥當勞", "mcdonald")),
    ("肯德基", ("富利餐飲", "肯德基", "kfc")),
    ("摩斯漢堡", ("安心食品", "摩斯", "mos burger")),
    ("中油", ("台灣中油", "中油", "cpc")),
    ("屈臣氏", ("台灣屈臣氏", "屈臣氏", "watsons")),
    ("康是美", ("統一生活", "康是美", "cosmed")),
    ("寶雅", ("寶雅國際", "寶雅", "poya")),
    ("無印良品", ("台灣無印", "無印良品", "muji")),
    ("uniqlo", ("台灣優衣庫", "優衣庫", "uniqlo")),
    ("momo", ("富邦媒體", "momo購物", "momo")),
    ("蝦皮", ("樂購蝦皮", "蝦皮", "shopee")),
    ("pchome", ("網路家庭", "pchome")),
    ("uber", ("優步", "uber eats", "ubereats", "uber")),
    ("foodpanda", ("富胖達", "foodpanda")),
    ("高鐵", ("台灣高鐵", "高鐵", "thsrc")),
    ("捷運", ("台北捷運", "高雄捷運", "桃園捷運", "捷運")),
)

# 商品品項級精準分類關鍵詞規則（讓同一家便利商店或賣場可依實際買的商品區分分類）
ITEM_CATEGORY_RULES: Tuple[Tuple[str, Tuple[str, ...]], ...] = (
    (
        "保險醫療",
        (
            "普拿疼", "止痛", "感冒", "藥", "維他命", "維生素", "保健", "益生菌",
            "葉黃素", "口罩", "ok繃", "酒精", "生理食鹽水", "隱形眼鏡", "食鹽水",
            "掛號", "診療", "藥局", "痠痛貼布", "撒隆巴斯", "優碘", "體溫計",
        ),
    ),
    (
        "交通",
        (
            "汽油", "92無鉛", "95無鉛", "98無鉛", "柴油", "加油", "洗車", "停車費",
            "停車", "過路費", "etag", "高鐵票", "車票", "悠遊卡", "一卡通",
            "定期票", "tpass", "機油", "輪胎", "車資",
        ),
    ),
    (
        "娛樂休閒",
        (
            "電影票", "爆米花", "遊戲", "點數卡", "mycard", "gash", "steam",
            "公仔", "扭蛋", "樂透", "彩券", "刮刮樂", "書", "雜誌", "漫畫",
            "門票", "展覽", "露營", "ktv", "健身",
        ),
    ),
    (
        "日常採買",
        (
            "衛生紙", "面紙", "濕紙巾", "廚房紙巾", "洗衣精", "洗衣球", "柔軟精",
            "洗碗精", "菜瓜布", "垃圾袋", "保鮮膜", "鋁箔紙", "牙膏", "牙刷",
            "洗髮精", "沐浴乳", "洗面乳", "防曬", "化妝水", "衛生棉", "尿布",
            "電池", "延長線", "充電線", "傳輸線", "貓砂", "貓罐頭", "狗糧", "寵物",
            "拖把", "清潔劑", "漂白水", "酒精擦", "衣架", "雨傘", "襪子", "內衣",
        ),
    ),
    (
        "飲食",
        (
            "拿鐵", "美式", "咖啡", "鮮奶", "牛奶", "豆漿", "紅茶", "綠茶", "烏龍茶",
            "奶茶", "礦泉水", "氣泡水", "可樂", "沙士", "運動飲料", "優酪乳", "養樂多",
            "御飯糰", "飯糰", "便當", "涼麵", "義大利麵", "麵包", "吐司", "三明治",
            "漢堡", "茶葉蛋", "關東煮", "熱狗", "雞胸肉", "沙拉", "水果", "芭樂",
            "蘋果", "香蕉", "布丁", "霜淇淋", "冰淇淋", "洋芋片", "餅乾", "巧克力",
            "泡麵", "水餃", "火鍋料", "鮮食", "定食", "套餐", "炸雞", "薯條",
            "青菜", "高麗菜", "雞蛋", "豬肉", "牛肉", "鮭魚", "白米",
        ),
    ),
)

_CORP_SUFFIX_RE = re.compile(r"(股份有限公司|有限公司|分公司|企業社|商行|店)$")
_WHITESPACE_RE = re.compile(r"\s+")
_CANONICAL_BRAND_SET = frozenset(canonical for canonical, _ in TAIWAN_MERCHANT_ALIASES)


# ==============================================================================
# 純商業邏輯層 (Pure Business Logic - 無 DB Session 相依)
# ==============================================================================
def canonicalize_merchant_brand(
    raw: Optional[str],
    custom_aliases: Optional[Dict[str, str]] = None,
) -> str:
    """純邏輯：將台灣電子發票法人名稱或商家字串正規化為標準品牌關鍵詞，並優先套用使用者已學習之店家對照。"""
    if not raw or not isinstance(raw, str):
        return ""
    cleaned = raw.lower().strip()
    cleaned = re.sub(r"[\u200e\u200f\u202a-\u202e\u2066-\u2069]", "", cleaned)
    cleaned = _WHITESPACE_RE.sub(" ", cleaned)

    if custom_aliases:
        # 依長度由長到短匹配使用者教過的店家別名
        for alias_key, target_brand in sorted(custom_aliases.items(), key=lambda kv: len(kv[0]), reverse=True):
            ak = (alias_key or "").strip().lower()
            if ak and ak in cleaned:
                return str(target_brand or ak).strip().lower()

    for canonical, aliases in TAIWAN_MERCHANT_ALIASES:
        for alias in aliases:
            if alias in cleaned:
                return canonical

    stripped = _CORP_SUFFIX_RE.sub("", cleaned).strip(" -_()（）")
    return stripped


def is_generic_tx_description(description: Optional[str]) -> bool:
    """純邏輯：判斷既有交易描述是否屬於缺乏商店明細的泛用推播標題。"""
    norm = (description or "").strip().lower()
    if norm in GENERIC_PLACEHOLDER_DESCRIPTIONS:
        return True
    # 例如 "Apple Pay 快速交易 - 國泰CUBE" 或僅含銀行名稱
    for prefix in ("apple pay", "line pay", "街口支付"):
        if norm.startswith(prefix) and len(norm) <= 22:
            return True
    return False


def format_invoice_items_summary(items: List[Dict[str, Any]], max_items: int = 3) -> str:
    """純邏輯：格式化發票品項清單為易讀摘要（例如 '大冰拿×1、茶葉蛋×2 等4項'）。"""
    if not items:
        return ""
    parts: List[str] = []
    for item in items[:max_items]:
        name = str(item.get("name") or "").strip()
        if not name:
            continue
        qty = float(item.get("qty") or 1.0)
        if qty != 1.0:
            qty_str = f"{int(qty)}" if qty.is_integer() else f"{qty:.1f}"
            parts.append(f"{name}×{qty_str}")
        else:
            parts.append(name)
    summary = "、".join(parts)
    if len(items) > max_items and summary:
        summary += f" 等{len(items)}項"
    return summary


def build_enriched_transaction_description(
    merchant: str,
    items: List[Dict[str, Any]],
    existing_description: Optional[str] = None,
    is_cash_backfill: bool = False,
) -> str:
    """純邏輯：組合包含店家與商品明細的交易描述，提升流水帳可讀性與搜尋準確度。"""
    base_merchant = (merchant or "").strip() or (existing_description or "雲端發票消費").strip()
    brand = canonicalize_merchant_brand(base_merchant)
    # 若品牌名稱簡潔清楚（如 7-eleven -> 7-ELEVEN），加上品牌避免冗長法人全銜難辨識
    display_merchant = base_merchant
    if brand == "7-eleven" and "7-" not in base_merchant.lower():
        display_merchant = f"7-ELEVEN（{base_merchant}）" if len(base_merchant) <= 8 else "7-ELEVEN"
    elif brand and brand not in base_merchant.lower() and len(base_merchant) >= 6:
        display_merchant = f"{brand.upper() if brand.isascii() else brand}（{base_merchant}）"

    items_summary = format_invoice_items_summary(items)
    if items_summary:
        desc = f"{display_merchant}｜{items_summary}"
    else:
        desc = display_merchant

    if is_cash_backfill:
        desc = f"{desc} [載具補記]"
    return desc[:240]


def classify_invoice_transaction(
    merchant: str,
    items: List[Dict[str, Any]],
    learned_rules: Optional[Dict[str, str]] = None,
    raw_invoice_category: Optional[str] = None,
) -> str:
    """
    純邏輯：依序結合「使用者分類記憶 > 品項金額加權分類 > 商家關鍵字分類」決定最精準分類。
    """
    rules = learned_rules or {}

    # 1. 使用者曾教過特定商家或主要品項分類 -> 絕對優先
    if rules:
        by_merchant = resolve_learned_category_from_rules(rules, description=merchant, merchant=merchant)
        if by_merchant:
            return by_merchant
        for item in items:
            item_name = str(item.get("name") or "").strip()
            by_item = resolve_learned_category_from_rules(rules, description=item_name, merchant=item_name)
            if by_item:
                return by_item

    # 2. 依購買品項金額（或件數）加權計分，解決超商/量販店買日用品卻被誤分在飲食的問題
    if items:
        cat_weights: Dict[str, float] = {}
        for item in items:
            item_name = str(item.get("name") or "").lower().strip()
            if not item_name:
                continue
            weight = float(item.get("amount") or 0.0)
            if weight <= 0:
                weight = max(1.0, float(item.get("qty") or 1.0)) * 50.0
            for cat, keywords in ITEM_CATEGORY_RULES:
                if any(kw in item_name for kw in keywords):
                    cat_weights[cat] = cat_weights.get(cat, 0.0) + weight
                    break

        if cat_weights:
            best_cat = max(cat_weights.items(), key=lambda kv: kv[1])[0]
            return best_cat

    # 3. 回退商家自動分類
    merchant_cat = auto_categorize_merchant(merchant)
    if merchant_cat != CATEGORY_DEFAULT:
        return merchant_cat

    # 4. 最後參考發票存摺原始分類詞彙
    if raw_invoice_category:
        mapped = auto_categorize_merchant(raw_invoice_category)
        if mapped != CATEGORY_DEFAULT:
            return mapped

    return CATEGORY_DEFAULT


def compute_effective_time_gap_seconds(tx_dt: datetime, inv_dt: datetime) -> float:
    """
    純邏輯：計算帳本交易時間與台灣電子發票時間的最短有效差距。
    同時比較原始時間差與 UTC+8 時區校準差，防止伺服器 UTC 時間與台灣本地發票時間差 8 小時。
    """
    raw_gap = abs((tx_dt - inv_dt).total_seconds())
    taipei_shifted_gap = abs(((tx_dt + timedelta(hours=TAIWAN_UTC_OFFSET_HOURS)) - inv_dt).total_seconds())
    return min(raw_gap, taipei_shifted_gap)


def score_invoice_tx_match(
    invoice: Dict[str, Any],
    tx: Dict[str, Any],
    custom_aliases: Optional[Dict[str, str]] = None,
) -> Optional[float]:
    """
    純邏輯：評估一張電子發票與一筆既有帳本支出的匹配分數；若不匹配則回傳 None。
    """
    if tx.get("invoice_number"):
        return None
    if str(tx.get("tx_type") or "").upper() != TX_TYPE_EXPENSE:
        return None

    inv_amt = float(invoice.get("amount") or 0.0)
    tx_amt = float(tx.get("amount") or 0.0)
    if abs(inv_amt - tx_amt) > INVOICE_MATCH_AMOUNT_TOLERANCE:
        return None

    inv_dt = invoice.get("date")
    tx_dt = tx.get("date")
    if not isinstance(inv_dt, datetime) or not isinstance(tx_dt, datetime):
        return None

    gap_sec = compute_effective_time_gap_seconds(tx_dt, inv_dt)
    if gap_sec > INVOICE_MATCH_WINDOW_HOURS * 3600:
        return None

    tx_desc = str(tx.get("description") or "").strip()
    inv_merchant = str(invoice.get("merchant") or "").strip()

    tx_brand = canonicalize_merchant_brand(tx_desc, custom_aliases=custom_aliases)
    inv_brand = canonicalize_merchant_brand(inv_merchant, custom_aliases=custom_aliases)
    tx_generic = is_generic_tx_description(tx_desc)
    acc_type = str(tx.get("account_type") or "").upper()
    is_non_cash_account = acc_type != "CASH"

    tx_desc_lower = tx_desc.lower()
    inv_items = invoice.get("items") or []
    has_item_overlap = (
        len(tx_desc_lower) >= 2
        and not tx_generic
        and any(tx_desc_lower in str(it.get("name") or "").lower() for it in inv_items)
    )
    brand_matched = bool(
        tx_brand
        and inv_brand
        and (tx_brand == inv_brand or tx_brand in inv_brand or inv_brand in tx_brand)
    )

    # 僅在雙方皆屬明確已知的不同連鎖品牌（如「中油」vs「50嵐」）時，才嚴格禁止跨店合併；
    # 否則（例如發票法人「學銘小吃店」vs「八方雲集」、拼音 POS「LU YI SHA...」vs「路易莎」）依時間緊密度與品項比對判斷。
    if (
        not tx_generic
        and not brand_matched
        and not has_item_overlap
        and tx_brand in _CANONICAL_BRAND_SET
        and inv_brand in _CANONICAL_BRAND_SET
    ):
        return None

    if not brand_matched and not has_item_overlap and not tx_generic:
        allow_by_time = (
            gap_sec <= TIGHT_TIME_PROXIMITY_SECONDS
            or (is_non_cash_account and gap_sec <= NON_CASH_POS_WINDOW_SECONDS)
        )
        if not allow_by_time:
            return None

    score = 40.0
    if abs(inv_amt - tx_amt) < 0.01:
        score += 20.0

    if brand_matched:
        score += 45.0
    elif has_item_overlap:
        score += 30.0
    elif tx_generic:
        # 例如「Apple Pay 快速交易」無法顯示店名，需靠時間相近 + 非現金/同日精準命中
        if gap_sec > 12 * 3600:
            return None
        score += 25.0
        if is_non_cash_account:
            score += 10.0
    else:
        # 同金額且極近時間（刷卡推播 / LINE Pay 與 POS 電子發票幾乎同時產生）
        if gap_sec <= 120:
            score += 35.0
        elif gap_sec <= TIGHT_TIME_PROXIMITY_SECONDS:
            score += 28.0
        elif is_non_cash_account and gap_sec <= NON_CASH_POS_WINDOW_SECONDS:
            score += 18.0

    # 若發票本身明確標記為現金載具，僅在商家吻合或時間極近時才合併（否則優先留作現金補記）
    carrier_hint = f"{invoice.get('carrier_type') or ''} {invoice.get('payment_method') or ''}".lower()
    if "現金" in carrier_hint and acc_type == "CREDIT":
        return None

    # 時間距離加分（越接近分數越高，最多 +20 分）
    time_bonus = max(0.0, 20.0 * (1.0 - (gap_sec / (INVOICE_MATCH_WINDOW_HOURS * 3600))))
    score += time_bonus

    if score < MIN_MATCH_CONFIDENCE_SCORE:
        return None
    return round(score, 2)


# ==============================================================================
# 資料存取與同步協調層 (Data Access & Sync Orchestration)
# ==============================================================================
def resolve_cash_backfill_account(
    db: Session,
    user_id: int,
    carrier_type: Optional[str] = None,
    payment_method: Optional[str] = None,
) -> Account:
    """決定漏記載具消費（現金／悠遊卡等非推播支付）應入帳之帳戶。"""
    # 1. 若載具或支付方式字樣可匹配使用者設定的「支付方式映射」（如悠遊卡、一卡通、街口等），優先採用
    mappings = get_payment_methods_raw(db, user_id=user_id)
    if mappings and (carrier_type or payment_method):
        matched_id = match_payment_method_account_id(
            mappings,
            card_or_method_name=payment_method,
            app_name=carrier_type,
            raw_text=f"{carrier_type or ''} {payment_method or ''}",
        )
        if matched_id:
            acc = db.query(Account).filter(Account.id == matched_id, Account.user_id == user_id).first()
            if acc:
                return acc

    # 2. 若使用者有指定發票補記預設現金帳戶，優先使用
    configured_id_str = get_setting(db, SETTING_INVOICE_CASH_ACCOUNT_ID, "", user_id=user_id).strip()
    if configured_id_str.isdigit():
        acc = db.query(Account).filter(
            Account.id == int(configured_id_str),
            Account.user_id == user_id,
        ).first()
        if acc:
            return acc

    # 3. 尋找現有現金／錢包類型帳戶
    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
    for acc in user_accounts:
        if (acc.account_type or "").upper() == "CASH" or "現金" in (acc.name or "") or "錢包" in (acc.name or ""):
            return acc

    # 4. 回退預設扣款帳戶或日常支出總帳
    default_acc = get_default_debit_account(db, user_id=user_id)
    if default_acc:
        return default_acc

    return ensure_default_ledger_account(db, user_id=user_id)


def test_user_invoice_mcp(
    db: Session,
    user_id: int,
    mcp_url: Optional[str] = None,
    mcp_token: Optional[str] = None,
) -> Dict[str, Any]:
    """測試使用者輸入或雲端儲存之個人發票載具 MCP 連線狀態。"""
    resolved_url = (mcp_url or "").strip() or get_setting(
        db, SETTING_INVOICE_MCP_URL, DEFAULT_INVOICE_MCP_URL, user_id=user_id
    ).strip() or DEFAULT_INVOICE_MCP_URL
    resolved_token = (mcp_token or "").strip() or get_setting(
        db, SETTING_INVOICE_MCP_TOKEN, "", user_id=user_id
    ).strip()

    if not resolved_token:
        return {
            "success": False,
            "message": "尚未填寫個人發票載具 MCP 金鑰（例如發票存摺 inv_ 金鑰）",
            "tools": [],
            "current_period": None,
        }

    try:
        client = InvoiceMcpClient(mcp_url=resolved_url, api_token=resolved_token)
        return client.test_connection()
    except InvoiceMcpError as err:
        return {
            "success": False,
            "message": str(err),
            "tools": [],
            "current_period": None,
        }
    except Exception as err:
        return {
            "success": False,
            "message": f"測試連線發生異常：{err}",
            "tools": [],
            "current_period": None,
        }


def sync_user_invoices_from_mcp(
    db: Session,
    user_id: int,
    days: int = 30,
    period: Optional[str] = None,
    client: Optional[InvoiceMcpClient] = None,
    ignore_enabled_flag: bool = False,
) -> Dict[str, Any]:
    """
    執行個人發票載具同步流程：
    1. 檢查設定與加密保存的 MCP 金鑰。
    2. 從發票載具 MCP 拉取近期發票與品項明細。
    3. 跳過已入帳發票號碼（100% 冪等）。
    4. 先比對既有刷卡／快速記帳交易：命中則合併發票號碼、補齊商品品項與精準分類（不重複扣款）。
    5. 未命中的發票則視為現金／非推播工具漏記消費，自動補記至現金或對應帳戶。
    """
    enabled = get_setting(db, SETTING_INVOICE_MCP_ENABLED, "false", user_id=user_id).strip().lower() in TRUTHY_STRINGS
    mcp_url = get_setting(db, SETTING_INVOICE_MCP_URL, DEFAULT_INVOICE_MCP_URL, user_id=user_id).strip() or DEFAULT_INVOICE_MCP_URL
    mcp_token = get_setting(db, SETTING_INVOICE_MCP_TOKEN, "", user_id=user_id).strip()

    if not ignore_enabled_flag and not enabled:
        return {
            "status": "skipped",
            "message": "使用者尚未啟用個人發票載具 MCP 自動同步",
            "fetched_count": 0,
            "merged_count": 0,
            "created_cash_count": 0,
            "skipped_duplicate_count": 0,
            "details": [],
        }

    if client is None and not mcp_token:
        return {
            "status": "skipped",
            "message": "尚未設定發票載具 MCP 金鑰，請至設定中填入 inv_ 金鑰",
            "fetched_count": 0,
            "merged_count": 0,
            "created_cash_count": 0,
            "skipped_duplicate_count": 0,
            "details": [],
        }

    mcp_client = client or InvoiceMcpClient(mcp_url=mcp_url, api_token=mcp_token)
    invoices = mcp_client.fetch_recent_invoices(lookback_days=days, explicit_period=period)

    cutoff_dt = datetime.now() - timedelta(days=max(1, days))
    # 只處理視窗內的發票（避免一次把數月前資料倒進本期帳本）
    recent_invoices = [
        inv for inv in invoices
        if period or (inv["date"] >= cutoff_dt - timedelta(hours=TAIWAN_UTC_OFFSET_HOURS))
    ]
    recent_invoices.sort(key=lambda x: x["date"])

    # 讀取已記錄的發票號碼集合與候選交易
    existing_txs = (
        db.query(Transaction)
        .filter(Transaction.user_id == user_id)
        .order_by(Transaction.date.asc(), Transaction.id.asc())
        .all()
    )
    recorded_invoice_nums = {
        normalize_invoice_number(tx.invoice_number)
        for tx in existing_txs
        if tx.invoice_number
    }

    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
    account_map = {acc.id: acc for acc in user_accounts}
    learned_rules = get_learned_category_rules(db, user_id=user_id)
    learned_aliases = get_learned_merchant_aliases(db, user_id=user_id)

    candidate_dicts: List[Dict[str, Any]] = []
    tx_by_id: Dict[int, Transaction] = {}
    for tx in existing_txs:
        tx_by_id[tx.id] = tx
        acc = account_map.get(tx.account_id)
        candidate_dicts.append({
            "id": tx.id,
            "amount": tx.amount,
            "tx_type": tx.tx_type,
            "date": tx.date,
            "description": tx.description,
            "category": tx.category,
            "invoice_number": tx.invoice_number,
            "account_type": acc.account_type if acc else "",
        })

    merged_count = 0
    created_cash_count = 0
    skipped_duplicate_count = 0
    details: List[Dict[str, Any]] = []

    for inv in recent_invoices:
        inv_num = inv["invoice_number"]
        items = inv.get("items") or []
        items_summary = format_invoice_items_summary(items)

        if inv_num in recorded_invoice_nums:
            skipped_duplicate_count += 1
            details.append({
                "invoice_number": inv_num,
                "date": inv["date"].strftime("%Y-%m-%d %H:%M"),
                "merchant": inv["merchant"],
                "amount": inv["amount"],
                "action": "SKIPPED_DUPLICATE",
                "category": "-",
                "items_summary": items_summary or None,
            })
            continue

        resolved_category = classify_invoice_transaction(
            merchant=inv["merchant"],
            items=items,
            learned_rules=learned_rules,
            raw_invoice_category=inv.get("raw_category"),
        )

        # 尋找最高分匹配的既有刷卡/帳本消費紀錄
        best_score = -1.0
        best_cand: Optional[Dict[str, Any]] = None
        for cand in candidate_dicts:
            sc = score_invoice_tx_match(inv, cand, custom_aliases=learned_aliases)
            if sc is not None and sc > best_score:
                best_score = sc
                best_cand = cand

        if best_cand is not None:
            target_tx = tx_by_id[best_cand["id"]]
            target_tx.invoice_number = inv_num
            if items:
                target_tx.invoice_items_json = json.dumps(items, ensure_ascii=False)

            enriched_desc = build_enriched_transaction_description(
                merchant=inv["merchant"],
                items=items,
                existing_description=target_tx.description,
                is_cash_backfill=False,
            )
            target_tx.description = enriched_desc

            # 若原本是「其他」或與商家粗糙分類不同、且品項給出更具體分類，即自動校準分類
            old_cat = (target_tx.category or CATEGORY_DEFAULT).strip()
            merchant_only_cat = auto_categorize_merchant(inv["merchant"])
            if resolved_category != CATEGORY_DEFAULT and (
                old_cat == CATEGORY_DEFAULT
                or (old_cat == merchant_only_cat and resolved_category != merchant_only_cat)
                or is_generic_tx_description(best_cand.get("description"))
            ):
                target_tx.category = resolved_category

            best_cand["invoice_number"] = inv_num
            recorded_invoice_nums.add(inv_num)
            merged_count += 1
            acc_obj = account_map.get(target_tx.account_id)
            details.append({
                "invoice_number": inv_num,
                "date": inv["date"].strftime("%Y-%m-%d %H:%M"),
                "merchant": inv["merchant"],
                "amount": inv["amount"],
                "action": "MERGED_ENRICHED",
                "category": target_tx.category,
                "transaction_id": target_tx.id,
                "account_name": acc_obj.name if acc_obj else None,
                "items_summary": items_summary or None,
            })
        else:
            # 未命中任何推播／手動記帳紀錄 -> 補記為現金／非推播載具漏記消費
            target_acc = resolve_cash_backfill_account(
                db,
                user_id=user_id,
                carrier_type=inv.get("carrier_type"),
                payment_method=inv.get("payment_method"),
            )
            account_map[target_acc.id] = target_acc
            backfill_desc = build_enriched_transaction_description(
                merchant=inv["merchant"],
                items=items,
                is_cash_backfill=True,
            )
            tx_in = TransactionCreate(
                amount=inv["amount"],
                currency="TWD",
                tx_type=TX_TYPE_EXPENSE,
                account_id=target_acc.id,
                category=resolved_category,
                description=backfill_desc,
                date=inv["date"],
                affects_balance=True,
                invoice_number=inv_num,
                invoice_items_json=json.dumps(items, ensure_ascii=False) if items else None,
            )
            created_tx = record_transaction(db, tx_in, user_id=user_id)
            recorded_invoice_nums.add(inv_num)
            created_cash_count += 1
            details.append({
                "invoice_number": inv_num,
                "date": inv["date"].strftime("%Y-%m-%d %H:%M"),
                "merchant": inv["merchant"],
                "amount": inv["amount"],
                "action": "CREATED_CASH_BACKFILL",
                "category": created_tx.category,
                "transaction_id": created_tx.id,
                "account_name": target_acc.name,
                "items_summary": items_summary or None,
            })

    save_setting(db, SETTING_INVOICE_LAST_SYNCED_AT, datetime.now().strftime("%Y-%m-%d %H:%M:%S"), user_id=user_id)
    db.commit()

    return {
        "status": "success",
        "message": f"發票同步完成：擷取 {len(recent_invoices)} 張、合併補齊推播 {merged_count} 筆、補記現金/漏記支出 {created_cash_count} 筆（略過重複 {skipped_duplicate_count} 筆）",
        "fetched_count": len(recent_invoices),
        "merged_count": merged_count,
        "created_cash_count": created_cash_count,
        "skipped_duplicate_count": skipped_duplicate_count,
        "details": details,
    }


def reconcile_duplicate_backfill_transactions(db: Session, user_id: int) -> Dict[str, Any]:
    """
    將已產生的「[載具補記]」重複交易與既有刷卡／手動記帳紀錄進行二次比對合併，
    把發票號碼與品項明細轉移至原消費紀錄，並移除重複的補記支出且回補帳戶餘額。
    """
    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
    account_map = {acc.id: acc for acc in user_accounts}

    backfill_txs = (
        db.query(Transaction)
        .filter(
            Transaction.user_id == user_id,
            Transaction.invoice_number.isnot(None),
            Transaction.description.contains(CASH_BACKFILL_MARKER),
        )
        .order_by(Transaction.date.asc(), Transaction.id.asc())
        .all()
    )
    plain_txs = (
        db.query(Transaction)
        .filter(
            Transaction.user_id == user_id,
            Transaction.invoice_number.is_(None),
            Transaction.tx_type == TX_TYPE_EXPENSE,
        )
        .order_by(Transaction.date.asc(), Transaction.id.asc())
        .all()
    )

    tx_by_id = {tx.id: tx for tx in plain_txs}
    candidates = [
        {
            "id": tx.id,
            "amount": tx.amount,
            "tx_type": tx.tx_type,
            "date": tx.date,
            "description": tx.description,
            "category": tx.category,
            "invoice_number": tx.invoice_number,
            "account_type": account_map[tx.account_id].account_type if tx.account_id in account_map else "",
        }
        for tx in plain_txs
    ]

    merged_pairs: List[Dict[str, Any]] = []
    for btx in backfill_txs:
        try:
            items = json.loads(btx.invoice_items_json) if btx.invoice_items_json else []
        except Exception:
            items = []

        raw_desc = (btx.description or "").replace(CASH_BACKFILL_MARKER, "").strip()
        merchant_part = raw_desc.split("｜", 1)[0].strip() if "｜" in raw_desc else raw_desc
        inv_proxy = {
            "invoice_number": btx.invoice_number,
            "date": btx.date,
            "amount": btx.amount,
            "merchant": merchant_part,
            "items": items if isinstance(items, list) else [],
        }

        best_score = -1.0
        best_cand: Optional[Dict[str, Any]] = None
        for cand in candidates:
            sc = score_invoice_tx_match(inv_proxy, cand)
            if sc is not None and sc > best_score:
                best_score = sc
                best_cand = cand

        if best_cand is None:
            continue

        target_tx = tx_by_id[best_cand["id"]]
        inv_num = btx.invoice_number
        items_json = btx.invoice_items_json
        enriched_desc = raw_desc or target_tx.description

        # 先刪除重複補記交易並回補餘額，再將發票號碼寫入原交易（避免 UNIQUE 衝突）
        btx_id = btx.id
        remove_transaction(db, btx_id, rollback_balance=True, user_id=user_id)
        db.flush()

        target_tx.invoice_number = inv_num
        if items_json:
            target_tx.invoice_items_json = items_json
        if enriched_desc:
            target_tx.description = enriched_desc
        if (target_tx.category or CATEGORY_DEFAULT) == CATEGORY_DEFAULT and btx.category != CATEGORY_DEFAULT:
            target_tx.category = btx.category

        best_cand["invoice_number"] = inv_num
        merged_pairs.append({
            "removed_backfill_id": btx_id,
            "merged_into_tx_id": target_tx.id,
            "invoice_number": inv_num,
            "amount": target_tx.amount,
            "description": target_tx.description,
            "score": best_score,
        })

    db.commit()
    return {"merged_count": len(merged_pairs), "merged_pairs": merged_pairs}


def _extract_merchant_head(description: Optional[str]) -> str:
    """從交易描述提取乾淨商家名稱（去除品項與 [載具補記] 標記）。"""
    text = (description or "").replace(CASH_BACKFILL_MARKER, "").strip()
    if "｜" in text:
        text = text.split("｜", 1)[0].strip()
    return text


def get_learned_merchant_aliases(db: Session, user_id: int) -> Dict[str, str]:
    """讀取使用者透過合併重複交易教會系統的「發票法人名稱 <-> 推播商家名稱」對照表。"""
    raw = get_setting(db, SETTING_LEARNED_MERCHANT_ALIASES, "", user_id=user_id)
    if not raw:
        return {}
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, dict):
            return {
                str(k).strip().lower(): str(v).strip().lower()
                for k, v in parsed.items()
                if str(k).strip() and str(v).strip()
            }
    except Exception:
        pass
    return {}


def save_learned_merchant_alias(
    db: Session,
    user_id: int,
    invoice_merchant: Optional[str],
    tx_description: Optional[str],
) -> Optional[Tuple[str, str]]:
    """儲存使用者教導的店家別名對應，供未來發票載具自動合併去重使用。"""
    inv_head = _extract_merchant_head(invoice_merchant).lower()
    tx_head = _extract_merchant_head(tx_description).lower()
    if not inv_head or not tx_head or inv_head == tx_head:
        return None
    if is_generic_tx_description(tx_head):
        return None

    target_brand = canonicalize_merchant_brand(tx_head)
    if not target_brand or len(target_brand) < 2:
        return None

    aliases = get_learned_merchant_aliases(db, user_id=user_id)
    aliases[inv_head] = target_brand
    stripped_inv = _CORP_SUFFIX_RE.sub("", inv_head).strip(" -_()（）")
    if stripped_inv and len(stripped_inv) >= 2:
        aliases[stripped_inv] = target_brand

    save_setting(db, SETTING_LEARNED_MERCHANT_ALIASES, json.dumps(aliases, ensure_ascii=False), user_id=user_id)
    return (inv_head, target_brand)


def get_dismissed_duplicate_keys(db: Session, user_id: int) -> set:
    """讀取使用者已標記「非同一筆」的忽略清單。"""
    raw = get_setting(db, SETTING_DISMISSED_DUPLICATE_PAIRS, "", user_id=user_id)
    if not raw:
        return set()
    try:
        parsed = json.loads(raw)
        if isinstance(parsed, list):
            return {str(x) for x in parsed}
    except Exception:
        pass
    return set()


def _make_pair_key(id_a: int, id_b: int) -> str:
    return f"{min(id_a, id_b)}:{max(id_a, id_b)}"


def dismiss_duplicate_pair(db: Session, user_id: int, tx_id_a: int, tx_id_b: int) -> str:
    """將指定兩筆交易標記為非同一筆消費，後續不再提示疑似重複。"""
    key = _make_pair_key(tx_id_a, tx_id_b)
    raw = get_setting(db, SETTING_DISMISSED_DUPLICATE_PAIRS, "", user_id=user_id)
    items: List[str] = []
    if raw:
        try:
            loaded = json.loads(raw)
            if isinstance(loaded, list):
                items = [str(x) for x in loaded]
        except Exception:
            items = []
    if key not in items:
        items.append(key)
    if len(items) > MAX_DISMISSED_PAIRS:
        items = items[-MAX_DISMISSED_PAIRS:]
    save_setting(db, SETTING_DISMISSED_DUPLICATE_PAIRS, json.dumps(items, ensure_ascii=False), user_id=user_id)
    db.commit()
    return key


def _build_dup_tx_snapshot(tx: Transaction, account_name: str) -> Dict[str, Any]:
    items_summary = None
    if tx.invoice_items_json:
        try:
            parsed = json.loads(tx.invoice_items_json)
            if isinstance(parsed, list):
                items_summary = format_invoice_items_summary(parsed) or None
        except Exception:
            pass
    return {
        "id": tx.id,
        "amount": round(float(tx.amount), 2),
        "date": tx.date.strftime("%Y-%m-%d %H:%M") if isinstance(tx.date, datetime) else str(tx.date),
        "description": (tx.description or tx.category or "").strip(),
        "category": tx.category,
        "account_id": tx.account_id,
        "account_name": account_name,
        "invoice_number": tx.invoice_number,
        "items_summary": items_summary,
    }


def find_suspected_duplicate_pairs(db: Session, user_id: int) -> List[Dict[str, Any]]:
    """
    找出近期帳本中「疑似重複」的成對支出（通常為一筆 [載具補記]/有發票 + 一筆無發票之刷卡推播/手動記帳），
    提供使用者於 App 內單鍵確認合併並學習店家對應。
    """
    cutoff = datetime.now() - timedelta(days=SUSPECTED_DUP_LOOKBACK_DAYS)
    txs = (
        db.query(Transaction)
        .filter(
            Transaction.user_id == user_id,
            Transaction.tx_type == TX_TYPE_EXPENSE,
            Transaction.date >= cutoff,
        )
        .order_by(Transaction.date.desc(), Transaction.id.desc())
        .all()
    )

    accounts = db.query(Account).filter(Account.user_id == user_id).all()
    acc_map = {a.id: a for a in accounts}
    dismissed = get_dismissed_duplicate_keys(db, user_id=user_id)
    learned_aliases = get_learned_merchant_aliases(db, user_id=user_id)

    invoice_txs = [t for t in txs if t.invoice_number]
    plain_txs = [t for t in txs if not t.invoice_number]

    pairs: List[Dict[str, Any]] = []
    used_plain_ids = set()
    used_inv_ids = set()

    for itx in invoice_txs:
        if itx.id in used_inv_ids:
            continue
        inv_head = _extract_merchant_head(itx.description)
        inv_brand = canonicalize_merchant_brand(inv_head, custom_aliases=learned_aliases)

        best_match: Optional[Transaction] = None
        best_gap: float = 1e12

        for ptx in plain_txs:
            if ptx.id in used_plain_ids:
                continue
            pkey = _make_pair_key(itx.id, ptx.id)
            if pkey in dismissed:
                continue
            if abs(float(itx.amount) - float(ptx.amount)) > SUSPECTED_DUP_AMOUNT_TOLERANCE:
                continue
            gap_sec = compute_effective_time_gap_seconds(ptx.date, itx.date)
            if gap_sec > SUSPECTED_DUP_WINDOW_HOURS * 3600:
                continue

            ptx_head = _extract_merchant_head(ptx.description)
            ptx_brand = canonicalize_merchant_brand(ptx_head, custom_aliases=learned_aliases)
            if (
                not is_generic_tx_description(ptx_head)
                and ptx_brand in _CANONICAL_BRAND_SET
                and inv_brand in _CANONICAL_BRAND_SET
                and ptx_brand != inv_brand
            ):
                continue

            if gap_sec < best_gap:
                best_gap = gap_sec
                best_match = ptx

        if best_match is not None:
            used_inv_ids.add(itx.id)
            used_plain_ids.add(best_match.id)
            gap_mins = int(round(best_gap / 60.0))
            reason = f"金額相同（NT$ {int(round(itx.amount))}）且交易時間相距約 {gap_mins} 分鐘" if gap_mins < 120 else f"金額相同（NT$ {int(round(itx.amount))}）且於 48 小時內發生"
            keep_acc = acc_map.get(best_match.account_id)
            rem_acc = acc_map.get(itx.account_id)
            pairs.append({
                "pair_key": _make_pair_key(best_match.id, itx.id),
                "keep_tx": _build_dup_tx_snapshot(best_match, keep_acc.name if keep_acc else "未知帳戶"),
                "remove_tx": _build_dup_tx_snapshot(itx, rem_acc.name if rem_acc else "隨身錢包 (現金)"),
                "time_gap_minutes": gap_mins,
                "reason": reason,
            })

    return pairs


def merge_duplicate_transactions(
    db: Session,
    user_id: int,
    keep_tx_id: int,
    remove_tx_id: int,
    learn_alias: bool = True,
) -> Dict[str, Any]:
    """
    手動合併兩筆疑似重複消費：將發票號碼與品項明細轉移至保留交易、刪除重複交易並回補餘額，
    並可選學習兩者的店家名稱對照。
    """
    if keep_tx_id == remove_tx_id:
        raise ValueError("保留與刪除的交易 ID 不能相同")

    keep_tx = db.query(Transaction).filter(Transaction.id == keep_tx_id, Transaction.user_id == user_id).first()
    remove_tx = db.query(Transaction).filter(Transaction.id == remove_tx_id, Transaction.user_id == user_id).first()
    if not keep_tx or not remove_tx:
        raise ValueError("找不到指定的交易紀錄，或無操作權限")

    inv_num = remove_tx.invoice_number or keep_tx.invoice_number
    inv_items_json = remove_tx.invoice_items_json or keep_tx.invoice_items_json

    clean_remove_desc = (remove_tx.description or "").replace(CASH_BACKFILL_MARKER, "").strip()
    clean_keep_desc = (keep_tx.description or "").replace(CASH_BACKFILL_MARKER, "").strip()

    learned_pair = None
    if learn_alias:
        learned_pair = save_learned_merchant_alias(
            db,
            user_id=user_id,
            invoice_merchant=clean_remove_desc,
            tx_description=clean_keep_desc,
        )

    # 先決定合併後描述：若來源含有商品明細或更完整店名則優先採用，否則保留原本描述
    if "｜" in clean_remove_desc:
        merged_desc = clean_remove_desc
    elif clean_keep_desc and not is_generic_tx_description(clean_keep_desc):
        merged_desc = clean_keep_desc
    else:
        merged_desc = clean_remove_desc or clean_keep_desc

    merged_cat = keep_tx.category
    if (merged_cat or CATEGORY_DEFAULT) == CATEGORY_DEFAULT and remove_tx.category and remove_tx.category != CATEGORY_DEFAULT:
        merged_cat = remove_tx.category

    # 若保留交易原本沒有發票號碼、來源有，需先刪除來源再寫入，避免 UNIQUE 衝突
    remove_transaction(db, remove_tx.id, rollback_balance=True, user_id=user_id)
    db.flush()

    keep_tx.invoice_number = inv_num
    keep_tx.invoice_items_json = inv_items_json
    keep_tx.description = merged_desc[:240]
    keep_tx.category = merged_cat
    db.commit()

    return {
        "status": "success",
        "message": (
            f"已合併重複消費並記住店家對應（{learned_pair[0]} → {learned_pair[1]}）"
            if learned_pair
            else "已合併重複消費並回補帳戶餘額"
        ),
        "keep_tx_id": keep_tx.id,
        "removed_tx_id": remove_tx_id,
    }
