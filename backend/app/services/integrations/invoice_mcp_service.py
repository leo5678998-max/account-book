"""
台灣個人發票載具 MCP (Model Context Protocol) 整合用戶端。
支援 Streamable HTTP 傳輸協定 (JSON-RPC 2.0 over HTTP / SSE)，
預設相容「發票存摺 Invoice MCP」(https://mdata-mcp.invos.com.tw/invoice/mcp) 與自訂個人載具 MCP 端點。
"""

import json
import re
from datetime import date, datetime, timedelta
from typing import Any, Dict, List, Optional, Tuple
import requests


# ==============================================================================
# 領域常數定義 (Domain Constants)
# ==============================================================================
DEFAULT_INVOICE_MCP_URL = "https://mdata-mcp.invos.com.tw/invoice/mcp"
MCP_PROTOCOL_VERSION = "2025-03-26"
MCP_CLIENT_INFO = {"name": "hero-account-book", "version": "3.5.15"}
MCP_REQUEST_TIMEOUT_SECONDS = 20

TOOL_GET_CURRENT_PERIOD = "get_current_invoice_period"
TOOL_LIST_INVOICES = "list_invoices"

_ROC_PERIOD_RE = re.compile(r"(\d{3,4})\D?(\d{2})")
_INV_NUM_IN_TEXT_RE = re.compile(r"\b([A-Za-z]{2}[-\s]?\d{8})\b")


# ==============================================================================
# 純商業邏輯輔助函式 (Pure Logic Helpers - 無網路與 DB 相依)
# ==============================================================================
def to_roc_invoice_period(d: date) -> str:
    """純邏輯：將西元日期換算為台灣統一發票雙月期別（例如 2026-12 -> '11512'，2026-01 -> '11502'）。"""
    roc_year = d.year - 1911
    even_month = d.month if d.month % 2 == 0 else d.month + 1
    return f"{roc_year}{even_month:02d}"


def step_previous_roc_period(period: str) -> str:
    """純邏輯：給定 5 碼民國雙月期別 (如 '11502')，計算上一期別 (如 '11412')。"""
    cleaned = re.sub(r"\D", "", str(period or ""))
    if len(cleaned) < 5:
        return to_roc_invoice_period(date.today() - timedelta(days=60))
    roc_year = int(cleaned[:-2])
    even_month = int(cleaned[-2:])
    if even_month <= 2:
        return f"{roc_year - 1}12"
    return f"{roc_year}{even_month - 2:02d}"


def get_recent_roc_periods(ref_date: Optional[date] = None, lookback_days: int = 30) -> List[str]:
    """純邏輯：依回溯天數計算涵蓋的所有民國雙月期別（避免月初跨期遺漏）。"""
    end_d = ref_date or date.today()
    start_d = end_d - timedelta(days=max(0, lookback_days))
    periods: List[str] = []
    seen = set()

    cur = end_d
    while True:
        p = to_roc_invoice_period(cur)
        if p not in seen:
            seen.add(p)
            periods.append(p)
        if cur <= start_d:
            break
        cur = cur - timedelta(days=25)
    # 保底檢查 start_d 所在期別
    start_p = to_roc_invoice_period(start_d)
    if start_p not in seen:
        periods.append(start_p)
    return periods


def normalize_invoice_number(raw: Optional[str]) -> str:
    """純邏輯：正規化發票字軌號碼為連續 10 碼大寫英數 (如 'AB-12345678' -> 'AB12345678')。"""
    if not raw:
        return ""
    cleaned = re.sub(r"[^A-Za-z0-9]", "", str(raw).upper())
    return cleaned


