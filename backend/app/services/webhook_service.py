import json
import re
import secrets
import threading
from datetime import datetime, timedelta
from typing import Optional, Any, Tuple, List
from fastapi import HTTPException
from sqlalchemy.orm import Session

from ..core.time_utils import taipei_now, to_taipei_naive
from ..models import User, Account, Transaction, SystemSetting
from ..schemas import TransactionCreate
from .accounting_service import (
    get_setting,
    save_setting,
    get_default_debit_account,
    record_transaction,
    TX_TYPE_EXPENSE,
    TX_TYPE_INCOME,
    TX_TYPE_REFUND,
    CATEGORY_DEFAULT,
    CATEGORY_SALARY,
)
from .onboarding_service import (
    SETTING_PAYMENT_METHODS,
    match_payment_method_detail,
)
from .category_memory_service import lookup_learned_category

# ==============================================================================
# 領域常數定義 (Domain Constants)
# ==============================================================================
KNOWN_BANK_CARD_KEYWORDS = (
    "國泰世華", "台北富邦", "中國信託", "第一銀行", "中華郵政", "LINE Bank", "LINE Pay",
    "將來銀行", "遠東商銀", "上海商銀", "合作金庫", "彰化銀行", "臺灣企銀",
    "國泰", "中信", "台新", "玉山", "星展", "富邦", "渣打", "華南", "郵局",
    "永豐", "聯邦", "匯豐", "HSBC", "樂天", "凱基", "遠東", "新光", "兆豐",
    "CUBE", "GoGo", "eco", "DAWHO", "大戶", "吉鶴", "UBear", "COSTCO", "街口",
)

GENERIC_BANK_STOPWORDS = frozenset({
    "信用卡", "金融卡", "簽帳卡", "活存", "存款", "帳戶", "銀行", "card", "credit", "debit", "savings",
})
INCOME_KEYWORDS = ("入帳",)
REFUND_KEYWORDS = ("退款", "退刷", "刷退", "沖正", "取消交易", "退貨")
SALARY_INCOME_KEYWORDS = ("薪資", "薪水", "月薪", "發薪")
INCOME_DEFAULT_DESCRIPTION = "銀行入帳 / 收入"
WEBHOOK_TOKEN_SETTING_KEY = "WEBHOOK_TOKEN"


def contains_income_keyword(*texts: Optional[str]) -> bool:
    """純邏輯：檢查推播或消費內文是否包含「入帳」關鍵字。"""
    for txt in texts:
        if txt and any(kw in str(txt) for kw in INCOME_KEYWORDS):
            return True
    return False
# [相容保留 / 潛在 Dead Code] 舊版全站單一鎖（已升級為依 user_id 獨立鎖定，避免不同使用者互等）
_webhook_process_lock = threading.RLock()
_user_locks_registry_guard = threading.Lock()
_user_webhook_locks: dict[int, threading.RLock] = {}
_token_webhook_locks: dict[str, threading.RLock] = {}


def get_user_webhook_lock(user_id: int) -> threading.RLock:
    """依使用者 ID 取得獨立的可重入鎖，讓同一使用者的雙推播安全去重，且不同使用者併發記帳互不阻塞。"""
    uid = int(user_id)
    with _user_locks_registry_guard:
        lock = _user_webhook_locks.get(uid)
        if lock is None:
            lock = threading.RLock()
            _user_webhook_locks[uid] = lock
        return lock


def get_webhook_token_lock(token_key: Optional[str]) -> threading.RLock:
    """依請求金鑰取得獨立鎖（保障同一金鑰併發雙推播於查帳前即排隊，不同使用者金鑰互不卡鎖）。"""
    key = (token_key or "").strip() or "__default_primary__"
    with _user_locks_registry_guard:
        lock = _token_webhook_locks.get(key)
        if lock is None:
            lock = threading.RLock()
            _token_webhook_locks[key] = lock
        return lock

