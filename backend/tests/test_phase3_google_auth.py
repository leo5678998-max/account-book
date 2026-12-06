import os
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool
from fastapi.testclient import TestClient

from app.core.database import Base, get_db
from app.models import User, Account, Transaction
from app.services.accounting_service import save_setting, get_setting
from app.services.auth_service import create_access_token
from app.services.google_auth_service import (
    ACTION_BIND_EXISTING,
    ACTION_CREATE_NEW,
    ACTION_LOGIN_EXISTING,
    create_signed_oauth_state,
    verify_signed_oauth_state,
    decide_google_user_resolution,
    generate_unique_username,
)
from app.main import app


class TestPhase3GoogleAuthPureLogic(unittest.TestCase):
    """純商業邏輯單元測試：OAuth State 簽章驗證與帳號綁定決策"""

    def test_signed_oauth_state_valid_tampered_and_expired(self):
        secret = "unit_test_secret_123"
        state = create_signed_oauth_state(secret, "https://example.com/cb", bind_user_id=1, ttl_seconds=300)
        decoded = verify_signed_oauth_state(secret, state)
        self.assertIsNotNone(decoded)
        self.assertEqual(decoded["bind_uid"], 1)
        self.assertEqual(decoded["redirect_uri"], "https://example.com/cb")

        # 竄改簽章應回傳 None
        self.assertIsNone(verify_signed_oauth_state(secret, state + "tamper"))

        # 過期權杖應回傳 None
        expired = create_signed_oauth_state(secret, "https://example.com/cb", ttl_seconds=-10)
        self.assertIsNone(verify_signed_oauth_state(secret, expired))

    def test_decide_google_user_resolution_owner_imap_and_new_tenant(self):
        existing_users = [
            {"id": 1, "username": "admin", "email": None, "google_sub": None}
        ]
        # 1. 信箱與 User 1 之 IMAP_EMAIL 吻合 -> 自動無縫綁定至 User 1
        d_owner = decide_google_user_resolution(
            google_sub="sub_owner_001",
            email="leo5678998@gmail.com",
            existing_users=existing_users,
            owner_imap_email="leo5678998@gmail.com",
        )
        self.assertEqual(d_owner["action"], ACTION_BIND_EXISTING)
        self.assertEqual(d_owner["target_user_id"], 1)

        # 2. 第二位不同 Gmail 使用者 -> 建立全新隔離帳號 (CREATE_NEW)
        d_friend = decide_google_user_resolution(
            google_sub="sub_alice_999",
            email="alice@gmail.com",
            existing_users=existing_users,
            owner_imap_email="leo5678998@gmail.com",
        )
        self.assertEqual(d_friend["action"], ACTION_CREATE_NEW)

        # 3. 已綁定 google_sub 再次登入 -> 直接登入既有帳號 (LOGIN_EXISTING)
        bound_users = [
            {"id": 1, "username": "admin", "email": "leo5678998@gmail.com", "google_sub": "sub_owner_001"}
        ]
        d_relogin = decide_google_user_resolution(
            google_sub="sub_owner_001",
            email="leo5678998@gmail.com",
            existing_users=bound_users,
        )
        self.assertEqual(d_relogin["action"], ACTION_LOGIN_EXISTING)
        self.assertEqual(d_relogin["target_user_id"], 1)

    def test_generate_unique_username(self):
        name1 = generate_unique_username("alice@gmail.com", ["admin"])
        self.assertEqual(name1, "alice@gmail.com")
        name2 = generate_unique_username("alice@gmail.com", ["alice@gmail.com"])
        self.assertEqual(name2, "alice")