def parse_taiwan_invoice_datetime(raw_date: Any, raw_time: Any = None) -> Optional[datetime]:
    """
    純邏輯：解析台灣電子發票常見日期時間格式：
    - ISO 8601 ('2026-12-13T14:25:00+08:00')
    - 西元年 ('2026-12-13 14:25:00', '2026/12/13', '20261213')
    - 民國年 ('115/12/13', '115-12-13', '1151213')
    """
    if isinstance(raw_date, datetime):
        return raw_date

    date_str = str(raw_date or "").strip()
    time_str = str(raw_time or "").strip()
    if not date_str:
        return None

    combined = f"{date_str} {time_str}".strip() if (time_str and ":" not in date_str and "T" not in date_str) else date_str
    cleaned = re.sub(r"\s*[+-]\d{2}:?\d{2}$", "", combined).rstrip("Z").strip()

    # 嘗試民國年開頭 (例如 115/12/13 或 115-12-13)
    roc_match = re.match(r"^(\d{3})[/-](\d{1,2})[/-](\d{1,2})(?:\s+(\d{1,2}:\d{2}(?::\d{2})?))?$", cleaned)
    if roc_match:
        ad_year = int(roc_match.group(1)) + 1911
        month = int(roc_match.group(2))
        day = int(roc_match.group(3))
        t_part = roc_match.group(4) or "12:00:00"
        if len(t_part) == 5:
            t_part += ":00"
        try:
            return datetime.strptime(f"{ad_year:04d}-{month:02d}-{day:02d} {t_part}", "%Y-%m-%d %H:%M:%S")
        except ValueError:
            pass

    # 純 7 碼民國年數字 (e.g. 1151213)
    if re.fullmatch(r"\d{7}", date_str):
        ad_year = int(date_str[:3]) + 1911
        try:
            return datetime.strptime(f"{ad_year:04d}{date_str[3:]}", "%Y%m%d").replace(hour=12)
        except ValueError:
            pass

    formats = (
        "%Y-%m-%dT%H:%M:%S.%f",
        "%Y-%m-%dT%H:%M:%S",
        "%Y-%m-%d %H:%M:%S",
        "%Y-%m-%d %H:%M",
        "%Y/%m/%d %H:%M:%S",
        "%Y/%m/%d %H:%M",
        "%Y-%m-%d",
        "%Y/%m/%d",
        "%Y%m%d %H:%M:%S",
        "%Y%m%d",
    )
    for fmt in formats:
        try:
            dt = datetime.strptime(cleaned, fmt)
            if fmt in ("%Y-%m-%d", "%Y/%m/%d", "%Y%m%d"):
                return dt.replace(hour=12, minute=0, second=0)
            return dt
        except ValueError:
            continue
    return None


def _coerce_float(val: Any, default: float = 0.0) -> float:
    if val is None or isinstance(val, bool):
        return default
    if isinstance(val, (int, float)):
        return float(val)
    cleaned = re.sub(r"[,$\sNT元TWD]", "", str(val), flags=re.IGNORECASE)
    m = re.search(r"-?\d+(?:\.\d+)?", cleaned)
    return float(m.group(0)) if m else default


def _normalize_invoice_items(raw_items: Any) -> List[Dict[str, Any]]:
    """純邏輯：將多型態發票品項清單正規化為 [{"name", "qty", "amount"}]。"""
    if not isinstance(raw_items, list):
        return []
    normalized: List[Dict[str, Any]] = []
    for item in raw_items:
        if isinstance(item, str):
            name = item.strip()
            if name:
                normalized.append({"name": name, "qty": 1.0, "amount": 0.0})
            continue
        if not isinstance(item, dict):
            continue
        name = str(
            item.get("name")
            or item.get("description")
            or item.get("product_name")
            or item.get("item_name")
            or item.get("title")
            or item.get("item")
            or ""
        ).strip()
        if not name:
            continue
        qty = _coerce_float(
            item.get("qty") if item.get("qty") is not None else item.get("quantity"),
            default=1.0,
        )
        amt_raw = next(
            (item.get(k) for k in ("amount", "total_price", "subtotal", "unit_price", "price") if item.get(k) is not None),
            None,
        )
        amt = _coerce_float(amt_raw, default=0.0)
        normalized.append({
            "name": name,
            "qty": round(qty, 2) if qty > 0 else 1.0,
            "amount": round(abs(amt), 2),
        })
    return normalized