# 智能自動分類關鍵字規則表 (依先後優先順序比對)
MERCHANT_CATEGORY_RULES: List[Tuple[str, List[str]]] = [
    (
        "飲食",
        [
            "7-11", "7-eleven", "全家", "familymart", "family", "萊爾富", "ok超商",
            "麥當勞", "mcdonald", "肯德基", "kfc", "摩斯", "mos burger",
            "星巴克", "starbucks", "路易莎", "louisa", "cama",
            "foodpanda", "uber eats", "ubereats", "熊貓",
            "餐廳", "食堂", "咖啡", "茶", "麵", "飯", "便當", "飲料",
            "手搖", "點心", "壽司", "火鍋", "牛排", "早午餐", "早餐", "宵夜",
            "清心", "麻古", "迷客夏", "五十嵐", "50嵐", "可不可", "得正",
            "dejeng", "oolong", "tea", "coffee", "cafe",
            "爭鮮", "藏壽司", "壽司郎", "瓦城", "王品", "石二鍋", "陶板屋",
            "subway", "漢堡王", "burger king", "麵包", "烘焙", "拉麵", "烘培",
            "甜點", "蛋糕", "披薩", "pizza", "炸雞", "定食", "居酒屋", "小吃"
        ]
    ),
    (
        "交通",
        [
            "高鐵", "台鐵", "捷運", "悠遊卡", "一卡通", "icash",
            "uber", "yoxi", "line go", "計程車", "taxi",
            "中油", "台亞", "全國加油", "加油站", "加油", "停車", "嘟嘟房",
            "udrive", "irent", "goshare", "wemo", "停車大聲公",
            "車麻吉", "autopass", "etags", "國道", "機票", "航空", "長榮航空", "中華航空", "星宇"
        ]
    ),
    (
        "日常採買",
        [
            "全聯", "家樂福", "好市多", "costco", "大潤發", "愛買",
            "屈臣氏", "康是美", "寶雅", "poya", "蝦皮", "shopee",
            "momo", "pchome", "特力屋", "ikea", "無印良品", "muji",
            "uniqlo", "net", "gu", "zara", "超市", "市集", "文具",
            "生活百貨", "光南", "寶家", "大創", "daiso", "便利購", "松本清",
            "微風", "breeze", "新光三越", "sogo", "遠百", "遠東百貨", "誠品"
        ]
    ),
    (
        "娛樂休閒",
        [
            "威秀", "國賓", "秀泰", "電影", "cinema", "netflix",
            "spotify", "youtube", "disney", "apple.com/bill", "itunes",
            "app store", "google play", "steam", "playstation", "nintendo",
            "klook", "kkday", "飯店", "民宿", "旅館", "hotel", "ktv",
            "錢櫃", "好樂迪", "健身", "world gym", "健身工廠", "展覽", "門票"
        ]
    ),
    (
        "保險醫療",
        [
            "診所", "醫院", "藥局", "健保", "齒科", "牙醫", "眼科", "耳鼻喉",
            "皮膚科", "保險", "國泰人壽", "富邦人壽", "南山人壽", "掛號"
        ]
    )
]


# ==============================================================================
# 純商業邏輯與資料運算輔助函式 (Pure Business Logic)
# ==============================================================================
def parse_webhook_amount(amount_raw: Any) -> float:
    """
    純邏輯：解析輸入金額，支援 int, float 或帶幣別符號/千分位的字串 (如 'NT$ 1,200', '$50', '85.5')。
    若無效或金額小於等於 0，拋出 ValueError。
    """
    if amount_raw is None:
        raise ValueError("金額不可為空")

    if isinstance(amount_raw, (int, float)):
        val = float(amount_raw)
        if val <= 0:
            raise ValueError("金額必須大於 0")
        return round(abs(val), 2)

    # 字串前處理
    s = str(amount_raw).strip()
    # 移除常見貨幣符號、字樣與逗號
    s = s.replace(",", "").replace("$", "").replace("NT$", "").replace("NT", "").replace("TWD", "").replace("元", "").strip()

    # 正則提取數值
    match = re.search(r"[-+]?\d+(?:\.\d+)?", s)
    if not match:
        raise ValueError(f"無法解析金額格式: '{amount_raw}'")

    val = float(match.group(0))
    if val <= 0:
        raise ValueError("金額必須大於 0")
    return round(abs(val), 2)


