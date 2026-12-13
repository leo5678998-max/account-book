import SwiftUI
import UIKit

struct BillReconciliationSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let bill: Bill

    @State private var overview: ReconciliationOverview?
    @State private var checkedTxIds: Set<Int> = []
    @State private var includeAllAccounts: Bool = false
    @State private var isLoading: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?

    @State private var isEditingPeriod: Bool = false
    @State private var periodStartDate: Date = Date()
    @State private var periodEndDate: Date = Date()
    @State private var hasCustomPeriod: Bool = false
    @State private var periodErrorText: String?

    @State private var showManualQuickAdd = false
    @State private var manualDesc = ""
    @State private var manualAmount = ""
    @State private var manualCategory = "飲食"
    @State private var manualAffectsBalance = true

    private var liveCheckedAmount: Double {
        guard let ov = overview else { return 0 }
        var sum = 0.0
        for tx in ov.transactions where checkedTxIds.contains(tx.id) {
            if tx.tx_type.uppercased() == AppConstants.TransactionType.refund.rawValue {
                sum -= abs(tx.amount)
            } else {
                sum += tx.amount
            }
        }
        return sum
    }

    private var liveDifference: Double {
        guard let ov = overview else { return bill.total_amount }
        return ov.bill_total_amount - liveCheckedAmount
    }

    private var isLiveBalanced: Bool {
        abs(liveDifference) < 0.5
    }

    private var sortedStatementMatches: [StatementMatchResultItem] {
        guard let ov = overview else { return [] }
        return ov.statement_matches.sorted { a, b in
            priorityScore(a.match_status) < priorityScore(b.match_status)
        }
    }

    private func priorityScore(_ status: String) -> Int {
        switch status {
        case AppConstants.StatementMatchStatus.missingInLedger: return 0
        case AppConstants.StatementMatchStatus.amountDiff: return 1
        default: return 2
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isLoading {
                    Spacer()
                    ProgressView("正在載入帳單與逐筆比對明細...")
                    Spacer()
                } else if let err = errorMessage {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重試") {
                            Task { await loadOverview() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    Spacer()
                } else if let ov = overview {
                    ScrollView {
                        VStack(spacing: 16) {
                            summaryHeaderCard(ov)

                            if ov.has_statement_items {
                                aiStatementComparisonSection(ov)
                            } else {
                                noStatementItemsHintCard
                            }

                            ledgerChecklistSection(ov)
                        }
                        .padding(16)
                        .padding(.bottom, 24)
                    }

                    bottomVerifyBar(ov)
                }
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("信用卡帳單消費比對")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        manualDesc = ""
                        manualAmount = liveDifference > 0 ? String(format: "%.0f", liveDifference) : ""
                        manualAffectsBalance = !store.isExpenseOnlyMode
                        showManualQuickAdd = true
                    } label: {
                        Label("補登漏記", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                    }
                }
            }
            .task {
                await loadOverview()
            }
            .onChange(of: includeAllAccounts) { _ in
                Task { await loadOverview() }
            }
            .sheet(isPresented: $showManualQuickAdd) {
                manualQuickAddSheet
            }
        }
    }

    // MARK: - Top Summary Header

    private func summaryHeaderCard(_ ov: ReconciliationOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(ov.bank_name) \(ov.statement_month ?? "")")
                        .font(.headline.weight(.bold))
                    Text("繳款截止日：\(ov.due_date) · 抓取期間內 \(ov.matched_count) 筆帳本紀錄")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Text(bill.statusBadgeText)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(bill.isPaid ? Color.green.opacity(0.2) : Color.orange.opacity(0.22))
                    .foregroundColor(bill.isPaid ? .green : .orange)
                    .clipShape(Capsule())
            }

            // 帳單消費日期區間確認與調整列
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("消費區間：\(ov.statement_start_date ?? "") ~ \(ov.statement_end_date ?? "")", systemImage: "calendar.badge.clock")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(store.palette.secondaryAccent)
                    Spacer()
                    Button(isEditingPeriod ? "收起" : "調整區間") {
                        withAnimation {
                            periodErrorText = nil
                            isEditingPeriod.toggle()
                        }
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.bordered)
                }

                if isEditingPeriod {
                    VStack(spacing: 8) {
                        DatePicker("消費起始日", selection: $periodStartDate, displayedComponents: .date)
                            .font(.caption)
                        DatePicker("消費結束日", selection: $periodEndDate, displayedComponents: .date)
                            .font(.caption)

                        if let pErr = periodErrorText {
                            Text(pErr)
                                .font(.caption2)
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Button {
                            applyPeriodRange()
                        } label: {
                            Label("確認此消費日期區間並重抓帳本明細", systemImage: "arrow.clockwise.circle.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(10)
                    .background(Color.black.opacity(0.22))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            HStack(spacing: 10) {
                statPill(title: "帳單應繳總額", value: Formatters.twd(ov.bill_total_amount), color: .white)
                statPill(title: "已核對金額", value: Formatters.twd(liveCheckedAmount), color: store.palette.accent)
                statPill(
                    title: "核對差額",
                    value: Formatters.twd(liveDifference, showSign: abs(liveDifference) >= 0.5),
                    color: isLiveBalanced ? store.palette.secondaryAccent : .orange
                )
            }

            HStack(spacing: 8) {
                Image(systemName: isLiveBalanced ? "checkmark.seal.fill" : "info.circle.fill")
                    .foregroundColor(isLiveBalanced ? store.palette.secondaryAccent : .orange)
                Text(
                    isLiveBalanced
                    ? "金額完全吻合！確認明細無誤後即可點擊下方完成核對。"
                    : "尚有 \(Formatters.twd(abs(liveDifference))) 差額，請檢查下方是否有漏記消費、刷退或匯差手續費。"
                )
                .font(.caption)
                .foregroundColor(isLiveBalanced ? store.palette.secondaryAccent : .orange)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isLiveBalanced ? store.palette.secondaryAccent : Color.orange).opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func statPill(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.black.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - AI Statement Line-by-Line Comparison

    private func aiStatementComparisonSection(_ ov: ReconciliationOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("AI 帳單逐筆明細比對 (\(ov.statement_items_count) 筆)", systemImage: "sparkles.magnifyingglass")
                    .font(.subheadline.weight(.bold))
                Spacer()
            }

            HStack(spacing: 8) {
                badgePill(text: "相符 \(ov.exact_match_count)", color: .green)
                badgePill(text: "金額差異 \(ov.amount_diff_count)", color: .yellow)
                badgePill(text: "疑似漏記 \(ov.missing_in_ledger_count)", color: .pink)
            }

            ForEach(sortedStatementMatches) { item in
                statementMatchRow(item)
            }
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func badgePill(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.18))
            .foregroundColor(color)
            .clipShape(Capsule())
    }

    private func statementMatchRow(_ item: StatementMatchResultItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Image(systemName: statusIcon(item.match_status))
                    .foregroundColor(statusColor(item.match_status))
                    .font(.system(size: 15, weight: .bold))
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(item.description)
                            .font(.subheadline.weight(.semibold))
                        if item.tx_type.uppercased() == AppConstants.TransactionType.refund.rawValue {
                            Text("刷退")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.yellow.opacity(0.2))
                                .foregroundColor(.yellow)
                                .clipShape(Capsule())
                        }
                    }

                    Text("\(item.date ?? "無日期") · \(statusLabel(item.match_status))")
                        .font(.caption2)
                        .foregroundColor(statusColor(item.match_status))

                    if item.match_status == AppConstants.StatementMatchStatus.exactMatch,
                       let matchedDesc = item.matched_description {
                        Text("已對應帳本：\(matchedDesc) (\(item.matched_date ?? ""))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else if item.match_status == AppConstants.StatementMatchStatus.amountDiff,
                              let matchedAmt = item.matched_amount {
                        Text("帳本紀錄：\(item.matched_description ?? "") \(Formatters.twd(matchedAmt))（差額 \(Formatters.twd(item.amount_diff, showSign: true))）")
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.yellow)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    Text(Formatters.twd(item.statement_amount))
                        .font(.subheadline.weight(.bold))

                    if item.match_status == AppConstants.StatementMatchStatus.missingInLedger {
                        Button {
                            quickAddFromStatementItem(item)
                        } label: {
                            Text("+ 一鍵補登")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(store.palette.accent)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Divider().background(Color.white.opacity(0.08))
        }
    }

    private func statusIcon(_ status: String) -> String {
        switch status {
        case AppConstants.StatementMatchStatus.exactMatch: return "checkmark.circle.fill"
        case AppConstants.StatementMatchStatus.amountDiff: return "exclamationmark.circle.fill"
        default: return "questionmark.circle.fill"
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case AppConstants.StatementMatchStatus.exactMatch: return .green
        case AppConstants.StatementMatchStatus.amountDiff: return .yellow
        default: return Color(red: 0.98, green: 0.42, blue: 0.55)
        }
    }

    private func statusLabel(_ status: String) -> String {
        switch status {
        case AppConstants.StatementMatchStatus.exactMatch: return "金額與日期完全相符"
        case AppConstants.StatementMatchStatus.amountDiff: return "金額有差異（留意海外手續費或匯差）"
        default: return "帳本中找不到此筆紀錄（疑似漏記或未知刷卡）"
        }
    }

    private var noStatementItemsHintCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .foregroundColor(store.palette.accent)
            Text("此帳單無逐筆 PDF 明細快取，您可直接於下方勾選帳本消費核對總額；日後透過「AI 掃單據」上傳信用卡 PDF 帳單，將自動啟用逐筆抓漏比對！")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Ledger Candidate Transactions Checklist

    private func ledgerChecklistSection(_ ov: ReconciliationOverview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("帳本週期內消費紀錄 (\(ov.transactions.count) 筆)", systemImage: "checklist")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button(checkedTxIds.count == ov.transactions.count ? "全部取消" : "全選") {
                    toggleSelectAll(ov.transactions)
                }
                .font(.caption.weight(.bold))
                .foregroundColor(store.palette.accent)
            }

            Toggle("擴大顯示所有帳戶之消費紀錄（尋找記錯帳戶的刷卡）", isOn: $includeAllAccounts)
                .font(.caption)

            if ov.transactions.isEmpty {
                Text("此帳單週期內尚無消費紀錄，可點右上角「補登漏記」或開啟上方「擴大顯示所有帳戶」。")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(ov.transactions) { tx in
                    let isChecked = checkedTxIds.contains(tx.id)
                    Button {
                        toggleTransaction(tx.id)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 19))
                                .foregroundColor(isChecked ? store.palette.secondaryAccent : .secondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text((tx.description?.isEmpty == false) ? tx.description! : tx.category)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Text("\(Formatters.displayDate(tx.date)) · \(tx.category) · \(tx.account_name ?? "")")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(tx.tx_type.uppercased() == "REFUND" ? "-\(Formatters.twd(tx.amount))" : Formatters.twd(tx.amount))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(tx.tx_type.uppercased() == "REFUND" ? .yellow : .white)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    Divider().background(Color.white.opacity(0.06))
                }
            }
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Bottom Verify-Only Action Bar

    private func bottomVerifyBar(_ ov: ReconciliationOverview) -> some View {
        VStack(spacing: 8) {
            Text("💡 純比對模式：完成核對僅標記明細無誤，絕不會重複從您的帳戶扣款")
                .font(.caption2)
                .foregroundColor(.secondary)

            HStack(spacing: 10) {
                if bill.isPaid {
                    Button {
                        reopenBill()
                    } label: {
                        Text("重新開啟待核對")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.1))
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                Button {
                    confirmVerifyOnly()
                } label: {
                    HStack {
                        Image(systemName: "checkmark.shield.fill")
                        Text(isSubmitting ? "儲存核對結果中..." : "確認消費資料無誤（完成核對）")
                    }
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(store.palette.secondaryAccent)
                    .foregroundColor(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(isSubmitting)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(store.palette.cardBackground)
    }

    // MARK: - Manual Quick Add Sheet

    private var manualQuickAddSheet: some View {
        NavigationStack {
            Form {
                Section("補登漏記之刷卡明細") {
                    TextField("商店或消費說明", text: $manualDesc)
                    TextField("金額 (NT$)", text: $manualAmount)
                        .keyboardType(.decimalPad)
                    Picker("分類", selection: $manualCategory) {
                        ForEach(store.categories, id: \.self) { cat in
                            Text(cat).tag(cat)
                        }
                    }
                    if !store.isExpenseOnlyMode {
                        Toggle("同步從綁定帳戶扣除餘額", isOn: $manualAffectsBalance)
                    }
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle("補登漏記消費")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        UIApplication.hideKeyboard()
                        showManualQuickAdd = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("補登") {
                        UIApplication.hideKeyboard()
                        guard let amt = Double(manualAmount), amt > 0 else { return }
                        let req = ReconciliationQuickAddRequest(
                            date: nil,
                            amount: amt,
                            category: manualCategory,
                            description: manualDesc.isEmpty ? "補登刷卡消費" : manualDesc,
                            tx_type: AppConstants.TransactionType.expense.rawValue,
                            credit_account_id: overview?.credit_account_id,
                            affects_balance: store.isExpenseOnlyMode ? false : manualAffectsBalance
                        )
                        Task {
                            let ok = await store.quickAddMissedBillTransaction(billId: bill.id, req: req)
                            if ok {
                                showManualQuickAdd = false
                                await loadOverview()
                            }
                        }
                    }
                    .disabled((Double(manualAmount) ?? 0) <= 0)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.hideKeyboard()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Actions

    private func loadOverview(startDate: String? = nil, endDate: String? = nil, saveRange: Bool = false) async {
        isLoading = overview == nil
        errorMessage = nil
        let effectiveStart = startDate ?? (hasCustomPeriod ? Formatters.toAPIDateOnly(periodStartDate) : nil)
        let effectiveEnd = endDate ?? (hasCustomPeriod ? Formatters.toAPIDateOnly(periodEndDate) : nil)
        do {
            let fetched = try await store.fetchBillReconciliation(
                billId: bill.id,
                startDate: effectiveStart,
                endDate: effectiveEnd,
                saveRange: saveRange,
                includeAllAccounts: includeAllAccounts
            )
            overview = fetched
            checkedTxIds = Set(fetched.transactions.filter { $0.is_reconciled }.map { $0.id })
            if let s = fetched.statement_start_date, let parsedStart = Formatters.parseDate(s) {
                periodStartDate = parsedStart
            }
            if let e = fetched.statement_end_date, let parsedEnd = Formatters.parseDate(e) {
                periodEndDate = parsedEnd
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func applyPeriodRange() {
        guard periodStartDate <= periodEndDate else {
            periodErrorText = "消費起始日不可晚於結束日"
            return
        }
        periodErrorText = nil
        hasCustomPeriod = true
        let startStr = Formatters.toAPIDateOnly(periodStartDate)
        let endStr = Formatters.toAPIDateOnly(periodEndDate)
        Task {
            await loadOverview(startDate: startStr, endDate: endStr, saveRange: true)
            await store.refreshAll(silent: true)
            withAnimation {
                isEditingPeriod = false
            }
            store.showBanner("已依消費區間 \(startStr) ~ \(endStr) 重新抓取對帳明細")
        }
    }

    private func toggleTransaction(_ txId: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let newState: Bool
        if checkedTxIds.contains(txId) {
            checkedTxIds.remove(txId)
            newState = false
        } else {
            checkedTxIds.insert(txId)
            newState = true
        }
        Task {
            _ = await store.updateReconciliationChecks(billId: bill.id, txIds: [txId], isReconciled: newState)
        }
    }

    private func toggleSelectAll(_ txs: [ReconciliationItem]) {
        let allIds = txs.map { $0.id }
        if checkedTxIds.count == txs.count {
            checkedTxIds.removeAll()
            Task {
                _ = await store.updateReconciliationChecks(billId: bill.id, txIds: allIds, isReconciled: false)
            }
        } else {
            checkedTxIds = Set(allIds)
            Task {
                _ = await store.updateReconciliationChecks(billId: bill.id, txIds: allIds, isReconciled: true)
            }
        }
    }

    private func quickAddFromStatementItem(_ item: StatementMatchResultItem) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        var isoDateTime: String? = nil
        if let d = item.date, d.count == 10 {
            isoDateTime = "\(d)T12:00:00"
        }
        let req = ReconciliationQuickAddRequest(
            date: isoDateTime,
            amount: item.statement_amount,
            category: store.categories.contains(item.category) ? item.category : "其他",
            description: item.description,
            tx_type: item.tx_type,
            credit_account_id: overview?.credit_account_id,
            affects_balance: !store.isExpenseOnlyMode
        )
        Task {
            let ok = await store.quickAddMissedBillTransaction(billId: bill.id, req: req)
            if ok {
                await loadOverview()
            }
        }
    }

    private func confirmVerifyOnly() {
        isSubmitting = true
        Task {
            let ok = await store.verifyBillOnly(billId: bill.id, reconciledTxIds: Array(checkedTxIds))
            isSubmitting = false
            if ok {
                dismiss()
            }
        }
    }

    private func reopenBill() {
        isSubmitting = true
        Task {
            let ok = await store.reopenBillReconciliation(billId: bill.id)
            isSubmitting = false
            if ok {
                await loadOverview()
            }
        }
    }
}
