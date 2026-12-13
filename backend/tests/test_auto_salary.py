import unittest
from datetime import date, datetime
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from backend.app.core.database import Base
from backend.app.models import User, Account, Transaction, SystemSetting, RecurringExpense
from backend.app.routers.analytics import get_monthly_trends
from backend.app.services.accounting_service import execute_auto_salary_credits, save_setting


class TestAutoSalary(unittest.TestCase):
    def setUp(self):
        self.engine = create_engine("sqlite:///:memory:")
        TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=self.engine)
        Base.metadata.create_all(bind=self.engine)
        self.db = TestingSessionLocal()

        self.user = User(username="test_salary_user", password_hash="hash", display_name="Salary User")
        self.db.add(self.user)
        self.db.commit()

        self.account = Account(
            user_id=self.user.id,
            name="華南薪轉戶",
            account_type="SAVINGS",
            balance=10000.0,
            is_dbs_default_debit=True
        )
        self.db.add(self.account)
        self.db.commit()

        save_setting(self.db, "MONTHLY_SALARY", "80000.0", user_id=self.user.id)
        save_setting(self.db, "SALARY_ACCOUNT_ID", str(self.account.id), user_id=self.user.id)
        save_setting(self.db, "SALARY_PAY_DAY", "1", user_id=self.user.id)
        self.db.commit()

    def tearDown(self):
        self.db.close()
        Base.metadata.drop_all(bind=self.engine)

    def test_auto_salary_skipped_when_disabled(self):
        """驗證當 AUTO_SALARY_INCOME_ENABLED 未啟用時，不執行薪資自動入帳"""
        save_setting(self.db, "AUTO_SALARY_INCOME_ENABLED", "false", user_id=self.user.id)
        self.db.commit()

        res = execute_auto_salary_credits(self.db, user_id=self.user.id)
        self.assertEqual(res.get("credited_count"), 0)

        # 帳戶餘額維持不變
        self.db.refresh(self.account)
        self.assertEqual(self.account.balance, 10000.0)

    def test_auto_salary_credited_when_enabled(self):
        """驗證當 AUTO_SALARY_INCOME_ENABLED 啟用且已過發薪日，自動建立薪資收入流水帳並增加存款"""
        save_setting(self.db, "AUTO_SALARY_INCOME_ENABLED", "true", user_id=self.user.id)
        self.db.commit()

        res = execute_auto_salary_credits(self.db, user_id=self.user.id)
        self.assertEqual(res.get("credited_count"), 1)

        # 帳戶餘額應增加 80,000 元 (10000 + 80000 = 90000)
        self.db.refresh(self.account)
        self.assertEqual(self.account.balance, 90000.0)

        # 應有薪資交易紀錄
        tx = self.db.query(Transaction).filter_by(user_id=self.user.id, tx_type="INCOME").first()
        self.assertIsNotNone(tx)
        self.assertEqual(tx.amount, 80000.0)
        self.assertEqual(tx.category, "薪資收入")
        self.assertEqual(tx.account_id, self.account.id)

        # 再次執行不應重複入帳 (防呆去重)
        res2 = execute_auto_salary_credits(self.db, user_id=self.user.id)
        self.assertEqual(res2.get("credited_count"), 0)
        self.db.refresh(self.account)
        self.assertEqual(self.account.balance, 90000.0)

    def test_auto_salary_credited_with_net_salary_when_deduct_enabled(self):
        """驗證當啟用實領制 (DEDUCT_LABOR_HEALTH=true) 時，自動入帳金額為扣除勞健保後之實領淨額"""
        save_setting(self.db, "AUTO_SALARY_INCOME_ENABLED", "true", user_id=self.user.id)
        save_setting(self.db, "DEDUCT_LABOR_HEALTH", "true", user_id=self.user.id)
        save_setting(self.db, "HEALTH_INSURANCE_DEPENDENTS", "3", user_id=self.user.id)
        save_setting(self.db, "LABOR_HEALTH_AUTO_CALC", "true", user_id=self.user.id)
        self.db.commit()

        res = execute_auto_salary_credits(self.db, user_id=self.user.id)
        self.assertEqual(res.get("credited_count"), 1)

        # 80000 全薪扣除 4832 法定扣繳 (勞保1100 + 健保4口3732) = 實領 75168
        self.db.refresh(self.account)
        self.assertEqual(self.account.balance, 10000.0 + 75168.0)

        tx = self.db.query(Transaction).filter_by(user_id=self.user.id, tx_type="INCOME").first()
        self.assertIsNotNone(tx)
        self.assertEqual(tx.amount, 75168.0)
        self.assertIn("(實領)", tx.description)

    def test_monthly_trends_expense_breakdown_and_deduction_toggle(self):
        """驗證月份趨勢報表準確拆解流水帳支出、未扣固定開銷與法定扣繳，關閉扣繳時法定扣繳應為 0"""
        today = date.today()
        cur_month = today.strftime("%Y-%m")
        save_setting(self.db, "BOOKKEEPING_START_MONTH", cur_month, user_id=self.user.id)
        save_setting(self.db, "DEDUCT_LABOR_HEALTH", "true", user_id=self.user.id)
        save_setting(self.db, "SHOW_DEDUCTIONS_IN_CHART", "true", user_id=self.user.id)
        save_setting(self.db, "HEALTH_INSURANCE_DEPENDENTS", "3", user_id=self.user.id)
        save_setting(self.db, "LABOR_HEALTH_AUTO_CALC", "true", user_id=self.user.id)

        self.db.add(Transaction(
            user_id=self.user.id,
            account_id=self.account.id,
            amount=15512.0,
            tx_type="EXPENSE",
            category="飲食",
            description="日常消費",
            date=datetime.combine(today, datetime.min.time()),
            affects_balance=True,
        ))
        self.db.add(RecurringExpense(
            user_id=self.user.id,
            name="房租",
            amount=8000.0,
            frequency="MONTHLY",
            category="房租水電",
            is_active=True,
        ))
        self.db.commit()

        trends_on = get_monthly_trends(months=6, current_user=self.user, db=self.db)
        cur_on = trends_on["months_data"][-1]
        self.assertEqual(cur_on["ledger_expense"], 15512.0)
        self.assertEqual(cur_on["recurring_estimated_expense"], 8000.0)
        self.assertGreater(cur_on["statutory_deduction_expense"], 0.0)
        self.assertAlmostEqual(
            cur_on["expense"],
            cur_on["ledger_expense"] + cur_on["recurring_estimated_expense"] + cur_on["statutory_deduction_expense"],
            places=2,
        )
        self.assertEqual(len(cur_on["recurring_estimated_items"]), 1)
        self.assertGreaterEqual(len(cur_on["statutory_deduction_items"]), 2)

        # 關閉 DEDUCT_LABOR_HEALTH 後，法定扣繳支出應立刻歸零
        save_setting(self.db, "DEDUCT_LABOR_HEALTH", "false", user_id=self.user.id)
        self.db.commit()
        trends_off = get_monthly_trends(months=6, current_user=self.user, db=self.db)
        cur_off = trends_off["months_data"][-1]
        self.assertEqual(cur_off["statutory_deduction_expense"], 0.0)
        self.assertEqual(cur_off["statutory_deduction_items"], [])
        self.assertAlmostEqual(cur_off["expense"], 15512.0 + 8000.0, places=2)


if __name__ == "__main__":
    unittest.main()