def normalize_mcp_invoice_record(raw: Dict[str, Any]) -> Optional[Dict[str, Any]]:
    """純邏輯：將各家發票載具 MCP 回傳欄位統一正規化為標準結構。"""
    if not isinstance(raw, dict):
        return None

    inv_num = normalize_invoice_number(
        raw.get("invoice_number")
        or raw.get("inv_num")
        or raw.get("invNum")
        or raw.get("invoiceNumber")
        or raw.get("number")
        or raw.get("inv_no")
    )
    if not inv_num:
        return None

    # 排除作廢發票
    status_text = str(raw.get("status") or raw.get("inv_status") or "").lower()
    if any(kw in status_text for kw in ("void", "作廢", "cancel", "invalid")):
        return None

    raw_date = (
        raw.get("invoice_datetime")
        or raw.get("invoice_date")
        or raw.get("inv_date")
        or raw.get("invDate")
        or raw.get("date")
        or raw.get("datetime")
        or raw.get("created_at")
    )
    raw_time = raw.get("inv_time") or raw.get("time") or raw.get("invTime")
    dt = parse_taiwan_invoice_datetime(raw_date, raw_time)
    if dt is None:
        return None

    amt_raw = next(
        (raw.get(k) for k in ("total_amount", "amount", "total", "inv_amt", "local_price", "price") if raw.get(k) is not None),
        None,
    )
    amount = _coerce_float(amt_raw, default=0.0)
    if amount <= 0:
        return None

    seller_obj = raw.get("seller") if isinstance(raw.get("seller"), dict) else {}
    seller_parent = str(seller_obj.get("parent_name") or "").strip()
    seller_sub = str(seller_obj.get("name") or "").strip()
    if seller_parent and seller_sub and seller_parent not in seller_sub:
        seller_combined = f"{seller_parent} {seller_sub}"
    else:
        seller_combined = seller_parent or seller_sub

    merchant = str(
        raw.get("seller_name")
        or raw.get("sellerName")
        or raw.get("merchant")
        or raw.get("store_name")
        or raw.get("shop_name")
        or raw.get("vendor")
        or raw.get("title")
        or seller_combined
        or ""
    ).strip() or "雲端發票消費"

    carrier_obj = raw.get("carrier") if isinstance(raw.get("carrier"), dict) else {}
    carrier_type_val = (
        raw.get("carrier_type")
        or raw.get("carrier_name")
        or raw.get("carrierName")
        or carrier_obj.get("name")
        or carrier_obj.get("type")
        or ""
    )
    seller_ban_val = raw.get("seller_ban") or raw.get("sellerBan") or raw.get("ban") or seller_obj.get("tax_id") or ""
    raw_cat_val = raw.get("category") or raw.get("inv_category") or seller_obj.get("category") or ""

    items = _normalize_invoice_items(
        raw.get("details")
        or raw.get("items")
        or raw.get("products")
        or raw.get("product_list")
        or raw.get("goods")
        or []
    )

    return {
        "invoice_number": inv_num,
        "date": dt,
        "amount": round(abs(amount), 2),
        "merchant": merchant,
        "seller_ban": str(seller_ban_val).strip() or None,
        "carrier_type": str(carrier_type_val).strip() or None,
        "payment_method": str(raw.get("payment_method") or raw.get("card_type") or raw.get("pay_type") or "").strip() or None,
        "raw_category": str(raw_cat_val).strip() or None,
        "items": items,
    }


def parse_mcp_http_response(content_type: str, body_text: str) -> List[Dict[str, Any]]:
    """
    純邏輯：解析 Streamable HTTP MCP 伺服器回傳內容。
    同時相容標準 JSON (`application/json`) 與 Server-Sent Events (`text/event-stream`) 格式。
    """
    text = (body_text or "").strip()
    if not text:
        return []

    is_sse = "text/event-stream" in (content_type or "").lower() or text.startswith("event:") or "\ndata:" in text or text.startswith("data:")
    if not is_sse:
        parsed = json.loads(text)
        return parsed if isinstance(parsed, list) else [parsed]

    messages: List[Dict[str, Any]] = []
    data_lines: List[str] = []
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped:
            if data_lines:
                payload = "\n".join(data_lines).strip()
                data_lines = []
                if payload and payload != "[DONE]":
                    try:
                        obj = json.loads(payload)
                        if isinstance(obj, dict):
                            messages.append(obj)
                    except json.JSONDecodeError:
                        pass
            continue
        if stripped.startswith("data:"):
            data_lines.append(stripped[5:].strip())

    if data_lines:
        payload = "\n".join(data_lines).strip()
        if payload and payload != "[DONE]":
            try:
                obj = json.loads(payload)
                if isinstance(obj, dict):
                    messages.append(obj)
            except json.JSONDecodeError:
                pass
    return messages


