import SwiftUI

struct TransactionsView: View {
    @EnvironmentObject var store: AppStore
    let onAddTransaction: () -> Void
    let onEditTransaction: (Transaction) -> Void
    let onRepeatTransaction: (Transaction) -> Void
    let onOpenSettings: () -> Void

    enum SubTab: String, CaseIterable {
        case ledger = "消費記錄"
        case recurring = "固定開銷 & 分期"
    }

    @State private var subTab: SubTab = .ledger
    @State private var searchText: String = ""
    @State private var debouncedSearchText: String = ""
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var selectedTypeFilter: String = "ALL"
    @State private var selectedMonth: String = Formatters.yearMonthString(Date())
    @State private var expandedDayKeys: Set<String> = [Formatters.toAPIDateOnly(Date())]
    @State private var showAddRecurringSheet = false
    @State private var showDuplicateMergeSheet = false
    @State private var recategorizingTx: Transaction? = nil

    @State private var cachedGroups: [DailyTransactionGroup] = []
    @State private var cachedAvailableMonths: [String] = [Formatters.yearMonthString(Date()), "ALL"]
    @State private var cachedFilteredExpenseTotal: Double = 0
    @State private var cachedFilteredIncomeTotal: Double = 0
    @State private var cachedFilteredCount: Int = 0

    private struct DailyTransactionGroup: Identifiable {
        let id: String
        let date: Date
        let transactions: [Transaction]
        let expenseTotal: Double
        let incomeTotal: Double
        let isToday: Bool
        let displayTitle: String

        init(id: String, date: Date, transactions: [Transaction], expenseTotal: Double, incomeTotal: Double) {
            self.id = id
            self.date = date
            self.transactions = transactions
            self.expenseTotal = expenseTotal
            self.incomeTotal = incomeTotal

            let cal = Calendar.current
            let today = cal.isDateInToday(date)
            self.isToday = today
            let monthDay = Self.monthDayFormatter.string(from: date)
            if today {
                self.displayTitle = "今天 · \(monthDay)"
            } else if cal.isDateInYesterday(date) {
                self.displayTitle = "昨天 · \(monthDay)"
            } else {
                self.displayTitle = Self.fullDateWeekdayFormatter.string(from: date)
            }
        }

        private static let monthDayFormatter: DateFormatter = {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_TW")
            df.dateFormat = "MM/dd"
            return df
        }()

        private static let fullDateWeekdayFormatter: DateFormatter = {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_TW")
            df.dateFormat = "yyyy/MM/dd (E)"
            return df
        }()
    }

    private func rebuildLedgerCache() {
        let trimmedQuery = debouncedSearchText.trimmingCharacters(in: .whitespaces).lowercased()
        let hasQuery = !trimmedQuery.isEmpty

        var monthsSet = Set<String>()
        var groupedDict: [String: [Transaction]] = [:]
        var totalExp: Double = 0
        var totalInc: Double = 0
        var matchedCount = 0

        for tx in store.transactions {
            let ym = tx.yearMonth
            if !ym.isEmpty {
                monthsSet.insert(ym)
            }

            if selectedTypeFilter != "ALL" && tx.tx_type.uppercased() != selectedTypeFilter {
                continue
            }
            if selectedMonth != "ALL" && ym != selectedMonth {
                continue
            }
            if hasQuery {
                let desc = (tx.description ?? "").lowercased()
                let cat = tx.category.lowercased()
                let acc = store.accountName(for: tx.account_id).lowercased()
                if !desc.contains(trimmedQuery) && !cat.contains(trimmedQuery) && !acc.contains(trimmedQuery) {
                    continue
                }
            }

            matchedCount += 1
            switch tx.typeEnum {
            case .expense:
                totalExp += tx.amount
            case .income, .refund:
                totalInc += tx.amount
            case .transfer:
                break
            }
            groupedDict[tx.dayKey, default: []].append(tx)
        }

        let groups: [DailyTransactionGroup] = groupedDict.keys.sorted(by: >).map { key in
            let dayTxs = (groupedDict[key] ?? []).sorted {
                if $0.parsedDate != $1.parsedDate {
                    return $0.parsedDate > $1.parsedDate
                }
                return $0.id > $1.id
            }
            let representativeDate = dayTxs.first(where: { $0.parsedDate != .distantPast })?.parsedDate ?? .distantPast
            var exp: Double = 0
            var inc: Double = 0
            for tx in dayTxs {
                switch tx.typeEnum {
                case .expense:
                    exp += tx.amount
                case .income, .refund:
                    inc += tx.amount
                case .transfer:
                    break
                }
            }
            return DailyTransactionGroup(
                id: key,
                date: representativeDate,
                transactions: dayTxs,
                expenseTotal: exp,
                incomeTotal: inc
            )
        }

        monthsSet.insert(Formatters.yearMonthString(Date()))
        cachedAvailableMonths = monthsSet.sorted(by: >) + ["ALL"]
        cachedFilteredExpenseTotal = totalExp
        cachedFilteredIncomeTotal = totalInc
        cachedFilteredCount = matchedCount
        cachedGroups = groups
    }

