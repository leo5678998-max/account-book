import unittest
import os
import sys

# Set up module path
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from datetime import datetime
from unittest.mock import patch, MagicMock
import pandas as pd
from app.services.stock_service import (
    resolve_symbol,
    build_holding_response,
    _to_valid_positive_float,
    fetch_single_quote,
    normalize_parsed_stock_holdings,
    match_parsed_holdings_to_existing,
    apply_stock_screenshot_updates,
)
from app.models import StockHolding, User
from app.schemas import StockScreenshotApplyItem


class TestStockService(unittest.TestCase):
    def test_resolve_symbol_taiwan_stocks(self):
        # 1. 傳統 4 碼台股
        self.assertEqual(resolve_symbol("2330"), "2330.TW")
        self.assertEqual(resolve_symbol("2454"), "2454.TW")

        # 2. 5~6 碼 ETF
        self.assertEqual(resolve_symbol("0050"), "0050.TW")
        self.assertEqual(resolve_symbol("00878"), "00878.TW")
        self.assertEqual(resolve_symbol("00919"), "00919.TW")

        # 3. 主動式 ETF 與帶英文字母後綴之標的 (如 00981A)
        self.assertEqual(resolve_symbol("00981A"), "00981A.TW")
        self.assertEqual(resolve_symbol("00981a"), "00981A.TW")

        # 4. 特別股 (如 2882A, 2881A)
        self.assertEqual(resolve_symbol("2882A"), "2882A.TW")

        # 5. 槓桿/反向型 ETF (如 00632R, 00637L)
        self.assertEqual(resolve_symbol("00632R"), "00632R.TW")
        self.assertEqual(resolve_symbol("00637L"), "00637L.TW")

    def test_resolve_symbol_us_stocks(self):
        # 美股標的保持原代號
        self.assertEqual(resolve_symbol("AAPL"), "AAPL")
        self.assertEqual(resolve_symbol("aapl"), "AAPL")
        self.assertEqual(resolve_symbol("NVDA"), "NVDA")
        self.assertEqual(resolve_symbol("VOO"), "VOO")

    def test_resolve_symbol_already_qualified(self):
        # 已有後綴者保持不變
        self.assertEqual(resolve_symbol("2330.TW"), "2330.TW")
        self.assertEqual(resolve_symbol("00981A.TW"), "00981A.TW")
        self.assertEqual(resolve_symbol("6547.TWO"), "6547.TWO")

    def test_build_holding_response_calculations(self):
        # 測試台股持股計算
        now = datetime.utcnow()
        holding_twd = StockHolding(
            id=1,
            symbol="00981A.TW",
            name="主動統一台股增長",
            shares=2000.0,
            cost_price=28.81,
            current_price=27.4,
            currency="TWD",
            created_at=now,
            updated_at=now
        )
        resp = build_holding_response(holding_twd)
        self.assertEqual(resp.total_cost, 57620.0)  # 2000 * 28.81
        self.assertEqual(resp.market_value, 54800.0)  # 2000 * 27.4
        self.assertEqual(resp.unrealized_pnl, -2820.0)  # 54800 - 57620
        self.assertEqual(resp.currency, "TWD")

    def test_valid_positive_float_filters_nan_and_zero(self):
        self.assertEqual(_to_valid_positive_float(123.45), 123.45)
        self.assertIsNone(_to_valid_positive_float(None))
        self.assertIsNone(_to_valid_positive_float(0))
        self.assertIsNone(_to_valid_positive_float(-10))
        self.assertIsNone(_to_valid_positive_float(float("nan")))
        self.assertIsNone(_to_valid_positive_float(float("inf")))

    def test_fetch_single_quote_falls_back_to_history_and_two(self):
        mock_tw_ticker = MagicMock()
        mock_tw_ticker.fast_info = {"lastPrice": float("nan")}
        mock_tw_ticker.history.return_value = pd.DataFrame()

        mock_two_ticker = MagicMock()
        mock_two_ticker.fast_info = {"lastPrice": None, "symbol": "6547.TWO"}
        mock_two_ticker.history.return_value = pd.DataFrame({"Close": [52.34]})

        def ticker_factory(sym):
            return mock_two_ticker if sym == "6547.TWO" else mock_tw_ticker

        with patch("app.services.stock_service.yf.Ticker", side_effect=ticker_factory):
            quote = fetch_single_quote("6547")

        self.assertEqual(quote["symbol"], "6547.TWO")
        self.assertEqual(quote["price"], 52.34)
        self.assertEqual(quote["currency"], "TWD")

    def test_portfolio_summary_market_value_tracks_pnl_and_force_refresh(self):
        from sqlalchemy import create_engine
        from sqlalchemy.orm import sessionmaker
        from sqlalchemy.pool import StaticPool
        from app.core.database import Base
        from app.models import User
        from app.services.stock_service import (
            build_portfolio_summary,
            clear_stock_caches,
            refresh_all_stock_prices,
        )

        clear_stock_caches()
        engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        Base.metadata.create_all(bind=engine)
        Session = sessionmaker(bind=engine)
        db = Session()
        try:
            u = User(id=1, username="stock_tester", password_hash="x")
            h_tw = StockHolding(
                user_id=1,
                symbol="2330.TW",
                name="台積電",
                shares=100.0,
                cost_price=900.0,
                current_price=950.0,
                currency="TWD",
            )
            h_us = StockHolding(
                user_id=1,
                symbol="NVDA",
                name="NVIDIA",
                shares=10.0,
                cost_price=120.0,
                current_price=140.0,
                currency="USD",
            )
            db.add_all([u, h_tw, h_us])
            db.commit()

            with patch("app.services.stock_service.get_usd_to_twd_rate", return_value=32.0):
                summary = build_portfolio_summary(db, user_id=1)

            # 總投入成本 = 90,000 + (1,200 * 32) = 128,400
            # 總現值 = 95,000 + (1,400 * 32) = 139,800
            # 未實現損益 = +5,000 + (+200 * 32) = +11,400
            self.assertEqual(summary.total_cost_twd, 128400.0)
            self.assertEqual(summary.total_market_value_twd, 139800.0)
            self.assertEqual(summary.total_unrealized_pnl_twd, 11400.0)
            self.assertEqual(
                round(sum(item.market_value_twd for item in summary.holdings), 2),
                summary.total_market_value_twd,
            )
            self.assertEqual(
                round(summary.total_cost_twd + summary.total_unrealized_pnl_twd, 2),
                summary.total_market_value_twd,
            )

            # 模擬手動強制刷新報價（即使在 3 分鐘快取期內也要抓取新價格並反映於總市值）
            mock_t1 = MagicMock()
            mock_t1.fast_info = {"lastPrice": 1000.0, "symbol": "2330.TW"}
            mock_t2 = MagicMock()
            mock_t2.fast_info = {"lastPrice": 150.0, "symbol": "NVDA"}

            # 先暖機快取成舊價
            with patch("app.services.stock_service.yf.Ticker", side_effect=[mock_t1, mock_t2]):
                fetch_single_quote("2330.TW")
                fetch_single_quote("NVDA")

            mock_t1_new = MagicMock()
            mock_t1_new.fast_info = {"lastPrice": 1020.0, "symbol": "2330.TW"}
            mock_t2_new = MagicMock()
            mock_t2_new.fast_info = {"lastPrice": 160.0, "symbol": "NVDA"}
            mock_fx = MagicMock()
            mock_fx.fast_info = {"lastPrice": 32.5}

            with patch(
                "app.services.stock_service.yf.Ticker",
                side_effect=[mock_fx, mock_t1_new, mock_t2_new],
            ):
                updated_cnt = refresh_all_stock_prices(db, user_id=1, force_refresh=True)

            self.assertEqual(updated_cnt, 2)
            with patch("app.services.stock_service.get_usd_to_twd_rate", return_value=32.5):
                summary2 = build_portfolio_summary(db, user_id=1)

            # 新成本 (台幣) = 90,000 + 1,200 * 32.5 = 129,000
            # 新市值 (台幣) = 102,000 + 1,600 * 32.5 = 154,000
            # 新損益 = +25,000
            self.assertEqual(summary2.total_cost_twd, 129000.0)
            self.assertEqual(summary2.total_market_value_twd, 154000.0)
            self.assertEqual(summary2.total_unrealized_pnl_twd, 25000.0)
        finally:
            clear_stock_caches()
            db.close()
            Base.metadata.drop_all(bind=engine)

    def test_normalize_parsed_stock_holdings(self):
        raw_items = [
            # 有總成本無均價、無代號但有中文名
            {"symbol": "", "name": "台積電", "shares": 1000, "cost_price": 0, "total_cost": 950000, "current_price": 1020},
            # 美股小寫且未帶幣別
            {"symbol": "nvda", "name": "NVIDIA", "shares": 10, "cost_price": 120.5, "current_price": 140.0},
            # 無效股數應被過濾
            {"symbol": "0050", "name": "元大台灣50", "shares": 0, "cost_price": 180},
        ]
        normalized = normalize_parsed_stock_holdings(raw_items)
        self.assertEqual(len(normalized), 2)
        self.assertEqual(normalized[0]["symbol"], "2330.TW")
        self.assertEqual(normalized[0]["cost_price"], 950.0)
        self.assertEqual(normalized[0]["currency"], "TWD")
        self.assertEqual(normalized[1]["symbol"], "NVDA")
        self.assertEqual(normalized[1]["currency"], "USD")

    def test_match_parsed_holdings_to_existing(self):
        existing = [
            StockHolding(id=10, user_id=1, symbol="2330.TW", name="台積電", shares=1000, cost_price=900, current_price=1000, currency="TWD"),
            StockHolding(id=11, user_id=1, symbol="AAPL", name="Apple", shares=5, cost_price=180, current_price=210, currency="USD"),
        ]
        parsed = [
            # 跨交易所後綴 (.TWO vs .TW) 仍應比對成功
            {"symbol": "2330.TWO", "name": "台積電", "shares": 2000, "cost_price": 930, "current_price": 1050, "currency": "TWD"},
            {"symbol": "0050.TW", "name": "元大台灣50", "shares": 500, "cost_price": 185, "current_price": 190, "currency": "TWD"},
        ]
        matched = match_parsed_holdings_to_existing(parsed, existing)
        self.assertEqual(len(matched), 2)
        self.assertEqual(matched[0].action_hint, "UPDATE")
        self.assertEqual(matched[0].matched_stock_id, 10)
        self.assertEqual(matched[0].symbol, "2330.TW")
        self.assertEqual(matched[0].existing_shares, 1000)
        self.assertEqual(matched[1].action_hint, "CREATE")
        self.assertIsNone(matched[1].matched_stock_id)

    def test_apply_stock_screenshot_updates_upsert_and_replace(self):
        from sqlalchemy import create_engine
        from sqlalchemy.orm import sessionmaker
        from app.core.database import Base

        engine = create_engine("sqlite:///:memory:", connect_args={"check_same_thread": False})
        TestingSession = sessionmaker(autocommit=False, autoflush=False, bind=engine)
        Base.metadata.create_all(bind=engine)
        db = TestingSession()
        try:
            db.add(StockHolding(user_id=1, symbol="2330.TW", name="台積電", shares=100, cost_price=900, current_price=1000, currency="TWD"))
            db.add(StockHolding(user_id=1, symbol="NVDA", name="NVIDIA", shares=10, cost_price=120, current_price=140, currency="USD"))
            db.commit()

            with patch("app.services.stock_service.get_usd_to_twd_rate", return_value=32.0):
                # 1. UPSERT 模式：更新 2330、新增 0050，保留 NVDA
                res1 = apply_stock_screenshot_updates(
                    db=db,
                    user_id=1,
                    items=[
                        StockScreenshotApplyItem(symbol="2330", name="台積電", shares=200, cost_price=950, current_price=1050, currency="TWD"),
                        StockScreenshotApplyItem(symbol="0050", name="元大台灣50", shares=100, cost_price=180, current_price=190, currency="TWD"),
                    ],
                    replace_missing=False,
                )
                self.assertEqual(res1.updated_count, 1)
                self.assertEqual(res1.created_count, 1)
                self.assertEqual(res1.deleted_count, 0)
                self.assertEqual(len(res1.portfolio.holdings), 3)

                # 2. REPLACE 模式：僅保留 2330，移除未出現的 0050 與 NVDA
                res2 = apply_stock_screenshot_updates(
                    db=db,
                    user_id=1,
                    items=[
                        StockScreenshotApplyItem(symbol="2330.TW", name="台積電", shares=300, cost_price=960, current_price=1060, currency="TWD"),
                    ],
                    replace_missing=True,
                )
                self.assertEqual(res2.updated_count, 1)
                self.assertEqual(res2.created_count, 0)
                self.assertEqual(res2.deleted_count, 2)
                self.assertEqual(len(res2.portfolio.holdings), 1)
                self.assertEqual(res2.portfolio.holdings[0].shares, 300.0)
        finally:
            db.close()
            Base.metadata.drop_all(bind=engine)

    def test_stock_screenshot_endpoints(self):
        from fastapi.testclient import TestClient
        from sqlalchemy import create_engine
        from sqlalchemy.orm import sessionmaker
        from sqlalchemy.pool import StaticPool
        from app.main import app
        from app.core.database import Base, get_db
        from app.services.auth_service import get_current_user

        engine = create_engine(
            "sqlite:///:memory:",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        TestingSession = sessionmaker(autocommit=False, autoflush=False, bind=engine)
        Base.metadata.create_all(bind=engine)
        db = TestingSession()
        user = User(id=1, username="testuser", password_hash="hashed", email="test@example.com")
        db.add(user)
        db.add(StockHolding(user_id=1, symbol="2330.TW", name="台積電", shares=100, cost_price=900, current_price=1000, currency="TWD"))
        db.commit()

        def override_get_db():
            yield db

        def override_get_current_user():
            return user

        app.dependency_overrides[get_db] = override_get_db
        app.dependency_overrides[get_current_user] = override_get_current_user

        try:
            client = TestClient(app)
            mock_parsed = {
                "success": True,
                "broker_name": "國泰證券",
                "summary": "辨識到 4 檔持股",
                "holdings": [
                    {"symbol": "0050", "name": "元大台灣50", "shares": "4,418", "cost_price": "90.33", "current_price": "88.95", "currency": "TWD"},
                    {"symbol": "00981A", "name": "主動統一台股增長", "shares": 2000, "cost_price": 28.65, "current_price": 19.32, "currency": "TWD"},
                    {"symbol": "2327", "name": "國巨*", "shares": 300, "cost_price": 501.5, "current_price": 321, "currency": "TWD"},
                    {"symbol": "2330", "name": "台積電", "shares": 65, "cost_price": "2,246.28", "current_price": "2,120", "currency": "TWD"},
                ],
            }
            with patch("app.routers.stocks.get_setting", return_value="fake-gemini-key"), \
                 patch("app.routers.stocks.parse_stock_holdings_screenshot_with_gemini", return_value=mock_parsed):
                resp = client.post(
                    "/api/stocks/parse-screenshot",
                    files={"file": ("pnl.png", b"fake-image-bytes", "image/png")},
                )
            self.assertEqual(resp.status_code, 200)
            body = resp.json()
            self.assertTrue(body["success"])
            self.assertEqual(body["broker_name"], "國泰證券")
            self.assertEqual(len(body["items"]), 4)
            self.assertEqual(body["items"][0]["action_hint"], "CREATE")
            self.assertEqual(body["items"][0]["shares"], 4418.0)
            self.assertEqual(body["items"][3]["symbol"], "2330.TW")
            self.assertEqual(body["items"][3]["action_hint"], "UPDATE")
            self.assertEqual(body["items"][3]["cost_price"], 2246.28)

            with patch("app.services.stock_service.get_usd_to_twd_rate", return_value=32.0):
                apply_resp = client.post(
                    "/api/stocks/batch-apply",
                    json={
                        "replace_missing": False,
                        "items": [
                            {"symbol": "2330.TW", "name": "台積電", "shares": 150, "cost_price": 920, "current_price": 1050, "currency": "TWD"},
                            {"symbol": "00878.TW", "name": "國泰永續高股息", "shares": 1000, "cost_price": 22.5, "current_price": 23.1, "currency": "TWD"},
                        ],
                    },
                )
            self.assertEqual(apply_resp.status_code, 200)
            apply_data = apply_resp.json()
            self.assertEqual(apply_data["updated_count"], 1)
            self.assertEqual(apply_data["created_count"], 1)
            self.assertEqual(len(apply_data["portfolio"]["holdings"]), 2)
        finally:
            app.dependency_overrides.clear()
            db.close()
            Base.metadata.drop_all(bind=engine)


if __name__ == "__main__":
    unittest.main()
