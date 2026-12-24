import math
import time
import re
import sys
import threading
if sys.platform.startswith('win'):
    try:
        sys.stdout.reconfigure(encoding='utf-8', errors='replace')
        sys.stderr.reconfigure(encoding='utf-8', errors='replace')
    except Exception:
        pass

import yfinance as yf
from typing import Dict, Any, Optional, List
from sqlalchemy.orm import Session
from datetime import datetime
from ..core.time_utils import taipei_now
from ..models import StockHolding
from ..schemas import (
    StockHoldingResponse,
    StockPortfolioSummary,
    ParsedStockHoldingItem,
    StockScreenshotApplyItem,
    StockScreenshotApplyResponse,
)

STOCK_ACTION_CREATE = "CREATE"
STOCK_ACTION_UPDATE = "UPDATE"
DEFAULT_STOCK_CURRENCY = "TWD"

# 常見熱門標的中文名映射 (可免去頻繁請求 info API)
POPULAR_NAMES = {
    "2330.TW": "台積電",
    "2330.TWO": "台積電",
    "2317.TW": "鴻海",
    "2454.TW": "聯發科",
    "0050.TW": "元大台灣50",
    "0056.TW": "元大高股息",
    "00878.TW": "國泰永續高股息",
    "00919.TW": "群益台灣精選高息",
    "00929.TW": "復華台灣科技優息",
    "00981A.TW": "主動統一台股增長",
    "00981A.TWO": "主動統一台股增長",
    "2881.TW": "富邦金",
    "2882.TW": "國泰金",
    "2891.TW": "中信金",
    "NVDA": "NVIDIA (輝達)",
    "AAPL": "Apple (蘋果)",
    "TSLA": "Tesla (特斯拉)",
    "MSFT": "Microsoft (微軟)",
    "GOOGL": "Alphabet (Google)",
    "AMZN": "Amazon (亞馬遜)",
    "VOO": "Vanguard S&P 500 ETF",
    "QQQ": "Invesco QQQ Trust",
    "VT": "Vanguard 全球股票 ETF",
}

SUPPORTED_CURRENCIES = [
    {"code": "TWD", "name": "新台幣", "symbol": "NT$", "flag": "🇹🇼"},
    {"code": "JPY", "name": "日圓", "symbol": "¥", "flag": "🇯🇵"},
    {"code": "USD", "name": "美元", "symbol": "$", "flag": "🇺🇸"},
    {"code": "EUR", "name": "歐元", "symbol": "€", "flag": "🇪🇺"},
    {"code": "KRW", "name": "韓元", "symbol": "₩", "flag": "🇰🇷"},
    {"code": "CNY", "name": "人民幣", "symbol": "¥", "flag": "🇨🇳"},
    {"code": "HKD", "name": "港幣", "symbol": "HK$", "flag": "🇭🇰"},
    {"code": "GBP", "name": "英鎊", "symbol": "£", "flag": "🇬🇧"},
    {"code": "THB", "name": "泰銖", "symbol": "฿", "flag": "🇹🇭"},
    {"code": "SGD", "name": "新加坡幣", "symbol": "S$", "flag": "🇸🇬"},
    {"code": "AUD", "name": "澳幣", "symbol": "A$", "flag": "🇦🇺"},
    {"code": "CAD", "name": "加拿大幣", "symbol": "C$", "flag": "🇨🇦"},
    {"code": "VND", "name": "越南盾", "symbol": "₫", "flag": "🇻🇳"},
    {"code": "MYR", "name": "馬來西亞令吉", "symbol": "RM", "flag": "🇲🇾"},
    {"code": "PHP", "name": "菲律賓披索", "symbol": "₱", "flag": "🇵🇭"},
]

DEFAULT_FALLBACK_RATES = {
    "TWD": 1.0,
    "USD": 32.5,
    "JPY": 0.205,
    "EUR": 35.5,
    "CNY": 4.5,
    "RMB": 4.5,
    "HKD": 4.15,
    "GBP": 42.5,
    "KRW": 0.0235,
    "AUD": 21.2,
    "CAD": 23.5,
    "SGD": 24.3,
    "THB": 0.98,
    "VND": 0.0013,
    "MYR": 7.35,
    "PHP": 0.56,
}

