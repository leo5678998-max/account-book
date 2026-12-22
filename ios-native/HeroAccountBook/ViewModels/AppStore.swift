import Foundation
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    // MARK: - Published State
    @Published var accounts: [Account] = [] {
        didSet { recomputeAccountSummaries() }
    }
    @Published var transactions: [Transaction] = [] {
        didSet { recomputeTransactionSummaries() }
    }
    @Published var bills: [Bill] = [] {
        didSet { recomputeBillSummaries() }
    }
    @Published var recurringSummary: RecurringExpenseSummary = RecurringExpenseSummary()
    @Published var stockPortfolio: StockPortfolioSummary = StockPortfolioSummary()
    @Published var installments: [InstallmentPlan] = [] {
        didSet { recomputeInstallmentSummaries() }
    }
    @Published var categories: [String] = AppConstants.defaultCategories
    @Published var categoryRules: [String: String] = [:]
    @Published var monthlyTrends: MonthlyTrendsResponse?
    @Published var settingsStatus: SettingsStatus = SettingsStatus()
    @Published var currentUser: UserProfile?

    @Published var pendingOfflineTransactions: [PendingOfflineTransaction] = []
    @Published var isSyncing: Bool = false
    @Published var isSyncingInvoices: Bool = false
    @Published var isRefreshingStocks: Bool = false
    @Published var isAssetsRevealed: Bool = false
    @Published var suspectedDuplicates: [SuspectedDuplicatePairItem] = []
    @Published var isOnline: Bool = true
    @Published var lastSyncedText: String = "尚未同步"
    @Published var bannerMessage: String?
    @Published var bannerIsError: Bool = false

    @Published var themeStyle: AppConstants.ThemeStyle {
        didSet {
            UserDefaults.standard.set(themeStyle.rawValue, forKey: AppConstants.StorageKeys.themeStyle)
            let isCourage = (themeStyle == .courage)
            if courageAdvisorMode != isCourage {
                courageAdvisorMode = isCourage
            }
            syncDefaultAdvisorWelcomeIfUntouched()
        }
    }

    @Published var courageAdvisorMode: Bool {
        didSet {
            UserDefaults.standard.set(courageAdvisorMode, forKey: AppConstants.StorageKeys.courageAdvisorMode)
        }
    }

    @Published var serverURL: String {
        didSet {
            UserDefaults.standard.set(serverURL, forKey: AppConstants.StorageKeys.serverURL)
        }
    }

    @Published var appMode: AppConstants.AppUsageMode {
        didSet {
            UserDefaults.standard.set(appMode.rawValue, forKey: AppConstants.StorageKeys.appUsageMode)
        }
    }

    @Published var onboardingCompleted: Bool {
        didSet {
            UserDefaults.standard.set(onboardingCompleted, forKey: AppConstants.StorageKeys.onboardingCompleted)
        }
    }

    @Published var shouldPresentOnboarding: Bool = false
    @Published var requiresAuthentication: Bool = false
    @Published var isSigningInWithGoogle: Bool = false
    @Published var isSigningInAsGuest: Bool = false
    @Published var authConfig: AuthConfigResponse?
    @Published var paymentMethods: [PaymentMethodItem] = []

    @Published var advisorMessages: [AdvisorHistoryMessage] = []

    var palette: ThemePalette {
        ThemePalette(style: themeStyle)
    }

    // MARK: - Precomputed Financial Summaries (Updated on array mutation, O(1) read in Views)

    private(set) var liquidCashBalance: Double = 0
    private(set) var unpaidBillsTotal: Double = 0
    private(set) var pendingBillsCount: Int = 0
    private(set) var installmentsRemainingTotal: Double = 0
    private(set) var currentMonthExpense: Double = 0
    private(set) var currentMonthIncome: Double = 0
    private(set) var todayExpense: Double = 0
    private(set) var currentMonthExpenseCount: Int = 0
    private(set) var currentMonthTopCategories: [(category: String, amount: Double, pct: Double)] = []
    private var accountNameById: [Int: String] = [:]

    var netWorth: Double {
        liquidCashBalance + stockPortfolio.total_market_value_twd - installmentsRemainingTotal
    }

    var currentMonthKey: String {
        Formatters.yearMonthString(Date())
    }

    var currentMonthNet: Double {
        currentMonthIncome - currentMonthExpense
    }

    var isExpenseOnlyMode: Bool {
        appMode == .expenseOnly
    }

    func accountName(for id: Int?) -> String {
        guard let id = id else { return "未指定帳戶" }
        return accountNameById[id] ?? "帳戶 #\(id)"
    }

    private func recomputeAccountSummaries() {
        var cash: Double = 0
        var nameMap: [Int: String] = Dictionary(minimumCapacity: accounts.count)
        for acc in accounts {
            nameMap[acc.id] = acc.name
            if acc.typeEnum != .credit {
                cash += acc.balance
            }
        }
        liquidCashBalance = cash
        accountNameById = nameMap
    }

    private func recomputeBillSummaries() {
        var unpaidTotal: Double = 0
        var pendingCount = 0
        for bill in bills where !bill.isPaid {
            unpaidTotal += bill.total_amount
            pendingCount += 1
        }
        unpaidBillsTotal = unpaidTotal
        pendingBillsCount = pendingCount
    }

    private func recomputeInstallmentSummaries() {
        var remaining: Double = 0
        for plan in installments where plan.status.uppercased() == "ACTIVE" {
            remaining += plan.remaining_amount
        }
        installmentsRemainingTotal = remaining
    }

    private func recomputeTransactionSummaries() {
        let now = Date()
        let monthKey = Formatters.yearMonthString(now)
        let todayPrefix = Formatters.toAPIDateOnly(now)

        var monthExpense: Double = 0
        var monthIncome: Double = 0
        var dayExpense: Double = 0
        var monthExpCount = 0
        var groupedCategories: [String: Double] = [:]

        for tx in transactions {
            let txType = tx.typeEnum
            let inCurrentMonth = tx.yearMonth == monthKey

            if inCurrentMonth {
                switch txType {
                case .expense:
                    monthExpense += tx.amount
                    monthExpCount += 1
                    groupedCategories[tx.category, default: 0] += tx.amount
                case .income, .refund:
                    monthIncome += tx.amount
                case .transfer:
                    break
                }
            }

            if txType == .expense && tx.dayKey == todayPrefix {
                dayExpense += tx.amount
            }
        }

        currentMonthExpense = monthExpense
        currentMonthIncome = monthIncome
        todayExpense = dayExpense
        currentMonthExpenseCount = monthExpCount

        if monthExpense > 0 {
            currentMonthTopCategories = groupedCategories
                .sorted { $0.value > $1.value }
                .prefix(3)
                .map { (category: $0.key, amount: $0.value, pct: ($0.value / monthExpense) * 100.0) }
        } else {
            currentMonthTopCategories = []
        }
    }

    private func recomputeAllSummaries() {
        recomputeAccountSummaries()
        recomputeBillSummaries()
        recomputeInstallmentSummaries()
        recomputeTransactionSummaries()
    }

    // MARK: - Initialization

    init() {
        let savedTheme = UserDefaults.standard.string(forKey: AppConstants.StorageKeys.themeStyle) ?? AppConstants.ThemeStyle.courage.rawValue
        let resolvedTheme = AppConstants.ThemeStyle(rawValue: savedTheme) ?? .courage
        self.themeStyle = resolvedTheme

        if resolvedTheme == .midnight {
            self.courageAdvisorMode = false
        } else if UserDefaults.standard.object(forKey: AppConstants.StorageKeys.courageAdvisorMode) != nil {
            self.courageAdvisorMode = UserDefaults.standard.bool(forKey: AppConstants.StorageKeys.courageAdvisorMode)
        } else {
            self.courageAdvisorMode = true
        }

        let savedURL = UserDefaults.standard.string(forKey: AppConstants.StorageKeys.serverURL) ?? AppConstants.defaultServerURL
        self.serverURL = savedURL.isEmpty ? AppConstants.defaultServerURL : savedURL

        let savedMode = UserDefaults.standard.string(forKey: AppConstants.StorageKeys.appUsageMode) ?? AppConstants.AppUsageMode.fullAsset.rawValue
        self.appMode = AppConstants.AppUsageMode(rawValue: savedMode) ?? .fullAsset
        self.onboardingCompleted = UserDefaults.standard.bool(forKey: AppConstants.StorageKeys.onboardingCompleted)

        if APIClient.shared.accessToken == nil {
            self.requiresAuthentication = true
        } else {
            loadFromLocalCache()
        }
        recomputeAllSummaries()

        advisorMessages = [
            AdvisorHistoryMessage(
                role: "assistant",
                content: ThemePalette(style: resolvedTheme).advisorWelcomeMessage
            )
        ]
    }

    private func syncDefaultAdvisorWelcomeIfUntouched() {
        guard advisorMessages.count == 1, advisorMessages[0].role == "assistant" else { return }
        let current = advisorMessages[0].content
        if current == ThemePalette.courageWelcomeMessage || current == ThemePalette.midnightWelcomeMessage {
            advisorMessages = [
                AdvisorHistoryMessage(
                    role: "assistant",
                    content: palette.advisorWelcomeMessage
                )
            ]
        }
    }

    private func loadFromLocalCache() {
        let snap = LocalCacheStore.shared.load()
        self.accounts = snap.accounts
        self.transactions = snap.transactions
        self.bills = snap.bills
        self.recurringSummary = snap.recurringSummary
        self.stockPortfolio = snap.stockPortfolio
        self.installments = snap.installments
        self.categories = snap.categories.isEmpty ? AppConstants.defaultCategories : snap.categories
        self.pendingOfflineTransactions = snap.pendingOfflineTransactions
        if let synced = snap.lastSyncedAt {
            self.lastSyncedText = "快取 \(Formatters.displayDateTime(synced))"
        }
        if let rawMode = snap.appModeRaw, let parsedMode = AppConstants.AppUsageMode(rawValue: rawMode) {
            self.appMode = parsedMode
        }
        if let completed = snap.onboardingCompleted {
            self.onboardingCompleted = completed
        }
        if let methods = snap.paymentMethods, !methods.isEmpty {
            self.paymentMethods = methods
        }
        if let cachedRules = snap.categoryRules {
            self.categoryRules = cachedRules
        }
    }

    private func persistCache() {
        let snap = CachedAppSnapshot(
            accounts: accounts,
            transactions: transactions,
            bills: bills,
            recurringSummary: recurringSummary,
            stockPortfolio: stockPortfolio,
            installments: installments,
            categories: categories,
            pendingOfflineTransactions: pendingOfflineTransactions,
            lastSyncedAt: Formatters.toAPIDateTime(Date()),
            appModeRaw: appMode.rawValue,
            onboardingCompleted: onboardingCompleted,
            paymentMethods: paymentMethods,
            categoryRules: categoryRules
        )
        LocalCacheStore.shared.save(snap)
    }

    func showBanner(_ message: String, isError: Bool = false) {
        bannerMessage = message
        bannerIsError = isError
        Task {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if self.bannerMessage == message {
                self.bannerMessage = nil
            }
        }
    }

    // MARK: - Full Cloud Sync

    private func fetchOptional<T: Decodable>(_ path: String) async -> T? {
        try? await APIClient.shared.request(path)
    }

    func refreshAll(silent: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        if let cfg: AuthConfigResponse = await fetchOptional("/api/auth/config") {
            self.authConfig = cfg
        }

        // 尚未登入（無 JWT）時停留在「Guest / Gmail」雙入口選擇畫面，避免未驗證直接載入他人帳本
        guard APIClient.shared.accessToken != nil else {
            self.isOnline = (self.authConfig != nil)
            self.requiresAuthentication = true
            return
        }

        await flushOfflineQueueIfNeeded()

        do {
            async let accTask: [Account] = APIClient.shared.request("/api/accounts")
            async let txTask: [Transaction] = APIClient.shared.request("/api/transactions")
            async let billsTask: [Bill] = APIClient.shared.request("/api/bills")
            async let recTask: RecurringExpenseSummary = APIClient.shared.request("/api/recurring-expenses")

            let (fetchedAccounts, fetchedTransactions, fetchedBills, fetchedRecurring) = try await (accTask, txTask, billsTask, recTask)

            self.accounts = fetchedAccounts
            self.transactions = fetchedTransactions.sorted { $0.parsedDate > $1.parsedDate }
            self.bills = fetchedBills
            self.recurringSummary = fetchedRecurring
            self.isOnline = true
            self.requiresAuthentication = false
            self.lastSyncedText = "雲端已同步 \(Formatters.displayDateTime(Formatters.toAPIDateTime(Date())))"

            // Concurrent secondary endpoints so refresh completes in 1 RTT instead of 8 sequential waits
            async let meTask: UserProfile? = fetchOptional("/api/auth/me")
            async let catTask: CategoriesResponse? = fetchOptional("/api/categories")
            async let rulesTask: CategoryRulesResponse? = fetchOptional("/api/transactions/category-rules")
            async let stocksTask: StockPortfolioSummary? = fetchOptional("/api/stocks")
            async let plansTask: [InstallmentPlan]? = fetchOptional("/api/installments")
            async let trendsTask: MonthlyTrendsResponse? = fetchOptional("/api/analytics/monthly-trends?months=6")
            async let stTask: SettingsStatus? = fetchOptional("/api/settings")
            async let obTask: OnboardingStateResponse? = fetchOptional("/api/onboarding/state")
            async let dupTask: SuspectedDuplicatesResponse? = fetchOptional("/api/invoices/suspected-duplicates")

            let (me, catRes, rulesRes, stocks, plans, trends, st, ob, dupRes) = await (
                meTask, catTask, rulesTask, stocksTask, plansTask, trendsTask, stTask, obTask, dupTask
            )

            if let me { self.currentUser = me }
            if let catRes, !catRes.categories.isEmpty { self.categories = catRes.categories }
            if let rulesRes { self.categoryRules = rulesRes.rules }
            if let stocks { self.stockPortfolio = stocks }
            if let plans { self.installments = plans }
            if let trends { self.monthlyTrends = trends }
            if let st { self.settingsStatus = st }
            if let dupRes { self.suspectedDuplicates = dupRes.pairs }
            if let ob {
                if let parsedMode = AppConstants.AppUsageMode(rawValue: ob.app_mode) {
                    self.appMode = parsedMode
                }
                self.onboardingCompleted = ob.onboarding_completed
                self.paymentMethods = ob.payment_methods
                if !ob.onboarding_completed {
                    self.shouldPresentOnboarding = true
                }
                // 若後端剛自動建立了預設總帳帳戶，同步重新載入帳戶清單
                if self.accounts.isEmpty, let updatedAccounts: [Account] = await fetchOptional("/api/accounts") {
                    self.accounts = updatedAccounts
                }
            }

            persistCache()
            if !silent {
                showBanner("已與 Fly.io 雲端同步最新帳本")
            }
            Task { [weak self] in
                await self?.syncInvoicesFromMcpIfNeededOnForeground()
            }
        } catch let apiErr as APIError {
            if case .httpError(let statusCode, _) = apiErr, statusCode == 401 {
                self.isOnline = true
                self.requiresAuthentication = true
            } else {
                self.isOnline = false
                if !silent {
                    showBanner("目前處於離線快取模式：\(apiErr.localizedDescription)", isError: true)
                }
            }
        } catch {
            self.isOnline = false
            if !silent {
                showBanner("目前處於離線快取模式：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func flushOfflineQueueIfNeeded() async {
        guard !pendingOfflineTransactions.isEmpty else { return }
        var remaining: [PendingOfflineTransaction] = []
        var syncedCount = 0

        for item in pendingOfflineTransactions {
            do {
                let _: Transaction = try await APIClient.shared.requestWithBody("/api/transactions", method: "POST", body: item.payload)
                syncedCount += 1
            } catch {
                remaining.append(item)
            }
        }
        pendingOfflineTransactions = remaining
        if syncedCount > 0 {
            showBanner("已自動補傳 \(syncedCount) 筆離線記帳至雲端")
        }
    }

    // MARK: - Authentication

    func login(username: String, password: String) async throws {
        let payload = LoginRequest(username: username, password: password)
        let res: TokenResponse = try await APIClient.shared.requestWithBody("/api/auth/login", method: "POST", body: payload)
        resetLocalSessionData()
        UserDefaults.standard.set(res.access_token, forKey: AppConstants.StorageKeys.accessToken)
        UserDefaults.standard.set(res.user.username, forKey: AppConstants.StorageKeys.currentUsername)
        UserDefaults.standard.set(res.user.effectiveName, forKey: AppConstants.StorageKeys.currentDisplayName)
        self.currentUser = res.user
        self.requiresAuthentication = false
        await refreshAll(silent: true)
        showBanner("歡迎回來，\(res.user.effectiveName)！")
    }

    func loginAsGuest() async throws {
        isSigningInAsGuest = true
        defer { isSigningInAsGuest = false }

        let res: TokenResponse = try await APIClient.shared.request("/api/auth/guest", method: "POST")
        resetLocalSessionData()
        UserDefaults.standard.set(res.access_token, forKey: AppConstants.StorageKeys.accessToken)
        UserDefaults.standard.set(res.user.username, forKey: AppConstants.StorageKeys.currentUsername)
        UserDefaults.standard.set(res.user.effectiveName, forKey: AppConstants.StorageKeys.currentDisplayName)
        self.currentUser = res.user
        self.requiresAuthentication = false
        await refreshAll(silent: true)
        self.shouldPresentOnboarding = true
        showBanner("已建立獨立 Guest 訪客雲端帳本，隨時可綁定 Gmail 保存資料！")
    }

    private func resetLocalSessionData() {
        LocalCacheStore.shared.clear()
        self.accounts = []
        self.transactions = []
        self.bills = []
        self.recurringSummary = RecurringExpenseSummary()
        self.stockPortfolio = StockPortfolioSummary()
        self.installments = []
        self.monthlyTrends = nil
        self.paymentMethods = []
        self.categoryRules = [:]
        self.pendingOfflineTransactions = []
        self.onboardingCompleted = false
        self.shouldPresentOnboarding = false
    }

    func logoutToDefaultSession() async {
        UserDefaults.standard.removeObject(forKey: AppConstants.StorageKeys.accessToken)
        await refreshAll(silent: true)
        showBanner("已切換回預設主帳本連線")
    }

    // MARK: - Category Memory Rules

    private static let ignoredCategoryRuleKeys: Set<String> = [
        "", "apple pay 快速交易", "未知商店", "一般消費", "手動記帳", "line pay", "apple pay"
    ]

    private func normalizeCategoryRuleKey(_ raw: String) -> String {
        let invisibleScalars: Set<UInt32> = [0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        let strippedInvisible = String(raw.unicodeScalars.filter { !invisibleScalars.contains($0.value) })
        var clean = strippedInvisible.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("[退款]") {
            clean = String(clean.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return clean.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .lowercased()
    }

    func suggestedCategory(for description: String) -> String? {
        let norm = normalizeCategoryRuleKey(description)
        guard !norm.isEmpty, !Self.ignoredCategoryRuleKeys.contains(norm) else { return nil }

        var candidates = [norm]
        if let dashRange = norm.range(of: " - ") {
            let head = String(norm[..<dashRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty && !Self.ignoredCategoryRuleKeys.contains(head) {
                candidates.append(head)
            }
        }

        for cand in candidates {
            if let exact = categoryRules[cand], !exact.isEmpty {
                return exact
            }
        }

        var bestLen = 0
        var bestCategory: String?
        for (ruleKey, cat) in categoryRules where ruleKey.count >= 2 && !Self.ignoredCategoryRuleKeys.contains(ruleKey) && !cat.isEmpty {
            for cand in candidates where cand.contains(ruleKey) && ruleKey.count > bestLen {
                bestLen = ruleKey.count
                bestCategory = cat
            }
        }
        return bestCategory
    }

    private func recordLocalCategoryRule(description: String?, category: String, txType: String) {
        guard txType.uppercased() != AppConstants.TransactionType.transfer.rawValue else { return }
        let norm = normalizeCategoryRuleKey(description ?? "")
        guard !norm.isEmpty, !Self.ignoredCategoryRuleKeys.contains(norm), !category.isEmpty else { return }
        categoryRules[norm] = category
        if let dashRange = norm.range(of: " - ") {
            let head = String(norm[..<dashRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if head.count >= 2 && !Self.ignoredCategoryRuleKeys.contains(head) {
                categoryRules[head] = category
            }
        }
    }

    // MARK: - Transactions CRUD (Fast Local Optimistic + Background Sync)

    private func applyLocalTransactionImpact(_ tx: Transaction, reverse: Bool) {
        guard tx.affects_balance ?? true else { return }
        let sign: Double = reverse ? -1.0 : 1.0
        let delta: Double
        switch tx.typeEnum {
        case .expense, .transfer:
            delta = -tx.amount * sign
        case .income, .refund:
            delta = abs(tx.amount) * sign
        }

        if let idx = accounts.firstIndex(where: { $0.id == tx.account_id }) {
            accounts[idx].balance += delta
        }
        if tx.typeEnum == .transfer, let targetId = tx.target_account_id,
           let targetIdx = accounts.firstIndex(where: { $0.id == targetId }) {
            accounts[targetIdx].balance -= delta
        }
    }

    private func syncLedgerAfterMutation(refreshRules: Bool) async {
        async let accTask: [Account]? = fetchOptional("/api/accounts")
        async let txTask: [Transaction]? = fetchOptional("/api/transactions")
        async let trendsTask: MonthlyTrendsResponse? = fetchOptional("/api/analytics/monthly-trends?months=6")
        async let rulesTask: CategoryRulesResponse? = refreshRules ? fetchOptional("/api/transactions/category-rules") : nil

        let (fetchedAccounts, fetchedTransactions, fetchedTrends, fetchedRules) = await (
            accTask, txTask, trendsTask, rulesTask
        )

        if let fetchedAccounts { self.accounts = fetchedAccounts }
        if let fetchedTransactions {
            self.transactions = fetchedTransactions.sorted { $0.parsedDate > $1.parsedDate }
        }
        if let fetchedTrends { self.monthlyTrends = fetchedTrends }
        if let fetchedRules { self.categoryRules = fetchedRules.rules }
        self.lastSyncedText = "雲端已同步 \(Formatters.displayDateTime(Formatters.toAPIDateTime(Date())))"
        persistCache()
    }

    func updateTransactionCategory(_ tx: Transaction, newCategory: String) async {
        guard tx.category != newCategory else { return }
        let req = TransactionCreateRequest(
            amount: tx.amount,
            currency: tx.currency ?? "TWD",
            original_amount: tx.original_amount ?? tx.amount,
            exchange_rate: tx.exchange_rate ?? 1.0,
            tx_type: tx.tx_type,
            account_id: tx.account_id,
            target_account_id: tx.target_account_id,
            category: newCategory,
            description: tx.description,
            date: tx.date,
            affects_balance: tx.affects_balance ?? true
        )
        _ = await saveTransaction(req, editingId: tx.id)
    }

    var frequentTransactionTemplates: [TransactionDraftTemplate] {
        var bucket: [String: (count: Int, latestTx: Transaction, title: String)] = [:]
        let recentExpenses = transactions.prefix(150).filter { $0.typeEnum == .expense }
        for tx in recentExpenses {
            let title = tx.merchantDisplayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty,
                  title != tx.category,
                  !title.contains("離線待同步") else {
                continue
            }
            let roundedAmt = Int(tx.amount.rounded())
            guard roundedAmt > 0 else { continue }
            let key = "\(title.lowercased())_\(roundedAmt)"
            if let existing = bucket[key] {
                bucket[key] = (existing.count + 1, existing.latestTx, existing.title)
            } else {
                bucket[key] = (1, tx, title)
            }
        }
        return bucket.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.latestTx.parsedDate > rhs.latestTx.parsedDate
            }
            .prefix(4)
            .map { entry in
                let shortName = entry.title.count > 8 ? String(entry.title.prefix(8)) + "…" : entry.title
                return TransactionDraftTemplate(
                    id: "\(entry.latestTx.id)-\(Int(entry.latestTx.amount.rounded()))",
                    title: "\(shortName) $\(Int(entry.latestTx.amount.rounded()))",
                    amount: entry.latestTx.amount,
                    category: entry.latestTx.category,
                    description: entry.title,
                    accountId: entry.latestTx.account_id,
                    txTypeRaw: entry.latestTx.tx_type
                )
            }
    }

    func saveTransaction(_ req: TransactionCreateRequest, editingId: Int? = nil) async -> Bool {
        do {
            if let txId = editingId, txId > 0 {
                let previousTx = transactions.first(where: { $0.id == txId })
                let savedTx: Transaction = try await APIClient.shared.requestWithBody("/api/transactions/\(txId)", method: "PUT", body: req)
                if let previousTx {
                    applyLocalTransactionImpact(previousTx, reverse: true)
                }
                applyLocalTransactionImpact(savedTx, reverse: false)
                if let idx = transactions.firstIndex(where: { $0.id == txId }) {
                    transactions[idx] = savedTx
                } else {
                    transactions.insert(savedTx, at: 0)
                }
                transactions.sort { $0.parsedDate > $1.parsedDate }
                recordLocalCategoryRule(description: req.description, category: req.category, txType: req.tx_type)
                persistCache()
                showBanner("交易明細已更新")
                Task { [weak self] in
                    await self?.syncLedgerAfterMutation(refreshRules: true)
                }
                return true
            } else {
                let savedTx: Transaction = try await APIClient.shared.requestWithBody("/api/transactions", method: "POST", body: req)
                applyLocalTransactionImpact(savedTx, reverse: false)
                transactions.insert(savedTx, at: 0)
                transactions.sort { $0.parsedDate > $1.parsedDate }
                persistCache()
                showBanner("記帳成功！\(Formatters.twd(savedTx.amount))")
                Task { [weak self] in
                    await self?.syncLedgerAfterMutation(refreshRules: false)
                }
                return true
            }
        } catch {
            if editingId == nil {
                // Offline fallback queue
                let pending = PendingOfflineTransaction(
                    id: UUID(),
                    payload: req,
                    createdAt: Formatters.toAPIDateTime(Date())
                )
                pendingOfflineTransactions.append(pending)
                let tempId = -(Int(Date().timeIntervalSince1970) % 100_000)
                let localTx = Transaction(
                    id: tempId,
                    amount: req.amount,
                    currency: req.currency,
                    original_amount: req.original_amount,
                    exchange_rate: req.exchange_rate,
                    tx_type: req.tx_type,
                    account_id: req.account_id,
                    target_account_id: req.target_account_id,
                    category: req.category,
                    description: (req.description ?? "") + " [離線待同步]",
                    date: req.date ?? Formatters.toAPIDateTime(Date()),
                    bill_id: nil,
                    related_transaction_id: nil,
                    affects_balance: req.affects_balance,
                    is_reconciled: false,
                    installment_plan_id: nil,
                    installment_period: nil
                )
                transactions.insert(localTx, at: 0)
                persistCache()
                showBanner("網路暫時離線，已存入本機佇列，連線後將自動上傳")
                return true
            } else {
                showBanner("更新失敗：\(error.localizedDescription)", isError: true)
                return false
            }
        }
    }

    func deleteTransaction(_ tx: Transaction) async {
        if tx.id < 0 {
            transactions.removeAll { $0.id == tx.id }
            persistCache()
            return
        }
        do {
            let _: GenericActionResponse = try await APIClient.shared.request("/api/transactions/\(tx.id)", method: "DELETE")
            applyLocalTransactionImpact(tx, reverse: true)
            transactions.removeAll { $0.id == tx.id }
            persistCache()
            showBanner("交易已刪除並還原帳戶餘額")
            Task { [weak self] in
                await self?.syncLedgerAfterMutation(refreshRules: false)
            }
        } catch {
            showBanner("刪除失敗：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Accounts CRUD

    private func syncAccountsAndBillsInBackground(includeTransactions: Bool = false) async {
        async let accTask: [Account]? = fetchOptional("/api/accounts")
        async let billTask: [Bill]? = fetchOptional("/api/bills")
        async let txTask: [Transaction]? = includeTransactions ? fetchOptional("/api/transactions") : nil

        let (fetchedAccounts, fetchedBills, fetchedTransactions) = await (accTask, billTask, txTask)
        if let fetchedAccounts { self.accounts = fetchedAccounts }
        if let fetchedBills { self.bills = fetchedBills }
        if let fetchedTransactions {
            self.transactions = fetchedTransactions.sorted { $0.parsedDate > $1.parsedDate }
        }
        self.lastSyncedText = "雲端已同步 \(Formatters.displayDateTime(Formatters.toAPIDateTime(Date())))"
        persistCache()
    }

    private func syncRecurringInBackground() async {
        if let summary: RecurringExpenseSummary = await fetchOptional("/api/recurring-expenses") {
            self.recurringSummary = summary
            persistCache()
        }
    }

    func createAccount(_ req: AccountCreateRequest) async -> Bool {
        do {
            let created: Account = try await APIClient.shared.requestWithBody("/api/accounts", method: "POST", body: req)
            accounts.append(created)
            persistCache()
            showBanner("已新增帳戶【\(req.name)】")
            Task { [weak self] in
                await self?.syncAccountsAndBillsInBackground()
            }
            return true
        } catch {
            showBanner("新增帳戶失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func updateAccount(id: Int, req: AccountUpdateRequest) async -> Bool {
        do {
            let updated: Account = try await APIClient.shared.requestWithBody("/api/accounts/\(id)", method: "PUT", body: req)
            if let idx = accounts.firstIndex(where: { $0.id == id }) {
                accounts[idx] = updated
            } else {
                accounts.append(updated)
            }
            persistCache()
            showBanner("帳戶資料已更新")
            Task { [weak self] in
                await self?.syncAccountsAndBillsInBackground()
            }
            return true
        } catch {
            showBanner("更新帳戶失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func deleteAccount(id: Int) async {
        do {
            let _: GenericActionResponse = try await APIClient.shared.request("/api/accounts/\(id)", method: "DELETE")
            accounts.removeAll { $0.id == id }
            persistCache()
            showBanner("帳戶已刪除")
            Task { [weak self] in
                await self?.syncAccountsAndBillsInBackground()
            }
        } catch {
            showBanner("刪除帳戶失敗：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Bills & Gmail Sync

    func payBill(_ bill: Bill, accountId: Int?) async {
        var path = "/api/bills/\(bill.id)/pay"
        if let accId = accountId {
            path += "?account_id=\(accId)"
        }
        do {
            let res: GenericActionResponse = try await APIClient.shared.request(path, method: "POST")
            if let idx = bills.firstIndex(where: { $0.id == bill.id }) {
                bills[idx].status = AppConstants.BillStatus.paid
                bills[idx].paid_date = Formatters.toAPIDateOnly(Date())
            }
            if let debitId = accountId ?? bill.debit_account_id,
               let accIdx = accounts.firstIndex(where: { $0.id == debitId }) {
                accounts[accIdx].balance -= bill.total_amount
            }
            persistCache()
            showBanner(res.message ?? "帳單已完成繳款扣帳")
            Task { [weak self] in
                await self?.syncAccountsAndBillsInBackground(includeTransactions: true)
            }
        } catch {
            showBanner("繳款失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func syncGmailBills() async {
        do {
            let res: GenericActionResponse = try await APIClient.shared.request("/api/sync/gmail", method: "POST")
            await refreshAll(silent: true)
            showBanner(res.message ?? "信箱帳單同步完成")
        } catch {
            showBanner("信箱同步失敗：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Recurring & Installments

    func createRecurring(_ req: RecurringCreateRequest) async -> Bool {
        do {
            let created: RecurringExpense = try await APIClient.shared.requestWithBody("/api/recurring-expenses", method: "POST", body: req)
            recurringSummary.items.append(created)
            persistCache()
            showBanner("已新增固定開銷【\(req.name)】")
            Task { [weak self] in
                await self?.syncRecurringInBackground()
            }
            return true
        } catch {
            showBanner("新增失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func chargeRecurring(_ item: RecurringExpense) async {
        do {
            let res: GenericActionResponse = try await APIClient.shared.request("/api/recurring-expenses/\(item.id)/charge", method: "POST")
            await refreshAll(silent: true)
            showBanner(res.message ?? "已執行固定開銷入帳")
        } catch {
            showBanner("扣款失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func deleteRecurring(_ item: RecurringExpense) async {
        do {
            let _: GenericActionResponse = try await APIClient.shared.request("/api/recurring-expenses/\(item.id)", method: "DELETE")
            recurringSummary.items.removeAll { $0.id == item.id }
            persistCache()
            showBanner("已刪除固定開銷")
            Task { [weak self] in
                await self?.syncRecurringInBackground()
            }
        } catch {
            showBanner("刪除失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func chargeNextInstallment(_ plan: InstallmentPlan) async {
        do {
            let res: GenericActionResponse = try await APIClient.shared.request("/api/installments/\(plan.id)/charge-next", method: "POST")
            await refreshAll(silent: true)
            showBanner(res.message ?? "已認列下一期分期扣款")
        } catch {
            showBanner("認列失敗：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Stocks

    private func reloadStockPortfolio() async throws {
        let updatedPortfolio: StockPortfolioSummary = try await APIClient.shared.request("/api/stocks")
        self.stockPortfolio = updatedPortfolio
        persistCache()
    }

    func addStock(_ req: StockCreateRequest) async -> Bool {
        do {
            let _: StockHolding = try await APIClient.shared.requestWithBody("/api/stocks", method: "POST", body: req)
            try await reloadStockPortfolio()
            showBanner("已新增持股 \(req.symbol.uppercased())")
            return true
        } catch {
            showBanner("新增持股失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func updateStock(id: Int, req: StockUpdateRequest) async -> Bool {
        do {
            let updated: StockHolding = try await APIClient.shared.requestWithBody("/api/stocks/\(id)", method: "PUT", body: req)
            try await reloadStockPortfolio()
            showBanner("已更新持股 \(updated.symbol)")
            return true
        } catch {
            showBanner("更新持股失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func refreshStocks() async {
        guard !isRefreshingStocks else { return }
        isRefreshingStocks = true
        defer { isRefreshingStocks = false }

        do {
            let res: StockRefreshResponse = try await APIClient.shared.request("/api/stocks/refresh", method: "POST")
            try await reloadStockPortfolio()
            showBanner(res.message ?? "已更新最新即時股價與匯率")
        } catch {
            showBanner("更新股價失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func deleteStock(_ stock: StockHolding) async {
        do {
            let _: GenericActionResponse = try await APIClient.shared.request("/api/stocks/\(stock.id)", method: "DELETE")
            try await reloadStockPortfolio()
            showBanner("已移除持股 \(stock.symbol)")
        } catch {
            showBanner("刪除失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func parseStockScreenshot(fileData: Data, fileName: String, mimeType: String) async throws -> StockScreenshotParseResponse {
        try await APIClient.shared.uploadFile(
            path: "/api/stocks/parse-screenshot",
            fileData: fileData,
            fileName: fileName,
            mimeType: mimeType
        )
    }

    func applyStockScreenshotUpdates(items: [StockScreenshotApplyItem], replaceMissing: Bool) async -> StockScreenshotApplyResponse? {
        do {
            let req = StockScreenshotApplyRequest(items: items, replace_missing: replaceMissing)
            let res: StockScreenshotApplyResponse = try await APIClient.shared.requestWithBody(
                "/api/stocks/batch-apply",
                method: "POST",
                body: req
            )
            self.stockPortfolio = res.portfolio
            showBanner(res.message)
            return res
        } catch {
            showBanner("套用持股更新失敗：\(error.localizedDescription)", isError: true)
            return nil
        }
    }

    // MARK: - Trends & AI Advisor

    func loadTrends(months: Int) async {
        do {
            let res: MonthlyTrendsResponse = try await APIClient.shared.request("/api/analytics/monthly-trends?months=\(months)")
            self.monthlyTrends = res
        } catch {
            showBanner("載入趨勢失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func askAdvisor(_ question: String) async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let historyPayload: [[String: String]] = advisorMessages.suffix(8).map {
            ["role": $0.role, "content": $0.content]
        }
        advisorMessages.append(AdvisorHistoryMessage(role: "user", content: trimmed))

        do {
            let req = AdvisorQuestionRequest(
                question: trimmed,
                history: historyPayload,
                courage_mode: courageAdvisorMode
            )
            let res: AdvisorAdviceResponse = try await APIClient.shared.requestWithBody("/api/ai/advisor/ask", method: "POST", body: req)
            advisorMessages.append(AdvisorHistoryMessage(role: "assistant", content: res.advice))
        } catch {
            advisorMessages.append(
                AdvisorHistoryMessage(
                    role: "assistant",
                    content: "⚠️ 連線或 AI 回應異常：\(error.localizedDescription)"
                )
            )
        }
    }

    func resetAdvisorConversation() {
        advisorMessages = [
            AdvisorHistoryMessage(
                role: "assistant",
                content: palette.advisorWelcomeMessage
            )
        ]
    }

    func updateSettings(_ req: SettingsUpdateRequest) async -> Bool {
        do {
            let _: GenericActionResponse = try await APIClient.shared.requestWithBody("/api/settings", method: "POST", body: req)
            await refreshAll(silent: true)
            showBanner("雲端系統設定已加密儲存")
            return true
        } catch {
            showBanner("儲存設定失敗：\(error.localizedDescription)", isError: true)
        }
        return false
    }

    func regenerateWebhookToken() async {
        do {
            let res: WebhookTokenResponse = try await APIClient.shared.request("/api/webhook/token/regenerate", method: "POST")
            self.settingsStatus.webhook_token = res.webhook_token
            self.settingsStatus.webhook_url = res.webhook_url
            showBanner("已換發新個人 Webhook 金鑰，舊金鑰已立即失效")
        } catch {
            showBanner("重設金鑰失敗：\(error.localizedDescription)", isError: true)
        }
    }

    func syncInvoicesFromMcpIfNeededOnForeground() async {
        guard settingsStatus.has_invoice_mcp_token,
              settingsStatus.invoice_mcp_enabled,
              !isSyncingInvoices else {
            return
        }
        let nowTs = Date().timeIntervalSince1970
        let lastTs = UserDefaults.standard.double(forKey: AppConstants.StorageKeys.lastForegroundInvoiceSyncTs)
        guard nowTs - lastTs >= 3600 else {
            return
        }
        UserDefaults.standard.set(nowTs, forKey: AppConstants.StorageKeys.lastForegroundInvoiceSyncTs)
        _ = await syncInvoicesFromMcp(days: 7, silent: true)
    }

    func syncInvoicesFromMcp(days: Int = 30, silent: Bool = false) async -> InvoiceSyncResponse? {
        guard !isSyncingInvoices else { return nil }
        isSyncingInvoices = true
        defer { isSyncingInvoices = false }

        do {
            let res: InvoiceSyncResponse = try await APIClient.shared.requestWithBody(
                "/api/invoices/sync",
                method: "POST",
                body: InvoiceSyncRequest(days: days)
            )
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: AppConstants.StorageKeys.lastForegroundInvoiceSyncTs)
            await syncLedgerAfterMutation(refreshRules: false)
            if let st: SettingsStatus = await fetchOptional("/api/settings") {
                self.settingsStatus = st
            }
            if let dupRes: SuspectedDuplicatesResponse = await fetchOptional("/api/invoices/suspected-duplicates") {
                self.suspectedDuplicates = dupRes.pairs
            }
            if !silent || res.merged_count > 0 || res.created_cash_count > 0 {
                showBanner(res.message)
            }
            return res
        } catch {
            if !silent {
                showBanner("發票載具同步失敗：\(error.localizedDescription)", isError: true)
            }
            return nil
        }
    }

    func mergeSuspectedDuplicate(_ pair: SuspectedDuplicatePairItem, learnAlias: Bool = true) async -> Bool {
        do {
            let res: GenericActionResponse = try await APIClient.shared.requestWithBody(
                "/api/invoices/merge-duplicate",
                method: "POST",
                body: MergeDuplicateRequest(
                    keep_tx_id: pair.keep_tx.id,
                    remove_tx_id: pair.remove_tx.id,
                    learn_alias: learnAlias
                )
            )
            suspectedDuplicates.removeAll { $0.id == pair.id }
            await refreshAll(silent: true)
            showBanner(res.message ?? "已合併重複消費並回補帳戶餘額")
            return true
        } catch {
            showBanner("合併失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func dismissSuspectedDuplicate(_ pair: SuspectedDuplicatePairItem) async {
        do {
            let _: GenericActionResponse = try await APIClient.shared.requestWithBody(
                "/api/invoices/dismiss-duplicate",
                method: "POST",
                body: DismissDuplicateRequest(tx_id_a: pair.keep_tx.id, tx_id_b: pair.remove_tx.id)
            )
            suspectedDuplicates.removeAll { $0.id == pair.id }
        } catch {
            showBanner("操作失敗：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Onboarding & Payment Method Mapping Actions

    func switchAppMode(_ newMode: AppConstants.AppUsageMode) async {
        appMode = newMode
        do {
            let ob: OnboardingStateResponse = try await APIClient.shared.requestWithBody(
                "/api/onboarding/mode",
                method: "POST",
                body: AppModeUpdateRequest(app_mode: newMode.rawValue)
            )
            self.onboardingCompleted = ob.onboarding_completed
            self.paymentMethods = ob.payment_methods
            await refreshAll(silent: true)
            showBanner("已切換為「\(newMode.title)」模式")
        } catch {
            persistCache()
            showBanner("已於本機切換為「\(newMode.title)」模式")
        }
    }

    func savePaymentMethods(_ methods: [PaymentMethodItem]) async -> Bool {
        do {
            let updated: [PaymentMethodItem] = try await APIClient.shared.requestWithBody(
                "/api/payment-methods",
                method: "PUT",
                body: PaymentMethodListUpdate(payment_methods: methods)
            )
            self.paymentMethods = updated
            persistCache()
            showBanner("已儲存 \(updated.count) 組支付方式與扣款帳戶設定")
            return true
        } catch {
            showBanner("儲存支付方式失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func completeOnboarding(_ req: OnboardingCompleteRequest) async -> Bool {
        do {
            let ob: OnboardingStateResponse = try await APIClient.shared.requestWithBody(
                "/api/onboarding/complete",
                method: "POST",
                body: req
            )
            if let parsedMode = AppConstants.AppUsageMode(rawValue: ob.app_mode) {
                self.appMode = parsedMode
            }
            self.onboardingCompleted = true
            self.paymentMethods = ob.payment_methods
            self.shouldPresentOnboarding = false
            await refreshAll(silent: true)
            showBanner("初始設定完成！開始享受流暢記帳體驗")
            return true
        } catch {
            // 若暫時離線仍允許先完成引導進入主畫面
            if let parsedMode = AppConstants.AppUsageMode(rawValue: req.app_mode) {
                self.appMode = parsedMode
            }
            if let pms = req.payment_methods {
                self.paymentMethods = pms
            }
            self.onboardingCompleted = true
            self.shouldPresentOnboarding = false
            persistCache()
            showBanner("已於本機完成初始設定")
            return true
        }
    }

    // MARK: - Credit Card Statement Verification (Reconciliation Only)

    func fetchBillReconciliation(
        billId: Int,
        startDate: String? = nil,
        endDate: String? = nil,
        saveRange: Bool = false,
        includeAllAccounts: Bool = false
    ) async throws -> ReconciliationOverview {
        var params: [String] = []
        if let startDate, !startDate.isEmpty {
            params.append("start_date=\(startDate)")
        }
        if let endDate, !endDate.isEmpty {
            params.append("end_date=\(endDate)")
        }
        if saveRange {
            params.append("save_range=true")
        }
        if includeAllAccounts {
            params.append("include_all=true")
        }
        let query = params.isEmpty ? "" : "?\(params.joined(separator: "&"))"
        return try await APIClient.shared.request("/api/bills/\(billId)/reconciliation\(query)")
    }

    func updateReconciliationChecks(billId: Int, txIds: [Int], isReconciled: Bool) async -> Bool {
        guard !txIds.isEmpty else { return true }
        do {
            let _: GenericActionResponse = try await APIClient.shared.requestWithBody(
                "/api/bills/\(billId)/reconciliation/check",
                method: "POST",
                body: ReconciliationCheckRequest(transaction_ids: txIds, is_reconciled: isReconciled)
            )
            return true
        } catch {
            showBanner("更新勾選狀態失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func quickAddMissedBillTransaction(billId: Int, req: ReconciliationQuickAddRequest) async -> Bool {
        do {
            let res: GenericActionResponse = try await APIClient.shared.requestWithBody(
                "/api/bills/\(billId)/reconciliation/quick-add",
                method: "POST",
                body: req
            )
            await refreshAll(silent: true)
            showBanner(res.message ?? "已補登漏記消費並納入本期對帳")
            return true
        } catch {
            showBanner("補登失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func verifyBillOnly(billId: Int, reconciledTxIds: [Int]) async -> Bool {
        do {
            let res: GenericActionResponse = try await APIClient.shared.requestWithBody(
                "/api/bills/\(billId)/reconciliation/verify-only",
                method: "POST",
                body: ReconciliationVerifyOnlyRequest(reconciled_transaction_ids: reconciledTxIds, note: nil)
            )
            await refreshAll(silent: true)
            showBanner(res.message ?? "已完成帳單消費核對（未重複扣款）")
            return true
        } catch {
            showBanner("核對結案失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func reopenBillReconciliation(billId: Int) async -> Bool {
        do {
            let res: GenericActionResponse = try await APIClient.shared.request(
                "/api/bills/\(billId)/reconciliation/reopen",
                method: "POST"
            )
            await refreshAll(silent: true)
            showBanner(res.message ?? "已重新開啟帳單待核對狀態")
            return true
        } catch {
            showBanner("重新開啟失敗：\(error.localizedDescription)", isError: true)
            return false
        }
    }

    func deleteBill(_ bill: Bill) async {
        do {
            let _: GenericActionResponse = try await APIClient.shared.request("/api/bills/\(bill.id)", method: "DELETE")
            await refreshAll(silent: true)
            showBanner("已刪除帳單")
        } catch {
            showBanner("刪除帳單失敗：\(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Phase 3: Google Sign-In & Multi-Tenant Security

    func signInWithGoogle(bindCurrentLedger: Bool = false) async {
        isSigningInWithGoogle = true
        defer { isSigningInWithGoogle = false }

        do {
            let currentToken = APIClient.shared.accessToken
            let res = try await GoogleWebAuthCoordinator.shared.authenticate(
                baseURL: APIClient.shared.baseURLString,
                bindToken: bindCurrentLedger ? currentToken : nil,
                bindCurrent: bindCurrentLedger
            )
            if !bindCurrentLedger {
                resetLocalSessionData()
            }
            UserDefaults.standard.set(res.token, forKey: AppConstants.StorageKeys.accessToken)
            self.requiresAuthentication = false
            await refreshAll(silent: true)
            if res.isNewUser {
                self.shouldPresentOnboarding = true
                showBanner("已建立專屬 Google 獨立帳本！")
            } else {
                showBanner("Google 帳號登入／綁定成功！")
            }
        } catch GoogleAuthError.cancelled {
            // User cancelled system auth sheet
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func signOutToAuthGate() {
        UserDefaults.standard.removeObject(forKey: AppConstants.StorageKeys.accessToken)
        UserDefaults.standard.removeObject(forKey: AppConstants.StorageKeys.currentUsername)
        UserDefaults.standard.removeObject(forKey: AppConstants.StorageKeys.currentDisplayName)
        self.currentUser = nil
        resetLocalSessionData()
        self.requiresAuthentication = true
    }

    func updateStrictSecurityMode(_ enabled: Bool) async {
        do {
            let _: GenericActionResponse = try await APIClient.shared.requestWithBody(
                "/api/auth/security-mode",
                method: "POST",
                body: SecurityModeUpdateRequest(strict_multi_user_auth: enabled)
            )
            await refreshAll(silent: true)
            showBanner(enabled ? "已開啟多使用者隱私鎖（新裝置須先登入）" : "已關閉多使用者隱私鎖")
        } catch {
            showBanner("變更隱私鎖失敗：\(error.localizedDescription)", isError: true)
        }
    }
}
