import os
import sys
import unittest
from unittest.mock import MagicMock, patch

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from sqlalchemy import create_engine, text
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.core.database import Base
from app.main import DEFAULT_ALLOWED_CORS_ORIGINS, resolve_cors_origins
from app.models import User
from app.services.auth_service import run_schema_migrations
from app.services.scheduler import run_daily_routine_for_db
from app.services.stock_service import clear_stock_caches, fetch_single_quote
from app.services.webhook_service import get_user_webhook_lock


class TestP2ScalabilityAndConcurrency(unittest.TestCase):
    def setUp(self):
        clear_stock_caches()
        self.engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=self.engine)
        self.Session = sessionmaker(bind=self.engine)
        self.db = self.Session()

    def tearDown(self):
        clear_stock_caches()
        self.db.close()
        Base.metadata.drop_all(bind=self.engine)

    def test_resolve_cors_origins_restricts_wildcard_by_default(self):
        self.assertEqual(resolve_cors_origins(None), list(DEFAULT_ALLOWED_CORS_ORIGINS))
        self.assertEqual(resolve_cors_origins("  "), list(DEFAULT_ALLOWED_CORS_ORIGINS))
        self.assertNotIn("*", resolve_cors_origins(None))

        custom = resolve_cors_origins("https://a.example.com, https://b.example.com")
        self.assertEqual(custom, ["https://a.example.com", "https://b.example.com"])

    def test_per_user_webhook_locks_are_isolated(self):
        lock_u1_a = get_user_webhook_lock(1)
        lock_u1_b = get_user_webhook_lock(1)
        lock_u2 = get_user_webhook_lock(2)
        self.assertIs(lock_u1_a, lock_u1_b)
        self.assertIsNot(lock_u1_a, lock_u2)

    def test_shared_stock_quote_cache_deduplicates_yfinance_calls(self):
        mock_ticker = MagicMock()
        mock_ticker.fast_info = {"lastPrice": 995.0, "symbol": "2330.TW"}

        with patch("app.services.stock_service.yf.Ticker", return_value=mock_ticker) as m_yf:
            q1 = fetch_single_quote("2330")
            q2 = fetch_single_quote("2330.TW")
            self.assertEqual(q1["price"], 995.0)
            self.assertEqual(q2["price"], 995.0)
            # 第二次命中共享快取，不應再次請求 Yahoo Finance
            self.assertEqual(m_yf.call_count, 1)

            # 強制刷新應繞過快取
            q3 = fetch_single_quote("2330.TW", force_refresh=True)
            self.assertEqual(q3["price"], 995.0)
            self.assertEqual(m_yf.call_count, 2)

    def test_daily_scheduler_isolates_per_user_failures(self):
        u1 = User(id=1, username="broken_user", password_hash="x")
        u2 = User(id=2, username="healthy_user", password_hash="x")
        self.db.add_all([u1, u2])
        self.db.commit()

        visited = []

        def fake_sync(db, user_id=1):
            visited.append(user_id)
            if user_id == 1:
                raise RuntimeError("Simulated IMAP failure")
            return {"status": "skipped"}

        with patch("app.services.scheduler.sync_bills_from_gmail", side_effect=fake_sync), \
             patch("app.services.scheduler.execute_auto_salary_credits", return_value={}), \
             patch("app.services.scheduler.execute_auto_recurring_debits", return_value={}), \
             patch("app.services.scheduler.refresh_all_stock_prices", return_value=0), \
             patch("app.services.scheduler.cleanup_stale_guest_users", return_value=0):
            run_daily_routine_for_db(self.db)

        # 即使 User 1 發生例外，User 2 仍必須正常被巡檢處理
        self.assertEqual(visited, [1, 2])

    def test_sqlite_migrations_skip_cleanly_for_non_sqlite_dialect(self):
        mock_engine = MagicMock()
        mock_engine.dialect.name = "postgresql"
        # 不應觸發 SQLite PRAGMA table_info，且可正常執行建表與主帳號檢查
        with patch("app.services.auth_service.Base.metadata.create_all"), \
             patch("app.services.auth_service._run_sqlite_schema_migrations") as m_sqlite:
            run_schema_migrations(mock_engine)
        m_sqlite.assert_not_called()

    def test_file_sqlite_wal_mode_enabled(self):
        # 驗證 database.py 設定函式可正確執行 PRAGMA journal_mode=WAL
        from app.core.database import _configure_sqlite_connection
        import sqlite3
        import tempfile

        with tempfile.NamedTemporaryFile(suffix=".db", delete=False) as tf:
            db_path = tf.name
        try:
            conn = sqlite3.connect(db_path)
            _configure_sqlite_connection(conn, None)
            mode = conn.execute("PRAGMA journal_mode;").fetchone()[0]
            conn.close()
            self.assertEqual(str(mode).lower(), "wal")
        finally:
            if os.path.exists(db_path):
                os.remove(db_path)


if __name__ == "__main__":
    unittest.main()