_CACHE_LOCK = threading.RLock()
_RATE_CACHE = {}
_QUOTE_CACHE: Dict[str, tuple] = {}
RATE_CACHE_TTL = 900  # 15 分鐘匯率快取保護，兼顧即時性與請求效能
QUOTE_CACHE_TTL = 180  # 3 分鐘全站共用個股報價快取，避免多人重複打 Yahoo Finance 觸發限流


def clear_stock_caches() -> None:
    """清空匯率與個股報價記憶體快取（供強制刷新或單元測試隔離使用）。"""
    with _CACHE_LOCK:
        _RATE_CACHE.clear()
        _QUOTE_CACHE.clear()


def get_currency_rate_to_twd(currency: str, force_refresh: bool = False) -> float:
    """取得任意主要外幣兌新台幣的即時匯率 (支援 USD, JPY, EUR, CNY 等)"""
    if not currency:
        return 1.0
    curr = currency.strip().upper()
    if curr in ("TWD", "NTD", "NT$", "NT"):
        return 1.0

    now = time.time()
    if not force_refresh:
        with _CACHE_LOCK:
            if curr in _RATE_CACHE:
                rate, ts = _RATE_CACHE[curr]
                if now - ts < RATE_CACHE_TTL:
                    return rate

    ticker_sym = f"{curr}TWD=X"
    try:
        rate = _fetch_ticker_last_price(ticker_sym)
        if rate is not None:
            precision = 4 if curr in ("JPY", "KRW", "VND") else 2
            final_rate = round(rate, precision)
            with _CACHE_LOCK:
                _RATE_CACHE[curr] = (final_rate, now)
            return final_rate
    except Exception as e:
        print(f"[StockService] 取得 {ticker_sym} 匯率失敗: {e}")

    fallback = DEFAULT_FALLBACK_RATES.get(curr, 1.0)
    with _CACHE_LOCK:
        _RATE_CACHE[curr] = (fallback, now)
    return fallback

def get_all_supported_currencies_with_rates():
    """回傳所有支援的幣別清單與即時匯率"""
    results = []
    for c in SUPPORTED_CURRENCIES:
        code = c["code"]
        rate = 1.0 if code == "TWD" else get_currency_rate_to_twd(code)
        results.append({
            **c,
            "rate_to_twd": rate
        })
    return results

def get_usd_to_twd_rate() -> float:
    """取得即時美金兌台幣匯率"""
    return get_currency_rate_to_twd("USD")

def resolve_symbol(raw_symbol: str) -> str:
    """自動規範化股票代號，台股 (含純數字代號、特別股與主動式 ETF 如 00981A) 自動補上 .TW 或 .TWO，美股轉大寫"""
    sym = raw_symbol.strip().upper()
    if "." in sym:
        return sym
    
    # 台股特徵判斷：4~6 碼純數字 (如 2330, 0050)，或 4~5 碼數字加上 1~2 碼英文字母後綴 (如 00981A, 2882A, 00632R)
    if re.match(r"^\d{4,6}[A-Z]{0,2}$", sym):
        return f"{sym}.TW"
    
    return sym

def _to_valid_positive_float(value: Any) -> Optional[float]:
    """驗證報價或匯率是否為有限且大於 0 的有效數值（排除 None、NaN、inf、<=0）。"""
    if value is None:
        return None
    try:
        num = float(value)
    except (TypeError, ValueError):
        return None
    return num if math.isfinite(num) and num > 0 else None


def _fetch_ticker_last_price(symbol: str) -> Optional[float]:
    """
    優先透過 fast_info 取得最新報價；若遇到 NaN、0 或休市無資料，
    自動退回 5 日歷史收盤價避免抓價失敗。
    """
    ticker = yf.Ticker(symbol)
    fast_info = getattr(ticker, "fast_info", None)
    if fast_info:
        for key in ("lastPrice", "regularMarketPrice", "previousClose"):
            candidate = _to_valid_positive_float(fast_info.get(key))
            if candidate is not None:
                return candidate

    hist = ticker.history(period="5d")
    if hist is not None and not hist.empty and "Close" in hist:
        closes = hist["Close"].dropna()
        if not closes.empty:
            return _to_valid_positive_float(closes.iloc[-1])

    return None


