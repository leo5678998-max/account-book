import Foundation

// MARK: - Monthly Trends Analytics Models

struct TopCategoryStat: Codable, Identifiable, Equatable {
    var id: String { category }
    let category: String
    let amount: Double
    let pct: Double
}

struct MonthlyTrendItem: Codable, Identifiable, Equatable {
    var id: String { month }
    let month: String
    let label: String
    let full_label: String
    let income: Double
    let expense: Double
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

// MARK: - AI Document Scanner Models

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
    let category: String?
    let description: String?
    let notes: String?
    let confidence_summary: String?
    let currency: String?
    let original_amount: Double?
    let exchange_rate: Double?
}

struct BatchApplyItem: Codable {
    let document_type: String
    let bank_or_company: String?
    let statement_month: String?
    let date: String?
    let category: String?
    let description: String?
    let total_amount: Double
    let original_amount: Double?
    let currency: String?
    let exchange_rate: Double?
    let account_id: Int?
    let minimum_amount: Double?
    let notes: String?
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

struct SettingsStatus: Codable, Equatable {
    var is_google_connected: Bool = false
    var is_imap_configured: Bool = false
    var has_pdf_password: Bool = false
    var has_gemini_api_key: Bool = false
    var default_debit_account_name: String?
    var auto_debit_bills: Bool = false
    var salary_account_id: Int?
    var salary_account_name: String?
    var salary_pay_day: Int = 5
    var auto_salary_income: Bool = false
    var monthly_salary: Double = 50000
    var net_salary: Double = 50000
    var gemini_api_key: String?
    var imap_email: String?
    var imap_app_password: String?
    var imap_server: String?
    var dbs_pdf_password: String?
    var id_card_password: String?
    var webhook_token: String?
    var webhook_url: String?
    var bookkeeping_start_month: String?
}

struct SettingsUpdateRequest: Codable {
    var gemini_api_key: String?
    var imap_email: String?
    var imap_app_password: String?
    var imap_server: String?
    var dbs_pdf_password: String?
    var id_card_password: String?
    var monthly_salary: Double?
    var auto_debit_bills: Bool?
    var auto_salary_income: Bool?
    var salary_pay_day: Int?
    var salary_account_id: Int?
    var default_debit_account_id: Int?
}