def auto_categorize_merchant(merchant: Optional[str]) -> str:
    """
    純邏輯：根據商家名稱進行關鍵字比對，智能分類。
    若無相符或無商家名稱，回傳預設分類 CATEGORY_DEFAULT ('其他')。
    """
    if not merchant or not isinstance(merchant, str):
        return CATEGORY_DEFAULT

    m_lower = merchant.lower().strip()
    for cat, keywords in MERCHANT_CATEGORY_RULES:
        for kw in keywords:
            if kw.lower() in m_lower:
                return cat

    return CATEGORY_DEFAULT


def parse_webhook_datetime(date_raw: Any) -> datetime:
    """
    純邏輯：解析交易時間字串並統一正規化為台灣時間 (Asia/Taipei, UTC+8) naive datetime。
    - 帶時區字串（如 ...Z 或 +00:00 / +08:00）：精準換算為台灣時間
    - 無時區字串（如 iOS 捷徑本地時間）：視為台灣時間原樣保留
    - 未提供或解析失敗：回傳目前台灣時間 taipei_now()
    """
    if not date_raw:
        return taipei_now()

    if isinstance(date_raw, datetime):
        return to_taipei_naive(date_raw)

    date_str = str(date_raw).strip()
    if not date_str:
        return taipei_now()

    # 若明確帶有時區資訊 (Z 或 ±HH:MM)，優先依標準 ISO 時區換算成台灣時間
    if date_str.endswith("Z") or re.search(r"[+-]\d{2}:\d{2}$", date_str):
        try:
            iso_candidate = f"{date_str[:-1]}+00:00" if date_str.endswith("Z") else date_str
            parsed_aware = datetime.fromisoformat(iso_candidate)
            return to_taipei_naive(parsed_aware)
        except ValueError:
            pass

    formats = [
        "%Y-%m-%dT%H:%M:%S",
        "%Y-%m-%dT%H:%M:%S.%f",
        "%Y-%m-%d %H:%M:%S",
        "%Y/%m/%d %H:%M:%S",
        "%Y-%m-%d",
        "%Y/%m/%d",
    ]
    cleaned = re.sub(r"[+-]\d{2}:\d{2}$", "", date_str).rstrip("Z")

    for fmt in formats:
        try:
            return datetime.strptime(cleaned, fmt)
        except ValueError:
            continue

    return taipei_now()


