import Foundation

// MARK: - Auth Models

struct LoginRequest: Codable {
    let username: String
    let password: String
}

struct UserProfile: Codable, Equatable {
    let id: Int
    let username: String
    let display_name: String?
    let email: String?
    let google_linked: Bool?
    let is_guest: Bool?
    let avatar_url: String?
    let created_at: String?

    var effectiveName: String {
        if let name = display_name, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            return name
        }
        return username
    }

    var isGoogleLinked: Bool {
        google_linked == true || (email != nil && !(email ?? "").isEmpty)
    }

    var isGuestAccount: Bool {
        is_guest == true && !isGoogleLinked
    }
}

struct AuthConfigResponse: Codable, Equatable {
    let allow_registration: Bool
    let allow_guest_login: Bool?
    let allow_password_login: Bool?
    let google_login_configured: Bool?
    let strict_multi_user_auth: Bool?
    let google_callback_uri: String?
}

struct SecurityModeUpdateRequest: Codable {
    let strict_multi_user_auth: Bool
}

struct TokenResponse: Codable {
    let access_token: String
    let token_type: String
    let user: UserProfile
}

// MARK: - Account Models

struct Account: Codable, Identifiable, Equatable, Hashable {
    let id: Int
    var name: String
    var account_type: String
    var balance: Double
    var currency: String
    var account_number: String?
    var is_dbs_default_debit: Bool?
    var created_at: String?
    var updated_at: String?

    var typeEnum: AppConstants.AccountType {
        AppConstants.AccountType(rawValue: account_type.uppercased()) ?? .savings
    }
}

struct AccountCreateRequest: Codable {
    let name: String
    let account_type: String
    let balance: Double
    let currency: String
    let account_number: String?
    let is_dbs_default_debit: Bool
}

struct AccountUpdateRequest: Codable {
    let name: String?
    let account_type: String?
    let balance: Double?
    let account_number: String?
    let is_dbs_default_debit: Bool?
}

// MARK: - Transaction Models

struct InvoiceLineItem: Codable, Identifiable, Equatable {
    var id: String { "\(name)-\(qty ?? 1)-\(amount ?? 0)" }
    let name: String
    let qty: Double?
    let amount: Double?
}

struct Transaction: Codable, Identifiable, Equatable {
    let id: Int
    var amount: Double
    var currency: String?
    var original_amount: Double?
    var exchange_rate: Double?
    var tx_type: String
    var account_id: Int
    var target_account_id: Int?
    var category: String
    var description: String?
    var date: String {
        didSet {
            let computed = Self.computeDateCache(from: date)
            cachedParsedDate = computed.parsed
            cachedDayKey = computed.dayKey
            cachedDisplayDateTime = computed.displayDateTime
        }
    }
    var bill_id: Int?
    var related_transaction_id: Int?
    var affects_balance: Bool?
    var is_reconciled: Bool?
    var installment_plan_id: Int?
    var installment_period: Int?
    var invoice_number: String?
    var invoice_items_json: String?

    private var cachedParsedDate: Date
    private var cachedDayKey: String
    private var cachedDisplayDateTime: String

    private enum CodingKeys: String, CodingKey {
        case id, amount, currency, original_amount, exchange_rate, tx_type
        case account_id, target_account_id, category, description, date
        case bill_id, related_transaction_id, affects_balance, is_reconciled
        case installment_plan_id, installment_period
        case invoice_number, invoice_items_json
    }

