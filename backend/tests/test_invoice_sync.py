import json
import os
import sys
import unittest
from datetime import date, datetime, timedelta
from unittest.mock import patch

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.database import Base, get_db
from app.main import app
from app.models import Account, SystemSetting, Transaction, User
from app.services.accounting_service import get_setting, save_setting
from app.services.auth_service import create_access_token
from app.services.category_memory_service import learn_category_for_description
from app.services.integrations.invoice_mcp_service import (
    DEFAULT_INVOICE_MCP_URL,
    extract_invoices_from_tool_result,
    get_recent_roc_periods,
    normalize_invoice_number,
    parse_mcp_http_response,
    parse_taiwan_invoice_datetime,
    step_previous_roc_period,
    to_roc_invoice_period,
)
from app.services.invoice_sync_service import (
    classify_invoice_transaction,
    score_invoice_tx_match,
    sync_user_invoices_from_mcp,
)
from app.services.secret_crypto import SECRET_CIPHER_PREFIX


class _FakeInvoiceMcpClient:
    """測試替身 (Stub): 模擬發票存摺 Streamable HTTP MCP 伺服器回傳近期電子發票。"""

    def __init__(self, invoices):
        self._invoices = invoices

    def fetch_recent_invoices(self, lookback_days=30, explicit_period=None, max_pages_per_period=10):
        return list(self._invoices)


