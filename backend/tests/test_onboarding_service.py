import os
import sys
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool
from fastapi.testclient import TestClient

from app.core.database import Base, get_db
from app.models import User, Account
from app.services.auth_service import create_access_token
from app.services.onboarding_service import (
    APP_MODE_EXPENSE_ONLY,
    APP_MODE_FULL_ASSET,
    DEFAULT_VIRTUAL_LEDGER_NAME,
    normalize_app_mode,
    build_default_payment_methods,
    sanitize_payment_methods_payload,
    match_payment_method_account_id,
)
from app.main import app


class TestOnboardingPureLogic(unittest.TestCase):
    """純商業邏輯單元測試（零資料庫相依）"""

    def test_normalize_app_mode(self):
        self.assertEqual(normalize_app_mode("expense_only"), APP_MODE_EXPENSE_ONLY)
        self.assertEqual(normalize_app_mode("FULL_ASSET"), APP_MODE_FULL_ASSET)
        with self.assertRaises(ValueError):
            normalize_app_mode("INVALID_MODE")

    def test_build_default_payment_methods_prefers_cash_account(self):
        accounts = [
            {"id": 10, "name": "台新 Richart", "account_type": "SAVINGS"},
            {"id": 20, "name": "錢包 (現金)", "account_type": "CASH"},
        ]
        defaults = build_default_payment_methods(accounts, fallback_account_id=10)
        cash_pm = next(m for m in defaults if m["id"] == "pm_cash")
        line_pm = next(m for m in defaults if m["id"] == "pm_linepay")
        self.assertEqual(cash_pm["account_id"], 20)
        self.assertEqual(line_pm["account_id"], 10)

    def test_sanitize_payment_methods_fallback_and_default(self):
        valid_map = {1: "台新活存", 2: "星展活存"}
        raw = [
            {"id": "custom_1", "name": "LINE Pay", "account_id": 999, "keywords": ["line pay", "LINE PAY"]},
            {"id": "custom_2", "name": "街口支付", "account_id": 2, "is_default": False},
        ]
        cleaned = sanitize_payment_methods_payload(raw, valid_map, fallback_account_id=1)
        self.assertEqual(len(cleaned), 2)
        self.assertEqual(cleaned[0]["account_id"], 1)  # 999 不存在，自動回退至 1
        self.assertEqual(len(cleaned[0]["keywords"]), 1)  # 不分大小寫去重
        self.assertTrue(cleaned[0]["is_default"])  # 自動補齊第一筆為預設

    def test_match_payment_method_longest_keyword_wins(self):
        mappings = [
            {"id": "p1", "name": "Apple Pay", "account_id": 1, "keywords": ["apple pay"]},
            {"id": "p2", "name": "Apple Pay 國泰", "account_id": 2, "keywords": ["國泰 cube", "8899"]},
            {"id": "p3", "name": "LINE Pay", "account_id": 3, "keywords": ["line pay"]},
        ]
        # 精準關鍵字命中長詞
        self.assertEqual(
            match_payment_method_account_id(mappings, card_or_method_name="Apple Pay 國泰 CUBE"),
            2,
        )
        # App 名稱命中 LINE Pay
        self.assertEqual(
            match_payment_method_account_id(mappings, app_name="LINE Pay"),
            3,
        )
        # 一般 Apple Pay 命中 1
        self.assertEqual(
            match_payment_method_account_id(mappings, card_or_method_name="Apple Pay"),
            1,
        )