def _extract_json_objects_from_mcp_result(result: Dict[str, Any]) -> Any:
    """純邏輯：從 MCP tools/call 回傳的 structuredContent 或 content[].text 萃取結構化資料。"""
    if not isinstance(result, dict):
        return None
    if result.get("structuredContent") is not None:
        return result["structuredContent"]

    contents = result.get("content")
    if isinstance(contents, list):
        extracted: List[Any] = []
        for entry in contents:
            if not isinstance(entry, dict):
                continue
            if entry.get("type") == "json" and entry.get("json") is not None:
                extracted.append(entry["json"])
                continue
            text = entry.get("text")
            if isinstance(text, str):
                s = text.strip()
                if s.startswith("```"):
                    s = re.sub(r"^```(?:json)?\s*|\s*```$", "", s, flags=re.IGNORECASE).strip()
                try:
                    extracted.append(json.loads(s))
                except Exception:
                    extracted.append(s)
        if len(extracted) == 1:
            return extracted[0]
        if extracted:
            return extracted
    return result


def extract_invoices_from_tool_result(result: Any) -> Tuple[List[Dict[str, Any]], Optional[str], Optional[int]]:
    """
    純邏輯：從 `list_invoices` MCP 工具回傳萃取標準化發票陣列與下一頁指標 (cursor / next_page)。
    """
    payload = _extract_json_objects_from_mcp_result(result) if isinstance(result, dict) else result
    raw_list: List[Dict[str, Any]] = []
    next_cursor: Optional[str] = None
    next_page: Optional[int] = None

    def _collect(node: Any) -> None:
        nonlocal next_cursor, next_page
        if isinstance(node, list):
            for el in node:
                if isinstance(el, dict):
                    if any(k in el for k in ("invoice_number", "inv_num", "invNum", "invoiceNumber", "number", "inv_no")):
                        raw_list.append(el)
                    else:
                        _collect(el)
        elif isinstance(node, dict):
            if node.get("next_cursor") or node.get("nextCursor"):
                next_cursor = str(node.get("next_cursor") or node.get("nextCursor"))
            paging_obj = node.get("paging")
            if isinstance(paging_obj, dict):
                try:
                    cur_p = int(paging_obj.get("page") or 1)
                    tot_p = int(paging_obj.get("total_pages") or 1)
                    if cur_p < tot_p:
                        next_page = cur_p + 1
                except (TypeError, ValueError):
                    pass
            if next_page is None and node.get("has_more") and isinstance(node.get("page"), int):
                next_page = int(node["page"]) + 1
            elif next_page is None and node.get("next_page") is not None:
                try:
                    next_page = int(node["next_page"])
                except (TypeError, ValueError):
                    pass

            for list_key in ("invoices", "items", "data", "records", "results", "list"):
                if isinstance(node.get(list_key), list):
                    for el in node[list_key]:
                        if isinstance(el, dict):
                            raw_list.append(el)
                    return

            if any(k in node for k in ("invoice_number", "inv_num", "invNum", "invoiceNumber", "number", "inv_no")):
                raw_list.append(node)

    _collect(payload)

    normalized: List[Dict[str, Any]] = []
    seen_nums = set()
    for raw_inv in raw_list:
        norm = normalize_mcp_invoice_record(raw_inv)
        if norm and norm["invoice_number"] not in seen_nums:
            seen_nums.add(norm["invoice_number"])
            normalized.append(norm)

    return normalized, next_cursor, next_page