def parse_notification_text(text: str, app: Optional[str] = None, title: Optional[str] = None) -> dict:
    """
    純商業邏輯：從推播通知原始文字 (App 通知 / 簡訊) 提取金額、店家、卡片與備註。
    支援 LINE Pay、台灣各大銀行推播 (國泰、中信、台新、玉山、星展、富邦、渣打、華南等) 及 Apple Pay / Google 錢包。
    """
    if not text and not title:
        return {"amount": None, "merchant": None, "card_name": None}

    raw_text = str(text or "").replace('\xa0', ' ').strip()
    raw_title = str(title or "").replace('\xa0', ' ').strip()
    raw_app = str(app or "").replace('\xa0', ' ').strip()
    combined = f"{raw_app} {raw_title} {raw_text}".strip()

    # 1. 提取金額
    amount = None
    # 模式 A: 貨幣符號或字樣 + 數字 (例如: NT$ 85, 新台幣 120, $150, TWD 300)
    m_amt = re.search(r'(?:NT\$|NTD|TWD|HKD|USD|\$|新台幣)\s*([0-9,]+(?:\.[0-9]+)?)', combined, re.IGNORECASE)
    if not m_amt:
        # 模式 B: 數字 + 元/TWD (例如: 85元, 150 元)
        m_amt = re.search(r'([0-9,]+(?:\.[0-9]+)?)\s*(?:元|TWD|NTD)', combined, re.IGNORECASE)
    if not m_amt:
        # 模式 C: 消費/扣款/付款/刷卡/金額/入帳 後方跟隨之金額數值
        m_amt = re.search(r'(?:消費|扣款|付款|刷卡|金額|交易|入帳|存入|匯入|轉入)[^\d\r\n]{0,8}([0-9,]+(?:\.[0-9]+)?)', combined)

    if m_amt:
        raw_val = m_amt.group(1).replace(",", "").strip()
        try:
            val = float(raw_val)
            if val > 0:
                amount = val
        except ValueError:
            pass

    # 2. 提取商家名稱
    merchant = None
    # 先清除日期時間 (例如 10/29 02:00, 2026/10/29, 10月30日, 20:12) 以免誤觸「於 10/29 在 XX 消費」
    cleaned_for_mer = re.sub(r'(?:於|在)?\s*\d{1,4}[/\-]\d{1,2}(?:[/\-]\d{1,2})?', '', raw_text)
    cleaned_for_mer = re.sub(r'(?:於|在)?\s*\d{1,2}月\d{1,2}日?', '', cleaned_for_mer)
    cleaned_for_mer = re.sub(r'(?:於|在)?\s*\d{1,2}:\d{2}(?::\d{2})?', '', cleaned_for_mer)

    # 模式 A: 商店名稱/特店/店家/特店名稱/特約商店/商店: [店家] (優先匹配完整前綴)
    m_mer = re.search(r'(?:商店名稱|特約商店|特店名稱|店家名稱|商店|特店|店家)[：:\s]+([^\r\n,，。!！]+)', raw_text)
    if not m_mer:
        # 模式 B: 在/於 [店家] 消費/扣款/付款/刷卡/交易 (支援含空白之店家如 BREEZE CENTER, Uber Eats)
        m_mer = re.search(r'(?:在|於)\s*([^\r\n,，。!！]{2,30}?)\s*(?:消費|扣款|付款|刷卡|成功|交易)', cleaned_for_mer)

    if m_mer:
        merchant = m_mer.group(1).strip()
        # 清除常見支付前綴 (例如 LINEPAY*簡單早餐 -> 簡單早餐)
        merchant = re.sub(r'^(?:LINEPAY\*|LINEPAY_)', '', merchant)

    # 模式 C: 比對常見知名連鎖商家清單
    if not merchant:
        lower_text = combined.lower()
        for cat, keywords in MERCHANT_CATEGORY_RULES:
            for kw in keywords:
                if len(kw) >= 2 and kw.lower() in lower_text:
                    merchant = kw
                    break
            if merchant:
                break

    # 3. 提取卡片或帳戶名稱
    card_name = None
    m_digits = re.search(r'(?:末四碼|卡號(?:末四碼)?|後四碼|尾號|卡片|\*{2,4}|•{2,4})[\s：:()*#\-]*(\d{4})', combined)
    if m_digits:
        card_name = m_digits.group(1)

    for b in KNOWN_BANK_CARD_KEYWORDS:
        if b.lower() in combined.lower():
            if not card_name:
                card_name = b
            else:
                card_name = f"{b} {card_name}"
            break

    if not card_name and raw_app:
        card_name = raw_app.strip()

    # 4. 判斷是否為入帳(收入)或退款/退刷通知
    is_income = contains_income_keyword(combined)
    is_refund = (not is_income) and any(kw in combined for kw in REFUND_KEYWORDS)

    return {
        "amount": amount,
        "merchant": merchant,
        "card_name": card_name,
        "is_income": is_income,
        "is_refund": is_refund,
    }


# ==============================================================================
# 資料存取與領域服務函式 (Data Access & Service Layer)
# ==============================================================================
def get_or_create_webhook_token(db: Session, user_id: int) -> str:
    """取得特定使用者的 Webhook Token，若不存在則自動安全生成並寫入資料庫"""
    token = get_setting(db, WEBHOOK_TOKEN_SETTING_KEY, default="", user_id=user_id)
    if token and token.strip():
        return token.strip()

    new_token = secrets.token_urlsafe(32)
    save_setting(db, WEBHOOK_TOKEN_SETTING_KEY, new_token, user_id=user_id)
    db.commit()
    return new_token


def regenerate_webhook_token(db: Session, user_id: int) -> str:
    """重新生成特定使用者的 Webhook Token (金鑰外洩或需重設時使用)"""
    new_token = secrets.token_urlsafe(32)
    save_setting(db, WEBHOOK_TOKEN_SETTING_KEY, new_token, user_id=user_id)
    db.commit()
    return new_token


