import json
import re
from datetime import datetime, date, timedelta
from typing import Optional, List, Dict, Any
from fastapi import HTTPException
from sqlalchemy.orm import Session
from sqlalchemy import or_, and_

from ..core.time_utils import taipei_now
from ..models import Bill, Transaction, Account
from ..schemas import (
    ReconciliationOverview,
    ReconciliationItem,
    ReconciliationQuickAddRequest,
    StatementMatchResultItem,
)

SETTLEMENT_MODE_TRANSFER = "TRANSFER"
SETTLEMENT_MODE_EXPENSE = "EXPENSE"
SETTLEMENT_MODE_VERIFY_ONLY = "VERIFY_ONLY"
CATEGORY_CREDIT_CARD = "信用卡費"
TX_TYPE_EXPENSE = "EXPENSE"
TX_TYPE_REFUND = "REFUND"
TX_TYPE_TRANSFER = "TRANSFER"
BILL_STATUS_PAID = "PAID"
BILL_STATUS_PENDING = "PENDING"
BILL_STATUS_VERIFIED = "VERIFIED"

MATCH_STATUS_EXACT = "EXACT_MATCH"
MATCH_STATUS_AMOUNT_DIFF = "AMOUNT_DIFF"
MATCH_STATUS_MISSING = "MISSING_IN_LEDGER"

EXACT_MATCH_MAX_DAYS = 5
DIFF_MATCH_MAX_DAYS = 3
STATEMENT_POSTING_BUFFER_DAYS = 2
DEFAULT_CYCLE_SPAN_DAYS = 30
FALLBACK_DUE_START_OFFSET_DAYS = 45
FALLBACK_DUE_END_OFFSET_DAYS = 15
STATEMENT_CLOSING_GAP_WARNING_DAYS = 7


# ==============================================================================
# 純商業邏輯：AI 帳單逐筆明細 vs 帳本紀錄智慧比對引擎 (零資料庫相依)
# ==============================================================================
def _parse_any_date(val: Any) -> Optional[date]:
    if val is None:
        return None
    if isinstance(val, datetime):
        return val.date()
    if isinstance(val, date):
        return val
    s = str(val).strip()
    if len(s) >= 10:
        try:
            return datetime.strptime(s[:10], "%Y-%m-%d").date()
        except Exception:
            return None
    return None


def _clean_merchant_tokens(desc: str) -> str:
    s = (desc or "").lower()
    s = re.sub(r"\[對帳補登\]|\[退款\]|linepay\*|line pay|apple pay|街口", "", s)
    s = re.sub(r"[^\w\u4e00-\u9fff]", "", s)
    return s.strip()


def _merchant_similarity_score(stmt_desc: str, tx_desc: str) -> int:
    a = _clean_merchant_tokens(stmt_desc)
    b = _clean_merchant_tokens(tx_desc)
    if not a or not b:
        return 0
    if a == b:
        return 100
    if a in b or b in a:
        return 70
    # 檢查是否有連續 2 個以上相同字元（例如「全聯福利中心」與「全聯」、「路易莎咖啡」與「路易莎」）
    for length in range(min(len(a), len(b)), 1, -1):
        for i in range(len(a) - length + 1):
            sub = a[i:i + length]
            if sub in b:
                return 30 + length * 5
    return 0