class TestOnboardingEndpointsAndWebhookIntegration(unittest.TestCase):
    """整合測試：Onboarding API、極簡模式預設總帳與 Webhook 支付方式精準扣款"""

    def setUp(self):
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        self.user = User(id=1, username="hero_user", password_hash="dummy_hash")
        self.db.add(self.user)
        self.db.commit()

        def override_get_db():
            db = self.Session()
            try:
                yield db
            finally:
                db.close()

        app.dependency_overrides[get_db] = override_get_db
        self.client = TestClient(app)
        self.token = create_access_token(self.db, self.user.id, self.user.username)
        self.headers = {"Authorization": f"Bearer {self.token}"}

    def tearDown(self):
        app.dependency_overrides.clear()
        self.db.close()

    def test_expense_only_mode_auto_creates_virtual_ledger(self):
        res = self.client.post(
            "/api/onboarding/mode",
            json={"app_mode": "EXPENSE_ONLY"},
            headers=self.headers,
        )
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertTrue(body["onboarding_completed"])
        self.assertEqual(body["app_mode"], "EXPENSE_ONLY")
        self.assertIsNotNone(body["default_ledger_account_id"])

        accs = self.db.query(Account).filter(Account.user_id == 1).all()
        self.assertEqual(len(accs), 1)
        self.assertEqual(accs[0].name, DEFAULT_VIRTUAL_LEDGER_NAME)

    def test_complete_onboarding_and_webhook_payment_method_routing(self):
        acc_dbs = Account(user_id=1, name="星展活存", account_type="SAVINGS", balance=50000.0, is_dbs_default_debit=True)
        acc_taishin = Account(user_id=1, name="台新 Richart", account_type="SAVINGS", balance=20000.0, is_dbs_default_debit=False)
        self.db.add_all([acc_dbs, acc_taishin])
        self.db.commit()
        self.db.refresh(acc_dbs)
        self.db.refresh(acc_taishin)

        complete_payload = {
            "app_mode": "FULL_ASSET",
            "monthly_salary": 68000,
            "salary_pay_day": 5,
            "auto_salary_income": False,
            "payment_methods": [
                {
                    "id": "pm_linepay",
                    "name": "LINE Pay",
                    "icon": "qrcode.viewfinder",
                    "account_id": acc_taishin.id,
                    "keywords": ["line pay", "linepay"],
                    "deduct_immediately": True,
                    "is_default": True,
                },
                {
                    "id": "pm_applepay",
                    "name": "Apple Pay",
                    "icon": "creditcard.fill",
                    "account_id": acc_dbs.id,
                    "keywords": ["apple pay"],
                    "deduct_immediately": True,
                    "is_default": False,
                },
            ],
        }
        r_done = self.client.post("/api/onboarding/complete", json=complete_payload, headers=self.headers)
        self.assertEqual(r_done.status_code, 200)
        self.assertTrue(r_done.json()["onboarding_completed"])

        # 取得使用者專屬 Webhook 金鑰並觸發 LINE Pay 推播 Webhook：即使預設扣款帳戶是星展，也必須精準扣在綁定的「台新 Richart」！
        r_tok = self.client.get("/api/webhook/token", headers=self.headers)
        self.assertEqual(r_tok.status_code, 200)
        webhook_tok = r_tok.json()["webhook_token"]

        r_wh = self.client.post(
            f"/api/webhook/apple-pay?token={webhook_tok}",
            json={
                "amount": 180,
                "merchant": "路易莎咖啡",
                "app": "LINE Pay",
            },
        )
        self.assertEqual(r_wh.status_code, 200)
        wh_data = r_wh.json()
        self.assertEqual(wh_data["account_name"], "台新 Richart")
        self.assertEqual(wh_data["account_balance"], 19820.0)

    def test_complete_onboarding_saves_ai_imap_and_pdf_passwords(self):
        payload = {
            "app_mode": "EXPENSE_ONLY",
            "gemini_api_key": "test-gemini-key-123",
            "imap_email": "hero@gmail.com",
            "imap_app_password": "abcd efgh ijkl mnop",
            "id_card_password": "A123456789",
            "dbs_pdf_password": "01018899",
        }
        r1 = self.client.post("/api/onboarding/complete", json=payload, headers=self.headers)
        self.assertEqual(r1.status_code, 200)
        body1 = r1.json()
        self.assertTrue(body1["has_gemini_api_key"])
        self.assertTrue(body1["is_imap_configured"])
        self.assertEqual(body1["imap_email"], "hero@gmail.com")
        self.assertTrue(body1["has_pdf_password"])

        # 二次開啟精靈留空送出時，不得覆蓋清空既有金鑰與密碼
        r2 = self.client.post(
            "/api/onboarding/complete",
            json={"app_mode": "EXPENSE_ONLY", "gemini_api_key": ""},
            headers=self.headers,
        )
        self.assertEqual(r2.status_code, 200)
        body2 = r2.json()
        self.assertTrue(body2["has_gemini_api_key"])
        self.assertTrue(body2["is_imap_configured"])
        self.assertTrue(body2["has_pdf_password"])


if __name__ == "__main__":
    unittest.main()