def extract_period_from_tool_result(result: Any) -> Optional[str]:
    """純邏輯：從 `get_current_invoice_period` 回傳萃取 5 碼發票期別字串。"""
    payload = _extract_json_objects_from_mcp_result(result) if isinstance(result, dict) else result
    if isinstance(payload, dict):
        for key in ("period", "current_period", "inv_period", "invoice_period", "value"):
            val = payload.get(key)
            if val:
                m = _ROC_PERIOD_RE.search(str(val))
                if m:
                    return f"{m.group(1)}{m.group(2)}"
                return str(val).strip()
        payload = json.dumps(payload, ensure_ascii=False)
    if isinstance(payload, str):
        m = _ROC_PERIOD_RE.search(payload)
        if m:
            return f"{m.group(1)}{m.group(2)}"
    return None


# ==============================================================================
# Streamable HTTP MCP Client (網路通訊層)
# ==============================================================================
class InvoiceMcpError(RuntimeError):
    """個人發票載具 MCP 連線或驗證例外"""


class InvoiceMcpClient:
    """支援 Streamable HTTP 協定的個人發票載具 MCP 用戶端。"""

    def __init__(
        self,
        mcp_url: Optional[str] = None,
        api_token: Optional[str] = None,
        timeout: int = MCP_REQUEST_TIMEOUT_SECONDS,
    ):
        self.mcp_url = (mcp_url or "").strip() or DEFAULT_INVOICE_MCP_URL
        self.api_token = (api_token or "").strip()
        self.timeout = timeout
        self.session_id: Optional[str] = None
        self._req_counter = 0
        self._http = requests.Session()

    def _next_id(self) -> int:
        self._req_counter += 1
        return self._req_counter

    def _build_headers(self) -> Dict[str, str]:
        headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
        }
        if self.api_token:
            headers["Authorization"] = f"Bearer {self.api_token}"
        if self.session_id:
            headers["Mcp-Session-Id"] = self.session_id
        return headers

    def _rpc(self, method: str, params: Optional[Dict[str, Any]] = None, is_notification: bool = False) -> Optional[Dict[str, Any]]:
        req_id = None if is_notification else self._next_id()
        body: Dict[str, Any] = {"jsonrpc": "2.0", "method": method}
        if req_id is not None:
            body["id"] = req_id
        if params is not None:
            body["params"] = params

        try:
            resp = self._http.post(
                self.mcp_url,
                headers=self._build_headers(),
                json=body,
                timeout=self.timeout,
            )
        except requests.RequestException as err:
            raise InvoiceMcpError(f"無法連線至發票載具 MCP 伺服器：{err}") from err

        sid = resp.headers.get("Mcp-Session-Id") or resp.headers.get("mcp-session-id")
        if sid:
            self.session_id = sid.strip()

        if resp.status_code in (401, 403):
            raise InvoiceMcpError("發票載具 MCP 金鑰無效或無授權權限，請確認「inv_」唯讀金鑰是否正確")
        if resp.status_code >= 400:
            snippet = (resp.text or "").strip()[:180]
            raise InvoiceMcpError(f"發票載具 MCP 伺服器回應錯誤 (HTTP {resp.status_code}): {snippet}")

        if is_notification or resp.status_code == 202 or not (resp.text or "").strip():
            return None

        messages = parse_mcp_http_response(resp.headers.get("Content-Type", ""), resp.text)
        target_msg = None
        for msg in messages:
            if req_id is not None and msg.get("id") == req_id:
                target_msg = msg
                break
        if target_msg is None and messages:
            target_msg = messages[-1]

        if not target_msg:
            return None
        if "error" in target_msg and target_msg["error"]:
            err_obj = target_msg["error"]
            err_msg = err_obj.get("message") if isinstance(err_obj, dict) else str(err_obj)
            raise InvoiceMcpError(f"MCP 工具執行失敗：{err_msg}")
        return target_msg.get("result")

    def initialize(self) -> Dict[str, Any]:
        result = self._rpc(
            "initialize",
            params={
                "protocolVersion": MCP_PROTOCOL_VERSION,
                "capabilities": {},
                "clientInfo": MCP_CLIENT_INFO,
            },
        )
        try:
            self._rpc("notifications/initialized", params={}, is_notification=True)
        except InvoiceMcpError:
            pass
        return result or {}

    def list_tools(self) -> List[Dict[str, Any]]:
        result = self._rpc("tools/list", params={}) or {}
        tools = result.get("tools")
        return tools if isinstance(tools, list) else []

    def call_tool(self, name: str, arguments: Optional[Dict[str, Any]] = None) -> Any:
        result = self._rpc(
            "tools/call",
            params={"name": name, "arguments": arguments or {}},
        )
        if isinstance(result, dict) and result.get("isError"):
            content_obj = _extract_json_objects_from_mcp_result(result)
            raise InvoiceMcpError(f"MCP 工具 {name} 回傳錯誤：{content_obj}")
        return result

    def test_connection(self) -> Dict[str, Any]:
        """驗證 MCP URL 與金鑰連線，取得支援工具清單與當前發票期別。"""
        self.initialize()
        tools = self.list_tools()
        tool_names = [str(t.get("name")) for t in tools if isinstance(t, dict) and t.get("name")]

        current_period = None
        period_tool = next((n for n in tool_names if "period" in n.lower()), TOOL_GET_CURRENT_PERIOD)
        if tool_names and period_tool in tool_names:
            try:
                period_res = self.call_tool(period_tool, {})
                current_period = extract_period_from_tool_result(period_res)
            except InvoiceMcpError:
                pass

        return {
            "success": True,
            "message": f"連線成功！已偵測 {len(tool_names)} 個發票工具"
            + (f"（當期：{current_period}）" if current_period else ""),
            "tools": tool_names,
            "current_period": current_period,
        }

    def fetch_recent_invoices(
        self,
        lookback_days: int = 30,
        explicit_period: Optional[str] = None,
        max_pages_per_period: int = 10,
    ) -> List[Dict[str, Any]]:
        """連線發票載具 MCP 抓取最近期別之電子發票與商品品項明細。"""
        self.initialize()
        tools = self.list_tools()
        tool_map = {str(t.get("name")): t for t in tools if isinstance(t, dict) and t.get("name")}

        list_tool_name = TOOL_LIST_INVOICES
        if list_tool_name not in tool_map:
            alt = next((n for n in tool_map.keys() if "invoice" in n.lower() and "list" in n.lower()), None)
            if alt:
                list_tool_name = alt

        list_schema = (tool_map.get(list_tool_name) or {}).get("inputSchema") or {}
        props = list_schema.get("properties") if isinstance(list_schema, dict) else {}
        if not isinstance(props, dict):
            props = {}

        periods: List[str] = []
        if explicit_period and explicit_period.strip():
            periods = [explicit_period.strip()]
        else:
            current_period = None
            if TOOL_GET_CURRENT_PERIOD in tool_map:
                try:
                    current_period = extract_period_from_tool_result(self.call_tool(TOOL_GET_CURRENT_PERIOD, {}))
                except InvoiceMcpError:
                    current_period = None
            if current_period:
                periods = [current_period]
                if lookback_days > 14:
                    prev_p = step_previous_roc_period(current_period)
                    if prev_p not in periods:
                        periods.append(prev_p)
            else:
                periods = get_recent_roc_periods(lookback_days=lookback_days)

        period_param = next((k for k in ("period", "inv_period", "invoice_period", "ym") if k in props), "period")
        page_param = next((k for k in ("page", "page_num") if k in props), "page")
        cursor_param = next((k for k in ("cursor", "next_cursor") if k in props), None)

        all_invoices: List[Dict[str, Any]] = []
        seen_numbers = set()

        for p in periods:
            cursor: Optional[str] = None
            page = 1
            for _ in range(max_pages_per_period):
                args: Dict[str, Any] = {}
                if not props or period_param in props:
                    args[period_param] = p
                if cursor and cursor_param:
                    args[cursor_param] = cursor
                elif page > 1 or page_param in props:
                    args[page_param] = page

                res = self.call_tool(list_tool_name, args)
                batch, next_cursor, next_page = extract_invoices_from_tool_result(res)
                if not batch:
                    break

                added_in_page = 0
                for inv in batch:
                    num = inv["invoice_number"]
                    if num not in seen_numbers:
                        seen_numbers.add(num)
                        all_invoices.append(inv)
                        added_in_page += 1

                if next_cursor and cursor_param:
                    cursor = next_cursor
                elif next_page and next_page > page:
                    page = next_page
                else:
                    break

                if added_in_page == 0:
                    break

        return all_invoices