class TestPhase3MultiTenantAndGoogleCallbackIntegration(unittest.TestCase):
    """整合測試：Google OAuth Deep Link 回調、既有主帳本綁定、多租戶設定隔離與隱私鎖"""

    def setUp(self):
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        self.owner = User(id=1, username="admin", password_hash="dummy", display_name="Leo")
        self.owner_acc = Account(id=1, user_id=1, name="星展主力活存", account_type="SAVINGS", balance=88000.0)
        self.owner_tx = Transaction(id=1, user_id=1, account_id=1, amount=250.0, tx_type="EXPENSE", category="飲食", description="早午餐")
        self.db.add_all([self.owner, self.owner_acc, self.owner_tx])
        save_setting(self.db, "IMAP_EMAIL", "leo5678998@gmail.com", user_id=1)
        save_setting(self.db, "GOOGLE_CLIENT_ID", "mock_cid.apps.googleusercontent.com", user_id=1)
        save_setting(self.db, "GOOGLE_CLIENT_SECRET", "mock_csecret", user_id=1)
        self.db.commit()

        def override_get_db():
            db = self.Session()
            try:
                yield db
            finally:
                db.close()

        app.dependency_overrides[get_db] = override_get_db
        self.client = TestClient(app)

    def tearDown(self):
        app.dependency_overrides.clear()
        self.db.close()

    @patch("app.routers.auth.exchange_google_code_for_profile")
    def test_owner_auto_bind_and_second_tenant_isolation(self, mock_exchange):
        # 1. 發起 Google 登入取得 state
        r_start = self.client.get("/api/auth/google/login/start", follow_redirects=False)
        self.assertIn(r_start.status_code, (302, 307))
        loc = r_start.headers["location"]
        self.assertIn("accounts.google.com", loc)
        import urllib.parse
        qs = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
        state_tok = qs["state"][0]

        # 2. 擁有者 leo5678998@gmail.com 完成回調 -> 應無縫綁定至 User ID = 1，保留 88000 存款與既有明細
        mock_exchange.return_value = {
            "sub": "google_sub_leo",
            "email": "leo5678998@gmail.com",
            "name": "Leo Chen",
            "picture": "https://example.com/leo.png",
        }
        r_cb1 = self.client.get(
            f"/api/auth/google/callback?code=fake_code_1&state={state_tok}",
            follow_redirects=False,
        )
        self.assertIn(r_cb1.status_code, (302, 307))
        deep_link_1 = r_cb1.headers["location"]
        self.assertTrue(deep_link_1.startswith("heroaccountbook://oauth-callback?"))
        cb1_qs = urllib.parse.parse_qs(urllib.parse.urlparse(deep_link_1).query)
        leo_jwt = cb1_qs["token"][0]
        self.assertEqual(cb1_qs["is_new_user"][0], "false")

        r_me_leo = self.client.get("/api/auth/me", headers={"Authorization": f"Bearer {leo_jwt}"})
        self.assertEqual(r_me_leo.json()["id"], 1)
        self.assertTrue(r_me_leo.json()["google_linked"])

        # 3. 第二位使用者 friend@gmail.com 登入 -> 應建立 User ID = 2，與 User 1 完全隔離且儲存設定不衝突
        r_start2 = self.client.get("/api/auth/google/login/start", follow_redirects=False)
        state_tok2 = urllib.parse.parse_qs(urllib.parse.urlparse(r_start2.headers["location"]).query)["state"][0]
        mock_exchange.return_value = {
            "sub": "google_sub_friend",
            "email": "friend@gmail.com",
            "name": "Friend User",
            "picture": "",
        }
        r_cb2 = self.client.get(
            f"/api/auth/google/callback?code=fake_code_2&state={state_tok2}",
            follow_redirects=False,
        )
        cb2_qs = urllib.parse.parse_qs(urllib.parse.urlparse(r_cb2.headers["location"]).query)
        friend_jwt = cb2_qs["token"][0]
        self.assertEqual(cb2_qs["is_new_user"][0], "true")

        friend_headers = {"Authorization": f"Bearer {friend_jwt}"}
        r_me_friend = self.client.get("/api/auth/me", headers=friend_headers)
        self.assertEqual(r_me_friend.json()["id"], 2)

        # User 2 看不到 User 1 的交易，且可獨立儲存自己的 GEMINI_API_KEY 不報 UNIQUE 錯誤
        r_friend_txs = self.client.get("/api/transactions", headers=friend_headers)
        self.assertEqual(len(r_friend_txs.json()), 0)

        r_save_s2 = self.client.post(
            "/api/settings",
            json={"gemini_api_key": "friend_own_key_999", "monthly_salary": 45000},
            headers=friend_headers,
        )
        self.assertEqual(r_save_s2.status_code, 200)
        self.assertEqual(get_setting(self.db, "GEMINI_API_KEY", "", user_id=2), "friend_own_key_999")

        # 4. 主管理員開啟「多使用者隱私鎖 (strict_multi_user_auth)」後，未帶 Token 請求嚴格攔截回傳 401
        r_lock = self.client.post(
            "/api/auth/security-mode",
            json={"strict_multi_user_auth": True},
            headers={"Authorization": f"Bearer {leo_jwt}"},
        )
        self.assertEqual(r_lock.status_code, 200)

        r_unauth = self.client.get("/api/accounts")
        self.assertEqual(r_unauth.status_code, 401)

        r_leo_accs = self.client.get("/api/accounts", headers={"Authorization": f"Bearer {leo_jwt}"})
        self.assertEqual(r_leo_accs.status_code, 200)
        self.assertEqual(r_leo_accs.json()[0]["balance"], 88000.0)

    @patch("app.routers.auth.ALLOW_GUEST_LOGIN", True)
    @patch("app.routers.auth.exchange_google_code_for_profile")
    def test_guest_isolated_account_and_upgrade_to_gmail(self, mock_exchange):
        import urllib.parse

        # 1. Guest 一鍵體驗登入：建立隔離帳本 (is_guest=True)，看不到主帳號任何交易
        r_guest = self.client.post("/api/auth/guest")
        self.assertEqual(r_guest.status_code, 200)
        guest_data = r_guest.json()
        guest_jwt = guest_data["access_token"]
        guest_user = guest_data["user"]
        self.assertTrue(guest_user["is_guest"])
        self.assertTrue(guest_user["username"].startswith("guest_"))
        guest_id = guest_user["id"]
        self.assertNotEqual(guest_id, 1)

        guest_headers = {"Authorization": f"Bearer {guest_jwt}"}
        r_guest_accs = self.client.get("/api/accounts", headers=guest_headers)
        self.assertEqual(r_guest_accs.status_code, 200)
        self.assertEqual(len(r_guest_accs.json()), 1)
        guest_acc_id = r_guest_accs.json()[0]["id"]

        r_guest_txs = self.client.get("/api/transactions", headers=guest_headers)
        self.assertEqual(len(r_guest_txs.json()), 0)

        # 2. Guest 在體驗期間新增一筆消費 NT$ 320
        r_tx = self.client.post(
            "/api/transactions",
            json={
                "amount": 320,
                "tx_type": "EXPENSE",
                "account_id": guest_acc_id,
                "category": "飲食",
                "description": "訪客測試咖啡",
            },
            headers=guest_headers,
        )
        self.assertEqual(r_tx.status_code, 200)

        # 3. Guest 點擊「綁定 Google 帳號轉正」-> 資料 100% 保留並轉為正式 Gmail 帳號 (is_guest=False)
        r_bind_start = self.client.get(
            f"/api/auth/google/login/start?bind_token={guest_jwt}",
            follow_redirects=False,
        )
        state_bind = urllib.parse.parse_qs(urllib.parse.urlparse(r_bind_start.headers["location"]).query)["state"][0]
        mock_exchange.return_value = {
            "sub": "google_sub_upgraded_guest",
            "email": "guest_upgraded@gmail.com",
            "name": "Upgraded Guest",
            "picture": "https://example.com/u.png",
        }
        r_cb = self.client.get(
            f"/api/auth/google/callback?code=fake_upgrade&state={state_bind}",
            follow_redirects=False,
        )
        cb_qs = urllib.parse.parse_qs(urllib.parse.urlparse(r_cb.headers["location"]).query)
        upgraded_jwt = cb_qs["token"][0]

        r_me = self.client.get("/api/auth/me", headers={"Authorization": f"Bearer {upgraded_jwt}"})
        self.assertEqual(r_me.status_code, 200)
        me_json = r_me.json()
        self.assertEqual(me_json["id"], guest_id)
        self.assertFalse(me_json["is_guest"])
        self.assertTrue(me_json["google_linked"])
        self.assertEqual(me_json["email"], "guest_upgraded@gmail.com")
        self.assertEqual(me_json["display_name"], "Upgraded Guest")

        # 確認轉正後的交易紀錄依然完整保留
        r_after_txs = self.client.get("/api/transactions", headers={"Authorization": f"Bearer {upgraded_jwt}"})
        self.assertEqual(len(r_after_txs.json()), 1)
        self.assertEqual(r_after_txs.json()[0]["description"], "訪客測試咖啡")


if __name__ == "__main__":
    unittest.main()