    private func scheduleSearchDebounce(_ newValue: String) {
        searchDebounceTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            debouncedSearchText = ""
            return
        }
        searchDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard !Task.isCancelled else { return }
            debouncedSearchText = newValue
        }
    }

    private var allDaysExpanded: Bool {
        !cachedGroups.isEmpty && cachedGroups.allSatisfy { expandedDayKeys.contains($0.id) }
    }

    private func toggleDay(_ key: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if expandedDayKeys.contains(key) {
                expandedDayKeys.remove(key)
            } else {
                expandedDayKeys.insert(key)
            }
        }
    }

    private func toggleExpandAll() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if allDaysExpanded {
                expandedDayKeys = [Formatters.toAPIDateOnly(Date())]
            } else {
                expandedDayKeys = Set(cachedGroups.map(\.id))
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !store.isExpenseOnlyMode {
                    Picker("模式", selection: $subTab) {
                        ForEach(SubTab.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                if store.isExpenseOnlyMode || subTab == .ledger {
                    ledgerContent
                } else {
                    recurringAndInstallmentsContent
                }
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle(subTab == .ledger || store.isExpenseOnlyMode ? "消費記錄" : "固定開銷 & 分期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        if (store.isExpenseOnlyMode || subTab == .ledger) && store.settingsStatus.has_invoice_mcp_token {
                            Button {
                                Task { _ = await store.syncInvoicesFromMcp(days: 30) }
                            } label: {
                                if store.isSyncingInvoices {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "barcode.viewfinder")
                                }
                            }
                            .disabled(store.isSyncingInvoices)
                            .accessibilityLabel("同步發票載具明細")
                        }
                        if !store.isExpenseOnlyMode && subTab == .recurring {
                            Button {
                                showAddRecurringSheet = true
                            } label: {
                                Image(systemName: "calendar.badge.plus")
                            }
                        }
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
            }
            .sheet(isPresented: $showAddRecurringSheet) {
                AddRecurringExpenseSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showDuplicateMergeSheet) {
                DuplicateMergeSheet()
                    .environmentObject(store)
            }
            .sheet(item: $recategorizingTx) { tx in
                QuickRecategorizeSheet(transaction: tx)
                    .environmentObject(store)
            }
        }
    }

    private var ledgerContent: some View {
        VStack(spacing: 10) {
            monthlySummaryHeaderCard
                .padding(.horizontal, 16)
                .padding(.top, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    filterChip(title: "全部", value: "ALL")
                    filterChip(title: "支出", value: "EXPENSE")
                    if !store.isExpenseOnlyMode {
                        filterChip(title: "收入", value: "INCOME")
                        filterChip(title: "轉帳", value: "TRANSFER")
                    }
                    filterChip(title: "退款", value: "REFUND")
                }
                .padding(.horizontal, 16)
            }

            if !store.suspectedDuplicates.isEmpty {
                suspectedDuplicatesBanner
                    .padding(.horizontal, 16)
            }

            if cachedFilteredCount == 0 {
                Spacer()
                VStack(spacing: 12) {
                    ThemeArtworkBadge(
                        style: store.themeStyle,
                        courageImageName: "CourageEmptyTx",
                        modernSystemImage: "tray",
                        size: 112,
                        cornerRadius: 20
                    )
                    Text(
                        selectedMonth == "ALL"
                            ? store.palette.emptyFilteredTransactionsText
                            : "\(monthDisplayLabel(selectedMonth)) 目前尚無符合條件的消費記錄"
                    )
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        if selectedMonth != "ALL" {
                            Button("查看歷史月份") {
                                selectedMonth = "ALL"
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(store.palette.cardBackground)
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                        }
                        Button("立即新增一筆", action: onAddTransaction)
                            .font(.subheadline.weight(.bold))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(store.palette.accent)
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                }
                .padding(24)
                Spacer()
            } else {
                let isSearching = !debouncedSearchText.trimmingCharacters(in: .whitespaces).isEmpty
                List {
                    ForEach(cachedGroups) { group in
                        let isExpanded = isSearching || expandedDayKeys.contains(group.id)
                        Section {
                            if isExpanded {
                                ForEach(group.transactions) { tx in
                                    Button {
                                        onEditTransaction(tx)
                                    } label: {
                                        TransactionRowView(
                                            tx: tx,
                                            accountName: store.accountName(for: tx.account_id)
                                        )
                                    }
                                    .listRowBackground(store.palette.cardBackground)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) {
                                            Task { await store.deleteTransaction(tx) }
                                        } label: {
                                            Label("刪除", systemImage: "trash.fill")
                                        }
                                        if tx.typeEnum != .transfer {
                                            Button {
                                                recategorizingTx = tx
                                            } label: {
                                                Label("改分類", systemImage: "tag.fill")
                                            }
                                            .tint(store.palette.accent)
                                        }
                                    }
                                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                        Button {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            onRepeatTransaction(tx)
                                        } label: {
                                            Label("再記一筆", systemImage: "doc.on.doc.fill")
                                        }
                                        .tint(.green)
                                    }
                                }
                            }
                        } header: {
                            Button {
                                toggleDay(group.id)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(group.isToday ? store.palette.accent : .secondary)
                                        .frame(width: 12)
                                    Text(group.displayTitle)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(group.isToday ? store.palette.accent : .white)
                                    Text("\(group.transactions.count) 筆")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(store.palette.cardBackground)
                                        .foregroundColor(.secondary)
                                        .clipShape(Capsule())
                                    Spacer()
                                    HStack(spacing: 6) {
                                        if group.expenseTotal > 0 {
                                            Text("-\(Formatters.compactTWD(group.expenseTotal))")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(AppConstants.TransactionType.expense.tintColor)
                                        }
                                        if group.incomeTotal > 0 {
                                            Text("+\(Formatters.compactTWD(group.incomeTotal))")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(AppConstants.TransactionType.income.tintColor)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .textCase(nil)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable {
                    await store.refreshAll(silent: false)
                }
            }
        }
        .searchable(text: $searchText, prompt: "搜尋說明、分類、帳戶...")
        .onAppear {
            rebuildLedgerCache()
        }
        .onDisappear {
            searchDebounceTask?.cancel()
        }
        .onChange(of: searchText) { newValue in
            scheduleSearchDebounce(newValue)
        }
        .onChange(of: debouncedSearchText) { _ in
            rebuildLedgerCache()
        }
        .onChange(of: selectedTypeFilter) { _ in
            rebuildLedgerCache()
        }
        .onChange(of: selectedMonth) { _ in
            rebuildLedgerCache()
        }
        .onChange(of: store.transactions) { _ in
            rebuildLedgerCache()
        }
        .onChange(of: store.accounts) { _ in
            rebuildLedgerCache()
        }
    }

    private func filterChip(title: String, value: String) -> some View {
        let isSelected = selectedTypeFilter == value
        return Button {
            selectedTypeFilter = value
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? store.palette.accent : store.palette.cardBackground)
                .foregroundColor(.white)
                .clipShape(Capsule())
        }
    }

    private var recurringAndInstallmentsContent: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("每月固定開銷總計（含年繳攤提）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(Formatters.twd(store.recurringSummary.total_monthly_amount))
                            .font(.title3.weight(.bold))
                            .foregroundColor(store.palette.accent)
                    }
                    Spacer()
                    Button {
                        showAddRecurringSheet = true
                    } label: {
                        Label("新增固定開銷", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .listRowBackground(store.palette.cardBackground)

                if store.recurringSummary.items.isEmpty {
                    Text("尚無固定開銷項目（如房租、訂閱服務、保險）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .listRowBackground(store.palette.cardBackground)
                } else {
                    ForEach(store.recurringSummary.items) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name)
                                    .font(.subheadline.weight(.semibold))
                                Text("\(item.frequency == "YEARLY" ? "年繳" : "月繳") · 每月 \(item.due_day ?? 1) 日 · \(item.category)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(Formatters.twd(item.amount))
                                    .font(.subheadline.weight(.bold))
                                Button("立即扣帳") {
                                    Task { await store.chargeRecurring(item) }
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.bordered)
                            }
                        }
                        .listRowBackground(store.palette.cardBackground)
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { await store.deleteRecurring(item) }
                            } label: {
                                Label("刪除", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                Text("固定週期開銷")
            }

            Section {
                if store.installments.isEmpty {
                    Text("目前無進行中的信用卡分期計畫")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .listRowBackground(store.palette.cardBackground)
                } else {
                    ForEach(store.installments) { plan in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(plan.name)
                                    .font(.subheadline.weight(.bold))
                                Spacer()
                                Text("已繳 \(plan.current_period)/\(plan.total_periods) 期")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(store.palette.secondaryAccent)
                            }
                            ProgressView(value: min(max(plan.progress_percent / 100.0, 0), 1))
                                .tint(store.palette.accent)
                            HStack {
                                Text("每期 \(Formatters.twd(plan.monthly_amount)) · 剩餘 \(Formatters.twd(plan.remaining_amount))")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                if plan.current_period < plan.total_periods {
                                    Button("認列下期") {
                                        Task { await store.chargeNextInstallment(plan) }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(store.palette.cardBackground)
                    }
                }
            } header: {
                Text("信用卡分期付款")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await store.refreshAll(silent: false)
        }
    }

    private func monthDisplayLabel(_ m: String) -> String {
        if m == "ALL" {
            return "全部歷史月份"
        }
        let cur = Formatters.yearMonthString(Date())
        return m == cur ? "\(m) (本月)" : m
    }

    private var monthlySummaryHeaderCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(cachedAvailableMonths, id: \.self) { m in
                        Button {
                            selectedMonth = m
                        } label: {
                            HStack {
                                Text(monthDisplayLabel(m))
                                if selectedMonth == m {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .font(.caption.weight(.bold))
                        Text(monthDisplayLabel(selectedMonth))
                            .font(.caption.weight(.bold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(store.palette.accent.opacity(0.22))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }

                Text("\(cachedFilteredCount) 筆")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.secondary)
                    .clipShape(Capsule())

                Spacer()

                if !cachedGroups.isEmpty {
                    Button {
                        toggleExpandAll()
                    } label: {
                        Label(
                            allDaysExpanded ? "僅今日" : "全展開",
                            systemImage: allDaysExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                        )
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(store.palette.accent)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedMonth == "ALL" ? "累積支出" : "當月支出")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(cachedFilteredExpenseTotal))
                        .font(.headline.weight(.bold))
                        .foregroundColor(AppConstants.TransactionType.expense.tintColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !store.isExpenseOnlyMode {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(selectedMonth == "ALL" ? "累積收入" : "當月收入")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(Formatters.twd(cachedFilteredIncomeTotal))
                            .font(.headline.weight(.bold))
                            .foregroundColor(AppConstants.TransactionType.income.tintColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            if store.settingsStatus.has_invoice_mcp_token {
                Divider().background(Color.white.opacity(0.08))
                invoiceSyncStatusPill
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(store.palette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }

    private var invoiceSyncStatusPill: some View {
        Button {
            Task { _ = await store.syncInvoicesFromMcp(days: 7) }
        } label: {
            HStack(spacing: 8) {
                if store.isSyncingInvoices {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "barcode.viewfinder")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.green)
                }
                Text(
                    store.isSyncingInvoices
                        ? "發票載具同步中..."
                        : "載具最後同步：\(store.settingsStatus.invoice_last_synced_at ?? "尚未同步")"
                )
                .font(.caption2.weight(.medium))
                .foregroundColor(.secondary)
                .lineLimit(1)
                Spacer()
                Text("立即同步")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(store.palette.accent)
            }
            .padding(.top, 2)
        }
        .buttonStyle(.plain)
        .disabled(store.isSyncingInvoices)
    }

    private var suspectedDuplicatesBanner: some View {
        Button {
            showDuplicateMergeSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.orange)
                Text("發現 \(store.suspectedDuplicates.count) 組疑似重複消費（可一鍵合併回補餘額）")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer()
                Text("檢視 ›")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.orange)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.16))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.orange.opacity(0.45), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct QuickRecategorizeSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let transaction: Transaction

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(transaction.merchantDisplayTitle)
                            .font(.headline)
                        Text("\(Formatters.twd(transaction.amount)) · 目前分類：\(transaction.category)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(store.palette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)], spacing: 10) {
                        ForEach(store.categories, id: \.self) { cat in
                            let isSelected = cat == transaction.category
                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                Task {
                                    await store.updateTransactionCategory(transaction, newCategory: cat)
                                    dismiss()
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: AppConstants.categoryIcon(for: cat))
                                        .font(.title3.weight(.semibold))
                                    Text(cat)
                                        .font(.caption.weight(.bold))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(isSelected ? store.palette.accent : store.palette.cardBackground)
                                .foregroundColor(isSelected ? .white : .secondary)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("快速變更分類（同步記憶）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct AddRecurringExpenseSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var amountText = ""
    @State private var category = "居住"
    @State private var frequency = AppConstants.RecurringFrequency.monthly
    @State private var dueDay = 5
    @State private var selectedAccountId: Int?
    @State private var autoDebit = true
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section("基本資訊") {
                    TextField("項目名稱（例如：Netflix、房租、電話費）", text: $name)
                    TextField("金額 (NT$)", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("分類", selection: $category) {
                        ForEach(store.categories, id: \.self) { cat in
                            Text(cat).tag(cat)
                        }
                    }
                }
                Section("扣款週期與帳戶") {
                    Picker("週期", selection: $frequency) {
                        Text("每月固定").tag(AppConstants.RecurringFrequency.monthly)
                        Text("每年固定").tag(AppConstants.RecurringFrequency.yearly)
                    }
                    Stepper("每月扣款日：\(dueDay) 日", value: $dueDay, in: 1...31)
                    Picker("扣款帳戶", selection: $selectedAccountId) {
                        Text("未指定").tag(Optional<Int>.none)
                        ForEach(store.accounts) { acc in
                            Text(acc.name).tag(Optional(acc.id))
                        }
                    }
                    Toggle("到期由雲端排程自動扣款", isOn: $autoDebit)
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle("新增固定開銷")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSubmitting ? "儲存中..." : "儲存") {
                        UIApplication.hideKeyboard()
                        guard let amt = Double(amountText), amt > 0, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                        isSubmitting = true
                        Task {
                            let req = RecurringCreateRequest(
                                name: name.trimmingCharacters(in: .whitespaces),
                                amount: amt,
                                category: category,
                                frequency: frequency,
                                due_month: frequency == AppConstants.RecurringFrequency.yearly ? 1 : nil,
                                due_day: dueDay,
                                account_id: selectedAccountId ?? store.accounts.first?.id,
                                auto_debit: autoDebit,
                                is_active: true,
                                notes: nil
                            )
                            let ok = await store.createRecurring(req)
                            isSubmitting = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(isSubmitting || name.trimmingCharacters(in: .whitespaces).isEmpty || (Double(amountText) ?? 0) <= 0)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
                }
            }
        }
    }
}
