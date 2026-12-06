import json
import os
import sys
import unittest
from datetime import datetime, date

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.database import Base
from app.models import User, Account, Transaction, Bill
from app.schemas import ReconciliationQuickAddRequest
from app.services.integrations.ai_parser import normalize_statement_items
from app.services.reconciliation_service import (
    BILL_STATUS_VERIFIED,
    BILL_STATUS_PENDING,
    MATCH_STATUS_EXACT,
    MATCH_STATUS_AMOUNT_DIFF,
    MATCH_STATUS_MISSING,
    compare_statement_items_with_ledger,
    get_bill_reconciliation_overview,
    quick_add_reconciliation_transaction,
    resolve_bill_cycle_range,
    verify_bill_without_payment,
    reopen_bill_reconciliation,
)


class TestPhase2PureStatementMatcher(unittest.TestCase):
    """純商業邏輯測試：帳單逐筆明細正規化與智慧比對引擎"""

    def test_normalize_statement_items_filters_payments_and_converts_dates(self):
        raw = [
            {"date": "115/11/05", "description": "上期自動扣繳謝謝您", "amount": 12800},
            {"date": "115/11/12", "description": "全聯福利中心", "amount": "650", "category": "日常採買"},
            {"date": "11/18", "description": "刷退 MOMO購物網", "amount": -320, "category": "購物"},
        ]
        items = normalize_statement_items(raw, statement_month="2026-11")
        self.assertEqual(len(items), 2)
        self.assertEqual(items[0]["date"], "2026-11-12")
        self.assertEqual(items[0]["tx_type"], "EXPENSE")
        self.assertEqual(items[0]["amount"], 650.0)
        self.assertEqual(items[1]["date"], "2026-11-18")
        self.assertEqual(items[1]["tx_type"], "REFUND")
        self.assertEqual(items[1]["amount"], 320.0)

    def test_compare_statement_items_exact_diff_and_missing(self):
        stmt_items = [
            {"item_id": "s1", "date": "2026-11-12", "description": "全聯福利中心", "amount": 650.0, "tx_type": "EXPENSE"},
            {"item_id": "s2", "date": "2026-11-15", "description": "UBER EATS 優食", "amount": 305.0, "tx_type": "EXPENSE"},
            {"item_id": "s3", "date": "2026-11-20", "description": "NETFLIX.COM", "amount": 390.0, "tx_type": "EXPENSE"},
        ]
        ledger_txs = [
            # 消費日早於入帳日 1 天，金額相同 -> EXACT_MATCH
            {"id": 101, "date": datetime(2026, 11, 11, 19, 30), "amount": 650.0, "tx_type": "EXPENSE", "description": "全聯買菜"},
            # 海外手續費差 5 元 -> AMOUNT_DIFF
            {"id": 102, "date": datetime(2026, 11, 15, 12, 10), "amount": 300.0, "tx_type": "EXPENSE", "description": "Uber Eats 午餐"},
            # 帳本多記或未入帳消費 -> unbilled_tx_ids
            {"id": 103, "date": datetime(2026, 11, 28, 21, 0), "amount": 120.0, "tx_type": "EXPENSE", "description": "7-ELEVEN"},
        ]
        res = compare_statement_items_with_ledger(stmt_items, ledger_txs)
        self.assertEqual(res["exact_count"], 1)
        self.assertEqual(res["diff_count"], 1)
        self.assertEqual(res["missing_count"], 1)
        self.assertEqual(res["unbilled_tx_ids"], [103])

        m1, m2, m3 = res["matches"]
        self.assertEqual(m1["match_status"], MATCH_STATUS_EXACT)
        self.assertEqual(m1["matched_transaction_id"], 101)
        self.assertEqual(m2["match_status"], MATCH_STATUS_AMOUNT_DIFF)
        self.assertEqual(m2["matched_transaction_id"], 102)
        self.assertEqual(m2["amount_diff"], 5.0)
        self.assertEqual(m3["match_status"], MATCH_STATUS_MISSING)


