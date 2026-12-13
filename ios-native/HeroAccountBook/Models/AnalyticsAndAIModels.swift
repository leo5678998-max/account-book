import Foundation

// MARK: - Monthly Trends Analytics Models

struct TopCategoryStat: Codable, Identifiable, Equatable {
    var id: String { category }
    let category: String
    let amount: Double
    let pct: Double
}

struct ExpenseBreakdownLineItem: Codable, Identifiable, Equatable {
    var id: String { "\(name)-\(amount)" }
    let name: String
    let amount: Double
    let category: String?
}

struct MonthlyTrendItem: Codable, Identifiable, Equatable {
    var id: String { month }
    let month: String
    let label: String
    let full_label: String
    let income: Double
    let ledger_income: Double?
    let estimated_salary_income: Double?
    let expense: Double
    let ledger_expense: Double?
    let recurring_estimated_expense: Double?
    let statutory_deduction_expense: Double?
    let recurring_estimated_items: [ExpenseBreakdownLineItem]?
    let statutory_deduction_items: [ExpenseBreakdownLineItem]?
    let net: Double
    let savings_rate: Double
    let end_balance: Double
    let expense_mom_diff: Double
    let expense_mom_pct: Double
    let net_mom_diff: Double
    let top_categories: [TopCategoryStat]
}

struct TrendsSummary: Codable, Equatable {
    let current_month: String
    let current_month_expense: Double
    let current_month_income: Double
    let current_month_net: Double
    let current_month_savings_rate: Double
    let expense_mom_diff: Double
    let expense_mom_pct: Double
    let net_mom_diff: Double
    let total_period_income: Double
    let total_period_expense: Double
    let total_period_net: Double
    let avg_monthly_expense: Double
    let avg_monthly_income: Double
    let start_balance: Double
    let end_balance: Double
    let period_growth_amount: Double
    let period_growth_pct: Double
}

struct MonthlyTrendsResponse: Codable, Equatable {
    let range_months: Int
    let current_balance: Double
    let summary: TrendsSummary
    let months_data: [MonthlyTrendItem]
}

// MARK: - AI Document Scanner & Statement Reconciliation Models

struct StatementLineItem: Codable, Identifiable, Equatable {
    var id: String { item_id.isEmpty ? "\(description)-\(amount)-\(date ?? "")" : item_id }
    let item_id: String
    let date: String?
    let description: String
    let amount: Double
    let tx_type: String
    let category: String
}

struct StatementMatchResultItem: Codable, Identifiable, Equatable {
    var id: String { item_id }
    let item_id: String
    let date: String?
    let description: String
    let statement_amount: Double
    let tx_type: String
    let category: String
    let match_status: String // EXACT_MATCH, AMOUNT_DIFF, MISSING_IN_LEDGER
    let matched_transaction_id: Int?
    let matched_description: String?
    let matched_date: String?
    let matched_amount: Double?
    let amount_diff: Double
}

struct ReconciliationItem: Codable, Identifiable, Equatable {
    let id: Int
    let date: String
    let amount: Double
    let tx_type: String
    let category: String
    let description: String?
    let account_id: Int
    let account_name: String?
    var is_reconciled: Bool
    let reconciled_at: String?
    let bill_id: Int?
}

struct ReconciliationOverview: Codable, Equatable {
    let bill_id: Int
    let bank_name: String
    let statement_month: String?
    let statement_date: String?
    let statement_start_date: String?
    let statement_end_date: String?
    let due_date: String
    let bill_total_amount: Double
    let bill_status: String
    let debit_account_id: Int?
    let credit_account_id: Int?
    let credit_account_name: String?

    let matched_count: Int
    let reconciled_count: Int
    let unreconciled_count: Int
    let reconciled_amount: Double
    let difference: Double
    let is_balanced: Bool

    let has_statement_items: Bool
    let statement_items_count: Int
    let exact_match_count: Int
    let amount_diff_count: Int
    let missing_in_ledger_count: Int
    let unbilled_ledger_count: Int
    let statement_matches: [StatementMatchResultItem]
    let unbilled_transaction_ids: [Int]
    var transactions: [ReconciliationItem]
}

struct ReconciliationCheckRequest: Codable {
    let transaction_ids: [Int]
    let is_reconciled: Bool
}

struct ReconciliationQuickAddRequest: Codable {
    let date: String?
    let amount: Double
    let category: String
    let description: String
    let tx_type: String
    let credit_account_id: Int?
    let affects_balance: Bool
}

struct ReconciliationVerifyOnlyRequest: Codable {
    let reconciled_transaction_ids: [Int]
    let note: String?
}

