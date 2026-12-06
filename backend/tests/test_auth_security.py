import unittest
from fastapi.testclient import TestClient
from backend.app.main import app
from backend.app.routers import auth


class TestAuthSecurity(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app)

    def test_api_docs_hidden_by_default(self):
        """驗證外網 API 規格與文件預設隱藏以提升資安"""
        resp_docs = self.client.get("/docs")
        self.assertEqual(resp_docs.status_code, 404, "Swagger /docs 應預設回傳 404 隱藏")

        resp_redoc = self.client.get("/redoc")
        self.assertEqual(resp_redoc.status_code, 404, "Redoc 應預設回傳 404 隱藏")

        resp_openapi = self.client.get("/openapi.json")
        self.assertEqual(resp_openapi.status_code, 404, "openapi.json 應預設回傳 404 隱藏")

    def test_auth_config_endpoint(self):
        """驗證取得認證公開配置端點正常回應（預設僅開放 Google OAuth 與強制多租戶鎖）"""
        resp = self.client.get("/api/auth/config")
        self.assertEqual(resp.status_code, 200)
        data = resp.json()
        self.assertIn("allow_registration", data)
        self.assertFalse(data["allow_registration"], "預設應關閉公開註冊")
        self.assertFalse(data["allow_guest_login"], "預設應關閉 Guest 訪客登入")
        self.assertFalse(data["allow_password_login"], "預設應停用帳號密碼登入，僅開放 Google OAuth")
        self.assertTrue(data["strict_multi_user_auth"], "預設應開啟多租戶強制登入鎖")

    def test_public_registration_disabled(self):
        """驗證當公開註冊關閉時，呼叫註冊 API 會回傳 403 Forbidden"""
        auth.ALLOW_REGISTRATION = False
        resp = self.client.post("/api/auth/register", json={
            "username": "hacker_test",
            "password": "password123",
            "display_name": "Hacker"
        })
        self.assertEqual(resp.status_code, 403)
        self.assertIn("公開註冊功能已關閉", resp.json().get("detail", ""))

    def test_google_only_mode_blocks_guest_password_and_unauth(self):
        """驗證 P0 僅開放 Google OAuth：訪客、密碼登入與未攜帶金鑰的 API / Webhook 一律拒絕"""
        r_guest = self.client.post("/api/auth/guest")
        self.assertEqual(r_guest.status_code, 403)

        r_login = self.client.post("/api/auth/login", json={"username": "admin", "password": "secret"})
        self.assertEqual(r_login.status_code, 403)

        r_accounts = self.client.get("/api/accounts")
        self.assertEqual(r_accounts.status_code, 401)

        r_webhook = self.client.post("/api/webhook/apple-pay", json={"amount": 100, "merchant": "7-11"})
        self.assertEqual(r_webhook.status_code, 401)

    def test_public_oauth_brand_and_legal_pages(self):
        """驗證 Google OAuth 發布所需之首頁、隱私權政策與服務條款頁面可正常存取"""
        r_api_root = self.client.get("/", headers={"Accept": "application/json"})
        self.assertEqual(r_api_root.status_code, 200)
        self.assertEqual(r_api_root.json().get("mode"), "native-api-only")

        r_browser_root = self.client.get("/", headers={"Accept": "text/html"})
        self.assertEqual(r_browser_root.status_code, 200)
        self.assertIn("text/html", r_browser_root.headers.get("content-type", ""))
        self.assertIn("Account-book", r_browser_root.text)

        r_privacy = self.client.get("/privacy")
        self.assertEqual(r_privacy.status_code, 200)
        self.assertIn("隱私權政策", r_privacy.text)
        self.assertIn("leo5678998@gmail.com", r_privacy.text)

        r_terms = self.client.get("/terms")
        self.assertEqual(r_terms.status_code, 200)
        self.assertIn("服務條款", r_terms.text)


if __name__ == "__main__":
    unittest.main()