class TestInvoiceMcpAndSyncService(unittest.TestCase):
    def setUp(self):
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        self.user = User(id=1, username="invoice_tester", password_hash="hash")
        self.db.add(self.user)

        self.credit_acc = Account(
            id=1,
            user_id=1,
            name="星展 eco 永續卡",
            account_type="CREDIT",
            balance=-1000.0,
            is_dbs_default_debit=False,
        )
        self.cash_acc = Account(
            id=2,
            user_id=1,
            name="現金錢包",
            account_type="CASH",
            balance=3000.0,
            is_dbs_default_debit=False,
        )
        self.bank_acc = Account(
            id=3,
            user_id=1,
            name="台新活儲",
            account_type="SAVINGS",
            balance=50000.0,
            is_dbs_default_debit=True,
        )
        self.db.add_all([self.credit_acc, self.cash_acc, self.bank_acc])
        self.db.commit()

        def override_get_db():
            db_session = self.Session()
            try:
                yield db_session
            finally:
                db_session.close()

        app.dependency_overrides[get_db] = override_get_db
        self.client = TestClient(app)
        self.jwt_token = create_access_token(self.db, user_id=self.user.id, username=self.user.username)

    def tearDown(self):
        app.dependency_overrides.clear()
        self.db.close()
        Base.metadata.drop_all(bind=self.engine)

    def test_pure_roc_periods_and_datetime_parsing(self):
        self.assertEqual(to_roc_invoice_period(date(2026, 12, 13)), "11512")
        self.assertEqual(to_roc_invoice_period(date(2026, 1, 5)), "11502")
        self.assertEqual(step_previous_roc_period("11502"), "11412")
        self.assertEqual(step_previous_roc_period("11512"), "11510")

        periods = get_recent_roc_periods(date(2026, 1, 5), lookback_days=20)
        self.assertIn("11502", periods)
        self.assertIn("11412", periods)

        self.assertEqual(normalize_invoice_number("ab-12345678"), "AB12345678")
        dt_roc = parse_taiwan_invoice_datetime("115/12/13", "18:30:00")
        self.assertEqual(dt_roc, datetime(2026, 12, 13, 18, 30, 0))

    def test_parse_mcp_sse_and_extract_invoices(self):
        sse_body = (
            "event: message\n"
            'data: {"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":'
            '"{\\"invoices\\":[{\\"inv_num\\":\\"AB-11223344\\",\\"inv_date\\":\\"2026-12-12 19:20:00\\",'
            '\\"total_amount\\":498,\\"seller_name\\":\\"統一超商股份有限公司\\",'
            '\\"details\\":[{\\"description\\":\\"舒潔衛生紙\\",\\"quantity\\":1,\\"amount\\":299},'
            '{\\"description\\":\\"茶葉蛋\\",\\"quantity\\":2,\\"amount\\":20}]}]}"}]}}\n\n'
        )
        msgs = parse_mcp_http_response("text/event-stream", sse_body)
        self.assertEqual(len(msgs), 1)
        invoices, _, _ = extract_invoices_from_tool_result(msgs[0]["result"])
        self.assertEqual(len(invoices), 1)
        self.assertEqual(invoices[0]["invoice_number"], "AB11223344")
        self.assertEqual(invoices[0]["amount"], 498.0)
        self.assertEqual(len(invoices[0]["items"]), 2)

    def test_item_weighted_classification_and_learned_memory(self):
        # 在 7-11 買衛生紙+洗衣精 -> 品項加權應準確判為「日常採買」而非商家預設「飲食」
        items = [
            {"name": "舒潔三層衛生紙", "qty": 1, "amount": 299},
            {"name": "一匙靈洗衣球", "qty": 1, "amount": 199},
            {"name": "茶葉蛋", "qty": 1, "amount": 10},
        ]
        self.assertEqual(
            classify_invoice_transaction("統一超商股份有限公司", items),
            "日常採買",
        )

        # 若使用者曾手動將某商家記成自訂分類，應絕對尊重分類記憶
        learned = {"momo購物網": "3C數碼"}
        self.assertEqual(
            classify_invoice_transaction("momo購物網", [{"name": "充電線", "qty": 1, "amount": 390}], learned),
            "3C數碼",
        )

    def test_distinct_merchants_with_same_amount_do_not_false_merge(self):
        now = datetime.now().replace(microsecond=0)
        inv = {
            "invoice_number": "CD99887766",
            "date": now,
            "amount": 100.0,
            "merchant": "五十嵐飲料店",
            "items": [{"name": "四季春", "qty": 2, "amount": 100}],
        }
        oil_tx = {
            "id": 99,
            "amount": 100.0,
            "tx_type": "EXPENSE",
            "date": now,
            "description": "台灣中油加油站",
            "invoice_number": None,
            "account_type": "CREDIT",
        }
        self.assertIsNone(score_invoice_tx_match(inv, oil_tx))

    def test_sync_merges_card_push_enriches_items_and_backfills_cash_idempotently(self):
        now = datetime.now().replace(microsecond=0)
        # 1. 模擬剛剛經由 Apple Pay 推播建立的一筆刷卡交易（無商店與品項細節，分類暫為其他，時間以 UTC 寫入）
        push_tx_utc = now - timedelta(hours=8, minutes=1)
        push_tx = Transaction(
            user_id=1,
            account_id=self.credit_acc.id,
            amount=498.0,
            tx_type="EXPENSE",
            category="其他",
            description="Apple Pay 快速交易",
            date=push_tx_utc,
            affects_balance=True,
        )
        # 2. 模擬一筆 LINE Pay 星巴克英文推播（僅寫了 "STARBUCKS"、分類誤落入其他或飲食）
        sbux_tx = Transaction(
            user_id=1,
            account_id=self.credit_acc.id,
            amount=165.0,
            tx_type="EXPENSE",
            category="飲食",
            description="STARBUCKS",
            date=now - timedelta(hours=3),
            affects_balance=True,
        )
        self.db.add_all([push_tx, sbux_tx])
        self.db.commit()

        save_setting(self.db, "INVOICE_MCP_ENABLED", "true", user_id=1)
        save_setting(self.db, "INVOICE_MCP_TOKEN", "inv_test_secret_token", user_id=1)
        save_setting(self.db, "INVOICE_CASH_ACCOUNT_ID", str(self.cash_acc.id), user_id=1)
        self.db.commit()

        fake_invoices = [
            {
                "invoice_number": "AA12345678",
                "date": now,
                "amount": 498.0,
                "merchant": "統一超商",
                "carrier_type": "信用卡載具",
                "items": [
                    {"name": "舒潔衛生紙", "qty": 1, "amount": 299.0},
                    {"name": "洗衣球", "qty": 1, "amount": 199.0},
                ],
            },
            {
                "invoice_number": "BB23456789",
                "date": now - timedelta(hours=3),
                "amount": 165.0,
                "merchant": "悠旅生活事業股份有限公司",
                "carrier_type": "手機條碼",
                "items": [{"name": "特大杯那堤", "qty": 1, "amount": 165.0}],
            },
            {
                "invoice_number": "CC34567890",
                "date": now - timedelta(hours=1),
                "amount": 95.0,
                "merchant": "八方雲集",
                "carrier_type": "手機條碼",
                "items": [{"name": "招牌鍋貼", "qty": 10, "amount": 65.0}, {"name": "酸辣湯", "qty": 1, "amount": 30.0}],
            },
        ]

        res = sync_user_invoices_from_mcp(
            self.db,
            user_id=1,
            days=30,
            client=_FakeInvoiceMcpClient(fake_invoices),
        )
        self.assertEqual(res["status"], "success")
        self.assertEqual(res["merged_count"], 2)
        self.assertEqual(res["created_cash_count"], 1)
        self.assertEqual(res["skipped_duplicate_count"], 0)

        # 驗證信用卡餘額未被重複扣除（仍為 -1000），現金錢包正確扣除了 95 元漏記消費（3000 -> 2905）
        self.db.refresh(self.credit_acc)
        self.db.refresh(self.cash_acc)
        self.assertEqual(self.credit_acc.balance, -1000.0)
        self.assertEqual(self.cash_acc.balance, 2905.0)

        # 驗證刷卡推播已補齊商品明細、發票號碼與精準分類（7-11買日用品 -> 日常採買）
        self.db.refresh(push_tx)
        self.assertEqual(push_tx.invoice_number, "AA12345678")
        self.assertIn("舒潔衛生紙", push_tx.description)
        self.assertEqual(push_tx.category, "日常採買")
        self.assertIsNotNone(push_tx.invoice_items_json)

        self.db.refresh(sbux_tx)
        self.assertEqual(sbux_tx.invoice_number, "BB23456789")
        self.assertIn("特大杯那堤", sbux_tx.description)

        # 驗證現金補記交易存在
        cash_tx = self.db.query(Transaction).filter(Transaction.invoice_number == "CC34567890").first()
        self.assertIsNotNone(cash_tx)
        self.assertEqual(cash_tx.account_id, self.cash_acc.id)
        self.assertIn("[載具補記]", cash_tx.description)
        self.assertIn("招牌鍋貼", cash_tx.description)

        # 再同步一次同一批發票應 100% 冪等略過，不重複扣款
        res2 = sync_user_invoices_from_mcp(
            self.db,
            user_id=1,
            days=30,
            client=_FakeInvoiceMcpClient(fake_invoices),
        )
        self.assertEqual(res2["merged_count"], 0)
        self.assertEqual(res2["created_cash_count"], 0)
        self.assertEqual(res2["skipped_duplicate_count"], 3)
        self.db.refresh(self.cash_acc)
        self.assertEqual(self.cash_acc.balance, 2905.0)

    def test_onboarding_settings_and_endpoints_encrypt_token_and_sync(self):
        headers = {"Authorization": f"Bearer {self.jwt_token}"}

        # 1. Onboarding 完成時同時儲存個人發票 MCP 設定
        ob_resp = self.client.post(
            "/api/onboarding/complete",
            json={
                "app_mode": "FULL_ASSET",
                "invoice_mcp_enabled": True,
                "invoice_mcp_url": DEFAULT_INVOICE_MCP_URL,
                "invoice_mcp_token": "inv_onboarding_key_9988",
                "invoice_cash_account_id": self.cash_acc.id,
            },
            headers=headers,
        )
        self.assertEqual(ob_resp.status_code, 200)
        ob_data = ob_resp.json()
        self.assertTrue(ob_data["invoice_mcp_enabled"])
        self.assertTrue(ob_data["has_invoice_mcp_token"])
        self.assertEqual(ob_data["invoice_cash_account_id"], self.cash_acc.id)

        # 確認資料庫中金鑰為加密儲存，不以明文留存
        raw_row = self.db.query(SystemSetting).filter(SystemSetting.key == "u1:INVOICE_MCP_TOKEN").first()
        self.assertIsNotNone(raw_row)
        self.assertTrue(raw_row.value.startswith(SECRET_CIPHER_PREFIX))
        self.assertEqual(get_setting(self.db, "INVOICE_MCP_TOKEN", "", user_id=1), "inv_onboarding_key_9988")

        # 2. Settings GET 僅回傳遮罩金鑰，POST 若誤傳遮罩占位符不覆蓋既有金鑰
        st_resp = self.client.get("/api/settings", headers=headers)
        self.assertEqual(st_resp.status_code, 200)
        st_data = st_resp.json()
        self.assertTrue(st_data["has_invoice_mcp_token"])
        self.assertIn("****", st_data["invoice_mcp_token"])

        self.client.post(
            "/api/settings",
            json={"invoice_mcp_token": st_data["invoice_mcp_token"]},
            headers=headers,
        )
        self.assertEqual(get_setting(self.db, "INVOICE_MCP_TOKEN", "", user_id=1), "inv_onboarding_key_9988")

        # 3. 測試 /api/settings/test-invoice-mcp 與 /api/invoices/sync
        with patch("app.services.invoice_sync_service.InvoiceMcpClient") as mock_cls:
            inst = mock_cls.return_value
            inst.test_connection.return_value = {
                "success": True,
                "message": "連線成功！已偵測 2 個發票工具（當期：11512）",
                "tools": ["get_current_invoice_period", "list_invoices"],
                "current_period": "11512",
            }
            test_resp = self.client.post("/api/settings/test-invoice-mcp", json={}, headers=headers)
            self.assertEqual(test_resp.status_code, 200)
            self.assertTrue(test_resp.json()["success"])
            self.assertEqual(test_resp.json()["current_period"], "11512")

            inst.fetch_recent_invoices.return_value = [
                {
                    "invoice_number": "DD55667788",
                    "date": datetime.now(),
                    "amount": 60.0,
                    "merchant": "迷客夏",
                    "carrier_type": "手機條碼",
                    "items": [{"name": "大正紅茶拿鐵", "qty": 1, "amount": 60.0}],
                }
            ]
            sync_resp = self.client.post("/api/invoices/sync", json={"days": 30}, headers=headers)
            self.assertEqual(sync_resp.status_code, 200)
            sync_json = sync_resp.json()
            self.assertEqual(sync_json["created_cash_count"], 1)
            self.assertEqual(sync_json["details"][0]["category"], "飲食")

    def test_invos_real_mcp_payload_parsing_and_paging(self):
        """驗證實際發票存摺 MCP (invos.com.tw) 回傳格式之欄位解析與 paging.total_pages 分頁萃取。"""
        from app.services.integrations.invoice_mcp_service import extract_invoices_from_tool_result

        mcp_result = {
            "content": [
                {
                    "type": "text",
                    "text": json.dumps(
                        {
                            "paging": {"page": 1, "total_pages": 3},
                            "invoices": [
                                {
                                    "id": 176454539,
                                    "carrier": {"id": 3300220, "type": "3J0002", "name": "手機條碼"},
                                    "currency": "TWD",
                                    "invoice_datetime": "2026-12-21 19:02:17 +0800",
                                    "invoice_number": "HJ44374025",
                                    "items": [
                                        {
                                            "id": 1,
                                            "name": "中●黃金烏龍拿鐵",
                                            "total_price": "120.0000",
                                            "quantity": "2.0000",
                                            "unit_price": "60.0000",
                                        }
                                    ],
                                    "local_price": "120",
                                    "price": "120",
                                    "seller": {
                                        "tax_id": "42291655",
                                        "category": "restaurant",
                                        "name": "士林綠茶店",
                                        "parent_name": "50嵐",
                                    },
                                }
                            ],
                        },
                        ensure_ascii=False,
                    ),
                }
            ]
        }

        invoices, _, next_page = extract_invoices_from_tool_result(mcp_result)
        self.assertEqual(next_page, 2)
        self.assertEqual(len(invoices), 1)
        inv = invoices[0]
        self.assertEqual(inv["invoice_number"], "HJ44374025")
        self.assertEqual(inv["amount"], 120.0)
        self.assertEqual(inv["merchant"], "50嵐 士林綠茶店")
        self.assertEqual(inv["seller_ban"], "42291655")
        self.assertEqual(inv["carrier_type"], "手機條碼")
        self.assertEqual(inv["date"].strftime("%Y-%m-%d %H:%M:%S"), "2026-12-21 19:02:17")
        self.assertEqual(inv["items"], [{"name": "中●黃金烏龍拿鐵", "qty": 2.0, "amount": 120.0}])

    def test_match_romanized_pos_franchise_legal_name_and_item_overlap(self):
        """驗證拼音 POS、加盟店法人名稱與手動品項名稱皆可精準比對，且不會跨品牌誤合併。"""
        from datetime import datetime
        from app.services.invoice_sync_service import score_invoice_tx_match

        # 1. 拼音 POS (22 字元) vs 路易莎法人全銜
        sc1 = score_invoice_tx_match(
            {
                "amount": 72.0,
                "date": datetime(2026, 12, 21, 10, 29, 3),
                "merchant": "路易莎職人咖啡股份有限公司一四四營業所",
                "items": [{"name": "Ｌ 咖啡拿鐵－中冰", "qty": 1, "amount": 72}],
            },
            {
                "amount": 72.0,
                "tx_type": "EXPENSE",
                "date": datetime(2026, 12, 21, 10, 29, 45),
                "description": "LU YI SHA JR REN KA FE",
                "account_type": "CREDIT",
            },
        )
        self.assertIsNotNone(sc1)
        self.assertGreaterEqual(sc1, 80.0)

        # 2. 加盟店法人 (學銘小吃店) vs 推播品牌 (八方雲集) 僅差 4 秒
        sc2 = score_invoice_tx_match(
            {
                "amount": 84.0,
                "date": datetime(2026, 12, 20, 14, 28, 3),
                "merchant": "學銘小吃店",
                "items": [{"name": "招牌鍋貼×12", "qty": 1, "amount": 84}],
            },
            {
                "amount": 84.0,
                "tx_type": "EXPENSE",
                "date": datetime(2026, 12, 20, 14, 28, 7),
                "description": "八方雲集土城學民店",
                "account_type": "CREDIT",
            },
        )
        self.assertIsNotNone(sc2)

        # 3. 手動現金記帳品項名稱 (肉鬆飯糰) 命中發票品項
        sc3 = score_invoice_tx_match(
            {
                "amount": 28.0,
                "date": datetime(2026, 12, 11, 11, 43, 30),
                "merchant": "7-ELEVEN",
                "items": [{"name": "★御選肉鬆飯糰", "qty": 1, "amount": 28}],
            },
            {
                "amount": 28.0,
                "tx_type": "EXPENSE",
                "date": datetime(2026, 12, 11, 19, 2, 0),
                "description": "肉鬆飯糰",
                "account_type": "CASH",
            },
        )
        self.assertIsNotNone(sc3)

        # 4. 明確不同已知連鎖品牌 (中油 vs 50嵐) 即使同金額短時間也不得誤合併
        sc4 = score_invoice_tx_match(
            {
                "amount": 60.0,
                "date": datetime(2026, 12, 21, 19, 2, 17),
                "merchant": "50嵐 士林綠茶店",
                "items": [],
            },
            {
                "amount": 60.0,
                "tx_type": "EXPENSE",
                "date": datetime(2026, 12, 21, 19, 3, 0),
                "description": "台灣中油",
                "account_type": "CREDIT",
            },
        )
        self.assertIsNone(sc4)

    def test_reconcile_duplicate_backfill_transactions_restores_cash_balance(self):
        """驗證二次去重合併工具能移除重複的 [載具補記] 交易、回補現金餘額並將發票明細轉移至原刷卡交易。"""
        from datetime import datetime
        from app.models import Account, Transaction
        from app.services.invoice_sync_service import reconcile_duplicate_backfill_transactions

        engine = create_engine("sqlite:///:memory:", connect_args={"check_same_thread": False})
        TestingSession = sessionmaker(autocommit=False, autoflush=False, bind=engine)
        Base.metadata.create_all(bind=engine)
        db = TestingSession()
        try:
            card_acc = Account(user_id=1, name="星展", account_type="CREDIT", balance=10000.0)
            cash_acc = Account(user_id=1, name="隨身錢包 (現金)", account_type="CASH", balance=916.0)
            db.add_all([card_acc, cash_acc])
            db.flush()

            orig_tx = Transaction(
                user_id=1,
                amount=84.0,
                tx_type="EXPENSE",
                account_id=card_acc.id,
                category="飲食",
                description="八方雲集土城學民店",
                date=datetime(2026, 12, 20, 14, 28, 7),
            )
            dup_tx = Transaction(
                user_id=1,
                amount=84.0,
                tx_type="EXPENSE",
                account_id=cash_acc.id,
                category="飲食",
                description="學銘小吃店｜招牌鍋貼×12 [載具補記]",
                date=datetime(2026, 12, 20, 14, 28, 3),
                invoice_number="HL21055063",
                invoice_items_json=json.dumps([{"name": "招牌鍋貼×12", "qty": 1, "amount": 84}], ensure_ascii=False),
            )
            db.add_all([orig_tx, dup_tx])
            db.commit()

            res = reconcile_duplicate_backfill_transactions(db, user_id=1)
            self.assertEqual(res["merged_count"], 1)

            db.refresh(cash_acc)
            db.refresh(orig_tx)
            self.assertEqual(cash_acc.balance, 1000.0)
            self.assertEqual(orig_tx.invoice_number, "HL21055063")
            self.assertIn("招牌鍋貼×12", orig_tx.description)
            self.assertNotIn("[載具補記]", orig_tx.description)
            self.assertEqual(db.query(Transaction).filter(Transaction.user_id == 1).count(), 1)
        finally:
            db.close()

    def test_suspected_duplicates_merge_learn_alias_and_dismiss_endpoints(self):
        """驗證疑似重複偵測、手動合併＋學習店家別名、自動套用別名與忽略端點完整流程。"""
        from datetime import datetime
        from app.models import Account, Transaction, User
        from app.services.invoice_sync_service import get_learned_merchant_aliases

        db = self.Session()
        try:
            user = db.query(User).filter(User.id == 1).first()
            card_acc = db.query(Account).filter(Account.id == self.credit_acc.id).first()
            cash_acc = db.query(Account).filter(Account.id == self.cash_acc.id).first()

            # 一組差距 6 小時、未知小店法人 vs 推播名 -> 不會自動合併，應出現在疑似重複清單
            t_keep = Transaction(
                user_id=1,
                amount=150.0,
                tx_type="EXPENSE",
                account_id=card_acc.id,
                category="飲食",
                description="街邊小館",
                date=datetime.now() - timedelta(hours=10),
            )
            t_dup = Transaction(
                user_id=1,
                amount=150.0,
                tx_type="EXPENSE",
                account_id=cash_acc.id,
                category="飲食",
                description="金好味飲食行｜排骨飯 [載具補記]",
                date=datetime.now() - timedelta(hours=4),
                invoice_number="AB99887766",
                invoice_items_json=json.dumps([{"name": "排骨飯", "qty": 1, "amount": 150}], ensure_ascii=False),
            )
            # 另一組金額相同但不同日、不同店，用於測試 dismiss
            t_keep2 = Transaction(
                user_id=1,
                amount=90.0,
                tx_type="EXPENSE",
                account_id=card_acc.id,
                category="飲食",
                description="深夜豆漿",
                date=datetime.now() - timedelta(hours=8),
            )
            t_dup2 = Transaction(
                user_id=1,
                amount=90.0,
                tx_type="EXPENSE",
                account_id=cash_acc.id,
                category="飲食",
                description="巷口飲品行｜豆漿紅茶 [載具補記]",
                date=datetime.now() - timedelta(hours=3),
                invoice_number="CD11223344",
            )
            db.add_all([t_keep, t_dup, t_keep2, t_dup2])
            db.commit()
            db.refresh(t_keep)
            db.refresh(t_dup)
            db.refresh(t_keep2)
            db.refresh(t_dup2)

            headers = {"Authorization": f"Bearer {self.jwt_token}"}

            # 1. 查詢疑似重複
            list_resp = self.client.get("/api/invoices/suspected-duplicates", headers=headers)
            self.assertEqual(list_resp.status_code, 200)
            self.assertEqual(list_resp.json()["count"], 2)

            # 2. 合併第一組並記住店家別名
            merge_resp = self.client.post(
                "/api/invoices/merge-duplicate",
                json={"keep_tx_id": t_keep.id, "remove_tx_id": t_dup.id, "learn_alias": True},
                headers=headers,
            )
            self.assertEqual(merge_resp.status_code, 200)

            db.expire_all()
            db.refresh(cash_acc)
            self.assertEqual(cash_acc.balance, 3150.0)
            aliases = get_learned_merchant_aliases(db, user_id=1)
            self.assertIn("金好味飲食行", aliases)

            # 驗證已學習的別名可跨 6 小時自動命中分數門檻
            auto_score = score_invoice_tx_match(
                {"amount": 150.0, "date": datetime.now(), "merchant": "金好味飲食行", "items": []},
                {"amount": 150.0, "tx_type": "EXPENSE", "date": datetime.now() - timedelta(hours=6), "description": "街邊小館", "account_type": "CREDIT"},
                custom_aliases=aliases,
            )
            self.assertIsNotNone(auto_score)
            self.assertGreaterEqual(auto_score, 100.0)

            # 3. 忽略第二組
            dis_resp = self.client.post(
                "/api/invoices/dismiss-duplicate",
                json={"tx_id_a": t_keep2.id, "tx_id_b": t_dup2.id},
                headers=headers,
            )
            self.assertEqual(dis_resp.status_code, 200)

            list_resp2 = self.client.get("/api/invoices/suspected-duplicates", headers=headers)
            self.assertEqual(list_resp2.status_code, 200)
            self.assertEqual(list_resp2.json()["count"], 0)
        finally:
            db.close()


if __name__ == "__main__":
    unittest.main()