def compare_statement_items_with_ledger(
    statement_items: List[Dict[str, Any]],
    ledger_txs: List[Dict[str, Any]],
) -> Dict[str, Any]:
    """
    純邏輯比對：將信用卡帳單擷取出的逐筆明細與帳本交易紀錄逐一配對。
    回傳：
    - matches: 每筆帳單項目的配對狀態 (EXACT_MATCH / AMOUNT_DIFF / MISSING_IN_LEDGER)
    - exact_matched_tx_ids: 金額與日期完全相符之帳本交易 ID 集合
    - unbilled_tx_ids: 帳本內存在但未出現在本期帳單明細中的交易 ID 清單
    """
    if not statement_items:
        return {
            "matches": [],
            "exact_matched_tx_ids": set(),
            "exact_count": 0,
            "diff_count": 0,
            "missing_count": 0,
            "unbilled_tx_ids": [],
        }

    used_tx_ids = set()
    exact_matched_tx_ids = set()
    results_by_idx: Dict[int, Dict[str, Any]] = {}

    # 第一輪：金額完全相等 (EXACT_MATCH) 且日期差距在容許天數內
    for idx, stmt in enumerate(statement_items):
        stmt_amt = float(stmt.get("amount") or 0.0)
        stmt_type = str(stmt.get("tx_type") or TX_TYPE_EXPENSE).upper()
        stmt_date = _parse_any_date(stmt.get("date"))
        stmt_desc = str(stmt.get("description") or "")

        best_tx = None
        best_score = -9999

        for tx in ledger_txs:
            tx_id = int(tx["id"])
            if tx_id in used_tx_ids:
                continue
            if str(tx.get("tx_type") or TX_TYPE_EXPENSE).upper() != stmt_type:
                continue
            tx_amt = float(tx.get("amount") or 0.0)
            if abs(tx_amt - stmt_amt) >= 0.01:
                continue

            tx_date = _parse_any_date(tx.get("date"))
            day_diff = abs((tx_date - stmt_date).days) if (tx_date and stmt_date) else 0
            if tx_date and stmt_date and day_diff > EXACT_MATCH_MAX_DAYS:
                continue

            sim = _merchant_similarity_score(stmt_desc, str(tx.get("description") or ""))
            score = sim * 10 - day_diff
            if score > best_score:
                best_score = score
                best_tx = tx

        if best_tx is not None:
            tx_id = int(best_tx["id"])
            used_tx_ids.add(tx_id)
            exact_matched_tx_ids.add(tx_id)
            tx_d = _parse_any_date(best_tx.get("date"))
            results_by_idx[idx] = {
                "item_id": str(stmt.get("item_id") or f"stmt_{idx + 1}"),
                "date": stmt.get("date"),
                "description": stmt_desc,
                "statement_amount": stmt_amt,
                "tx_type": stmt_type,
                "category": str(stmt.get("category") or "其他"),
                "match_status": MATCH_STATUS_EXACT,
                "matched_transaction_id": tx_id,
                "matched_description": str(best_tx.get("description") or ""),
                "matched_date": tx_d.isoformat() if tx_d else None,
                "matched_amount": float(best_tx.get("amount") or 0.0),
                "amount_diff": 0.0,
            }

    # 第二輪：商家相似且日期接近，但金額有差異 (AMOUNT_DIFF，如匯差或海外手續費)
    for idx, stmt in enumerate(statement_items):
        if idx in results_by_idx:
            continue
        stmt_amt = float(stmt.get("amount") or 0.0)
        stmt_type = str(stmt.get("tx_type") or TX_TYPE_EXPENSE).upper()
        stmt_date = _parse_any_date(stmt.get("date"))
        stmt_desc = str(stmt.get("description") or "")

        best_tx = None
        best_score = 0

        for tx in ledger_txs:
            tx_id = int(tx["id"])
            if tx_id in used_tx_ids:
                continue
            if str(tx.get("tx_type") or TX_TYPE_EXPENSE).upper() != stmt_type:
                continue

            tx_date = _parse_any_date(tx.get("date"))
            if tx_date and stmt_date and abs((tx_date - stmt_date).days) > DIFF_MATCH_MAX_DAYS:
                continue

            sim = _merchant_similarity_score(stmt_desc, str(tx.get("description") or ""))
            if sim > best_score:
                best_score = sim
                best_tx = tx

        if best_tx is not None and best_score >= 35:
            tx_id = int(best_tx["id"])
            used_tx_ids.add(tx_id)
            tx_amt = float(best_tx.get("amount") or 0.0)
            tx_d = _parse_any_date(best_tx.get("date"))
            results_by_idx[idx] = {
                "item_id": str(stmt.get("item_id") or f"stmt_{idx + 1}"),
                "date": stmt.get("date"),
                "description": stmt_desc,
                "statement_amount": stmt_amt,
                "tx_type": stmt_type,
                "category": str(stmt.get("category") or "其他"),
                "match_status": MATCH_STATUS_AMOUNT_DIFF,
                "matched_transaction_id": tx_id,
                "matched_description": str(best_tx.get("description") or ""),
                "matched_date": tx_d.isoformat() if tx_d else None,
                "matched_amount": tx_amt,
                "amount_diff": round(stmt_amt - tx_amt, 2),
            }
        else:
            results_by_idx[idx] = {
                "item_id": str(stmt.get("item_id") or f"stmt_{idx + 1}"),
                "date": stmt.get("date"),
                "description": stmt_desc,
                "statement_amount": stmt_amt,
                "tx_type": stmt_type,
                "category": str(stmt.get("category") or "其他"),
                "match_status": MATCH_STATUS_MISSING,
                "matched_transaction_id": None,
                "matched_description": None,
                "matched_date": None,
                "matched_amount": None,
                "amount_diff": stmt_amt,
            }

    ordered_matches = [results_by_idx[i] for i in range(len(statement_items))]
    exact_cnt = sum(1 for m in ordered_matches if m["match_status"] == MATCH_STATUS_EXACT)
    diff_cnt = sum(1 for m in ordered_matches if m["match_status"] == MATCH_STATUS_AMOUNT_DIFF)
    missing_cnt = sum(1 for m in ordered_matches if m["match_status"] == MATCH_STATUS_MISSING)
    unbilled_ids = [int(tx["id"]) for tx in ledger_txs if int(tx["id"]) not in used_tx_ids]

    return {
        "matches": ordered_matches,
        "exact_matched_tx_ids": exact_matched_tx_ids,
        "exact_count": exact_cnt,
        "diff_count": diff_cnt,
        "missing_count": missing_cnt,
        "unbilled_tx_ids": unbilled_ids,
    }


