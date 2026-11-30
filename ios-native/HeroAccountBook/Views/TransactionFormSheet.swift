import SwiftUI

struct TransactionFormSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let editingTransaction: Transaction?

    @State private var txType: AppConstants.TransactionType = .expense
    @State private var amountText: String = ""
    @State private var currency: String = "TWD"
    @State private var category: String = "飲食"
    @State private var accountId: Int = 0
    @State private var targetAccountId: Int = 0
    @State private var descriptionText: String = ""
    @State private var txDate: Date = Date()
    @State private var isSaving: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image("CourageManualTx")
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(editingTransaction == nil ? "快速記一筆" : "編輯交易紀錄")
                                .font(.subheadline.weight(.bold))
                            Text("自動即時更新雲端帳戶餘額與統計報表")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section("交易類型與金額") {
                    Picker("類型", selection: $txType) {
                        ForEach(AppConstants.TransactionType.allCases) { t in
                            Text(t.title).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)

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
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.trailing)
                    }
                }

                Section("帳戶與分類") {
                    if store.accounts.isEmpty {
                        Text("尚無可用帳戶，請先至「資產帳單」新增帳戶")
                            .font(.caption)
                            .foregroundColor(.orange)
                    } else {
                        Picker(txType == .transfer ? "轉出帳戶" : "交易帳戶", selection: $accountId) {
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

                    if txType != .transfer {
                        Picker("消費/收支分類", selection: $category) {
                            ForEach(store.categories, id: \.self) { cat in
                                Label(cat, systemImage: AppConstants.categoryIcon(for: cat)).tag(cat)
                            }
                        }
                    }
                }

                Section("說明與時間") {
                    TextField("商家或備註（例如：星巴克、全聯、7-11）", text: $descriptionText)
                    DatePicker("交易時間", selection: $txDate, displayedComponents: [.date, .hourAndMinute])
                }
            }
            .navigationTitle(editingTransaction == nil ? "新增記帳" : "修改記帳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "儲存中..." : "儲存") {
                        submit()
                    }
                    .fontWeight(.bold)
                    .disabled(isSaving || (Double(amountText) ?? 0) <= 0 || store.accounts.isEmpty)
                }
            }
            .onAppear {
                populateInitialState()
            }
        }
    }

    private func populateInitialState() {
        if let tx = editingTransaction {
            txType = tx.typeEnum
            amountText = String(format: "%.0f", tx.amount)
            currency = tx.currency ?? "TWD"
            category = tx.category
            accountId = tx.account_id
            targetAccountId = tx.target_account_id ?? (store.accounts.first(where: { $0.id != tx.account_id })?.id ?? 0)
            descriptionText = tx.description ?? ""
            txDate = Formatters.parseDate(tx.date) ?? Date()
        } else {
            accountId = store.accounts.first?.id ?? 0
            targetAccountId = store.accounts.dropFirst().first?.id ?? accountId
            if let firstCat = store.categories.first {
                category = firstCat
            }
        }
    }

    private func submit() {
        guard let amount = Double(amountText), amount > 0 else { return }
        isSaving = true
        let finalCategory = txType == .transfer ? "轉帳" : category
        let req = TransactionCreateRequest(
            amount: amount,
            currency: currency,
            original_amount: amount,
            exchange_rate: 1.0,
            tx_type: txType.rawValue,
            account_id: accountId,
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