def find_user_by_webhook_token(db: Session, token: Optional[str]) -> Optional[User]:
    """根據 Webhook Token 尋找對應之 User 實體"""
    if not token or not isinstance(token, str):
        return None

    tok = token.strip()
    if not tok:
        return None

    # 查詢 SystemSetting 中值相符之紀錄
    setting = db.query(SystemSetting).filter(SystemSetting.value == tok).first()
    if not setting:
        return None

    # 確保該 setting key 確實為 WEBHOOK_TOKEN
    is_valid_key = (
        setting.key == WEBHOOK_TOKEN_SETTING_KEY
        or setting.key.endswith(f":{WEBHOOK_TOKEN_SETTING_KEY}")
    )
    if not is_valid_key:
        return None

    return db.query(User).filter(User.id == setting.user_id).first()


def match_account_from_content(
    user_accounts: List[Account],
    card_name: Optional[str] = None,
    app_name: Optional[str] = None,
    raw_text: Optional[str] = None,
    prefer_credit: bool = True,
) -> Optional[Account]:
    """
    純邏輯：依捷徑傳入之卡片名稱、App 名稱與推播內文（含銀行名、卡別如 CUBE/GoGo、卡號後四碼）
    從使用者的帳戶清單中精準配對最適合的信用卡／帳戶。
    """
    combined = " ".join(
        str(s).strip().lower()
        for s in (card_name, app_name, raw_text)
        if s and str(s).strip()
    )
    target_card = (card_name or "").strip().lower()
    if not combined:
        return None

    digits_in_content = set(re.findall(r"(?<!\d)\d{4}(?!\d)", f"{target_card} {raw_text or ''}"))
    best_acc: Optional[Account] = None
    best_score = 0

    for acc in user_accounts:
        acc_lower = (acc.name or "").strip().lower()
        if not acc_lower:
            continue

        score = 0
        # 1. 完全名稱吻合
        if target_card and acc_lower == target_card:
            score += 500

        # 2. 卡號後四碼精準命中
        acc_num = (acc.account_number or "").strip()
        if acc_num:
            acc_digits = re.findall(r"\d{4}", acc_num)
            if any(d in digits_in_content for d in acc_digits):
                score += 400

        # 3. 帳戶名稱與傳入 card_name 雙向包含
        if target_card and (target_card in acc_lower or acc_lower in target_card):
            score += 220 + len(acc_lower)
        elif acc_lower in combined:
            score += 200 + len(acc_lower)

        # 4. 知名銀行/卡片品牌關鍵字交集（例如同時含「國泰」/「cube」/「星展」/「永續」）
        matched_keywords = 0
        for kw in KNOWN_BANK_CARD_KEYWORDS:
            kw_low = kw.lower()
            if kw_low in acc_lower and kw_low in combined:
                matched_keywords += 1
                score += 120 + len(kw_low)

        # 5. 帳戶名稱切分單詞多詞交集（排除「信用卡/銀行」等通用詞，如「國泰 CUBE」）
        acc_tokens = [
            t for t in re.split(r"[\s\-_/()（）]+", acc_lower)
            if len(t) >= 2 and t not in GENERIC_BANK_STOPWORDS
        ]
        for tok in acc_tokens:
            if tok in combined:
                score += 80

        if target_card:
            card_words = [
                w for w in target_card.split()
                if len(w) >= 2 and w not in GENERIC_BANK_STOPWORDS
            ]
            if len(card_words) > 1 and all(w in acc_lower for w in card_words):
                score += 150

        # 同分/同銀行時依交易屬性加權（一般刷卡優先 CREDIT 信用卡；入帳收入強烈優先活存/現金而非信用卡）
        acc_type = (acc.account_type or "").upper()
        if score > 0:
            if prefer_credit and acc_type == "CREDIT":
                score += 30
            elif not prefer_credit and acc_type != "CREDIT":
                score += 150

        if score > best_score:
            best_score = score
            best_acc = acc

    return best_acc