struct DocumentParseResponse: Codable {
    let success: Bool
    let error: String?
    let document_type: String
    let bank_or_company: String?
    let statement_month: String?
    let total_amount: Double
    let minimum_amount: Double?
    let due_date: String?
    let statement_date: String?
    let statement_start_date: String?
    let category: String?
    let description: String?
    let notes: String?
    let confidence_summary: String?
    let currency: String?
    let original_amount: Double?
    let exchange_rate: Double?
    let statement_items: [StatementLineItem]?
}

struct BatchApplyItem: Codable {
    let document_type: String
    let bank_or_company: String?
    let statement_month: String?
    let date: String?
    let statement_date: String?
    let statement_start_date: String?
    let category: String?
    let description: String?
    let total_amount: Double
    let original_amount: Double?
    let currency: String?
    let exchange_rate: Double?
    let account_id: Int?
    let minimum_amount: Double?
    let notes: String?
    let statement_items: [StatementLineItem]?
}

struct BatchSaveRequest: Codable {
    let items: [BatchApplyItem]
}

struct BatchSaveResultItem: Codable {
    let success: Bool
    let message: String
    let document_type: String
    let amount: Double
    let description: String?
}

struct BatchSaveResponse: Codable {
    let total: Int
    let saved_count: Int
    let failed_count: Int
    let results: [BatchSaveResultItem]
}

// MARK: - AI Financial Advisor Models

struct AdvisorHistoryMessage: Codable, Identifiable, Equatable {
    let id: UUID
    let role: String // "user" or "assistant"
    let content: String

    init(id: UUID = UUID(), role: String, content: String) {
        self.id = id
        self.role = role
        self.content = content
    }
}

struct AdvisorQuestionRequest: Codable {
    let question: String
    let history: [[String: String]]?
    let courage_mode: Bool
}

struct AdvisorAdviceResponse: Codable {
    let advice: String
}

// MARK: - Settings & Categories Models

struct CategoriesResponse: Codable {
    let categories: [String]
}

struct WebhookTokenResponse: Codable {
    let webhook_token: String
    let webhook_url: String
}

struct SettingsStatus: Codable, Equatable {
    var is_google_connected: Bool = false
    var is_imap_configured: Bool = false
    var has_pdf_password: Bool = false
    var google_client_id_configured: Bool? = false
    var google_client_id: String?
    var has_gemini_api_key: Bool = false
    var default_debit_account_name: String?
    var auto_debit_bills: Bool = false
    var salary_account_id: Int?
    var salary_account_name: String?
    var salary_pay_day: Int = 5
    var auto_salary_income: Bool = false
    var monthly_salary: Double = 50000
    var net_salary: Double = 50000
    var deduct_labor_health: Bool = false
    var show_deductions_in_chart: Bool = true
    var labor_health_auto_calc: Bool = true
    var health_insurance_dependents: Int = 1
    var labor_insurance_fee: Double = 0
    var health_insurance_fee: Double = 0
    var pension_rate: Double = 0
    var pension_fee: Double = 0
    var tax_rate: Double = 0
    var tax_fee: Double = 0
    var gemini_api_key: String?
    var imap_email: String?
    var imap_app_password: String?
    var imap_server: String?
    var dbs_pdf_password: String?
    var id_card_password: String?
    var webhook_token: String?
    var webhook_url: String?
    var bookkeeping_start_month: String?
    var invoice_mcp_enabled: Bool = false
    var has_invoice_mcp_token: Bool = false
    var invoice_mcp_url: String? = "https://mdata-mcp.invos.com.tw/invoice/mcp"
    var invoice_mcp_token: String?
    var invoice_cash_account_id: Int?
    var invoice_cash_account_name: String?
    var invoice_last_synced_at: String?
}

struct SettingsUpdateRequest: Codable {
    var google_client_id: String?
    var google_client_secret: String?
    var gemini_api_key: String?
    var imap_email: String?
    var imap_app_password: String?
    var imap_server: String?
    var dbs_pdf_password: String?
    var id_card_password: String?
    var monthly_salary: Double?
    var deduct_labor_health: Bool?
    var show_deductions_in_chart: Bool?
    var health_insurance_dependents: Int?
    var pension_rate: Double?
    var tax_rate: Double?
    var auto_debit_bills: Bool?
    var auto_salary_income: Bool?
    var salary_pay_day: Int?
    var salary_account_id: Int?
    var default_debit_account_id: Int?
    var invoice_mcp_enabled: Bool?
    var invoice_mcp_url: String?
    var invoice_mcp_token: String?
    var invoice_cash_account_id: Int?
}
