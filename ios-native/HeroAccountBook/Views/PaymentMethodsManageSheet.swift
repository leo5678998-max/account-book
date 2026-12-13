import SwiftUI

struct PaymentMethodsManageSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draftMethods: [PaymentMethodItem] = []
    @State private var showAddDialog = false
    @State private var newMethodName = ""
    @State private var newMethodIcon = "creditcard.fill"
    @State private var newMethodAccountId: Int = 0
    @State private var newMethodKeywords = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("多卡捷徑智慧辨識已啟用", systemImage: "creditcard.and.123")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(store.palette.secondaryAccent)
                        Text("Apple Pay 或實體刷卡若擁有多張信用卡，只要推播／捷徑內文包含銀行名稱、卡名或末四碼（如「國泰」「星展」「1234」），系統會自動優先對應至該信用卡帳戶；您也可在下方替每張卡新增專屬規則。")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        let creditCards = store.accounts.filter { $0.typeEnum == .credit }
                        if !creditCards.isEmpty {
                            Button {
                                generatePerCardRules(from: creditCards)
                            } label: {
                                Label("依現有信用卡 (\(creditCards.count) 張) 產生專屬識別規則", systemImage: "wand.and.stars")
                                    .font(.caption.weight(.bold))
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, 2)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(store.palette.cardBackground)
                }

                Section("已設定的支付方式 (\(draftMethods.count))") {
                    ForEach($draftMethods) { $pm in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: pm.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(store.palette.accent)
                                    .frame(width: 34, height: 34)
                                    .background(store.palette.accent.opacity(0.15))
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                                TextField("支付名稱", text: $pm.name)
                                    .font(.subheadline.weight(.bold))

                                Spacer()

                                Button {
                                    setDefault(id: pm.id)
                                } label: {
                                    Text(pm.is_default ? "預設" : "設為預設")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(pm.is_default ? store.palette.accent : Color.white.opacity(0.08))
                                        .foregroundColor(.white)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }

                            if !store.accounts.isEmpty {
                                HStack {
                                    Text("扣款帳戶")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Picker("扣款帳戶", selection: $pm.account_id) {
                                        ForEach(store.accounts) { acc in
                                            Text(acc.name).tag(acc.id)
                                        }
                                    }
                                    .labelsHidden()
                                }
                            }

                            HStack {
                                Text("捷徑匹配關鍵字")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                TextField("選填，逗號分隔（如：國泰, 8899）", text: Binding(
                                    get: { pm.keywords.joined(separator: ", ") },
                                    set: { raw in
                                        pm.keywords = raw
                                            .split(separator: ",")
                                            .map { $0.trimmingCharacters(in: .whitespaces) }
                                            .filter { !$0.isEmpty }
                                    }
                                ))
                                .font(.caption)
                                .multilineTextAlignment(.trailing)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(store.palette.cardBackground)
                    }
                    .onDelete { offsets in
                        draftMethods.remove(atOffsets: offsets)
                        ensureOneDefault()
                    }

                    Button {
                        newMethodName = ""
                        newMethodKeywords = ""
                        newMethodIcon = "creditcard.fill"
                        newMethodAccountId = store.accounts.first?.id ?? 0
                        showAddDialog = true
                    } label: {
                        Label("新增自訂支付方式（如：台新 GoGo、悠遊付）", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(store.palette.accent)
                    }
                    .listRowBackground(store.palette.cardBackground)
                }
            }
            .dismissKeyboardOnTapOutside()
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("支付方式與扣款設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        UIApplication.hideKeyboard()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "儲存中..." : "儲存") {
                        UIApplication.hideKeyboard()
                        saveAll()
                    }
                    .fontWeight(.bold)
                    .disabled(isSaving || draftMethods.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.hideKeyboard()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                if store.paymentMethods.isEmpty {
                    let fallbackId = store.accounts.first?.id ?? 1
                    draftMethods = [
                        PaymentMethodItem(id: "pm_cash", name: "現金", icon: "banknote.fill", account_id: fallbackId, account_name: nil, keywords: ["現金"], deduct_immediately: true, is_default: true),
                        PaymentMethodItem(id: "pm_linepay", name: "LINE Pay", icon: "qrcode.viewfinder", account_id: fallbackId, account_name: nil, keywords: ["line pay"], deduct_immediately: true, is_default: false),
                        PaymentMethodItem(id: "pm_applepay", name: "Apple Pay", icon: "creditcard.and.123", account_id: fallbackId, account_name: nil, keywords: ["apple pay"], deduct_immediately: true, is_default: false)
                    ]
                } else {
                    draftMethods = store.paymentMethods
                }
            }
            .sheet(isPresented: $showAddDialog) {
                addPaymentMethodSheet
            }
        }
    }

    private var addPaymentMethodSheet: some View {
        NavigationStack {
            Form {
                Section("支付方式資訊") {
                    TextField("名稱（例如：Apple Pay 國泰 CUBE、全支付）", text: $newMethodName)
                    Picker("圖示", selection: $newMethodIcon) {
                        ForEach(AppConstants.paymentMethodIconOptions, id: \.icon) { opt in
                            Label(opt.label, systemImage: opt.icon).tag(opt.icon)
                        }
                    }
                    if !store.accounts.isEmpty {
                        Picker("綁定扣款帳戶", selection: $newMethodAccountId) {
                            ForEach(store.accounts) { acc in
                                Text(acc.name).tag(acc.id)
                            }
                        }
                    }
                    TextField("自動比對關鍵字（選填，逗號分隔，如：國泰, 1234）", text: $newMethodKeywords)
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle("新增支付方式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        UIApplication.hideKeyboard()
                        showAddDialog = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入") {
                        UIApplication.hideKeyboard()
                        let trimmed = newMethodName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let kws = newMethodKeywords
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        let item = PaymentMethodItem(
                            id: "pm_\(UUID().uuidString.prefix(8).lowercased())",
                            name: trimmed,
                            icon: newMethodIcon,
                            account_id: newMethodAccountId > 0 ? newMethodAccountId : (store.accounts.first?.id ?? 1),
                            account_name: nil,
                            keywords: kws.isEmpty ? [trimmed.lowercased()] : kws,
                            deduct_immediately: true,
                            is_default: draftMethods.isEmpty
                        )
                        draftMethods.append(item)
                        showAddDialog = false
                    }
                    .disabled(newMethodName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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

    private func generatePerCardRules(from creditCards: [Account]) {
        for card in creditCards {
            let alreadyExists = draftMethods.contains { $0.account_id == card.id && $0.name.contains(card.name) }
            if alreadyExists { continue }

            var kws: [String] = [card.name.lowercased()]
            if let num = card.account_number?.trimmingCharacters(in: .whitespacesAndNewlines), !num.isEmpty {
                kws.append(num)
            }
            draftMethods.append(
                PaymentMethodItem(
                    id: "pm_card_\(card.id)_\(UUID().uuidString.prefix(4).lowercased())",
                    name: card.name,
                    icon: "creditcard.fill",
                    account_id: card.id,
                    account_name: card.name,
                    keywords: kws,
                    deduct_immediately: true,
                    is_default: draftMethods.isEmpty
                )
            )
        }
        store.showBanner("已為未建規則的信用卡補上專屬辨識項目，請確認關鍵字後儲存")
    }

    private func setDefault(id: String) {
        for idx in draftMethods.indices {
            draftMethods[idx].is_default = (draftMethods[idx].id == id)
        }
    }

    private func ensureOneDefault() {
        guard !draftMethods.isEmpty else { return }
        if !draftMethods.contains(where: { $0.is_default }) {
            draftMethods[0].is_default = true
        }
    }

    private func saveAll() {
        isSaving = true
        Task {
            let ok = await store.savePaymentMethods(draftMethods)
            isSaving = false
            if ok {
                dismiss()
            }
        }
    }
}