def fetch_single_quote(raw_symbol: str, force_refresh: bool = False) -> Dict[str, Any]:
    """
    抓取單一股票的即時市價、幣別與名稱（內建 3 分鐘跨使用者共享快取以防 Yahoo Finance 限流）。
    """
    target_symbol = resolve_symbol(raw_symbol)
    now = time.time()
    if not force_refresh:
        with _CACHE_LOCK:
            cached = _QUOTE_CACHE.get(target_symbol)
            if cached and (now - cached[1] < QUOTE_CACHE_TTL):
                return dict(cached[0])

    price = 0.0
    name = POPULAR_NAMES.get(target_symbol, "")
    currency = "USD" if not (target_symbol.endswith(".TW") or target_symbol.endswith(".TWO")) else "TWD"

    try:
        last_price = _fetch_ticker_last_price(target_symbol)

        # 若以 .TW 找不到且原本是上市假設，嘗試櫃買市場 .TWO
        if last_price is None and target_symbol.endswith(".TW"):
            alt_symbol = target_symbol.replace(".TW", ".TWO")
            alt_price = _fetch_ticker_last_price(alt_symbol)
            if alt_price is not None:
                target_symbol = alt_symbol
                last_price = alt_price
                name = POPULAR_NAMES.get(target_symbol, "") or name

        if last_price is not None:
            price = round(last_price, 2)

        # 若無中文快取名，嘗試取得簡稱
        if not name:
            try:
                ticker = yf.Ticker(target_symbol)
                name = ticker.fast_info.get("symbol", "") or target_symbol
            except Exception:
                name = target_symbol

    except Exception as e:
        print(f"[StockService] 抓取 {target_symbol} 報價失敗: {e}")

    result = {
        "symbol": target_symbol,
        "name": name,
        "price": price,
        "currency": currency
    }
    if price > 0:
        with _CACHE_LOCK:
            _QUOTE_CACHE[target_symbol] = (dict(result), now)
            _QUOTE_CACHE[resolve_symbol(raw_symbol)] = (dict(result), now)
    return result

def refresh_all_stock_prices(
    db: Session,
    user_id: Optional[int] = None,
    force_refresh: bool = False,
) -> int:
    """更新資料庫中持股的最新價格 (可針對特定使用者或全部使用者；手動刷新時 force_refresh=True 繞過快取)"""
    if force_refresh:
        get_currency_rate_to_twd("USD", force_refresh=True)

    query = db.query(StockHolding)
    if user_id is not None:
        query = query.filter(StockHolding.user_id == user_id)
    holdings = query.all()
    updated_count = 0
    for h in holdings:
        quote = fetch_single_quote(h.symbol, force_refresh=force_refresh)
        if quote.get("price", 0) > 0:
            h.current_price = quote["price"]
            h.currency = quote.get("currency", h.currency)
            if quote.get("symbol") and quote["symbol"] != h.symbol:
                h.symbol = quote["symbol"]
            if (not h.name or h.name == h.symbol or h.name == "00981A") and quote.get("name"):
                h.name = quote["name"]
            h.updated_at = datetime.utcnow()
            updated_count += 1
    db.commit()
    return updated_count


def _resolve_stock_rate(currency: Optional[str], usd_rate: float) -> float:
    """依持股幣別回傳對新台幣匯率，重用單次彙總已取得的美元匯率避免重複請求。"""
    curr = (currency or "TWD").strip().upper()
    if curr in ("TWD", "NTD", "NT$", "NT", ""):
        return 1.0
    if curr == "USD":
        return usd_rate
    return get_currency_rate_to_twd(curr)


def build_holding_response(h: StockHolding, usd_rate: Optional[float] = None) -> StockHoldingResponse:
    """計算單一持股之成本、現值、未實現損益與台幣折算"""
    if usd_rate is None:
        usd_rate = get_usd_to_twd_rate()

    cost = round(h.shares * h.cost_price, 2)
    price = h.current_price if (h.current_price and h.current_price > 0) else h.cost_price
    mv = round(h.shares * price, 2)
    pnl = round(mv - cost, 2)
    ret = round((pnl / cost * 100), 2) if cost > 0 else 0.0
    rate = _resolve_stock_rate(h.currency, usd_rate)
    cost_twd = round(cost * rate, 2)
    mv_twd = round(mv * rate, 2)
    pnl_twd = round(mv_twd - cost_twd, 2)

    return StockHoldingResponse(
        id=h.id,
        symbol=h.symbol,
        name=h.name or h.symbol,
        shares=h.shares,
        cost_price=h.cost_price,
        current_price=price or 0.0,
        currency=h.currency,
        notes=h.notes,
        total_cost=cost,
        market_value=mv,
        unrealized_pnl=pnl,
        return_rate=ret,
        market_value_twd=mv_twd,
        unrealized_pnl_twd=pnl_twd,
        created_at=h.created_at,
        updated_at=h.updated_at
    )