def find_matching_credit_account(db: Session, bill: Bill, user_id: int) -> Optional[Account]:
    """根據帳單資訊智慧尋找對應的信用卡資產帳戶"""
    if bill.credit_account_id:
        acc = db.query(Account).filter(
            Account.id == bill.credit_account_id,
            Account.user_id == user_id
        ).first()
        if acc:
            return acc

    user_accounts = db.query(Account).filter(Account.user_id == user_id).all()
    if not user_accounts:
        return None

    credit_accounts = [a for a in user_accounts if (a.account_type or "").upper() == "CREDIT"]
    bank_name = (bill.bank_name or "").lower()
    common_keywords = ["星展", "國泰", "cube", "玉山", "台新", "richart", "富邦", "聯邦", "永豐", "中信", "中國信託", "匯豐", "花旗"]

    # 1. 優先在 CREDIT 類型帳戶中比對關鍵字或名稱
    for ca in credit_accounts:
        c_name = (ca.name or "").lower()
        for kw in common_keywords:
            if kw in bank_name and kw in c_name:
                return ca
        if bank_name in c_name or c_name in bank_name:
            return ca

    # 2. 若 CREDIT 帳戶中找不到，比對所有帳戶 (因為使用者常將常用銀行設為一般活儲/日常帳戶，如「星展」)
    for a in user_accounts:
        a_name = (a.name or "").lower()
        for kw in common_keywords:
            if kw in bank_name and kw in a_name:
                return a
        if (bank_name and bank_name in a_name) or (a_name and a_name in bank_name):
            return a

    # 3. 若帳單有綁定 debit_account_id
    if bill.debit_account_id:
        acc = db.query(Account).filter(Account.id == bill.debit_account_id, Account.user_id == user_id).first()
        if acc:
            return acc

    # 4. 若只有一個信用卡帳戶，預設自動採用
    if len(credit_accounts) == 1:
        return credit_accounts[0]

    return None


def _parse_bill_statement_items(bill: Bill) -> List[Dict[str, Any]]:
    """單一職責：安全解析帳單內嵌之 AI 逐筆消費明細 JSON。"""
    raw_json = getattr(bill, "statement_items_json", None)
    if not raw_json:
        return []
    try:
        parsed = json.loads(raw_json)
        return parsed if isinstance(parsed, list) else []
    except Exception:
        return []


