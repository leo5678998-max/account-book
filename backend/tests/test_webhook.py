import unittest
import os
import sys

# Set up module path
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from datetime import datetime
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool
from fastapi.testclient import TestClient

from app.core.database import Base, get_db
from app.models import User, Account, Transaction, SystemSetting
from app.services.auth_service import create_access_token
from app.services.webhook_service import (
    parse_webhook_amount,
    auto_categorize_merchant,
    parse_webhook_datetime,
    parse_notification_text,
    get_or_create_webhook_token,
    regenerate_webhook_token,
    find_user_by_webhook_token,
    resolve_target_account,
    process_apple_pay_transaction,
    WEBHOOK_TOKEN_SETTING_KEY,
)
from app.main import app


class TestWebhookServiceAndEndpoints(unittest.TestCase):
    def setUp(self):
        # Create an in-memory SQLite database for testing (shared across threads/connections)
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        # Seed test user
        self.user = User(id=1, username="test_webhook_user", password_hash="dummy_hash")
        self.db.add(self.user)

        # Seed test accounts
        self.card_acc = Account(
            id=1,
            user_id=1,
            name="國泰世華 CUBE 卡",
            account_type="CREDIT",
            balance=0.0,
            account_number="1234",
            is_dbs_default_debit=False
        )
        self.savings_acc = Account(
            id=2,
            user_id=1,
            name="台新活儲",
            account_type="SAVINGS",
            balance=50000.0,
            account_number="5678",
            is_dbs_default_debit=True
        )
        self.db.add_all([self.card_acc, self.savings_acc])
        self.db.commit()

        # Override FastAPI get_db dependency
        def override_get_db():
            db_session = self.Session()
            try:
                yield db_session
            finally:
                db_session.close()

        app.dependency_overrides[get_db] = override_get_db
        self.client = TestClient(app)

        # Generate JWT token for authorized endpoints
        self.jwt_token = create_access_token(self.db, user_id=self.user.id, username=self.user.username)

    def tearDown(self):
        app.dependency_overrides.clear()
        self.db.close()
        Base.metadata.drop_all(bind=self.engine)

    def test_parse_webhook_amount(self):
        # Numeric inputs
        self.assertEqual(parse_webhook_amount(150), 150.0)
        self.assertEqual(parse_webhook_amount(150.75), 150.75)
        # String inputs
        self.assertEqual(parse_webhook_amount("150"), 150.0)
        self.assertEqual(parse_webhook_amount("$150"), 150.0)
        self.assertEqual(parse_webhook_amount("NT$ 1,250.50"), 1250.5)
        self.assertEqual(parse_webhook_amount("1,200元"), 1200.0)
        self.assertEqual(parse_webhook_amount("  TWD 80  "), 80.0)

        # Invalid inputs
        with self.assertRaises(ValueError):
            parse_webhook_amount(0)
        with self.assertRaises(ValueError):
            parse_webhook_amount("-50")
        with self.assertRaises(ValueError):
            parse_webhook_amount("abc")
        with self.assertRaises(ValueError):
            parse_webhook_amount(None)

    def test_auto_categorize_merchant(self):
        self.assertEqual(auto_categorize_merchant("7-ELEVEN 敦南門市"), "飲食")
        self.assertEqual(auto_categorize_merchant("星巴克 Starbucks"), "飲食")
        self.assertEqual(auto_categorize_merchant("Uber Eats"), "飲食")
        self.assertEqual(auto_categorize_merchant("台灣高鐵 售票機"), "交通")
        self.assertEqual(auto_categorize_merchant("台灣中油加油站"), "交通")
        self.assertEqual(auto_categorize_merchant("全聯福利中心"), "日常採買")
        self.assertEqual(auto_categorize_merchant("好市多 COSTCO"), "日常採買")
        self.assertEqual(auto_categorize_merchant("威秀影城"), "娛樂休閒")
        self.assertEqual(auto_categorize_merchant("康是美藥局"), "日常採買")  # 全聯/康是美 in 日常採買
        self.assertEqual(auto_categorize_merchant("完全不明奇怪商家"), "其他")
        self.assertEqual(auto_categorize_merchant(None), "其他")

    def test_token_lifecycle_and_user_lookup(self):
        # 1. Generate token
        token1 = get_or_create_webhook_token(self.db, user_id=self.user.id)
        self.assertTrue(len(token1) >= 20)

        # 2. Re-getting should return same token
        token1_again = get_or_create_webhook_token(self.db, user_id=self.user.id)
        self.assertEqual(token1, token1_again)

        # 3. Find user by token
        found_user = find_user_by_webhook_token(self.db, token1)
        self.assertIsNotNone(found_user)
        self.assertEqual(found_user.id, self.user.id)

        # 4. Regenerate token
        token2 = regenerate_webhook_token(self.db, user_id=self.user.id)
        self.assertNotEqual(token1, token2)

        # 5. Old token should not find user
        self.assertIsNone(find_user_by_webhook_token(self.db, token1))
        # 6. New token finds user
        found_user2 = find_user_by_webhook_token(self.db, token2)
        self.assertIsNotNone(found_user2)
        self.assertEqual(found_user2.id, self.user.id)

    def test_resolve_target_account(self):
        # 1. Match by exact or partial name
        acc = resolve_target_account(self.db, user_id=1, card_name="國泰世華 CUBE 卡")
        self.assertEqual(acc.id, self.card_acc.id)

        acc_sub = resolve_target_account(self.db, user_id=1, card_name="國泰 CUBE")
        self.assertEqual(acc_sub.id, self.card_acc.id)

        # 2. Match by last 4 digits
        acc_digits = resolve_target_account(self.db, user_id=1, card_name="信用卡 (末四碼 1234)")
        self.assertEqual(acc_digits.id, self.card_acc.id)

        # 3. Fallback when card name not matched: should hit default debit account (savings_acc)
        acc_fallback = resolve_target_account(self.db, user_id=1, card_name="玉山 Pi 卡 (未建帳戶)")
        self.assertEqual(acc_fallback.id, self.savings_acc.id)

    def test_process_apple_pay_transaction(self):
        payload = {
            "amount": "120",
            "merchant": "7-11 敦南門市",
            "card_name": "國泰世華 CUBE 卡",
            "note": "買咖啡"
        }
        tx = process_apple_pay_transaction(self.db, user_id=self.user.id, payload=payload)
        self.assertEqual(tx.amount, 120.0)
        self.assertEqual(tx.category, "飲食")
        self.assertEqual(tx.description, "7-11 敦南門市 - 買咖啡")
        self.assertEqual(tx.account_id, self.card_acc.id)
        # Check balance deduction (EXPENSE on card_acc 0.0 -> -120.0)
        self.db.refresh(self.card_acc)
        self.assertEqual(self.card_acc.balance, -120.0)

    def test_webhook_api_endpoint_via_query_param(self):
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)

        res = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "amount": "85",
                "merchant": "星巴克",
                "card_name": "國泰世華 CUBE 卡"
            }
        )
        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["status"], "success")
        self.assertEqual(data["amount"], 85.0)
        self.assertEqual(data["category"], "飲食")
        self.assertEqual(data["account_name"], "國泰世華 CUBE 卡")

    def test_webhook_api_endpoint_via_header(self):
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)

        res = self.client.post(
            "/api/webhook/apple-pay",
            headers={"X-Webhook-Token": token},
            json={
                "amount": 250,
                "merchant": "台灣高鐵",
                "category": "交通"
            }
        )
        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["category"], "交通")
        self.assertEqual(data["amount"], 250.0)

    def test_inverted_apple_pay_payload(self):
        # When iOS Shortcuts inverts key and value:
        inverted_payload = {
            "88": 0,
            "全聯福利中心": "文字",
            "國泰世華 CUBE 卡": "文字"
        }
        tx = process_apple_pay_transaction(self.db, user_id=self.user.id, payload=inverted_payload)
        self.assertEqual(tx.amount, 88.0)
        self.assertEqual(tx.category, "日常採買")
        self.assertIn("全聯", tx.description)
        self.assertEqual(tx.account_id, self.card_acc.id)

    def test_webhook_api_invalid_token(self):
        res = self.client.post(
            "/api/webhook/apple-pay?token=invalid_token_123",
            json={"amount": 100, "merchant": "全聯"}
        )
        self.assertEqual(res.status_code, 401)

    def test_webhook_token_management_endpoints(self):
        headers = {"Authorization": f"Bearer {self.jwt_token}"}

        # 1. GET /api/webhook/token
        res_get = self.client.get("/api/webhook/token", headers=headers)
        self.assertEqual(res_get.status_code, 200)
        data_get = res_get.json()
        self.assertIn("webhook_token", data_get)
        self.assertTrue(data_get["webhook_url"].startswith("/api/webhook/apple-pay?token="))

        tok1 = data_get["webhook_token"]

        # 2. POST /api/webhook/token/regenerate
        res_regen = self.client.post("/api/webhook/token/regenerate", headers=headers)
        self.assertEqual(res_regen.status_code, 200)
        data_regen = res_regen.json()
        tok2 = data_regen["webhook_token"]
        self.assertNotEqual(tok1, tok2)

        # 3. POST /api/webhook/apple-pay/test
        res_test = self.client.post(
            "/api/webhook/apple-pay/test",
            headers=headers,
            json={"amount": "65", "merchant": "路易莎咖啡"}
        )
        self.assertEqual(res_test.status_code, 200)
        self.assertEqual(res_test.json()["amount"], 65.0)

    def test_parse_notification_text(self):
        # 1. LINE Pay
        line_pay_res = parse_notification_text("您已於 7-ELEVEN 成功付款 NT$ 85 元。", app="LINE Pay", title="付款成功")
        self.assertEqual(line_pay_res["amount"], 85.0)
        self.assertEqual(line_pay_res["merchant"], "7-ELEVEN")
        self.assertEqual(line_pay_res["card_name"], "LINE Pay")

        # 2. Bank card (國泰世華 CUBE)
        cube_res = parse_notification_text("您於 10/29 02:00 在 蝦皮購物 消費 NT$ 1,299", app="國泰世華 CUBE", title="刷卡通知")
        self.assertEqual(cube_res["amount"], 1299.0)
        self.assertEqual(cube_res["merchant"], "蝦皮購物")
        self.assertEqual(cube_res["card_name"], "國泰世華")

        # 3. Bank card with store prefix
        ctbc_res = parse_notification_text("您於 10/29 02:00 消費 NT$ 550 元，特店：Uber Eats", app="中國信託 Home Bank")
        self.assertEqual(ctbc_res["amount"], 550.0)
        self.assertEqual(ctbc_res["merchant"], "Uber Eats")
        self.assertEqual(ctbc_res["card_name"], "中國信託")

        # 4. DBS Card+ notification (with Chinese date, space in merchant, amount in title)
        dbs_res = parse_notification_text(
            "信用卡號末四碼 2459 於 10月30日 20:12 在 BREEZE CENTER交易。",
            app="星展 Card+",
            title="【星展信用卡刷卡交易】約 NT$812元"
        )
        self.assertEqual(dbs_res["amount"], 812.0)
        self.assertEqual(dbs_res["merchant"], "BREEZE CENTER")
        self.assertEqual(dbs_res["card_name"], "星展 2459")
        self.assertEqual(auto_categorize_merchant(dbs_res["merchant"]), "日常採買")

    def test_webhook_with_raw_notification_text(self):
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)
        # Send raw notification text without amount field
        res = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "text": "您已於 7-ELEVEN 成功付款 NT$ 95 元。",
                "app": "LINE Pay",
                "title": "付款成功"
            }
        )
        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["amount"], 95.0)
        self.assertEqual(data["category"], "飲食")

    def test_twin_notification_auto_merge(self):
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)
        # Notification 1 from LINE Pay
        res1 = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={"amount": 135.0, "merchant": "LINE Pay"}
        )
        self.assertEqual(res1.status_code, 200)
        tx_id_1 = res1.json()["transaction_id"]

        # Notification 2 from Credit card 2 seconds later (same amount)
        res2 = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={"amount": 135.0, "merchant": "路易莎咖啡", "card_name": "國泰世華"}
        )
        self.assertEqual(res2.status_code, 200)
        tx_id_2 = res2.json()["transaction_id"]

        # Must merge into the same transaction, not duplicate
        self.assertEqual(tx_id_1, tx_id_2)
        # Merchant should be upgraded to 路易莎咖啡
        merged_tx = self.db.query(Transaction).filter(Transaction.id == tx_id_1).first()
        self.assertEqual(merged_tx.description, "路易莎咖啡")
        self.assertEqual(merged_tx.category, "飲食")

    def test_concurrent_twin_notification_auto_merge(self):
        import concurrent.futures
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)

        # 模擬兩筆推播同時發送到伺服器 (如 星展 Card+ CaptainLimited 與 LINE 艇長有限公司)
        def send_req1():
            return self.client.post(
                f"/api/webhook/apple-pay?token={token}",
                json={"amount": 70.0, "merchant": "CaptainLimited", "app": "星展 Card+"}
            )

        def send_req2():
            return self.client.post(
                f"/api/webhook/apple-pay?token={token}",
                json={"amount": 70.0, "merchant": "艇長有限公司前港營業所", "app": "LINE"}
            )

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as executor:
            f1 = executor.submit(send_req1)
            f2 = executor.submit(send_req2)
            r1 = f1.result()
            r2 = f2.result()

        self.assertEqual(r1.status_code, 200)
        self.assertEqual(r2.status_code, 200)
        id1 = r1.json()["transaction_id"]
        id2 = r2.json()["transaction_id"]

        # 必須去重合併為同一個交易 ID
        self.assertEqual(id1, id2)
        # 中文詳細店名應覆蓋英文銀行商家名
        self.db.rollback()
        self.db.expire_all()
        merged_tx = self.db.query(Transaction).filter(Transaction.id == id1).first()
        self.assertIn("艇長有限公司", merged_tx.description)

    def test_webhook_refund_auto_detection(self):
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)
        # Send a refund notification
        res = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "text": "您於 10/30 在 BREEZE CENTER 刷退成功 NT$ 812元",
                "app": "星展 Card+",
                "title": "星展信用卡退刷通知"
            }
        )
        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["amount"], 812.0)
        self.assertEqual(data["category"], "日常採買")

        # Verify transaction in database
        tx = self.db.query(Transaction).filter(Transaction.id == data["transaction_id"]).first()
        self.assertIsNotNone(tx)
        self.assertEqual(tx.tx_type, "REFUND")
        self.assertIn("[退款]", tx.description)

    def test_post_to_root_and_fallback(self):
        # 1. 嚴格多租戶模式下，未附帶 Token 呼叫 POST '/' 必須嚴格攔截回傳 401
        r_unauth = self.client.post(
            "/",
            json={
                "app": "LINE",
                "title": "LINE錢包",
                "text": "LINE Pay 付款 NT$ 205 付款完成。 商店名稱: 麥當勞"
            }
        )
        self.assertEqual(r_unauth.status_code, 401)

        # 2. 附帶個人專屬 token 呼叫根路徑 '/' (省略 '/api/webhook/apple-pay') 仍可容錯轉發記帳
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)
        res = self.client.post(
            f"/?token={token}",
            json={
                "app": "LINE",
                "title": "LINE錢包",
                "text": "LINE Pay 付款 NT$ 205 付款完成。 商店名稱: 麥當勞"
            }
        )
        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["status"], "success")
        self.assertEqual(data["amount"], 205.0)
        self.assertEqual(data["category"], "飲食")

    def test_twin_notification_account_upgrade(self):
        # 測試 LINE Pay 先到 (使用預設儲蓄帳戶)，隨後信用卡推播到 (明確指定卡片)，扣款帳戶自動升級
        token = get_or_create_webhook_token(self.db, user_id=self.user.id)
        initial_savings_bal = self.savings_acc.balance
        initial_card_bal = self.card_acc.balance

        res1 = self.client.post(
            f"/?token={token}",
            json={
                "app": "LINE",
                "title": "LINE錢包",
                "text": "LINE Pay 付款 NT$ 150 付款完成。 商店名稱: 麥當勞"
            }
        )
        self.assertEqual(res1.status_code, 200)
        tx_id_1 = res1.json()["transaction_id"]

        # 2. 第二筆 1 秒後來自 信用卡 (明確包含卡片資訊 CUBE 1234)
        res2 = self.client.post(
            f"/?token={token}",
            json={
                "app": "國泰世華 CUBE",
                "title": "",
                "text": "信用卡號末四碼 1234 於 11月09日 20:18 在 LINEPAY*McDonalds交易，NT$150元"
            }
        )
        self.assertEqual(res2.status_code, 200)
        tx_id_2 = res2.json()["transaction_id"]

        # 驗證兩筆合併為同一個交易 ID
        self.assertEqual(tx_id_1, tx_id_2)

        self.db.expire_all()
        merged_tx = self.db.query(Transaction).filter(Transaction.id == tx_id_1).first()
        # 扣款帳戶應升級為信用卡帳戶 (card_acc)
        self.assertEqual(merged_tx.account_id, self.card_acc.id)
        # 商家描述應維持中文麥當勞
        self.assertEqual(merged_tx.description, "麥當勞")
        # 儲蓄帳戶餘額應還原，信用卡帳戶餘額應扣減
        self.db.refresh(self.savings_acc)
        self.db.refresh(self.card_acc)
        self.assertEqual(self.savings_acc.balance, initial_savings_bal)
        self.assertEqual(self.card_acc.balance, initial_card_bal - 150.0)

    def test_notification_with_nbsp(self):
        # 測試推播中包含不可見 non-breaking space (\xa0) 的解析容錯
        text = "【信用卡刷卡交易】約NT$205元\n卡號末四碼 1234 於 11月09日 20:18\xa0在 麥當勞交易。"
        res = parse_notification_text(text, app="國泰世華")
        self.assertEqual(res["amount"], 205.0)
        self.assertEqual(res["merchant"], "麥當勞")
        self.assertEqual(res["card_name"], "國泰世華 1234")

    def test_multi_card_apple_pay_and_swipe_disambiguation(self):
        # 使用者擁有多張信用卡（國泰 CUBE 1234、星展 eco 2459）與多個銀行帳戶，且設定了泛用 Apple Pay / 實體刷卡規則
        import json
        from app.services.accounting_service import save_setting
        from app.services.onboarding_service import SETTING_PAYMENT_METHODS

        dbs_card = Account(
            user_id=1,
            name="星展 eco 永續卡",
            account_type="CREDIT",
            balance=0.0,
            account_number="2459",
            is_dbs_default_debit=False,
        )
        line_bank_acc = Account(
            user_id=1,
            name="玉山銀行帳戶",
            account_type="CHECKING",
            balance=30000.0,
            account_number="7788",
            is_dbs_default_debit=False,
        )
        self.db.add_all([dbs_card, line_bank_acc])
        self.db.commit()
        self.db.refresh(dbs_card)
        self.db.refresh(line_bank_acc)

        payment_methods = [
            {
                "id": "pm_applepay",
                "name": "Apple Pay",
                "icon": "creditcard.fill",
                "account_id": self.card_acc.id,  # 預設綁國泰 CUBE
                "keywords": ["apple pay"],
                "deduct_immediately": False,
                "is_default": True,
            },
            {
                "id": "pm_card",
                "name": "實體刷卡",
                "icon": "creditcard",
                "account_id": self.card_acc.id,
                "keywords": ["刷卡", "信用卡"],
                "deduct_immediately": False,
                "is_default": False,
            },
            {
                "id": "pm_linepay",
                "name": "LINE Pay",
                "icon": "qrcode.viewfinder",
                "account_id": line_bank_acc.id,  # 刻意綁定非預設帳戶「玉山銀行帳戶」以驗證規則真正命中
                "keywords": ["line pay"],
                "deduct_immediately": True,
                "is_default": False,
            },
        ]
        save_setting(
            self.db,
            SETTING_PAYMENT_METHODS,
            json.dumps(payment_methods, ensure_ascii=False),
            user_id=1,
        )
        self.db.commit()

        token = get_or_create_webhook_token(self.db, user_id=self.user.id)

        # 1. Apple Pay 捷徑但內文明確寫了「星展 2459」-> 必須自動辨識改扣星展 eco，不應誤入預設國泰 CUBE
        res_dbs = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "amount": 280,
                "merchant": "無印良品",
                "card": "Apple Pay (星展 2459)",
                "raw_text": "Apple Pay 使用星展 eco 永續卡 **2459 消費 NT$280",
            },
        )
        self.assertEqual(res_dbs.status_code, 200)
        self.assertEqual(res_dbs.json()["account_name"], "星展 eco 永續卡")
        tx1 = self.db.query(Transaction).filter(Transaction.id == res_dbs.json()["transaction_id"]).first()
        self.assertEqual(tx1.account_id, dbs_card.id)

        # 2. 實體刷卡內文提到尾號 2459 -> 即使預設刷卡綁國泰，也應正確扣在星展 eco
        res_swipe_dbs = self.client.post(
            f"/?token={token}",
            json={
                "app": "Wallet",
                "text": "實體刷卡消費 卡號尾號 2459 NT$ 520 於 家樂福",
            },
        )
        self.assertEqual(res_swipe_dbs.status_code, 200)
        self.assertEqual(res_swipe_dbs.json()["account_name"], "星展 eco 永續卡")
        tx2 = self.db.query(Transaction).filter(Transaction.id == res_swipe_dbs.json()["transaction_id"]).first()
        self.assertEqual(tx2.account_id, dbs_card.id)

        # 3. 泛用 LINE Pay 無特定卡片資訊 -> 依支付方式設定扣「玉山銀行帳戶」（非預設台新活儲）
        res_line = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "amount": 135,
                "merchant": "星巴克",
                "app": "LINE Pay",
            },
        )
        self.assertEqual(res_line.status_code, 200)
        self.assertEqual(res_line.json()["account_name"], "玉山銀行帳戶")
        tx3 = self.db.query(Transaction).filter(Transaction.id == res_line.json()["transaction_id"]).first()
        self.assertEqual(tx3.account_id, line_bank_acc.id)

        # 4. 泛用 Apple Pay 完全無任何銀行／卡號線索 -> 退回泛用 Apple Pay 設定帳戶 (國泰 CUBE)
        acc_generic = resolve_target_account(
            self.db,
            user_id=1,
            card_name="Apple Pay",
            app_name="Apple Pay",
            raw_text="Apple Pay 交易 NT$ 99",
        )
        self.assertEqual(acc_generic.id, self.card_acc.id)

    def test_income_keyword_in_notification_triggers_income_tx(self):
        # 1. 純文字解析「入帳」關鍵字與無貨幣符號金額
        parsed_sal = parse_notification_text("台新 Richart 薪資入帳 80,000", app="Richart", title="入帳通知")
        self.assertTrue(parsed_sal["is_income"])
        self.assertFalse(parsed_sal["is_refund"])
        self.assertEqual(parsed_sal["amount"], 80000.0)

        parsed_exp = parse_notification_text("您已於 星巴克 消費 NT$ 135", app="LINE Pay")
        self.assertFalse(parsed_exp["is_income"])

        # 2. Webhook 推播內含「台新」+「入帳」：即使使用者另有「台新」信用卡也應入帳至「台新活儲」並增加餘額
        taishin_card = Account(
            user_id=1,
            name="台新 GoGo 信用卡",
            account_type="CREDIT",
            balance=0.0,
            account_number="9988",
            is_dbs_default_debit=False,
        )
        self.db.add(taishin_card)
        self.db.commit()
        self.db.refresh(taishin_card)

        token = get_or_create_webhook_token(self.db, user_id=self.user.id)
        initial_bal = self.savings_acc.balance

        res1 = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "app": "台新 Richart",
                "title": "活存帳戶入帳通知",
                "text": "台新帳戶轉帳入帳 NT$ 12,500 元，摘要：股息發放",
            },
        )
        self.assertEqual(res1.status_code, 200)
        data1 = res1.json()
        self.assertEqual(data1["account_name"], "台新活儲")
        self.assertEqual(data1["account_balance"], initial_bal + 12500.0)
        tx1 = self.db.query(Transaction).filter(Transaction.id == data1["transaction_id"]).first()
        self.assertEqual(tx1.tx_type, "INCOME")

        # 3. 薪資入帳通知（不帶 NT$ / 元）：應為 INCOME 且自動歸類「薪資收入」
        res2 = self.client.post(
            f"/api/webhook/apple-pay?token={token}",
            json={
                "merchant": "公司薪資入帳",
                "amount": 55000,
            },
        )
        self.assertEqual(res2.status_code, 200)
        data2 = res2.json()
        self.assertEqual(data2["category"], "薪資收入")
        self.assertEqual(data2["account_balance"], initial_bal + 12500.0 + 55000.0)
        tx2 = self.db.query(Transaction).filter(Transaction.id == data2["transaction_id"]).first()
        self.assertEqual(tx2.tx_type, "INCOME")

    def test_taipei_timezone_normalization_and_webhook_datetime(self):
        """驗證 Webhook 與預設交易時間統一換算為台灣時間 (UTC+8)，Z 時區不得被直接剝除而少 8 小時"""
        from datetime import timedelta, timezone
        from app.core.time_utils import taipei_now, to_taipei_naive

        # 1. UTC ISO 字串 ('Z') 應換算為 +8 小時後的台灣時間
        dt_utc = parse_webhook_datetime("2026-12-21T17:14:56Z")
        self.assertEqual(dt_utc, datetime(2026, 12, 22, 1, 14, 56))

        # 2. +08:00 字串應維持台灣時間不重複加減
        dt_tw = parse_webhook_datetime("2026-12-22T01:14:56+08:00")
        self.assertEqual(dt_tw, datetime(2026, 12, 22, 1, 14, 56))

        # 3. 無時區字串視為台灣本地時間
        dt_naive = parse_webhook_datetime("2026-12-22 01:14:56")
        self.assertEqual(dt_naive, datetime(2026, 12, 22, 1, 14, 56))

        # 4. 未傳入日期時，應回傳台灣時間（與 UTC 相比約 +8 小時）
        now_tw = parse_webhook_datetime(None)
        expected_tw = datetime.now(timezone(timedelta(hours=8))).replace(tzinfo=None)
        self.assertLess(abs((now_tw - expected_tw).total_seconds()), 5)
        self.assertLess(abs((taipei_now() - expected_tw).total_seconds()), 5)
        self.assertEqual(to_taipei_naive(datetime(2026, 12, 21, 17, 0, 0, tzinfo=timezone.utc)), datetime(2026, 12, 22, 1, 0, 0))


if __name__ == "__main__":
    unittest.main()