def resolve_target_account(
    db: Session,
    user_id: int,
    card_name: Optional[str] = None,
    app_name: Optional[str] = None,
    raw_text: Optional[str] = None,
    prefer_credit: bool = True,
) -> Account:
    """
    匹配扣款帳戶邏輯：
    1. 若使用者設定的支付方式規則命中「特定銀行／卡片／卡號」（非泛用 Apple Pay / 刷卡），優先使用該專屬規則帳戶。
    2. 若推播內文或卡名明確帶有特定銀行、卡別（如 CUBE/GoGo/eco）或卡號末四碼，即使錢包為 Apple Pay / 實體刷卡，仍優先配對該張信用卡帳戶。
    3. 否則才套用命中之泛用支付方式預設帳戶（如一般 Apple Pay / LINE Pay / 實體刷卡設定之預設卡）。
    4. 最後依序回退至預設信用卡扣款帳戶、第一張 CREDIT 信用卡或第一筆帳戶。
    """
    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()

    if not user_accounts:
        new_acc = Account(
            user_id=user_id,
            name="Apple Pay 錢包",
            account_type="CREDIT",
            balance=0.0,
            currency="TWD",
            is_dbs_default_debit=False
        )
        db.add(new_acc)
        db.commit()
        db.refresh(new_acc)
        return new_acc

    # 1. 檢查使用者自訂的「支付方式 ↔ 扣款帳戶映射表」
    generic_mapped_acc: Optional[Account] = None
    saved_mappings_json = get_setting(db, SETTING_PAYMENT_METHODS, "", user_id=user_id)
    if saved_mappings_json:
        try:
            mappings = json.loads(saved_mappings_json)
            if isinstance(mappings, list) and mappings:
                match_detail = match_payment_method_detail(
                    mappings=mappings,
                    card_or_method_name=card_name,
                    app_name=app_name,
                    raw_text=raw_text,
                )
                if match_detail is not None:
                    mapped_acc = next((a for a in user_accounts if a.id == int(match_detail["account_id"])), None)
                    if mapped_acc:
                        if not match_detail.get("is_generic_wallet"):
                            return mapped_acc
                        generic_mapped_acc = mapped_acc
        except Exception:
            pass

    # 2. 針對推播內文與卡號末四碼智慧分辨特定銀行／信用卡（解決 Apple Pay / 實體刷卡擁有多張卡時）
    content_matched_acc = match_account_from_content(
        user_accounts=user_accounts,
        card_name=card_name,
        app_name=app_name,
        raw_text=raw_text,
        prefer_credit=prefer_credit,
    )
    if content_matched_acc is not None:
        return content_matched_acc

    # 3. 退回泛用錢包規則（如 LINE Pay / Apple Pay / 實體刷卡未附帶具體卡別時的預設卡）
    if generic_mapped_acc is not None:
        return generic_mapped_acc

    # 4. 回退：使用者預設扣款帳戶
    default_acc = get_default_debit_account(db, user_id=user_id)
    if default_acc:
        return default_acc

    # 5. 回退：第一筆 CREDIT 信用卡帳戶
    credit_acc = next((a for a in user_accounts if a.account_type == "CREDIT"), None)
    if credit_acc:
        return credit_acc

    # 6. 回退：使用者第一筆帳戶
    return user_accounts[0]