def resolve_bill_cycle_range(
    statement_start_date: Optional[date],
    statement_date: Optional[date],
    due_date: Optional[date],
    statement_month: Optional[str],
    statement_items: Optional[List[Dict[str, Any]]] = None,
) -> tuple[date, date]:
    """
    純商業邏輯：依優先順序精準推算信用卡帳單的「實際消費對帳區間」起訖日（零資料庫相依）。
    1. 若有明確帳單週期起始日，搭配真實結帳日（排除誤植為繳款截止日）或明細最大日決定結束日。
    2. 若無起始日但有 AI 明細消費日，取 [最早消費日 - 2天, 最晚消費日 + 2天]（並視結帳日微調）。
    3. 若僅有真實結帳日（< 繳款截止日），取結帳日前一個月區間。
    4. 最後依帳單月份或繳款日反推前一期消費月，不再無條件將對帳終點拉長至次月繳款截止日。
    """
    item_dates = [
        d for d in (_parse_any_date(it.get("date")) for it in (statement_items or []))
        if d is not None
    ]

    month_start: Optional[date] = None
    month_end: Optional[date] = None
    if statement_month and len(str(statement_month)) >= 7:
        try:
            parts = str(statement_month).split("-")
            y, m = int(parts[0]), int(parts[1])
            month_start = date(y, m, 1)
            month_end = (date(y + 1, 1, 1) - timedelta(days=1)) if m == 12 else (date(y, m + 1, 1) - timedelta(days=1))
        except Exception:
            month_start = None
            month_end = None

    has_distinct_closing = statement_date is not None and (due_date is None or statement_date != due_date)

    # 1. 已明確紀錄帳單起始日
    if statement_start_date is not None:
        start_d = statement_start_date
        if has_distinct_closing and statement_date >= start_d:
            end_d = statement_date
        elif statement_date is not None and statement_date >= start_d and (
            not item_dates or (statement_date - max(item_dates)).days <= STATEMENT_CLOSING_GAP_WARNING_DAYS
        ):
            end_d = statement_date
        elif item_dates and max(item_dates) >= start_d:
            end_d = max(item_dates) + timedelta(days=STATEMENT_POSTING_BUFFER_DAYS)
        else:
            end_d = start_d + timedelta(days=DEFAULT_CYCLE_SPAN_DAYS)
        return start_d, max(start_d, end_d)

    # 2. 無明確起日但有 AI 擷取之逐筆明細日期
    if item_dates:
        start_d = min(item_dates) - timedelta(days=STATEMENT_POSTING_BUFFER_DAYS)
        end_d = max(item_dates) + timedelta(days=STATEMENT_POSTING_BUFFER_DAYS)
        if has_distinct_closing and statement_date >= max(item_dates) and (statement_date - max(item_dates)).days <= 10:
            end_d = max(end_d, statement_date)
        return start_d, max(start_d, end_d)

    # 3. 僅有真實結帳日（與繳款截止日不同）
    if has_distinct_closing:
        end_d = statement_date
        start_d = end_d - timedelta(days=DEFAULT_CYCLE_SPAN_DAYS)
        if month_start and month_start < start_d and (end_d - month_start).days <= 35:
            start_d = month_start
        return start_d, end_d

    # 4. 保底：依帳單所屬年月或繳款截止日推算前一個消費週期
    if month_start and month_end:
        return month_start, month_end

    if due_date:
        start_d = due_date - timedelta(days=FALLBACK_DUE_START_OFFSET_DAYS)
        end_d = due_date - timedelta(days=FALLBACK_DUE_END_OFFSET_DAYS)
        return start_d, end_d

    today = date.today()
    return today - timedelta(days=DEFAULT_CYCLE_SPAN_DAYS), today


def calculate_default_cycle_range(bill: Bill, statement_items: Optional[List[Dict[str, Any]]] = None) -> tuple[date, date]:
    """計算帳單預設之對帳週期起訖日（保持原有公開介面簽章向下相容）。"""
    items = statement_items if statement_items is not None else _parse_bill_statement_items(bill)
    return resolve_bill_cycle_range(
        statement_start_date=bill.statement_start_date,
        statement_date=bill.statement_date,
        due_date=bill.due_date,
        statement_month=bill.statement_month,
        statement_items=items,
    )


