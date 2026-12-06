import os
import sys
import unittest
from datetime import datetime, timedelta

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
from app.services.rate_limiter import InMemoryRateLimiter, rate_limiter
from app.services.scheduler import cleanup_stale_guest_users
from app.services.secret_crypto import (
    SECRET_CIPHER_PREFIX,
    decrypt_secret,
    encrypt_secret,
    is_masked_or_encrypted_placeholder,
    mask_secret_value,
)


class TestP1SecurityCryptoAndRateLimits(unittest.TestCase):
    def setUp(self):
        rate_limiter.reset()
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

        self.owner = User(id=1, username="admin", password_hash="x", email="owner@gmail.com")
        self.user2 = User(id=2, username="member2", password_hash="x", email="member2@gmail.com")
        self.db.add_all([self.owner, self.user2])
        self.db.commit()

        def override_get_db():
            s = self.Session()
            try:
                yield s
            finally:
                s.close()

        app.dependency_overrides[get_db] = override_get_db
        self.client = TestClient(app)

    def tearDown(self):
        rate_limiter.reset()
        app.dependency_overrides.clear()
        self.db.close()
        Base.metadata.drop_all(bind=self.engine)

    def test_secret_crypto_roundtrip_and_legacy_plaintext(self):
        seed = "test_seed_key_123"
        cipher = encrypt_secret("AIzaSySecretDemoKey9988", seed)
        self.assertTrue(cipher.startswith(SECRET_CIPHER_PREFIX))
        self.assertNotIn("AIzaSySecretDemoKey9988", cipher)
        self.assertEqual(decrypt_secret(cipher, seed), "AIzaSySecretDemoKey9988")

        # 舊版明文無前綴資料應向下相容直接回傳
        self.assertEqual(decrypt_secret("legacy_plain_pwd", seed), "legacy_plain_pwd")
        self.assertEqual(mask_secret_value("AIzaSySecretDemoKey9988"), "AIza****88")
        self.assertEqual(mask_secret_value("A1234"), "******")
        self.assertTrue(is_masked_or_encrypted_placeholder("AIza****88"))
        self.assertTrue(is_masked_or_encrypted_placeholder(cipher))
        self.assertFalse(is_masked_or_encrypted_placeholder("AIzaRealNewKey123456"))

    def test_byok_secrets_encrypted_at_rest_and_masked_in_api(self):
        # 1. User 2 透過 POST /api/settings 存入自己的 BYOK Gemini Key 與 16 碼 Gmail 密碼
        u2_jwt = create_access_token(self.db, user_id=2, username="member2")
        headers = {"Authorization": f"Bearer {u2_jwt}"}

        r_save = self.client.post(
            "/api/settings",
            json={
                "gemini_api_key": "AIzaRealUser2SecretKey99",
                "imap_email": "member2@gmail.com",
                "imap_app_password": "abcd efgh ijkl mnop",
                "id_card_password": "A123456789",
            },
            headers=headers,
        )
        self.assertEqual(r_save.status_code, 200)

        # 2. 資料庫底層密文不可為明文
        row_gemini = self.db.query(SystemSetting).filter(SystemSetting.key == "u2:GEMINI_API_KEY").first()
        row_imap = self.db.query(SystemSetting).filter(SystemSetting.key == "u2:IMAP_APP_PASSWORD").first()
        self.assertIsNotNone(row_gemini)
        self.assertTrue(row_gemini.value.startswith(SECRET_CIPHER_PREFIX))
        self.assertNotIn("AIzaRealUser2SecretKey99", row_gemini.value)
        self.assertTrue(row_imap.value.startswith(SECRET_CIPHER_PREFIX))

        # 3. 內部服務 get_setting 應透明解密供 AI / IMAP 使用
        self.assertEqual(get_setting(self.db, "GEMINI_API_KEY", "", user_id=2), "AIzaRealUser2SecretKey99")
        self.assertEqual(get_setting(self.db, "IMAP_APP_PASSWORD", "", user_id=2), "abcd efgh ijkl mnop")

        # 4. GET /api/settings 僅回傳遮罩字串，不可洩漏明文，且非管理者隱藏 global client_id
        save_setting(self.db, "GOOGLE_CLIENT_ID", "global-client-id-001", user_id=1)
        self.db.commit()

        r_get = self.client.get("/api/settings", headers=headers)
        self.assertEqual(r_get.status_code, 200)
        body = r_get.json()
        self.assertTrue(body["has_gemini_api_key"])
        self.assertEqual(body["gemini_api_key"], "AIza****99")
        self.assertEqual(body["imap_app_password"], "abcd****op")
        self.assertEqual(body["id_card_password"], "A123****89")
        self.assertIsNone(body["google_client_id"])

        # 5. 若前端誤將遮罩字串打回 POST /api/settings，不得覆蓋真實密鑰
        r_resave = self.client.post(
            "/api/settings",
            json={"gemini_api_key": "AIza****99", "imap_app_password": "******"},
            headers=headers,
        )
        self.assertEqual(r_resave.status_code, 200)
        self.db.expire_all()
        self.assertEqual(get_setting(self.db, "GEMINI_API_KEY", "", user_id=2), "AIzaRealUser2SecretKey99")
        self.assertEqual(get_setting(self.db, "IMAP_APP_PASSWORD", "", user_id=2), "abcd efgh ijkl mnop")

    def test_rate_limiter_pure_logic_and_endpoint_429(self):
        limiter = InMemoryRateLimiter()
        self.assertTrue(limiter.check_and_record("auth", "1.2.3.4", max_requests=2, window_seconds=60, now_ts=100.0))
        self.assertTrue(limiter.check_and_record("auth", "1.2.3.4", max_requests=2, window_seconds=60, now_ts=110.0))
        self.assertFalse(limiter.check_and_record("auth", "1.2.3.4", max_requests=2, window_seconds=60, now_ts=120.0))
        # 視窗過期後應恢復放行
        self.assertTrue(limiter.check_and_record("auth", "1.2.3.4", max_requests=2, window_seconds=60, now_ts=161.0))

        # 驗證端點超過 30 次/分鐘觸發 429 Too Many Requests
        for _ in range(30):
            r = self.client.post("/api/auth/guest")
            self.assertEqual(r.status_code, 403)
        r_blocked = self.client.post("/api/auth/guest")
        self.assertEqual(r_blocked.status_code, 429)

    def test_cleanup_stale_guest_users(self):
        old_guest = User(
            id=10,
            username="guest_old",
            password_hash="x",
            is_guest=True,
            created_at=datetime.utcnow() - timedelta(days=45),
        )
        fresh_guest = User(
            id=11,
            username="guest_fresh",
            password_hash="x",
            is_guest=True,
            created_at=datetime.utcnow() - timedelta(days=2),
        )
        linked_old_guest = User(
            id=12,
            username="guest_linked",
            password_hash="x",
            is_guest=True,
            google_sub="sub_123",
            email="linked@gmail.com",
            created_at=datetime.utcnow() - timedelta(days=60),
        )
        self.db.add_all([old_guest, fresh_guest, linked_old_guest])
        self.db.commit()

        old_acc = Account(user_id=10, name="Old Guest Acc", account_type="SAVINGS", balance=100.0)
        self.db.add(old_acc)
        self.db.commit()
        self.db.add(Transaction(user_id=10, account_id=old_acc.id, amount=50.0, tx_type="EXPENSE", category="飲食"))
        self.db.commit()

        cleaned = cleanup_stale_guest_users(self.db, max_age_days=30)
        self.assertEqual(cleaned, 1)
        self.assertIsNone(self.db.query(User).filter(User.id == 10).first())
        self.assertEqual(self.db.query(Account).filter(Account.user_id == 10).count(), 0)
        self.assertEqual(self.db.query(Transaction).filter(Transaction.user_id == 10).count(), 0)
        self.assertIsNotNone(self.db.query(User).filter(User.id == 11).first())
        self.assertIsNotNone(self.db.query(User).filter(User.id == 12).first())


if __name__ == "__main__":
    unittest.main()