def normalize_apple_pay_payload(payload: dict, db: Session, user_id: int) -> dict:
    """
    容錯前處理：
    1. 支援推播通知原始文字解析 (text / body / message)，自動提取金額、店家與卡片。
    2. 若使用者在 iOS 捷徑中誤將變數選在「左邊 (Key)」，導致鍵值倒置，自動偵測並還原。
    """
    cleaned = {k: v for k, v in payload.items() if v is not None}

    # 1. 支援推播通知原始文字解析 (例如 iOS 通知自動化傳入的 text / body / title)
    raw_text = str(cleaned.get("text") or cleaned.get("body") or cleaned.get("message") or "").strip()
    raw_title = str(cleaned.get("title") or "").strip()
    if raw_text or raw_title:
        parsed = parse_notification_text(
            raw_text,
            app=cleaned.get("app"),
            title=raw_title
        )
        if (cleaned.get("amount") is None or str(cleaned.get("amount")).strip() == "") and parsed.get("amount"):
            cleaned["amount"] = parsed["amount"]
        if not cleaned.get("merchant") and parsed.get("merchant"):
            cleaned["merchant"] = parsed["merchant"]
        if not cleaned.get("card_name") and parsed.get("card_name"):
            cleaned["card_name"] = parsed["card_name"]
        if parsed.get("is_income"):
            cleaned["is_income"] = True
        if parsed.get("is_refund"):
            cleaned["is_refund"] = True

    if cleaned.get("amount") is not None and str(cleaned.get("amount")).strip() != "":
        return cleaned

    # 2. 鍵值倒置容錯 (Key 為金額或商家名稱)
    STANDARD_KEYS = {"amount", "merchant", "card_name", "category", "note", "date", "token", "text", "app", "title", "body"}
    numeric_keys = []
    other_keys = []
    for k in payload.keys():
        if k in STANDARD_KEYS:
            continue
        try:
            val = parse_webhook_amount(k)
            numeric_keys.append((k, val))
        except (ValueError, TypeError):
            other_keys.append(k)

    if numeric_keys:
        cleaned["amount"] = numeric_keys[0][1]
        user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
        account_names = [(a.name or "").lower() for a in user_accounts]

        for k in other_keys:
            if not k or not isinstance(k, str) or k in STANDARD_KEYS:
                continue
            k_strip = k.strip()
            if k_strip in ("文字", "0", "未命名", "null", "undefined"):
                continue
            k_lower = k_strip.lower()
            if any(k_lower in acc_name or acc_name in k_lower for acc_name in account_names if acc_name):
                cleaned["card_name"] = k_strip
            else:
                if not cleaned.get("merchant"):
                    cleaned["merchant"] = k_strip
                else:
                    cleaned["merchant"] += f" {k_strip}"

    return cleaned


