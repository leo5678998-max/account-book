import SwiftUI

struct TransactionFormSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let editingTransaction: Transaction?

    @State private var txType: AppConstants.TransactionType = .expense
    @State private var amountText: String = ""
    @State private var currency: String = "TWD"
    @State private var category: String = "飲食"
    @State private var selectedPaymentMethodId: String = ""
    @State private var accountId: Int = 0
    @State private var targetAccountId: Int = 0
    @State private var descriptionText: String = ""
    @State private var txDate: Date = Date()
    @State private var isSaving: Bool = false
    @State private var hasManuallySelectedCategory: Bool = false
    @State private var hasManuallySelectedTxType: Bool = false
    @State private var isAutoUpdatingCategory: Bool = false
    @State private var isAutoUpdatingTxType: Bool = false
    @State private var learnedCategoryHint: String? = nil

    private enum FocusField: Hashable {
        case amount
        case description
    }
    @FocusState private var focusedField: FocusField?

    private var availableTypes: [AppConstants.TransactionType] {
        if store.isExpenseOnlyMode {
            return [.expense, .refund]
        }
        return AppConstants.TransactionType.allCases
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        ThemeArtworkBadge(
                            style: store.themeStyle,
                            courageImageName: "CourageManualTx",
                            modernSystemImage: "square.and.pencil",
                            size: 48,
                            cornerRadius: 12
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(editingTransaction == nil ? "快速記一筆" : "編輯交易紀錄")
                                .font(.subheadline.weight(.bold))
                            Text(store.isExpenseOnlyMode ? "極簡支出模式：點選支付方式與分類即可秒記" : "自動連動支付方式扣款帳戶與雲端報表")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section("交易類型與金額") {
                    Picker("類型", selection: $txType) {
                        ForEach(availableTypes) { t in
                            Text(t.title).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: txType) { _ in
                        if !isAutoUpdatingTxType {
                            hasManuallySelectedTxType = true
                        }
                    }

                    HStack {
                        Picker("幣別", selection: $currency) {
                            ForEach(AppConstants.supportedCurrencies, id: \.self) { c in
                                Text(c).tag(c)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 85)

                        TextField("輸入金額", text: $amountText)
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .amount)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.trailing)
                    }
                }

                if !store.paymentMethods.isEmpty && txType != .transfer {
                    Section("選擇支付方式") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(store.paymentMethods) { pm in
                                    let isSelected = selectedPaymentMethodId == pm.id
                                    Button {
                                        selectedPaymentMethodId = pm.id
                                        accountId = pm.account_id
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: pm.icon)
                                                .font(.caption.weight(.bold))
                                            Text(pm.name)
                                                .font(.caption.weight(.bold))
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(isSelected ? store.palette.accent : Color.white.opacity(0.08))
                                        .foregroundColor(.white)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section(store.isExpenseOnlyMode ? "消費分類" : "扣款帳戶與分類") {
                    if !store.isExpenseOnlyMode {
                        if store.accounts.isEmpty {
                            Text("尚無可用帳戶，請先至「資產帳單」新增帳戶")
                                .font(.caption)
                                .foregroundColor(.orange)
                        } else {
                            Picker(txType == .transfer ? "轉出帳戶" : "扣款/入帳帳戶", selection: $accountId) {
                                ForEach(store.accounts) { acc in
                                    Text("\(acc.name) (\(Formatters.compactTWD(acc.balance)))").tag(acc.id)
                                }
                            }

                            if txType == .transfer {
                                Picker("轉入目標帳戶", selection: $targetAccountId) {
                                    ForEach(store.accounts.filter { $0.id != accountId }) { acc in
                                        Text(acc.name).tag(acc.id)
                                    }
                                }
                            }
                        }
                    }

                    if txType != .transfer {
                        Picker("消費分類", selection: $category) {
                            ForEach(store.categories, id: \.self) { cat in
                                Label(cat, systemImage: AppConstants.categoryIcon(for: cat)).tag(cat)
                            }
                        }
                        .onChange(of: category) { _ in
                            if !isAutoUpdatingCategory {
                                hasManuallySelectedCategory = true
                                learnedCategoryHint = nil
                            }
                        }
                    }
                }

                Section("說明與時間") {
                    TextField("商家或備註（例如：星巴克、全聯、7-11）", text: $descriptionText)
                        .focused($focusedField, equals: .description)
                        .onChange(of: descriptionText) { newValue in
                            guard editingTransaction == nil else { return }
                            if !hasManuallySelectedTxType && newValue.contains("入帳") && availableTypes.contains(.income) {
                                isAutoUpdatingTxType = true
                                txType = .income
                                isAutoUpdatingTxType = false
                            }
                            guard txType != .transfer, !hasManuallySelectedCategory else { return }
                            if let suggested = store.suggestedCategory(for: newValue),
                               store.categories.contains(suggested) {
                                isAutoUpdatingCategory = true
                                category = suggested
                                isAutoUpdatingCategory = false
                                learnedCategoryHint = "已依過往修改記憶套用「\(suggested)」"
                            } else if newValue.contains("入帳") && (newValue.contains("薪資") || newValue.contains("薪水")),
                                      store.categories.contains("薪資收入") {
                                isAutoUpdatingCategory = true
                                category = "薪資收入"
                                isAutoUpdatingCategory = false
                                learnedCategoryHint = nil
                            } else {
                                learnedCategoryHint = nil
                            }
                        }
                    if let hint = learnedCategoryHint {
                        Label(hint, systemImage: "sparkles")
                            .font(.caption2)
                            .foregroundColor(store.palette.secondaryAccent)
                    }
                    DatePicker("交易時間", selection: $txDate, displayedComponents: [.date, .hourAndMinute])
                }

                if let tx = editingTransaction,
                   (tx.invoice_number != nil || !tx.parsedInvoiceItems.isEmpty) {
                    let invItems = tx.parsedInvoiceItems
                    Section {
                        if let invNum = tx.invoice_number, !invNum.isEmpty {
                            HStack {
                                Label("發票號碼", systemImage: "barcode.viewfinder")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.green)
                                Spacer()
                                Text(invNum)
                                    .font(.caption.monospaced().weight(.bold))
                            }
                        }
                        ForEach(invItems) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.subheadline)
                                    if let q = item.qty, q != 1 {
                                        Text("數量：\(String(format: "%g", q))")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                                if let amt = item.amount, amt > 0 {
                                    Text(Formatters.twd(amt))
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("雲端發票載具品項明細")
                    }
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle(editingTransaction == nil ? "新增記帳" : "修改記帳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "儲存中..." : "儲存") {
                        focusedField = nil
                        UIApplication.hideKeyboard()
                        submit()
                    }
                    .fontWeight(.bold)
                    .disabled(isSaving || (Double(amountText) ?? 0) <= 0 || store.accounts.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        focusedField = nil
                        UIApplication.hideKeyboard()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                populateInitialState()
            }
        }
    }

    private func populateInitialState() {
        isAutoUpdatingCategory = true
        isAutoUpdatingTxType = true
        defer {
            isAutoUpdatingCategory = false
            isAutoUpdatingTxType = false
        }
        learnedCategoryHint = nil
        if let tx = editingTransaction {
            hasManuallySelectedCategory = true
            hasManuallySelectedTxType = true
            txType = tx.typeEnum
            amountText = String(format: "%.0f", tx.amount)
            currency = tx.currency ?? "TWD"
            category = tx.category
            accountId = tx.account_id
            targetAccountId = tx.target_account_id ?? (store.accounts.first(where: { $0.id != tx.account_id })?.id ?? 0)
            descriptionText = tx.description ?? ""
            txDate = Formatters.parseDate(tx.date) ?? Date()
            if let matchedPM = store.paymentMethods.first(where: { $0.account_id == tx.account_id }) {
                selectedPaymentMethodId = matchedPM.id
            }
        } else {
            txType = .expense
            if let defaultPM = store.paymentMethods.first(where: { $0.is_default }) ?? store.paymentMethods.first {
                selectedPaymentMethodId = defaultPM.id
                accountId = defaultPM.account_id
            } else {
                accountId = store.accounts.first?.id ?? 0
            }
            if !store.accounts.contains(where: { $0.id == accountId }) {
                accountId = store.accounts.first?.id ?? 0
            }
            targetAccountId = store.accounts.first(where: { $0.id != accountId })?.id ?? accountId
            if let firstCat = store.categories.first {
                category = firstCat
            }
        }
    }

    private func submit() {
        guard let amount = Double(amountText), amount > 0 else { return }
        let resolvedAccountId = accountId > 0 ? accountId : (store.accounts.first?.id ?? 0)
        guard resolvedAccountId > 0 else { return }

        isSaving = true
        let finalCategory = txType == .transfer ? "轉帳" : category
        let req = TransactionCreateRequest(
            amount: amount,
            currency: currency,
            original_amount: amount,
            exchange_rate: 1.0,
            tx_type: txType.rawValue,
            account_id: resolvedAccountId,
            target_account_id: txType == .transfer ? targetAccountId : nil,
            category: finalCategory,
            description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
            date: Formatters.toAPIDateTime(txDate),
            affects_balance: true
        )
        Task {
            let ok = await store.saveTransaction(req, editingId: editingTransaction?.id)
            isSaving = false
            if ok {
                dismiss()
            }
        }
    }
}