def get_bill_reconciliation_overview(
    db: Session,
    bill_id: int,
    user_id: int,
    credit_account_id: Optional[int] = None,
    start_date: Optional[date] = None,
    end_date: Optional[date] = None,
    include_all_accounts: bool = False,
    save_range: bool = False,
) -> Dict[str, Any]:
    """取得特定帳單的對帳總覽與候選交易清單；支援確認並儲存帳單消費日期區間"""
    bill = db.query(Bill).filter(Bill.id == bill_id, Bill.user_id == user_id).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到指定帳單")

    # 1. 決定信用卡帳戶
    target_credit_acc = None
    if credit_account_id:
        target_credit_acc = db.query(Account).filter(
            Account.id == credit_account_id,
            Account.user_id == user_id
        ).first()
    elif not include_all_accounts:
        target_credit_acc = find_matching_credit_account(db, bill, user_id)

    # 2. 解析帳單明細並決定對帳消費日期區間
    raw_stmt_items = _parse_bill_statement_items(bill)
    def_start, def_end = calculate_default_cycle_range(bill, statement_items=raw_stmt_items)
    cycle_start = start_date or def_start
    cycle_end = end_date or def_end

    if cycle_start > cycle_end:
        raise HTTPException(status_code=400, detail="對帳消費起始日不可晚於結束日")

    if save_range and (start_date is not None or end_date is not None):
        bill.statement_start_date = cycle_start
        bill.statement_date = cycle_end
        db.commit()
        db.refresh(bill)

    start_dt = datetime.combine(cycle_start, datetime.min.time())
    end_dt = datetime.combine(cycle_end, datetime.max.time())

    # 3. 撈取候選交易：
    # 包含：
    # A. 已經關聯至此帳單 (tx.bill_id == bill.id) 的交易（無論日期或帳戶）
    # B. 在指定帳戶（或所有信用卡）且在該週期區間內的支出與退款
    query = db.query(Transaction).filter(
        Transaction.user_id == user_id,
        Transaction.tx_type.in_([TX_TYPE_EXPENSE, TX_TYPE_REFUND])
    )

    filters = [Transaction.bill_id == bill.id]

    account_filter = None
    if target_credit_acc and not include_all_accounts:
        account_filter = (Transaction.account_id == target_credit_acc.id)
    elif not include_all_accounts:
        # 若無特定帳戶，抓取所有 CREDIT 類型帳戶
        credit_acc_ids = [
            a.id for a in db.query(Account).filter(
                Account.user_id == user_id,
                Account.account_type == "CREDIT"
            ).all()
        ]
        if credit_acc_ids:
            account_filter = Transaction.account_id.in_(credit_acc_ids)

    date_filter = and_(Transaction.date >= start_dt, Transaction.date <= end_dt)
    if account_filter is not None:
        filters.append(and_(account_filter, date_filter))
    else:
        filters.append(date_filter)

    txs = query.filter(or_(*filters)).order_by(Transaction.date.desc(), Transaction.id.desc()).all()

    # 自動寬容容錯：若依特定卡片過濾查無明細，但同週期內其他帳戶有支出明細，自動擴大納入候選
    if len(txs) == 0 and not include_all_accounts:
        fallback_txs = query.filter(
            or_(
                Transaction.bill_id == bill.id,
                and_(Transaction.date >= start_dt, Transaction.date <= end_dt)
            )
        ).order_by(Transaction.date.desc(), Transaction.id.desc()).all()
        if fallback_txs:
            txs = fallback_txs

    # 建立帳戶名稱快取
    acc_map = {a.id: a.name for a in db.query(Account).filter(Account.user_id == user_id).all()}

    # 3.5. 使用已解析之 AI 逐筆消費明細，執行智慧自動比對
    ledger_dicts = [
        {
            "id": tx.id,
            "date": tx.date,
            "amount": float(tx.amount or 0.0),
            "tx_type": tx.tx_type,
            "description": tx.description or tx.category or "",
        }
        for tx in txs
    ]
    match_summary = compare_statement_items_with_ledger(raw_stmt_items, ledger_dicts)
    has_any_manual_check = any(bool(tx.is_reconciled or tx.bill_id == bill.id) for tx in txs)
    auto_checked_ids = set() if has_any_manual_check else match_summary["exact_matched_tx_ids"]

    # 4. 計算核對統計
    tx_items: List[ReconciliationItem] = []
    reconciled_sum = 0.0
    reconciled_count = 0
    unreconciled_count = 0

    for tx in txs:
        # 判定是否已對帳（若尚未手動勾選且 AI 逐筆比對完全相符，自動預先勾選）
        is_rec = bool(tx.is_reconciled or tx.bill_id == bill.id or tx.id in auto_checked_ids)
        amt = float(tx.amount or 0.0)

        # 退款在帳單中視為折抵（負項），支出為正項
        if is_rec:
            reconciled_count += 1
            if tx.tx_type == TX_TYPE_REFUND:
                reconciled_sum -= abs(amt)
            else:
                reconciled_sum += amt
        else:
            unreconciled_count += 1

        tx_items.append(ReconciliationItem(
            id=tx.id,
            date=tx.date or taipei_now(),
            amount=amt,
            tx_type=tx.tx_type,
            category=tx.category or "其他",
            description=tx.description or "",
            account_id=tx.account_id,
            account_name=acc_map.get(tx.account_id, "未知帳戶"),
            is_reconciled=is_rec,
            reconciled_at=tx.reconciled_at,
            bill_id=tx.bill_id
        ))

    reconciled_sum = round(reconciled_sum, 2)
    difference = round(float(bill.total_amount or 0.0) - reconciled_sum, 2)
    is_balanced = abs(difference) < 0.01

    stmt_match_models = [StatementMatchResultItem(**m) for m in match_summary["matches"]]

    return {
        "bill_id": bill.id,
        "bank_name": bill.bank_name,
        "statement_month": bill.statement_month,
        "statement_date": bill.statement_date,
        "statement_start_date": cycle_start,
        "statement_end_date": cycle_end,
        "due_date": bill.due_date,
        "bill_total_amount": float(bill.total_amount or 0.0),
        "bill_status": bill.status,
        "debit_account_id": bill.debit_account_id,
        "credit_account_id": target_credit_acc.id if target_credit_acc else None,
        "credit_account_name": target_credit_acc.name if target_credit_acc else None,
        "matched_count": len(tx_items),
        "reconciled_count": reconciled_count,
        "unreconciled_count": unreconciled_count,
        "reconciled_amount": reconciled_sum,
        "difference": difference,
        "is_balanced": is_balanced,
        "has_statement_items": len(raw_stmt_items) > 0,
        "statement_items_count": len(raw_stmt_items),
        "exact_match_count": match_summary["exact_count"],
        "amount_diff_count": match_summary["diff_count"],
        "missing_in_ledger_count": match_summary["missing_count"],
        "unbilled_ledger_count": len(match_summary["unbilled_tx_ids"]),
        "statement_matches": stmt_match_models,
        "unbilled_transaction_ids": match_summary["unbilled_tx_ids"],
        "transactions": tx_items
    }


