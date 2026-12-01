import SwiftUI

struct OnboardingWizardView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var step: Int = 1
    @State private var selectedMode: AppConstants.AppUsageMode = .fullAsset

    // Step 2: Salary state
    @State private var monthlySalaryText: String = "50000"
    @State private var salaryPayDay: Int = 5
    @State private var autoSalaryIncome: Bool = false
    @State private var salaryAccountId: Int = 0

    // Sub-sheets for Step 2 & Step 3
    @State private var showAccountSheet = false
    @State private var editingAccount: Account?
    @State private var showAddRecurringSheet = false
    @State private var showAddStockSheet = false

    // Step 4: Payment methods state
    @State private var draftPaymentMethods: [PaymentMethodItem] = []
    @State private var newPaymentName: String = ""
    @State private var isCompleting: Bool = false

    private var totalDisplaySteps: Int {
        selectedMode == .expenseOnly ? 2 : 4
    }

    private var currentDisplayStepIndex: Int {
        if selectedMode == .expenseOnly {
            return step == 1 ? 1 : 2
        }
        return step
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                progressHeader

                ScrollView {
                    VStack(spacing: 18) {
                        switch step {
                        case 1:
                            step1ChooseMode
                        case 2:
                            step2AccountsAndSalary
                        case 3:
                            step3RecurringAndStocks
                        default:
                            step4PaymentMethods
                        }
                    }
                    .padding(18)
                    .padding(.bottom, 24)
                }

                bottomActionBar
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("歡迎使用英雄記帳")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.onboardingCompleted {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("關閉") { dismiss() }
                    }
                }
            }
            .onAppear {
                initializeState()
            }
            .sheet(isPresented: $showAccountSheet) {
                AccountFormSheet(editingAccount: editingAccount)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showAddRecurringSheet) {
                AddRecurringExpenseSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showAddStockSheet) {
                StockFormSheet()
                    .environmentObject(store)
            }
        }
    }

    // MARK: - Progress Header

    private var progressHeader: some View {
        VStack(spacing: 8) {
            HStack {
                Text("步驟 \(currentDisplayStepIndex) / \(totalDisplaySteps)")
                    .font(.caption.weight(.bold))
                    .foregroundColor(store.palette.accent)
                Spacer()
                Text(stepTitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            ProgressView(value: Double(currentDisplayStepIndex), total: Double(totalDisplaySteps))
                .tint(store.palette.accent)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(store.palette.cardBackground)
    }

    private var stepTitle: String {
        switch step {
        case 1: return "選擇記帳模式"
        case 2: return "帳戶存款與月薪"
        case 3: return "固定開銷與股票資產"
        default: return "支付方式扣款設定"
        }
    }

    // MARK: - Step 1: Choose Mode

    private var step1ChooseMode: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image("CourageCash")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("請選擇適合您的記帳方式")
                        .font(.title3.weight(.bold))
                    Text("隨時都可以在右上角「設定」中自由切換模式，資料完全相容不流失！")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            ForEach(AppConstants.AppUsageMode.allCases) { mode in
                let isSelected = selectedMode == mode
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        selectedMode = mode
                    }
                } label: {
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: mode.iconName)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(isSelected ? .white : store.palette.accent)
                            .frame(width: 44, height: 44)
                            .background(isSelected ? store.palette.accent : store.palette.accent.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(mode.title)
                                    .font(.headline.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(isSelected ? store.palette.secondaryAccent : .secondary)
                                    .font(.title3)
                            }
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.75))
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(store.palette.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(isSelected ? store.palette.accent : store.palette.cardBorder, lineWidth: isSelected ? 2 : 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Step 2: Accounts & Monthly Salary

    private var step2AccountsAndSalary: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("1. 設定各個帳戶的目前存款")
                    .font(.headline.weight(.bold))
                Text("點擊既有帳戶可直接修改餘額，或新增您的常用銀行活存與現金錢包。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            VStack(spacing: 10) {
                ForEach(store.accounts) { acc in
                    Button {
                        editingAccount = acc
                        showAccountSheet = true
                    } label: {
                        HStack {
                            Image(systemName: acc.typeEnum.iconName)
                                .foregroundColor(store.palette.accent)
                            Text(acc.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Spacer()
                            Text(Formatters.currency(acc.balance, code: acc.currency))
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(store.palette.secondaryAccent)
                            Image(systemName: "pencil.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .padding(12)
                        .background(store.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    editingAccount = nil
                    showAccountSheet = true
                } label: {
                    Label("新增銀行活存 / 現金 / 信用卡帳戶", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(store.palette.accent.opacity(0.18))
                        .foregroundColor(store.palette.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            Divider().background(Color.white.opacity(0.12))

            VStack(alignment: .leading, spacing: 12) {
                Text("2. 設定每月月薪與自動入帳")
                    .font(.headline.weight(.bold))

                VStack(spacing: 12) {
                    HStack {
                        Text("每月基準月薪 (NT$)")
                            .font(.subheadline)
                        Spacer()
                        TextField("例如 55000", text: $monthlySalaryText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.subheadline.weight(.bold))
                            .frame(width: 120)
                    }

                    Stepper("每月發薪日：\(salaryPayDay) 日", value: $salaryPayDay, in: 1...31)
                        .font(.subheadline)

                    if !store.accounts.isEmpty {
                        HStack {
                            Text("薪資入帳帳戶")
                                .font(.subheadline)
                            Spacer()
                            Picker("薪資帳戶", selection: $salaryAccountId) {
                                ForEach(store.accounts) { acc in
                                    Text(acc.name).tag(acc.id)
                                }
                            }
                            .labelsHidden()
                        }
                    }

                    Toggle("發薪日自動將薪資入帳至存款", isOn: $autoSalaryIncome)
                        .font(.subheadline)
                }
                .padding(14)
                .background(store.palette.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    // MARK: - Step 3: Recurring Expenses & Stocks

    private var step3RecurringAndStocks: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("每月固定開銷")
                            .font(.headline.weight(.bold))
                        Text("房租、電信費、串流訂閱、保險等固定支出")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        showAddRecurringSheet = true
                    } label: {
                        Label("新增", systemImage: "plus")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                }

                if store.recurringSummary.items.isEmpty {
                    Text("尚未新增固定開銷（可點右上「新增」或稍後再填）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(store.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    ForEach(store.recurringSummary.items) { item in
                        HStack {
                            Text(item.name)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(Formatters.twd(item.amount))
                                .font(.subheadline.weight(.bold))
                        }
                        .padding(12)
                        .background(store.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }

            Divider().background(Color.white.opacity(0.12))

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("台美股投資資產")
                            .font(.headline.weight(.bold))
                        Text("輸入持股代號與股數，雲端自動追蹤即時市值")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button {
                        showAddStockSheet = true
                    } label: {
                        Label("新增", systemImage: "plus")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                }

                if store.stockPortfolio.holdings.isEmpty {
                    Text("尚未新增股票部位（若無股票可直接點下一步跳過）")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(store.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    ForEach(store.stockPortfolio.holdings) { st in
                        HStack {
                            Text("\(st.symbol) \(st.name ?? "")")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(String(format: "%.0f", st.shares)) 股 · \(Formatters.compactTWD(st.market_value_twd ?? 0))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(store.palette.secondaryAccent)
                        }
                        .padding(12)
                        .background(store.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - Step 4: Payment Method Mappings

    private var step4PaymentMethods: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("設定各個支付方式的扣款帳戶")
                    .font(.headline.weight(.bold))
                if selectedMode == .expenseOnly && store.accounts.count <= 1 {
                    Text("您選擇了「單純記錄支出」模式：以下支付方式將作為快速記帳按鈕，系統會自動歸入預設支出總帳，不需理會銀行餘額！")
                        .font(.caption)
                        .foregroundColor(store.palette.secondaryAccent)
                } else {
                    Text("請為常用的行動支付與刷卡指定對應的扣款帳戶，記帳與 Apple Pay 捷徑推播將 100% 自動扣對帳戶！")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            ForEach($draftPaymentMethods) { $pm in
                HStack(spacing: 12) {
                    Image(systemName: pm.icon)
                        .foregroundColor(store.palette.accent)
                        .frame(width: 34, height: 34)
                        .background(store.palette.accent.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                    Text(pm.name)
                        .font(.subheadline.weight(.semibold))

                    Spacer()

                    if !store.accounts.isEmpty {
                        Picker("扣款帳戶", selection: $pm.account_id) {
                            ForEach(store.accounts) { acc in
                                Text(acc.name).tag(acc.id)
                            }
                        }
                        .labelsHidden()
                    }
                }
                .padding(12)
                .background(store.palette.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            HStack(spacing: 10) {
                TextField("新增支付方式（如：台新 GoGo 卡、悠遊付）", text: $newPaymentName)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)

                Button("新增") {
                    let trimmed = newPaymentName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let fallbackId = store.accounts.first?.id ?? 1
                    draftPaymentMethods.append(
                        PaymentMethodItem(
                            id: "pm_\(UUID().uuidString.prefix(8).lowercased())",
                            name: trimmed,
                            icon: "creditcard.fill",
                            account_id: fallbackId,
                            account_name: nil,
                            keywords: [trimmed.lowercased()],
                            deduct_immediately: true,
                            is_default: false
                        )
                    )
                    newPaymentName = ""
                }
                .font(.subheadline.weight(.bold))
                .buttonStyle(.borderedProminent)
                .disabled(newPaymentName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
    }

    // MARK: - Bottom Navigation Bar

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            if step > 1 {
                Button {
                    withAnimation {
                        if selectedMode == .expenseOnly && step == 4 {
                            step = 1
                        } else {
                            step -= 1
                        }
                    }
                } label: {
                    Text("上一步")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.white.opacity(0.1))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }

            if step < 4 {
                Button {
                    withAnimation {
                        if step == 1 && selectedMode == .expenseOnly {
                            step = 4
                        } else {
                            step += 1
                        }
                    }
                } label: {
                    Text("下一步")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(store.palette.accent)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            } else {
                Button {
                    finishSetup()
                } label: {
                    Text(isCompleting ? "正在儲存設定..." : "完成設定，開始記帳！")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(store.palette.secondaryAccent)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(isCompleting)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(store.palette.cardBackground)
    }

    // MARK: - Helpers

    private func initializeState() {
        selectedMode = store.appMode
        monthlySalaryText = String(format: "%.0f", store.settingsStatus.monthly_salary)
        salaryPayDay = store.settingsStatus.salary_pay_day
        autoSalaryIncome = store.settingsStatus.auto_salary_income
        salaryAccountId = store.settingsStatus.salary_account_id ?? (store.accounts.first?.id ?? 0)

        let fallbackId = store.accounts.first?.id ?? 1
        let cashId = store.accounts.first(where: { $0.typeEnum == .cash || $0.name.contains("現金") || $0.name.contains("錢包") })?.id ?? fallbackId

        if store.paymentMethods.isEmpty {
            draftPaymentMethods = [
                PaymentMethodItem(id: "pm_cash", name: "現金", icon: "banknote.fill", account_id: cashId, account_name: nil, keywords: ["現金", "cash"], deduct_immediately: true, is_default: true),
                PaymentMethodItem(id: "pm_linepay", name: "LINE Pay", icon: "qrcode.viewfinder", account_id: fallbackId, account_name: nil, keywords: ["line pay", "linepay"], deduct_immediately: true, is_default: false),
                PaymentMethodItem(id: "pm_applepay", name: "Apple Pay", icon: "creditcard.and.123", account_id: fallbackId, account_name: nil, keywords: ["apple pay", "applepay"], deduct_immediately: true, is_default: false),
                PaymentMethodItem(id: "pm_jkopay", name: "街口支付", icon: "wave.3.right.circle.fill", account_id: fallbackId, account_name: nil, keywords: ["街口", "jkopay"], deduct_immediately: true, is_default: false),
                PaymentMethodItem(id: "pm_creditcard", name: "實體刷卡", icon: "creditcard.fill", account_id: fallbackId, account_name: nil, keywords: ["刷卡", "信用卡"], deduct_immediately: true, is_default: false)
            ]
        } else {
            draftPaymentMethods = store.paymentMethods
        }
    }

    private func finishSetup() {
        isCompleting = true
        let salaryVal = selectedMode == .fullAsset ? Double(monthlySalaryText) : nil
        let req = OnboardingCompleteRequest(
            app_mode: selectedMode.rawValue,
            monthly_salary: salaryVal,
            salary_pay_day: selectedMode == .fullAsset ? salaryPayDay : nil,
            auto_salary_income: selectedMode == .fullAsset ? autoSalaryIncome : nil,
            salary_account_id: (selectedMode == .fullAsset && salaryAccountId > 0) ? salaryAccountId : nil,
            payment_methods: draftPaymentMethods
        )
        Task {
            let ok = await store.completeOnboarding(req)
            isCompleting = false
            if ok {
                dismiss()
            }
        }
    }
}