def build_portfolio_summary(db: Session, user_id: int = 1) -> StockPortfolioSummary:
    """彙整指定使用者的所有持股清單與投資組合總市值、總損益"""
    holdings = db.query(StockHolding).filter(
        StockHolding.user_id == user_id
    ).order_by(StockHolding.id.desc()).all()
    usd_rate = get_usd_to_twd_rate()

    total_market_value_twd = 0.0
    total_cost_twd = 0.0
    holding_responses = []

    for h in holdings:
        res = build_holding_response(h, usd_rate)
        rate = _resolve_stock_rate(h.currency, usd_rate)
        cost_twd = round(res.total_cost * rate, 2)
        total_market_value_twd += res.market_value_twd
        total_cost_twd += cost_twd
        holding_responses.append(res)

    total_market_value_twd = round(total_market_value_twd, 2)
    total_cost_twd = round(total_cost_twd, 2)
    total_unrealized_pnl_twd = round(total_market_value_twd - total_cost_twd, 2)
    total_return_rate = round((total_unrealized_pnl_twd / total_cost_twd * 100), 2) if total_cost_twd > 0 else 0.0

    return StockPortfolioSummary(
        total_market_value_twd=total_market_value_twd,
        total_cost_twd=total_cost_twd,
        total_unrealized_pnl_twd=total_unrealized_pnl_twd,
        total_return_rate=total_return_rate,
        usd_to_twd_rate=usd_rate,
        holdings=holding_responses
    )


def _build_name_to_symbol_map() -> Dict[str, str]:
    """建立熱門中文/英文名稱到標準股票代號的反向查詢表（優先保留 .TW）。"""
    mapping: Dict[str, str] = {}
    for symbol, display_name in POPULAR_NAMES.items():
        key = display_name.strip().lower()
        if key not in mapping or (symbol.endswith(".TW") and not mapping[key].endswith(".TW")):
            mapping[key] = symbol
        # 支援括號內外別名，例如 "NVIDIA (輝達)" -> "nvidia", "輝達"
        if "(" in display_name and ")" in display_name:
            prefix = display_name.split("(", 1)[0].strip().lower()
            inside = display_name.split("(", 1)[1].split(")", 1)[0].strip().lower()
            if prefix and prefix not in mapping:
                mapping[prefix] = symbol
            if inside and inside not in mapping:
                mapping[inside] = symbol
    return mapping


_NAME_TO_SYMBOL = _build_name_to_symbol_map()
_SUPPORTED_CURRENCY_CODES = {c["code"] for c in SUPPORTED_CURRENCIES}


def strip_stock_exchange_suffix(symbol: str) -> str:
    """移除台股 .TW / .TWO 後綴並轉大寫，供跨券商截圖比對使用。"""
    cleaned = (symbol or "").strip().upper()
    if cleaned.endswith(".TWO"):
        return cleaned[:-4]
    if cleaned.endswith(".TW"):
        return cleaned[:-3]
    return cleaned


def _coerce_stock_number(value: Any) -> Optional[float]:
    """將數字或含有千分位逗號/單位字元的字串安全轉為有限浮點數。"""
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        num = float(value)
        return num if math.isfinite(num) else None
    raw = str(value).strip()
    if not raw:
        return None
    multiplier = 1000.0 if "張" in raw else 1.0
    cleaned = re.sub(r"[,$\sNT元股張]", "", raw, flags=re.IGNORECASE)
    m = re.search(r"-?\d+(?:\.\d+)?", cleaned)
    if not m:
        return None
    num = float(m.group(0)) * multiplier
    return num if math.isfinite(num) else None


def _safe_non_negative_float(value: Any, default: float = 0.0) -> float:
    """安全轉換為有限的非負浮點數。"""
    num = _coerce_stock_number(value)
    if num is None or num < 0:
        return default
    return num