def batch_update_reconciliation_checks(
    db: Session,
    bill_id: int,
    user_id: int,
    transaction_ids: List[int],
    is_reconciled: bool = True
) -> Dict[str, Any]:
    """批次勾選或取消對帳標記"""
    bill = db.query(Bill).filter(Bill.id == bill_id, Bill.user_id == user_id).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到指定帳單")

    if not transaction_ids:
        return {"status": "success", "updated_count": 0}

    txs = db.query(Transaction).filter(
        Transaction.id.in_(transaction_ids),
        Transaction.user_id == user_id
    ).all()

    now = taipei_now()
    for tx in txs:
        tx.is_reconciled = is_reconciled
        if is_reconciled:
            tx.bill_id = bill.id
            tx.reconciled_at = now
        else:
            if tx.bill_id == bill.id:
                tx.bill_id = None
                tx.reconciled_at = None

    db.commit()
    return {"status": "success", "updated_count": len(txs)}


def quick_add_reconciliation_transaction(
    db: Session,
    bill_id: int,
    user_id: int,
    req: ReconciliationQuickAddRequest
) -> Dict[str, Any]:
    """在對帳畫面快捷補登漏記的刷卡或退款消費，並直接標記為已核銷"""
    bill = db.query(Bill).filter(Bill.id == bill_id, Bill.user_id == user_id).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到指定帳單")

    # 決定目標信用卡帳戶
    acc_id = req.credit_account_id or bill.credit_account_id
    if not acc_id:
        matched = find_matching_credit_account(db, bill, user_id)
        if matched:
            acc_id = matched.id
        else:
            first_acc = db.query(Account).filter(Account.user_id == user_id).first()
            if not first_acc:
                raise HTTPException(status_code=400, detail="請先建立至少一個帳戶")
            acc_id = first_acc.id

    acc = db.query(Account).filter(Account.id == acc_id, Account.user_id == user_id).first()
    if not acc:
        raise HTTPException(status_code=404, detail="帳戶不存在")

    now = req.date or (datetime.combine(bill.statement_date, datetime.min.time()) if bill.statement_date else taipei_now())
    tx_amt = abs(float(req.amount))
    tx_type = req.tx_type.upper() if req.tx_type else TX_TYPE_EXPENSE
    affects_bal = getattr(req, "affects_balance", True)

    # 調整餘額 (若 affects_balance=True 則 EXPENSE 減餘額, REFUND 加餘額)
    if affects_bal:
        if tx_type == TX_TYPE_REFUND:
            acc.balance += tx_amt
        else:
            acc.balance -= tx_amt

    new_tx = Transaction(
        user_id=user_id,
        date=now,
        amount=tx_amt,
        tx_type=tx_type,
        account_id=acc.id,
        category=req.category or "其他",
        description=f"[對帳補登] {req.description or bill.bank_name}",
        bill_id=bill.id,
        affects_balance=affects_bal,
        is_reconciled=True,
        reconciled_at=taipei_now()
    )
    db.add(new_tx)
    db.commit()
    db.refresh(new_tx)

    return {
        "status": "success",
        "message": f"已補登明細 NT$ {tx_amt:,.0f} 並加入本期對帳清單",
        "transaction_id": new_tx.id
    }


