import SwiftUI

struct AssetsAndBillsView: View {
    @EnvironmentObject var store: AppStore
    let onOpenAIScanner: () -> Void
    let onOpenSettings: () -> Void

    enum SectionTab: String, CaseIterable {
        case accounts = "資金帳戶"
        case bills = "帳單比對"
        case stocks = "股票投資"
    }

    private enum AccountSheetMode: Identifiable {
        case add
        case edit(Account)

        var id: String {
            switch self {
            case .add: return "add-account"
            case .edit(let acc): return "edit-account-\(acc.id)"
            }
        }

        var editingAccount: Account? {
            switch self {
            case .add: return nil
            case .edit(let acc): return acc
            }
        }
    }

    private enum StockSheetMode: Identifiable {
        case add
        case edit(StockHolding)

        var id: String {
            switch self {
            case .add: return "add-stock"
            case .edit(let st): return "edit-stock-\(st.id)"
            }
        }

        var editingStock: StockHolding? {
            switch self {
            case .add: return nil
            case .edit(let st): return st
            }
        }
    }

    @State private var selectedSection: SectionTab = .accounts
    @State private var accountSheetMode: AccountSheetMode?
    @State private var stockSheetMode: StockSheetMode?
    @State private var reconcilingBill: Bill?
    @State private var showStockScreenshotImport = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !store.isExpenseOnlyMode {
                    Picker("區塊", selection: $selectedSection) {
                        ForEach(SectionTab.allCases, id: \.self) { sec in
                            Text(sec.rawValue).tag(sec)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                if store.isExpenseOnlyMode {
                    billsList
                } else {
                    switch selectedSection {
                    case .accounts:
                        accountsList
                    case .bills:
                        billsList
                    case .stocks:
                        stocksList
                    }
                }
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle(store.isExpenseOnlyMode ? "信用卡帳單比對" : "資產與帳單管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        if !store.isExpenseOnlyMode && selectedSection == .accounts {
                            Button {
                                accountSheetMode = .add
                            } label: {
                                Image(systemName: "plus.circle.fill")
                            }
                        } else if !store.isExpenseOnlyMode && selectedSection == .stocks {
                            Button {
                                stockSheetMode = .add
                            } label: {
                                Image(systemName: "plus.circle.fill")
                            }
                        }
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape.fill")
                        }
                    }
                }
            }
            .sheet(item: $accountSheetMode) { mode in
                AccountFormSheet(editingAccount: mode.editingAccount)
                    .id(mode.id)
                    .environmentObject(store)
            }
            .sheet(item: $stockSheetMode) { mode in
                StockFormSheet(editingStock: mode.editingStock)
                    .id(mode.id)
                    .environmentObject(store)
            }
            .sheet(item: $reconcilingBill) { bill in
                BillReconciliationSheet(bill: bill)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showStockScreenshotImport) {
                StockScreenshotImportSheet()
                    .environmentObject(store)
            }
        }
    }

    private var accountsList: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("銀行活存與現金總計")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(Formatters.twd(store.liquidCashBalance))
                            .font(.title2.weight(.bold))
                            .foregroundColor(store.palette.secondaryAccent)
                    }
                    Spacer()
                    Button {
                        accountSheetMode = .add
                    } label: {
                        Label("新增帳戶", systemImage: "plus")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .listRowBackground(store.palette.cardBackground)
            }

            Section("所有帳戶 (\(store.accounts.count))") {
                ForEach(store.accounts) { acc in
                    Button {
                        accountSheetMode = .edit(acc)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: acc.typeEnum.iconName)
                                .font(.system(size: 18))
                                .foregroundColor(store.palette.accent)
                                .frame(width: 38, height: 38)
                                .background(store.palette.accent.opacity(0.15))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(acc.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.white)
                                    if acc.is_dbs_default_debit == true {
                                        Text("預設扣款")
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(store.palette.accent.opacity(0.25))
                                            .foregroundColor(store.palette.accent)
                                            .clipShape(Capsule())
                                    }
                                }
                                Text("\(acc.typeEnum.title) · \(acc.currency)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(Formatters.currency(acc.balance, code: acc.currency))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(acc.balance >= 0 ? .white : .red)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(store.palette.cardBackground)
                    .swipeActions {
                        Button(role: .destructive) {
                            Task { await store.deleteAccount(id: acc.id) }
                        } label: {
                            Label("刪除", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await store.refreshAll(silent: false)
        }
    }

    private var billsList: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("帳單僅供消費明細核對（不會重複扣款）", systemImage: "checkmark.shield.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(store.palette.secondaryAccent)
                    HStack(spacing: 10) {
                        Button {
                            Task { await store.syncGmailBills() }
                        } label: {
                            Label("從信箱抓帳單", systemImage: "envelope.arrow.triangle.branch.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(action: onOpenAIScanner) {
                            Label("上傳 PDF 帳單", systemImage: "doc.viewfinder.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 2)
                .listRowBackground(store.palette.cardBackground)
            }

            Section("信用卡電子帳單 (\(store.bills.count))") {
                if store.bills.isEmpty {
                    Text("目前尚無信用卡帳單紀錄，可點上方「上傳 PDF 帳單」或「從信箱抓帳單」匯入比對")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .listRowBackground(store.palette.cardBackground)
                } else {
                    ForEach(store.bills) { bill in
                        Button {
                            reconcilingBill = bill
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(bill.bank_name)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundColor(.white)
                                    if let m = bill.statement_month {
                                        Text(m)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text(bill.statusBadgeText)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(bill.isPaid ? Color.green.opacity(0.2) : Color.orange.opacity(0.22))
                                        .foregroundColor(bill.isPaid ? .green : .orange)
                                        .clipShape(Capsule())
                                }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("帳單總額：\(Formatters.twd(bill.total_amount))")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.white)
                                        Text("截止日：\(bill.due_date)")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    HStack(spacing: 4) {
                                        Image(systemName: "magnifyingglass")
                                        Text(bill.isPaid ? "查看核對紀錄" : "逐筆比對明細")
                                    }
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(bill.isPaid ? Color.white.opacity(0.1) : store.palette.accent)
                                    .foregroundColor(.white)
                                    .clipShape(Capsule())
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(store.palette.cardBackground)
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { await store.deleteBill(bill) }
                            } label: {
                                Label("刪除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await store.refreshAll(silent: false)
        }
    }

    private var stocksList: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("投資組合總市值 (TWD)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(Formatters.twd(store.stockPortfolio.total_market_value_twd))
                                .font(.title2.weight(.bold))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            Button {
                                Task { await store.refreshStocks() }
                            } label: {
                                if store.isRefreshingStocks {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("更新中...")
                                            .font(.caption.weight(.bold))
                                    }
                                } else {
                                    Label("更新報價", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption.weight(.bold))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isRefreshingStocks)

                            Button {
                                showStockScreenshotImport = true
                            } label: {
                                Label("截圖匯入", systemImage: "photo.on.rectangle.angled")
                                    .font(.caption.weight(.bold))
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    HStack {
                        let pnl = store.stockPortfolio.total_unrealized_pnl_twd
                        VStack(alignment: .leading, spacing: 3) {
                            Text("投入成本：\(Formatters.twd(store.stockPortfolio.total_cost_twd))")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Text("未實現損益：\(Formatters.twd(pnl, showSign: true)) (\(String(format: "%+.2f%%", store.stockPortfolio.total_return_rate)))")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(pnl >= 0 ? Color(red: 0.96, green: 0.40, blue: 0.52) : Color(red: 0.20, green: 0.83, blue: 0.60))
                        }
                        Spacer()
                        Text("USD/TWD: \(String(format: "%.2f", store.stockPortfolio.usd_to_twd_rate))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .listRowBackground(store.palette.cardBackground)
            }

            Section("持股明細 (\(store.stockPortfolio.holdings.count))") {
                if store.stockPortfolio.holdings.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("尚無股票部位，點選右上角「+」新增，或直接上傳證券未實現損益截圖自動匯入")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button {
                            showStockScreenshotImport = true
                        } label: {
                            Label("上傳未實現損益截圖匯入", systemImage: "photo.on.rectangle.angled")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(store.palette.cardBackground)
                } else {
                    ForEach(store.stockPortfolio.holdings) { st in
                        Button {
                            stockSheetMode = .edit(st)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(st.symbol) \(st.name ?? "")")
                                        .font(.subheadline.weight(.bold))
                                    let currentPrice = st.current_price ?? st.cost_price
                                    Text("\(String(format: "%.2f", st.shares)) 股 · 均價 \(String(format: "%.2f", st.cost_price)) · 現價 \(String(format: "%.2f", currentPrice))")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(Formatters.twd(st.market_value_twd ?? 0))
                                        .font(.subheadline.weight(.bold))
                                    let pnl = st.unrealized_pnl_twd ?? 0
                                    Text("\(Formatters.twd(pnl, showSign: true)) (\(String(format: "%+.1f%%", st.return_rate ?? 0)))")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(pnl >= 0 ? Color(red: 0.96, green: 0.40, blue: 0.52) : Color(red: 0.20, green: 0.83, blue: 0.60))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(store.palette.cardBackground)
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { await store.deleteStock(st) }
                            } label: {
                                Label("刪除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await store.refreshStocks()
        }
    }
}

struct AccountFormSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let editingAccount: Account?

    @State private var name = ""
    @State private var accountType: AppConstants.AccountType = .savings
    @State private var balanceText = "0"
    @State private var currency = "TWD"
    @State private var isDefaultDebit = false
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("帳戶資訊") {
                    TextField("帳戶名稱（如：台新 Richart、星展活存、現金錢包）", text: $name)
                    Picker("帳戶類型", selection: $accountType) {
                        ForEach(AppConstants.AccountType.allCases) { t in
                            Text(t.title).tag(t)
                        }
                    }
                    Picker("幣別", selection: $currency) {
                        ForEach(AppConstants.supportedCurrencies, id: \.self) { c in
                            Text(c).tag(c)
                        }
                    }
                    TextField("目前餘額", text: $balanceText)
                        .keyboardType(.numbersAndPunctuation)
                    Toggle("設為信用卡帳單預設扣款帳戶", isOn: $isDefaultDebit)
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle(editingAccount == nil ? "新增帳戶" : "編輯帳戶")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        UIApplication.hideKeyboard()
                        let bal = Double(balanceText) ?? 0
                        isSaving = true
                        Task {
                            let ok: Bool
                            if let existing = editingAccount {
                                ok = await store.updateAccount(
                                    id: existing.id,
                                    req: AccountUpdateRequest(
                                        name: name,
                                        account_type: accountType.rawValue,
                                        balance: bal,
                                        account_number: existing.account_number,
                                        is_dbs_default_debit: isDefaultDebit
                                    )
                                )
                            } else {
                                ok = await store.createAccount(
                                    AccountCreateRequest(
                                        name: name,
                                        account_type: accountType.rawValue,
                                        balance: bal,
                                        currency: currency,
                                        account_number: nil,
                                        is_dbs_default_debit: isDefaultDebit
                                    )
                                )
                            }
                            isSaving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
                }
            }
            .onAppear {
                if let acc = editingAccount {
                    name = acc.name
                    accountType = acc.typeEnum
                    balanceText = String(format: "%.0f", acc.balance)
                    currency = acc.currency
                    isDefaultDebit = acc.is_dbs_default_debit ?? false
                }
            }
        }
    }
}

struct StockFormSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let editingStock: StockHolding?

    init(editingStock: StockHolding? = nil) {
        self.editingStock = editingStock
    }

    @State private var symbol = ""
    @State private var name = ""
    @State private var sharesText = ""
    @State private var costPriceText = ""
    @State private var currency = "TWD"
    @State private var notes = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section(editingStock == nil ? "新增台美股部位" : "編輯台美股部位") {
                    TextField("股票代號（台股如 2330.TW / 美股如 NVDA）", text: $symbol)
                        .textInputAutocapitalization(.characters)
                    TextField("顯示名稱（選填，如：台積電）", text: $name)
                    Picker("計價幣別", selection: $currency) {
                        Text("TWD (台幣)").tag("TWD")
                        Text("USD (美元)").tag("USD")
                    }
                    TextField("持有股數", text: $sharesText)
                        .keyboardType(.decimalPad)
                    TextField("平均買入成本單價", text: $costPriceText)
                        .keyboardType(.decimalPad)
                    TextField("備註（選填）", text: $notes)
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle(editingStock == nil ? "新增股票持股" : "編輯股票持股")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        UIApplication.hideKeyboard()
                        let normalizedShares = sharesText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
                        let normalizedCost = costPriceText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
                        guard let sh = Double(normalizedShares), sh > 0,
                              let cp = Double(normalizedCost), cp >= 0 else { return }
                        let cleanSymbol = symbol.trimmingCharacters(in: .whitespaces).uppercased()
                        let cleanName = name.trimmingCharacters(in: .whitespaces)
                        let cleanNotes = notes.trimmingCharacters(in: .whitespaces)
                        isSaving = true
                        Task {
                            let ok: Bool
                            if let existing = editingStock {
                                ok = await store.updateStock(
                                    id: existing.id,
                                    req: StockUpdateRequest(
                                        symbol: cleanSymbol,
                                        name: cleanName.isEmpty ? nil : cleanName,
                                        shares: sh,
                                        cost_price: cp,
                                        currency: currency,
                                        notes: cleanNotes.isEmpty ? nil : cleanNotes
                                    )
                                )
                            } else {
                                ok = await store.addStock(
                                    StockCreateRequest(
                                        symbol: cleanSymbol,
                                        name: cleanName.isEmpty ? nil : cleanName,
                                        shares: sh,
                                        cost_price: cp,
                                        currency: currency,
                                        notes: cleanNotes.isEmpty ? nil : cleanNotes
                                    )
                                )
                            }
                            isSaving = false
                            if ok { dismiss() }
                        }
                    }
                    .disabled(isSaving || symbol.trimmingCharacters(in: .whitespaces).isEmpty || (Double(sharesText.replacingOccurrences(of: ",", with: "")) ?? 0) <= 0)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
                }
            }
            .onAppear {
                if let st = editingStock {
                    symbol = st.symbol
                    name = st.name ?? ""
                    sharesText = String(format: "%g", st.shares)
                    costPriceText = String(format: "%g", st.cost_price)
                    currency = st.currency ?? "TWD"
                    notes = st.notes ?? ""
                }
            }
        }
    }
}