    init(
        id: Int,
        amount: Double,
        currency: String? = "TWD",
        original_amount: Double? = nil,
        exchange_rate: Double? = 1.0,
        tx_type: String,
        account_id: Int,
        target_account_id: Int? = nil,
        category: String,
        description: String? = nil,
        date: String,
        bill_id: Int? = nil,
        related_transaction_id: Int? = nil,
        affects_balance: Bool? = true,
        is_reconciled: Bool? = false,
        installment_plan_id: Int? = nil,
        installment_period: Int? = nil,
        invoice_number: String? = nil,
        invoice_items_json: String? = nil
    ) {
        self.id = id
        self.amount = amount
        self.currency = currency
        self.original_amount = original_amount
        self.exchange_rate = exchange_rate
        self.tx_type = tx_type
        self.account_id = account_id
        self.target_account_id = target_account_id
        self.category = category
        self.description = description
        self.date = date
        self.bill_id = bill_id
        self.related_transaction_id = related_transaction_id
        self.affects_balance = affects_balance
        self.is_reconciled = is_reconciled
        self.installment_plan_id = installment_plan_id
        self.installment_period = installment_period
        self.invoice_number = invoice_number
        self.invoice_items_json = invoice_items_json
        let computed = Self.computeDateCache(from: date)
        self.cachedParsedDate = computed.parsed
        self.cachedDayKey = computed.dayKey
        self.cachedDisplayDateTime = computed.displayDateTime
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        amount = try c.decode(Double.self, forKey: .amount)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        original_amount = try c.decodeIfPresent(Double.self, forKey: .original_amount)
        exchange_rate = try c.decodeIfPresent(Double.self, forKey: .exchange_rate)
        tx_type = try c.decode(String.self, forKey: .tx_type)
        account_id = try c.decode(Int.self, forKey: .account_id)
        target_account_id = try c.decodeIfPresent(Int.self, forKey: .target_account_id)
        category = try c.decode(String.self, forKey: .category)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        date = try c.decode(String.self, forKey: .date)
        bill_id = try c.decodeIfPresent(Int.self, forKey: .bill_id)
        related_transaction_id = try c.decodeIfPresent(Int.self, forKey: .related_transaction_id)
        affects_balance = try c.decodeIfPresent(Bool.self, forKey: .affects_balance)
        is_reconciled = try c.decodeIfPresent(Bool.self, forKey: .is_reconciled)
        installment_plan_id = try c.decodeIfPresent(Int.self, forKey: .installment_plan_id)
        installment_period = try c.decodeIfPresent(Int.self, forKey: .installment_period)
        invoice_number = try c.decodeIfPresent(String.self, forKey: .invoice_number)
        invoice_items_json = try c.decodeIfPresent(String.self, forKey: .invoice_items_json)
        let computed = Self.computeDateCache(from: date)
        cachedParsedDate = computed.parsed
        cachedDayKey = computed.dayKey
        cachedDisplayDateTime = computed.displayDateTime
    }