def process_apple_pay_transaction(db: Session, user_id: int, payload: dict) -> Transaction:
    """
    核心記帳流程：
    解析 Webhook Payload、驗證數值、智能匹配帳戶與分類，呼叫 record_transaction 建立交易並更新餘額。
    使用依 user_id 分流的可重入鎖確保同一使用者的雙重推播 (如 LINE Pay + 信用卡) 併發寫入去重，且不同使用者互不卡鎖。
    """
    with get_user_webhook_lock(user_id):
        db.expire_all()

        # 0. 容錯正規化 (支援推播文字解析與 iOS 捷徑鍵值倒置自動校正)
        payload = normalize_apple_pay_payload(payload, db, user_id)

        # 1. 金額解析
        raw_amount = payload.get("amount")
        try:
            amount = parse_webhook_amount(raw_amount)
        except ValueError as e:
            raise HTTPException(status_code=400, detail=str(e))

        # 1.5. 判斷交易類型（只要內文含「入帳」即歸類為 INCOME 收入）
        raw_text_candidate = payload.get("text") or payload.get("body") or payload.get("raw_text")
        is_income = (
            payload.get("tx_type") == TX_TYPE_INCOME
            or payload.get("is_income") is True
            or contains_income_keyword(
                payload.get("text"),
                payload.get("body"),
                payload.get("message"),
                payload.get("raw_text"),
                payload.get("title"),
                payload.get("merchant"),
                payload.get("note"),
                payload.get("notes"),
            )
        )

        # 2. 帳戶匹配 (支援 card_name / payment_method 與使用者自訂支付方式映射表)
        card_name = (
            payload.get("payment_method")
            or payload.get("card_name")
            or payload.get("card")
            or payload.get("account_name")
        )
        target_acc = resolve_target_account(
            db,
            user_id=user_id,
            card_name=card_name,
            app_name=payload.get("app"),
            raw_text=raw_text_candidate,
            prefer_credit=not is_income,
        )

        # 3. 商家與備註處理 (過濾 iOS 隱形字元如 \u2069 Directional Isolate)
        merchant = re.sub(r'[\u200e\u200f\u202a-\u202e\u2066-\u2069]', '', str(payload.get("merchant") or payload.get("title") or "")).strip()
        note = re.sub(r'[\u200e\u200f\u202a-\u202e\u2066-\u2069]', '', str(payload.get("note") or payload.get("notes") or "")).strip()

        if merchant and note:
            description = f"{merchant} - {note}"
        elif merchant:
            description = merchant
        elif note:
            description = note
        else:
            description = INCOME_DEFAULT_DESCRIPTION if is_income else "Apple Pay 快速交易"

        # 4. 分類智能推導（優先套用使用者曾經手動修正記憶的分類，再使用內建關鍵字分類）
        provided_category = str(payload.get("category") or "").strip()
        if provided_category and provided_category != CATEGORY_DEFAULT:
            category = provided_category
        else:
            learned_category = lookup_learned_category(
                db,
                user_id=user_id,
                description=description,
                merchant=merchant,
            )
            if learned_category:
                category = learned_category
            elif is_income and any(kw in f"{description} {merchant}".strip() for kw in SALARY_INCOME_KEYWORDS):
                category = CATEGORY_SALARY
            else:
                category = auto_categorize_merchant(merchant or description)

        # 4.5. 決定最終交易類型 (INCOME 收入優先於 REFUND/EXPENSE)
        is_refund = (
            not is_income
            and (
                payload.get("tx_type") == TX_TYPE_REFUND
                or payload.get("is_refund") is True
            )
        )
        if is_income:
            final_tx_type = TX_TYPE_INCOME
        elif is_refund:
            final_tx_type = TX_TYPE_REFUND
        else:
            final_tx_type = TX_TYPE_EXPENSE

        if is_refund and not description.startswith("[退款]"):
            description = f"[退款] {description}"

        # 5. 時間處理
        tx_date = parse_webhook_datetime(payload.get("date"))

        # 5.5. 雙重通知智慧去重/合併 (Twin Notifications Auto-Merge within 120s)
        # 例如：同一筆消費同時觸發 LINE Pay 付款通知 與 銀行信用卡刷卡通知 (如 LINE Pay 艇長有限公司 vs 星展 Card+ CaptainLimited)
        time_window = timedelta(seconds=120)
        recent_duplicate = (
            db.query(Transaction)
            .filter(
                Transaction.user_id == user_id,
                Transaction.amount == amount,
                Transaction.tx_type == final_tx_type,
                Transaction.date >= tx_date - time_window,
                Transaction.date <= tx_date + time_window,
            )
            .order_by(Transaction.id.desc())
            .first()
        )
        if recent_duplicate:
            updated = False
            # 若新通知帶有更具體的商家名稱（非 LINE Pay 且比舊名稱更清楚，例如中文「艇長有限公司」優於銀行英文「CaptainLimited」），更新原紀錄描述與分類
            if merchant and merchant != "LINE Pay":
                is_better_description = (
                    recent_duplicate.description == "LINE Pay"
                    or (not re.search(r'[\u4e00-\u9fff]', recent_duplicate.description) and re.search(r'[\u4e00-\u9fff]', merchant))
                )
                if is_better_description:
                    recent_duplicate.description = merchant
                    upgraded_learned = (
                        None
                        if (provided_category and provided_category != CATEGORY_DEFAULT)
                        else lookup_learned_category(db, user_id=user_id, description=merchant, merchant=merchant)
                    )
                    recent_duplicate.category = upgraded_learned or category
                    updated = True

            # 若新通知匹配到了更具體的專屬卡片/銀行帳戶（例如新通知來自 星展Card+，而舊紀錄只是預設錢包/現金），升級扣款帳戶並重算餘額
            if target_acc and target_acc.id != recent_duplicate.account_id:
                old_acc = db.query(Account).filter(Account.id == recent_duplicate.account_id).first()
                if old_acc and (old_acc.account_type == "CASH" or old_acc.is_dbs_default_debit):
                    if recent_duplicate.affects_balance:
                        if recent_duplicate.tx_type == TX_TYPE_EXPENSE:
                            old_acc.balance += recent_duplicate.amount
                            target_acc.balance -= recent_duplicate.amount
                        elif recent_duplicate.tx_type in (TX_TYPE_REFUND, TX_TYPE_INCOME):
                            old_acc.balance -= recent_duplicate.amount
                            target_acc.balance += recent_duplicate.amount
                    recent_duplicate.account_id = target_acc.id
                    updated = True

            if updated:
                db.commit()
                db.refresh(recent_duplicate)

            return recent_duplicate

        # 6. 寫入交易紀錄
        tx_in = TransactionCreate(
            account_id=target_acc.id,
            amount=amount,
            tx_type=final_tx_type,
            category=category,
            description=description,
            date=tx_date,
            affects_balance=True
        )

        return record_transaction(db, tx_in, user_id=user_id)