class TestPhase2VerifyOnlyWorkflow(unittest.TestCase):
    """整合測試：AI 帳單明細預先勾選、漏記補登與純核對不重複扣款模式"""

    def setUp(self):
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        self.user = User(id=1, username="verify_user", password_hash="hash")
        self.acc = Account(id=1, user_id=1, name="台新活存", account_type="SAVINGS", balance=30000.0)
        self.db.add_all([self.user, self.acc])
        self.db.commit()

    def tearDown(self):
        self.db.close()

    def test_verify_only_does_not_deduct_account_balance(self):
        stmt_items = [
            {"item_id": "s1", "date": "2026-11-10", "description": "星巴克", "amount": 165.0, "tx_type": "EXPENSE", "category": "飲食"},
            {"item_id": "s2", "date": "2026-11-14", "description": "台灣高鐵", "amount": 700.0, "tx_type": "EXPENSE", "category": "交通"},
        ]
        bill = Bill(
            user_id=1,
            bank_name="台新銀行",
            statement_month="2026-11",
            statement_date=date(2026, 11, 25),
            statement_start_date=date(2026, 10, 26),
            due_date=date(2026, 12, 10),
            total_amount=865.0,
            status="PENDING",
            debit_account_id=self.acc.id,
            statement_items_json=json.dumps(stmt_items, ensure_ascii=False),
        )
        tx1 = Transaction(
            user_id=1,
            account_id=self.acc.id,
            amount=165.0,
            tx_type="EXPENSE",
            category="飲食",
            description="星巴克拿鐵",
            date=datetime(2026, 11, 10, 9, 0),
        )
        self.db.add_all([bill, tx1])
        self.db.commit()
        self.db.refresh(bill)
        self.db.refresh(tx1)

        # 1. 初次開啟對帳：星巴克自動預勾選，台灣高鐵標示為 MISSING_IN_LEDGER，差額 700
        overview1 = get_bill_reconciliation_overview(self.db, bill.id, user_id=1)
        self.assertTrue(overview1["has_statement_items"])
        self.assertEqual(overview1["exact_match_count"], 1)
        self.assertEqual(overview1["missing_in_ledger_count"], 1)
        self.assertEqual(overview1["reconciled_amount"], 165.0)
        self.assertEqual(overview1["difference"], 700.0)

        # 2. 一鍵補登漏記的高鐵 700（設 affects_balance=False 不影響帳戶餘額）
        add_res = quick_add_reconciliation_transaction(
            self.db,
            bill.id,
            user_id=1,
            req=ReconciliationQuickAddRequest(
                date=datetime(2026, 11, 14, 10, 0),
                amount=700.0,
                category="交通",
                description="台灣高鐵",
                tx_type="EXPENSE",
                affects_balance=False,
            ),
        )
        new_tx_id = add_res["transaction_id"]
        self.db.refresh(self.acc)
        self.assertEqual(self.acc.balance, 30000.0)

        # 3. 執行「純核對結案 (verify-only)」：確認帳戶餘額一毛未扣，且無額外扣款交易
        tx_count_before = self.db.query(Transaction).filter(Transaction.user_id == 1).count()
        ver_res = verify_bill_without_payment(
            self.db,
            bill.id,
            user_id=1,
            reconciled_transaction_ids=[tx1.id, new_tx_id],
        )
        self.assertEqual(ver_res["bill_status"], BILL_STATUS_VERIFIED)

        self.db.refresh(self.acc)
        self.db.refresh(bill)
        self.db.refresh(tx1)
        tx_count_after = self.db.query(Transaction).filter(Transaction.user_id == 1).count()

        self.assertEqual(self.acc.balance, 30000.0)
        self.assertEqual(bill.status, BILL_STATUS_VERIFIED)
        self.assertTrue(tx1.is_reconciled)
        self.assertEqual(tx_count_after, tx_count_before)

        # 4. 支援重新開啟核對
        reopen_res = reopen_bill_reconciliation(self.db, bill.id, user_id=1)
        self.assertEqual(reopen_res["bill_status"], BILL_STATUS_PENDING)

    def test_cycle_range_excludes_after_closing_and_saves_custom_range(self):
        # 情境 A：只有 AI 明細日期、結帳日誤設為次月繳款日時，不應把結帳後到繳款日間的新消費抓進本期對帳
        stmt_items = [
            {"item_id": "i1", "date": "2026-10-18", "description": "全聯", "amount": 500.0, "tx_type": "EXPENSE"},
            {"item_id": "i2", "date": "2026-11-12", "description": "星巴克", "amount": 160.0, "tx_type": "EXPENSE"},
        ]
        s1, e1 = resolve_bill_cycle_range(
            statement_start_date=None,
            statement_date=date(2026, 12, 3),
            due_date=date(2026, 12, 3),
            statement_month="2026-11",
            statement_items=stmt_items,
        )
        self.assertEqual(s1, date(2026, 10, 16))
        self.assertEqual(e1, date(2026, 11, 14))

        # 情境 B：明確有消費起始與結帳日時，絕不抓取結帳日後～繳款截止日前的下一期消費
        bill = Bill(
            user_id=1,
            bank_name="國泰世華",
            statement_month="2026-11",
            statement_start_date=date(2026, 10, 16),
            statement_date=date(2026, 11, 15),
            due_date=date(2026, 12, 3),
            total_amount=500.0,
            status="PENDING",
            debit_account_id=self.acc.id,
        )
        tx_in_period = Transaction(
            user_id=1, account_id=self.acc.id, amount=500.0, tx_type="EXPENSE",
            description="本期消費", date=datetime(2026, 11, 10, 12, 0),
        )
        tx_next_period_before_due = Transaction(
            user_id=1, account_id=self.acc.id, amount=999.0, tx_type="EXPENSE",
            description="結帳後下期消費", date=datetime(2026, 11, 25, 12, 0),
        )
        self.db.add_all([bill, tx_in_period, tx_next_period_before_due])
        self.db.commit()
        self.db.refresh(bill)

        ov = get_bill_reconciliation_overview(self.db, bill.id, user_id=1)
        self.assertEqual(ov["statement_start_date"], date(2026, 10, 16))
        self.assertEqual(ov["statement_end_date"], date(2026, 11, 15))
        self.assertEqual([t.id for t in ov["transactions"]], [tx_in_period.id])

        # 情境 C：使用者手動確認並調整消費區間 save_range=True，應持久化新區間並重抓對應明細
        ov_custom = get_bill_reconciliation_overview(
            self.db,
            bill.id,
            user_id=1,
            start_date=date(2026, 10, 16),
            end_date=date(2026, 11, 30),
            save_range=True,
        )
        self.assertEqual(len(ov_custom["transactions"]), 2)
        self.db.refresh(bill)
        self.assertEqual(bill.statement_start_date, date(2026, 10, 16))
        self.assertEqual(bill.statement_date, date(2026, 11, 30))


if __name__ == "__main__":
    unittest.main()
