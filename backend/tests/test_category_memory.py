import os
import sys
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.database import Base, get_db
from app.main import app
from app.models import Account, User
from app.services.auth_service import create_access_token
from app.services.category_memory_service import (
    normalize_merchant_rule_key,
    resolve_learned_category_from_rules,
    upsert_learned_category_rule,
)
from app.services.webhook_service import get_or_create_webhook_token


class TestCategoryMemoryPureLogic(unittest.TestCase):
    """純商業邏輯單元測試（無 DB 相依）"""

    def test_normalize_and_resolve_with_prefixes_and_notes(self):
        self.assertEqual(normalize_merchant_rule_key(" [退款] Starbucks - Apple Pay "), "starbucks - apple pay")

        rules = {}
        rules, changed = upsert_learned_category_rule(rules, "阿明早午餐 - Apple Pay", "聚餐應酬")
        self.assertTrue(changed)
        self.assertEqual(rules["阿明早午餐 - apple pay"], "聚餐應酬")
        self.assertEqual(rules["阿明早午餐"], "聚餐應酬")

        # 相同商家即使不帶後綴或換其他大小寫，依然命中記憶分類
        self.assertEqual(resolve_learned_category_from_rules(rules, "阿明早午餐"), "聚餐應酬")
        self.assertEqual(resolve_learned_category_from_rules(rules, "阿明早午餐 信義店"), "聚餐應酬")

    def test_ignored_generic_placeholders_are_never_memorized(self):
        rules, changed = upsert_learned_category_rule({}, "Apple Pay 快速交易", "飲食")
        self.assertFalse(changed)
        self.assertEqual(rules, {})

        rules, changed = upsert_learned_category_rule({}, "  ", "交通")
        self.assertFalse(changed)
        self.assertEqual(rules, {})


class TestCategoryMemoryEndToEnd(unittest.TestCase):
    """整合測試：使用者編輯交易分類後，Webhook、AI 單據規則查詢與多租戶隔離"""

    def setUp(self):
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        self.user1 = User(id=1, username="user_one", password_hash="x")
        self.user2 = User(id=2, username="user_two", password_hash="x")
        self.acc1 = Account(id=1, user_id=1, name="台新 Richart", account_type="SAVINGS", balance=50000.0, is_dbs_default_debit=True)
        self.acc2 = Account(id=2, user_id=2, name="星展活存", account_type="SAVINGS", balance=50000.0, is_dbs_default_debit=True)
        self.db.add_all([self.user1, self.user2, self.acc1, self.acc2])
        self.db.commit()

        def override_get_db():
            db_session = self.Session()
            try:
                yield db_session
            finally:
                db_session.close()

        app.dependency_overrides[get_db] = override_get_db
        self.client = TestClient(app)
        self.headers1 = {"Authorization": f"Bearer {create_access_token(self.db, 1, 'user_one')}"}
        self.headers2 = {"Authorization": f"Bearer {create_access_token(self.db, 2, 'user_two')}"}

    def tearDown(self):
        app.dependency_overrides.clear()
        self.db.close()
        Base.metadata.drop_all(bind=self.engine)

    def test_edit_transaction_category_memorizes_for_next_webhook_and_api(self):
        # 1. User 1 收到一筆未知店家推播，預設分類為「其他」
        wh_tok1 = get_or_create_webhook_token(self.db, user_id=1)
        res1 = self.client.post(
            f"/api/webhook/apple-pay?token={wh_tok1}",
            json={"amount": 180, "merchant": "謎之選物工坊"},
        )
        self.assertEqual(res1.status_code, 200)
        self.assertEqual(res1.json()["category"], "其他")
        tx1_id = res1.json()["transaction_id"]

        # 2. User 1 手動編輯這筆交易的分類為「娛樂休閒」
        upd = self.client.put(
            f"/api/transactions/{tx1_id}",
            headers=self.headers1,
            json={
                "amount": 180,
                "tx_type": "EXPENSE",
                "account_id": 1,
                "category": "娛樂休閒",
                "description": "謎之選物工坊",
            },
        )
        self.assertEqual(upd.status_code, 200)
        self.assertEqual(upd.json()["category"], "娛樂休閒")

        # 3. 驗證 GET /api/transactions/category-rules 已記錄 User 1 的記憶規則
        rules_res1 = self.client.get("/api/transactions/category-rules", headers=self.headers1)
        self.assertEqual(rules_res1.status_code, 200)
        self.assertEqual(rules_res1.json()["rules"].get("謎之選物工坊"), "娛樂休閒")

        # 4. 驗證多租戶隔離：User 2 不應受到 User 1 的分類記憶影響
        rules_res2 = self.client.get("/api/transactions/category-rules", headers=self.headers2)
        self.assertEqual(rules_res2.status_code, 200)
        self.assertEqual(rules_res2.json()["rules"], {})

        # 5. 下一次相同的消費進來，需直接套用記憶分類「娛樂休閒」
        res2 = self.client.post(
            f"/api/webhook/apple-pay?token={wh_tok1}",
            json={"amount": 220, "merchant": "謎之選物工坊"},
        )
        self.assertEqual(res2.status_code, 200)
        self.assertEqual(res2.json()["category"], "娛樂休閒")

        # 6. 若使用者再次改為「飲食」，規則應覆寫為最新分類
        tx2_id = res2.json()["transaction_id"]
        upd2 = self.client.put(
            f"/api/transactions/{tx2_id}",
            headers=self.headers1,
            json={
                "amount": 220,
                "tx_type": "EXPENSE",
                "account_id": 1,
                "category": "飲食",
                "description": "謎之選物工坊",
            },
        )
        self.assertEqual(upd2.status_code, 200)
        res3 = self.client.post(
            f"/api/webhook/apple-pay?token={wh_tok1}",
            json={"amount": 150, "merchant": "謎之選物工坊"},
        )
        self.assertEqual(res3.status_code, 200)
        self.assertEqual(res3.json()["category"], "飲食")

        # 7. User 2 同店家仍回落預設「其他」
        wh_tok2 = get_or_create_webhook_token(self.db, user_id=2)
        res_u2 = self.client.post(
            f"/api/webhook/apple-pay?token={wh_tok2}",
            json={"amount": 150, "merchant": "謎之選物工坊"},
        )
        self.assertEqual(res_u2.status_code, 200)
        self.assertEqual(res_u2.json()["category"], "其他")

        # 8. 即使商家命中系統內建關鍵字（例如「星巴克」預設「飲食」），使用者修改後記憶規則仍優先覆寫
        res_sb1 = self.client.post(
            f"/api/webhook/apple-pay?token={wh_tok1}",
            json={"amount": 165, "merchant": "星巴克"},
        )
        self.assertEqual(res_sb1.status_code, 200)
        self.assertEqual(res_sb1.json()["category"], "飲食")
        sb_tx_id = res_sb1.json()["transaction_id"]

        self.client.put(
            f"/api/transactions/{sb_tx_id}",
            headers=self.headers1,
            json={
                "amount": 165,
                "tx_type": "EXPENSE",
                "account_id": 1,
                "category": "社交禮品",
                "description": "星巴克",
            },
        )
        res_sb2 = self.client.post(
            f"/api/webhook/apple-pay?token={wh_tok1}",
            json={"amount": 195, "merchant": "星巴克 南西門市"},
        )
        self.assertEqual(res_sb2.status_code, 200)
        self.assertEqual(res_sb2.json()["category"], "社交禮品")


if __name__ == "__main__":
    unittest.main()