def _normalize_stock_currency(raw_currency: Any, resolved_symbol: str) -> str:
    """正規化股票幣別，若未指定則依代號推斷 TWD 或 USD。"""
    curr = str(raw_currency or "").strip().upper()
    if curr in _SUPPORTED_CURRENCY_CODES:
        return curr
    if resolved_symbol.endswith(".TW") or resolved_symbol.endswith(".TWO"):
        return DEFAULT_STOCK_CURRENCY
    if resolved_symbol and "." not in resolved_symbol and re.match(r"^[A-Z]{1,6}$", resolved_symbol):
        return "USD"
    return DEFAULT_STOCK_CURRENCY


def normalize_parsed_stock_holdings(raw_items: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """
    純業務邏輯：正規化 AI 辨識出的券商持股明細。
    - 解析或反查標準股票代號
    - 驗證股數大於 0
    - 若缺乏每股均價但有總成本，自動反算 cost_price = total_cost / shares
    - 正規化幣別與名稱
    """
    normalized: List[Dict[str, Any]] = []
    for raw in raw_items or []:
        if not isinstance(raw, dict):
            continue
        shares_num = _coerce_stock_number(raw.get("shares"))
        shares = shares_num if (shares_num is not None and shares_num > 0) else None
        if shares is None:
            continue

        raw_symbol = str(raw.get("symbol") or "").strip().upper()
        raw_name = str(raw.get("name") or "").strip()

        if not raw_symbol and raw_name:
            raw_symbol = _NAME_TO_SYMBOL.get(raw_name.lower(), "")
        if not raw_symbol:
            continue

        resolved_sym = resolve_symbol(raw_symbol)
        cost_price = _safe_non_negative_float(raw.get("cost_price"), default=0.0)
        if cost_price <= 0:
            tc_num = _coerce_stock_number(raw.get("total_cost"))
            if tc_num is not None and tc_num > 0:
                cost_price = round(tc_num / shares, 4)

        current_price = _safe_non_negative_float(raw.get("current_price"), default=0.0)
        currency = _normalize_stock_currency(raw.get("currency"), resolved_sym)
        final_name = raw_name or POPULAR_NAMES.get(resolved_sym) or resolved_sym

        normalized.append({
            "symbol": resolved_sym,
            "name": final_name,
            "shares": round(shares, 6),
            "cost_price": round(cost_price, 4),
            "current_price": round(current_price, 4),
            "currency": currency,
        })
    return normalized


def match_parsed_holdings_to_existing(
    parsed_items: List[Dict[str, Any]],
    existing_holdings: List[Any],
) -> List[ParsedStockHoldingItem]:
    """
    純業務邏輯：將截圖解析後的持股與使用者既有持股進行比對，標記 UPDATE 或 CREATE。
    比對優先順序：完整代號 > 去除交易所後綴代號 > 標的名稱。
    """
    by_exact: Dict[str, Any] = {}
    by_base: Dict[str, Any] = {}
    by_name: Dict[str, Any] = {}

    for h in existing_holdings:
        sym = (getattr(h, "symbol", "") or "").strip().upper()
        if sym:
            by_exact[sym] = h
            base = strip_stock_exchange_suffix(sym)
            if base and base not in by_base:
                by_base[base] = h
        name = (getattr(h, "name", "") or "").strip().lower()
        if name and name not in by_name:
            by_name[name] = h

    results: List[ParsedStockHoldingItem] = []
    for item in parsed_items:
        sym = str(item.get("symbol") or "").strip().upper()
        name = str(item.get("name") or "").strip()
        base = strip_stock_exchange_suffix(sym)

        matched = (
            by_exact.get(sym)
            or (by_base.get(base) if base else None)
            or (by_name.get(name.lower()) if name else None)
        )

        if matched is not None:
            results.append(ParsedStockHoldingItem(
                symbol=matched.symbol,
                name=name or matched.name or matched.symbol,
                shares=item["shares"],
                cost_price=item["cost_price"],
                current_price=item.get("current_price", 0.0),
                currency=item.get("currency", matched.currency or DEFAULT_STOCK_CURRENCY),
                matched_stock_id=matched.id,
                existing_shares=matched.shares,
                existing_cost_price=matched.cost_price,
                action_hint=STOCK_ACTION_UPDATE,
            ))
        else:
            results.append(ParsedStockHoldingItem(
                symbol=sym,
                name=name or POPULAR_NAMES.get(sym) or sym,
                shares=item["shares"],
                cost_price=item["cost_price"],
                current_price=item.get("current_price", 0.0),
                currency=item.get("currency", DEFAULT_STOCK_CURRENCY),
                action_hint=STOCK_ACTION_CREATE,
            ))
    return results


def apply_stock_screenshot_updates(
    db: Session,
    user_id: int,
    items: List[StockScreenshotApplyItem],
    replace_missing: bool = False,
) -> StockScreenshotApplyResponse:
    """
    批次套用券商截圖持股更新至資料庫（支援 UPSERT 與選配的同步清理模式），並回傳最新投資組合彙總。
    """
    existing_holdings = db.query(StockHolding).filter(
        StockHolding.user_id == user_id
    ).all()

    by_exact: Dict[str, StockHolding] = {}
    by_base: Dict[str, StockHolding] = {}
    by_name: Dict[str, StockHolding] = {}
    for h in existing_holdings:
        sym = (h.symbol or "").strip().upper()
        if sym:
            by_exact[sym] = h
            base = strip_stock_exchange_suffix(sym)
            if base and base not in by_base:
                by_base[base] = h
        if h.name:
            by_name[h.name.strip().lower()] = h

    now = taipei_now()
    created_count = 0
    updated_count = 0
    deleted_count = 0
    touched_ids = set()

    for item in items:
        if item.shares <= 0:
            continue
        resolved_sym = resolve_symbol(item.symbol)
        base_sym = strip_stock_exchange_suffix(resolved_sym)
        clean_name = (item.name or "").strip()
        currency = _normalize_stock_currency(item.currency, resolved_sym)

        matched = (
            by_exact.get(resolved_sym)
            or (by_base.get(base_sym) if base_sym else None)
            or (by_name.get(clean_name.lower()) if clean_name else None)
        )

        # 決定現價：優先使用截圖/使用者確認價；若無則嘗試抓即時報價；最後退回成本價
        final_price = _to_valid_positive_float(item.current_price)
        final_name = clean_name or POPULAR_NAMES.get(resolved_sym)
        if final_price is None:
            quote = fetch_single_quote(matched.symbol if matched else resolved_sym)
            if quote.get("price", 0) > 0:
                final_price = quote["price"]
                if not final_name and quote.get("name"):
                    final_name = quote["name"]
                if quote.get("currency"):
                    currency = quote["currency"]
            elif matched and matched.current_price and matched.current_price > 0:
                final_price = matched.current_price
            else:
                final_price = item.cost_price

        if matched is not None:
            matched.shares = item.shares
            matched.cost_price = item.cost_price
            matched.current_price = final_price or item.cost_price
            matched.currency = currency
            if final_name:
                matched.name = final_name
            matched.updated_at = now
            touched_ids.add(matched.id)
            updated_count += 1
        else:
            new_holding = StockHolding(
                user_id=user_id,
                symbol=resolved_sym,
                name=final_name or resolved_sym,
                shares=item.shares,
                cost_price=item.cost_price,
                current_price=final_price or item.cost_price,
                currency=currency,
                created_at=now,
                updated_at=now,
            )
            db.add(new_holding)
            db.flush()
            touched_ids.add(new_holding.id)
            by_exact[resolved_sym] = new_holding
            if base_sym:
                by_base[base_sym] = new_holding
            created_count += 1

    if replace_missing:
        for h in existing_holdings:
            if h.id not in touched_ids:
                db.delete(h)
                deleted_count += 1

    db.commit()
    portfolio = build_portfolio_summary(db, user_id=user_id)
    parts = []
    if updated_count:
        parts.append(f"更新 {updated_count} 檔")
    if created_count:
        parts.append(f"新增 {created_count} 檔")
    if deleted_count:
        parts.append(f"移除 {deleted_count} 檔")
    summary_text = "、".join(parts) if parts else "無變更"

    return StockScreenshotApplyResponse(
        status="success",
        message=f"已套用截圖持股更新（{summary_text}）",
        created_count=created_count,
        updated_count=updated_count,
        deleted_count=deleted_count,
        portfolio=portfolio,
    )