    var parsedInvoiceItems: [InvoiceLineItem] {
        guard let raw = invoice_items_json,
              !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([InvoiceLineItem].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func computeDateCache(from rawDate: String) -> (parsed: Date, dayKey: String, displayDateTime: String) {
        let parsed = Formatters.parseDate(rawDate) ?? .distantPast
        let dayKey = parsed != .distantPast ? Formatters.toAPIDateOnly(parsed) : String(rawDate.prefix(10))
        let display = parsed != .distantPast ? Formatters.displayDateTime(rawDate) : rawDate
        return (parsed, dayKey, display)
    }

    var typeEnum: AppConstants.TransactionType {
        AppConstants.TransactionType(rawValue: tx_type.uppercased()) ?? .expense
    }

    var parsedDate: Date {
        cachedParsedDate
    }

    var dayKey: String {
        cachedDayKey
    }

    var displayDateTimeText: String {
        cachedDisplayDateTime
    }

    var yearMonth: String {
        Formatters.yearMonth(from: date)
    }

    var isBackfillTransaction: Bool {
        (description ?? "").contains("[載具補記]")
    }

    var cleanDescriptionText: String {
        (description ?? "")
            .replacingOccurrences(of: "[載具補記]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var merchantDisplayTitle: String {
        let cleaned = cleanDescriptionText
        if cleaned.isEmpty {
            return category
        }
        if let pipeIdx = cleaned.firstIndex(of: "｜") {
            let head = String(cleaned[..<pipeIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty {
                return head
            }
        }
        return cleaned
    }

    var itemsSummarySubtitle: String? {
        let cleaned = cleanDescriptionText
        if let pipeIdx = cleaned.firstIndex(of: "｜") {
            let tail = String(cleaned[cleaned.index(after: pipeIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty {
                return tail
            }
        }
        let items = parsedInvoiceItems
        guard !items.isEmpty else { return nil }
        let names = items.prefix(3).map { item -> String in
            if let q = item.qty, q > 1 {
                return "\(item.name)×\(String(format: "%g", q))"
            }
            return item.name
        }
        var summary = names.joined(separator: "、")
        if items.count > 3 {
            summary += " 等\(items.count)項"
        }
        return summary
    }
}

struct TransactionCreateRequest: Codable {
    var amount: Double
    var currency: String = "TWD"
    var original_amount: Double?
    var exchange_rate: Double = 1.0
    var tx_type: String
    var account_id: Int
    var target_account_id: Int?
    var category: String
    var description: String?
    var date: String?
    var affects_balance: Bool = true
}

struct PendingOfflineTransaction: Codable, Identifiable {
    let id: UUID
    let payload: TransactionCreateRequest
    let createdAt: String
}

// MARK: - Credit Card Bill Models

struct Bill: Codable, Identifiable, Equatable {
    let id: Int
    var bank_name: String
    var statement_month: String?
    var statement_date: String?
    var statement_start_date: String?
    var due_date: String
    var total_amount: Double
    var minimum_amount: Double
    var status: String
    var pdf_filename: String?
    var debit_account_id: Int?
    var credit_account_id: Int?
    var paid_date: String?
    var created_at: String?

    var isPaid: Bool {
        let up = status.uppercased()
        return up == AppConstants.BillStatus.paid || up == AppConstants.BillStatus.verified
    }

    var isVerifiedOnly: Bool {
        status.uppercased() == AppConstants.BillStatus.verified
    }

    var statusBadgeText: String {
        switch status.uppercased() {
        case AppConstants.BillStatus.verified:
            return "已核對無誤"
        case AppConstants.BillStatus.paid:
            return "已核對結案"
        default:
            return "待比對核對"
        }
    }
}

struct BillCreateRequest: Codable {
    let bank_name: String
    let statement_month: String?
    let due_date: String
    let total_amount: Double
    let minimum_amount: Double
    let status: String
    let debit_account_id: Int?
    let credit_account_id: Int?
}

// MARK: - Recurring Expense Models

struct RecurringExpense: Codable, Identifiable, Equatable {
    let id: Int
    var name: String
    var amount: Double
    var category: String
    var frequency: String
    var due_month: Int?
    var due_day: Int?
    var account_id: Int?
    var auto_debit: Bool
    var is_active: Bool
    var notes: String?
    var monthly_amortized_amount: Double?
    var is_due_this_month: Bool?
    var last_charged_month: String?
}

struct RecurringExpenseSummary: Codable, Equatable {
    var total_monthly_amount: Double = 0
    var total_yearly_amount: Double = 0
    var monthly_count: Int = 0
    var yearly_count: Int = 0
    var items: [RecurringExpense] = []
}

struct RecurringCreateRequest: Codable {
    let name: String
    let amount: Double
    let category: String
    let frequency: String
    let due_month: Int?
    let due_day: Int?
    let account_id: Int?
    let auto_debit: Bool
    let is_active: Bool
    let notes: String?
}

// MARK: - Stock Portfolio Models

struct StockHolding: Codable, Identifiable, Equatable {
    let id: Int
    var symbol: String
    var name: String?
    var shares: Double
    var cost_price: Double
    var currency: String?
    var notes: String?
    var current_price: Double?
    var total_cost: Double?
    var market_value: Double?
    var unrealized_pnl: Double?
    var return_rate: Double?
    var market_value_twd: Double?
    var unrealized_pnl_twd: Double?
}

struct StockPortfolioSummary: Codable, Equatable {
    var total_market_value_twd: Double = 0
    var total_cost_twd: Double = 0
    var total_unrealized_pnl_twd: Double = 0
    var total_return_rate: Double = 0
    var usd_to_twd_rate: Double = 32.0
    var holdings: [StockHolding] = []
}

struct StockCreateRequest: Codable {
    let symbol: String
    let name: String?
    let shares: Double
    let cost_price: Double
    let currency: String?
    let notes: String?
}

struct StockUpdateRequest: Codable {
    let symbol: String?
    let name: String?
    let shares: Double?
    let cost_price: Double?
    let currency: String?
    let notes: String?
}

struct StockRefreshResponse: Codable {
    let status: String?
    let message: String?
    let updated_count: Int?
}

struct ParsedStockHoldingItem: Codable, Identifiable, Equatable {
    var localId: UUID = UUID()
    var id: UUID { localId }
    var symbol: String
    var name: String
    var shares: Double
    var cost_price: Double
    var current_price: Double
    var currency: String
    var matched_stock_id: Int?
    var existing_shares: Double?
    var existing_cost_price: Double?
    var action_hint: String

    enum CodingKeys: String, CodingKey {
        case symbol, name, shares, cost_price, current_price, currency
        case matched_stock_id, existing_shares, existing_cost_price, action_hint
    }
}

struct StockScreenshotParseResponse: Codable {
    let success: Bool
    let error: String?
    let broker_name: String?
    let summary: String?
    let items: [ParsedStockHoldingItem]
}

struct StockScreenshotApplyItem: Codable {
    let symbol: String
    let name: String?
    let shares: Double
    let cost_price: Double
    let current_price: Double?
    let currency: String
}

struct StockScreenshotApplyRequest: Codable {
    let items: [StockScreenshotApplyItem]
    let replace_missing: Bool
}

struct StockScreenshotApplyResponse: Codable {
    let status: String
    let message: String
    let created_count: Int
    let updated_count: Int
    let deleted_count: Int
    let portfolio: StockPortfolioSummary
}

// MARK: - Credit Card Installment Models

struct InstallmentPlan: Codable, Identifiable, Equatable {
    let id: Int
    var name: String
    var total_amount: Double
    var total_periods: Int
    var current_period: Int
    var monthly_amount: Double
    var category: String
    var account_id: Int?
    var account_name: String?
    var start_date: String
    var billing_day: Int
    var status: String
    var paid_amount: Double
    var remaining_amount: Double
    var progress_percent: Double
    var next_due_date: String?
    var next_amount: Double?
}

struct InstallmentCreateRequest: Codable {
    let name: String
    let total_amount: Double
    let total_periods: Int
    let category: String
    let account_id: Int?
    let start_date: String
    let billing_day: Int
    let interest_rate: Double
    let monthly_fee: Double
    let notes: String?
    let auto_record: Bool
    let record_first_period: Bool
}

struct GenericActionResponse: Codable {
    let status: String?
    let message: String?
}

// MARK: - Onboarding & Payment Method Mapping Models

struct PaymentMethodItem: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var icon: String
    var account_id: Int
    var account_name: String?
    var keywords: [String]
    var deduct_immediately: Bool
    var is_default: Bool
}

struct PaymentMethodListUpdate: Codable {
    let payment_methods: [PaymentMethodItem]
}

struct AppModeUpdateRequest: Codable {
    let app_mode: String
}

struct OnboardingCompleteRequest: Codable {
    let app_mode: String
    let monthly_salary: Double?
    let salary_pay_day: Int?
    let auto_salary_income: Bool?
    let salary_account_id: Int?
    let payment_methods: [PaymentMethodItem]?
    let gemini_api_key: String?
    let imap_email: String?
    let imap_app_password: String?
    let id_card_password: String?
    let dbs_pdf_password: String?
    let invoice_mcp_enabled: Bool?
    let invoice_mcp_url: String?
    let invoice_mcp_token: String?
    let invoice_cash_account_id: Int?
}

struct OnboardingStateResponse: Codable, Equatable {
    let onboarding_completed: Bool
    let app_mode: String
    let default_ledger_account_id: Int?
    let payment_methods: [PaymentMethodItem]
    let has_gemini_api_key: Bool?
    let is_imap_configured: Bool?
    let imap_email: String?
    let has_pdf_password: Bool?
    let invoice_mcp_enabled: Bool?
    let has_invoice_mcp_token: Bool?
    let invoice_mcp_url: String?
    let invoice_cash_account_id: Int?
}

struct InvoiceMcpTestRequest: Codable {
    let invoice_mcp_url: String?
    let invoice_mcp_token: String?
}

struct InvoiceMcpTestResponse: Codable {
    let success: Bool
    let message: String
    let tools: [String]?
    let current_period: String?
}

struct InvoiceSyncRequest: Codable {
    var days: Int = 30
    var period: String? = nil
}

struct InvoiceSyncDetailItem: Codable, Identifiable {
    var id: String { invoice_number }
    let invoice_number: String
    let date: String
    let merchant: String
    let amount: Double
    let action: String
    let category: String
    let transaction_id: Int?
    let account_name: String?
    let items_summary: String?
}

struct InvoiceSyncResponse: Codable {
    let status: String
    let message: String
    let fetched_count: Int
    let merged_count: Int
    let created_cash_count: Int
    let skipped_duplicate_count: Int
    let details: [InvoiceSyncDetailItem]
}

struct ImapTestRequest: Codable {
    let imap_email: String?
    let imap_app_password: String?
}

struct ImapTestResponse: Codable {
    let success: Bool
    let message: String
}

struct CategoryRulesResponse: Codable {
    let rules: [String: String]
}

struct SuspectedDuplicateTxSnapshot: Codable, Equatable {
    let id: Int
    let amount: Double
    let date: String
    let description: String
    let category: String
    let account_id: Int
    let account_name: String
    let invoice_number: String?
    let items_summary: String?
}

struct SuspectedDuplicatePairItem: Codable, Identifiable, Equatable {
    var id: String { pair_key }
    let pair_key: String
    let keep_tx: SuspectedDuplicateTxSnapshot
    let remove_tx: SuspectedDuplicateTxSnapshot
    let time_gap_minutes: Int
    let reason: String
}

struct SuspectedDuplicatesResponse: Codable {
    let count: Int
    let pairs: [SuspectedDuplicatePairItem]
}

struct MergeDuplicateRequest: Codable {
    let keep_tx_id: Int
    let remove_tx_id: Int
    let learn_alias: Bool
}

struct DismissDuplicateRequest: Codable {
    let tx_id_a: Int
    let tx_id_b: Int
}

struct TransactionDraftTemplate: Identifiable, Hashable {
    let id: String
    let title: String
    let amount: Double
    let category: String
    let description: String
    let accountId: Int
    let txTypeRaw: String
}