def execute_bill_reconciliation_settlement(
    db: Session,
    bill_id: int,
    user_id: int,
    debit_account_id: int,
    credit_account_id: Optional[int] = None,
    reconciled_transaction_ids: Optional[List[int]] = None,
    settlement_mode: str = SETTLEMENT_MODE_TRANSFER,
    note: Optional[str] = None
) -> Dict[str, Any]:
    """
    一鍵核銷結算並扣繳帳單：
    1. 將勾選的交易全數標記為 is_reconciled = True、關聯此 bill_id
    2. 從 debit_account 執行扣款
    3. 依 settlement_mode (TRANSFER 或 EXPENSE) 建立結算交易流水帳，若為 TRANSFER 則清償信用卡負債而不重複認列月開銷
    4. 標記帳單狀態為 PAID
    """
    bill = db.query(Bill).filter(Bill.id == bill_id, Bill.user_id == user_id).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到指定帳單")

    debit_acc = db.query(Account).filter(Account.id == debit_account_id, Account.user_id == user_id).first()
    if not debit_acc:
        raise HTTPException(status_code=404, detail="扣款帳戶不存在")

    now = taipei_now()

    # 1. 標記勾選明細為已核對
    if reconciled_transaction_ids:
        txs = db.query(Transaction).filter(
            Transaction.id.in_(reconciled_transaction_ids),
            Transaction.user_id == user_id
        ).all()
        for t in txs:
            t.is_reconciled = True
            t.bill_id = bill.id
            t.reconciled_at = now

    # 2. 扣除存款帳戶餘額
    bill_amount = float(bill.total_amount or 0.0)
    debit_acc.balance -= bill_amount

    # 3. 處理結算流水帳
    credit_acc = None
    target_cid = credit_account_id or bill.credit_account_id
    if target_cid:
        credit_acc = db.query(Account).filter(Account.id == target_cid, Account.user_id == user_id).first()

    settlement_tx = None
    if settlement_mode.upper() == SETTLEMENT_MODE_TRANSFER and credit_acc:
        # 清償信用卡債模式：資金從活儲轉至信用卡，回補信用卡負債餘額，不重複計入月開銷
        credit_acc.balance += bill_amount
        settlement_tx = Transaction(
            user_id=user_id,
            date=now,
            amount=bill_amount,
            tx_type=TX_TYPE_TRANSFER,
            account_id=debit_acc.id,
            target_account_id=credit_acc.id,
            category=CATEGORY_CREDIT_CARD,
            description=f"繳納 {bill.bank_name} 信用卡費 ({bill.statement_month or ''} 帳單核銷)",
            bill_id=bill.id,
            is_reconciled=True,
            reconciled_at=now
        )
    else:
        # 直接支出扣款模式：列為「信用卡費」總額開銷
        settlement_tx = Transaction(
            user_id=user_id,
            date=now,
            amount=bill_amount,
            tx_type=TX_TYPE_EXPENSE,
            account_id=debit_acc.id,
            category=CATEGORY_CREDIT_CARD,
            description=f"{bill.bank_name} 信用卡費核銷扣款 ({bill.statement_month or ''} 帳單)",
            bill_id=bill.id,
            is_reconciled=True,
            reconciled_at=now
        )

    db.add(settlement_tx)
    db.flush()

    # 4. 更新帳單狀態
    bill.status = BILL_STATUS_PAID
    bill.paid_date = now
    bill.paid_transaction_id = settlement_tx.id
    bill.debit_account_id = debit_acc.id
    if target_cid:
        bill.credit_account_id = target_cid

    db.commit()

    return {
        "status": "success",
        "message": f"帳單已完成對帳核銷！已從【{debit_acc.name}】扣款 NT$ {bill_amount:,.0f}",
        "paid_transaction_id": settlement_tx.id,
        "reconciled_items_count": len(reconciled_transaction_ids or [])
    }


def verify_bill_without_payment(
    db: Session,
    bill_id: int,
    user_id: int,
    reconciled_transaction_ids: Optional[List[int]] = None,
    note: Optional[str] = None,
) -> Dict[str, Any]:
    """
    純核對結案模式（不扣款、不產生重複信用卡費支出）：
    1. 將勾選之消費紀錄標記為 is_reconciled = True 並關聯此 bill_id
    2. 將帳單狀態設為 VERIFIED（已核對無誤）
    3. 完全不變動任何銀行或現金帳戶餘額
    """
    bill = db.query(Bill).filter(Bill.id == bill_id, Bill.user_id == user_id).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到指定帳單")

    now = taipei_now()
    checked_count = 0

    if reconciled_transaction_ids:
        txs = db.query(Transaction).filter(
            Transaction.id.in_(reconciled_transaction_ids),
            Transaction.user_id == user_id,
        ).all()
        for t in txs:
            t.is_reconciled = True
            t.bill_id = bill.id
            t.reconciled_at = now
        checked_count = len(txs)

    bill.status = BILL_STATUS_VERIFIED
    bill.paid_date = now
    db.commit()

    return {
        "status": "success",
        "bill_status": BILL_STATUS_VERIFIED,
        "message": f"已完成【{bill.bank_name}】帳單消費核對（共標記 {checked_count} 筆明細，未執行重複扣款）",
        "reconciled_items_count": checked_count,
    }


def reopen_bill_reconciliation(
    db: Session,
    bill_id: int,
    user_id: int,
) -> Dict[str, Any]:
    """將已核對之帳單重新設回 PENDING 待核對狀態，供使用者隨時複查"""
    bill = db.query(Bill).filter(Bill.id == bill_id, Bill.user_id == user_id).first()
    if not bill:
        raise HTTPException(status_code=404, detail="找不到指定帳單")

    bill.status = BILL_STATUS_PENDING
    db.commit()

    return {
        "status": "success",
        "bill_status": BILL_STATUS_PENDING,
        "message": f"已重新開啟【{bill.bank_name}】帳單核對狀態",
    }
