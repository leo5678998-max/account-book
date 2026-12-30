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

    // Step 5: AI Key, Gmail 16-digit App Password & Default PDF Passwords
    @State private var geminiKeyInput: String = ""
    @State private var imapEmailInput: String = ""
    @State private var imapAppPasswordInput: String = ""
    @State private var idCardPasswordInput: String = ""
    @State private var dbsPdfPasswordInput: String = ""
    @State private var isTestingImap: Bool = false
    @State private var imapTestFeedback: String?
    @State private var imapTestSuccess: Bool = false

    // Step 5 (4): Personal E-Invoice Carrier MCP (e.g. 發票存摺 MCP)
    @State private var invoiceMcpEnabled: Bool = false
    @State private var invoiceMcpUrlInput: String = "https://mdata-mcp.invos.com.tw/invoice/mcp"
    @State private var invoiceMcpTokenInput: String = ""
    @State private var invoiceCashAccountId: Int = 0
    @State private var isTestingInvoiceMcp: Bool = false
    @State private var invoiceMcpTestFeedback: String?
    @State private var invoiceMcpTestSuccess: Bool = false

    @State private var isCompleting: Bool = false

    private var totalDisplaySteps: Int {
        selectedMode == .expenseOnly ? 3 : 5
    }

    private var currentDisplayStepIndex: Int {
        if selectedMode == .expenseOnly {
            if step == 1 { return 1 }
            if step == 4 { return 2 }
            return 3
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
                        case 4:
                            step4PaymentMethods
                        default:
                            step5AIAndEmailAutomation
                        }
                    }
                    .padding(18)
                    .padding(.bottom, 24)
                }

                bottomActionBar
            }
            .dismissKeyboardOnTapOutside()
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle(store.palette.onboardingWelcomeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if store.onboardingCompleted {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("關閉") {
                            UIApplication.hideKeyboard()
                            dismiss()
                        }
                    }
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
        case 4: return "支付方式扣款設定"
        default: return "AI、帳單與發票載具設定"
        }
    }

    // MARK: - Step 1: Choose Mode

    private var step1ChooseMode: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageCash",
                    modernSystemImage: "wallet.pass.fill",
                    size: 58,
                    cornerRadius: 16
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("請選擇適合您的記帳方式")
                        .font(.title3.weight(.bold))
                    Text("隨時都可以在右上角「設定」中自由切換模式，資料完全相容不流失！")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            // Google 帳號快速登入 / 綁定卡片
            HStack(spacing: 12) {
                Image(systemName: store.currentUser?.isGoogleLinked == true ? "checkmark.seal.fill" : "envelope.badge.person.crop.fill")
                    .font(.title3)
                    .foregroundColor(store.currentUser?.isGoogleLinked == true ? .green : store.palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    if let email = store.currentUser?.email, !email.isEmpty {
                        Text("已連結 Google 帳號")
                            .font(.subheadline.weight(.bold))
                        Text(email)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else if store.currentUser?.isGuestAccount == true {
                        Text("目前為 Guest 訪客體驗帳本")
                            .font(.subheadline.weight(.bold))
                        Text("現在是獨立訪客帳本，隨時可按右側按鈕綁定 Gmail 永久保留資料")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else {
                        Text("連結 Google Mail 帳號（選填）")
                            .font(.subheadline.weight(.bold))
                        Text("一鍵綁定目前帳本或切換其他獨立 Google 帳本")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                Button {
                    Task { await store.signInWithGoogle(bindCurrentLedger: true) }
                } label: {
                    Text(store.currentUser?.isGoogleLinked == true ? "切換" : "Google 綁定")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .background(store.palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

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
                                    .foregroundColor(.primary)
                                Spacer()
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(isSelected ? store.palette.accent : .secondary)
                                    .font(.title3)
                            }
                            Text(mode.subtitle)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(DS.Spacing.lg)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                            .fill(store.palette.cardBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                                    .stroke(isSelected ? store.palette.accent : store.palette.cardBorder, lineWidth: isSelected ? 1.5 : 0.5)
                            )
                    )
                }
                .buttonStyle(TactileButtonStyle(haptic: true))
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

    // MARK: - Step 5: AI Key, Gmail 16-digit App Password & PDF Default Passwords

    private var step5AIAndEmailAutomation: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("AI 智慧辨識與自動帳單設定（可選填）")
                    .font(.headline.weight(.bold))
                Text("預先填好以下資訊，即可一鍵使用「AI 拍發票／帳單明細擷取」、「\(store.palette.onboardingStep5AdvisorMention)」與「信箱自動收電子帳單」！手邊若暫無金鑰也可直接略過，稍後至右上角設定補填。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // 1. Gemini API Key
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("1. Gemini API 金鑰", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    statusChip(
                        configured: store.settingsStatus.has_gemini_api_key,
                        configuredText: "雲端已設定",
                        pendingText: "推薦設定"
                    )
                }
                Text("負責收據拍照辨識、信用卡 PDF 逐筆明細擷取與 AI 財務顧問。")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                SecureField(
                    store.settingsStatus.has_gemini_api_key ? "雲端已存有金鑰（留空即維持原設定）" : "貼上 AIza 開頭之 Gemini API Key",
                    text: $geminiKeyInput
                )
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if let url = URL(string: "https://aistudio.google.com/apikey") {
                    Link(destination: url) {
                        Label("前往 Google AI Studio 免費申請 API Key ↗", systemImage: "safari")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(store.palette.accent)
                    }
                }
            }
            .padding(14)
            .background(store.palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 2. Gmail & 16-digit App Password
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("2. Gmail 信箱與 16 碼應用程式密碼", systemImage: "envelope.badge.shield.half.filled")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    statusChip(
                        configured: store.settingsStatus.is_imap_configured,
                        configuredText: "已綁定信箱",
                        pendingText: "選填設定"
                    )
                }
                Text("供雲端伺服器自動收取各家銀行寄來的信用卡電子帳單（請填 Google 兩步驟驗證之 16 碼應用程式密碼，非一般登入密碼）。")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                TextField("Gmail 信箱（例如 yourname@gmail.com）", text: $imapEmailInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField(
                    store.settingsStatus.is_imap_configured ? "雲端已存有 16 碼密碼（留空維持不變）" : "輸入 16 碼應用程式密碼（可含空白）",
                    text: $imapAppPasswordInput
                )
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                HStack {
                    Button {
                        testImapConnectionNow()
                    } label: {
                        Label(isTestingImap ? "測試中..." : "測試信箱連線", systemImage: "bolt.horizontal.circle.fill")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(isTestingImap || imapEmailInput.trimmingCharacters(in: .whitespaces).isEmpty)

                    Spacer()

                    if let url = URL(string: "https://myaccount.google.com/apppasswords") {
                        Link(destination: url) {
                            Text("產生 16 碼密碼 ↗")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(store.palette.accent)
                        }
                    }
                }

                if let msg = imapTestFeedback {
                    Text(msg)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(imapTestSuccess ? store.palette.secondaryAccent : .orange)
                }
            }
            .padding(14)
            .background(store.palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 3. Default Credit Card PDF Passwords
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("3. 信用卡帳單預設解密密碼", systemImage: "lock.doc.fill")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    statusChip(
                        configured: store.settingsStatus.has_pdf_password,
                        configuredText: "已設定密碼",
                        pendingText: "推薦設定"
                    )
                }
                Text("各家銀行 PDF 電子帳單多以「身分證字號」或「生日＋末四碼」加密。預先填好後，系統解鎖帳單時會自動轉換大小寫並依序嘗試，免每次重打！")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                SecureField(
                    store.settingsStatus.has_pdf_password ? "預設密碼 1：雲端已設定（留空維持不變）" : "預設密碼 1：身分證字號（最常用）",
                    text: $idCardPasswordInput
                )
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()

                SecureField("備用密碼 2：生日或特定銀行專屬密碼（選填）", text: $dbsPdfPasswordInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(14)
            .background(store.palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 4. Personal E-Invoice Carrier MCP
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("4. 個人發票載具 MCP（選填）", systemImage: "barcode.viewfinder")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    statusChip(
                        configured: store.settingsStatus.has_invoice_mcp_token,
                        configuredText: "已連結載具",
                        pendingText: "自動化加值"
                    )
                }
                Text("支援台灣「發票存摺 MCP」等載具服務：自動補齊刷卡推播看不到的購買商品明細與精準分類、補記現金／悠遊卡漏記支出，並與刷卡推播自動比對去重。")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Toggle("啟用每日自動同步載具發票", isOn: $invoiceMcpEnabled)
                    .font(.subheadline.weight(.medium))

                TextField("發票載具 MCP URL", text: $invoiceMcpUrlInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField(
                    store.settingsStatus.has_invoice_mcp_token ? "雲端已存有載具金鑰（留空維持不變）" : "貼上發票存摺 inv_ 開頭之唯讀金鑰",
                    text: $invoiceMcpTokenInput
                )
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                if !store.accounts.isEmpty {
                    HStack {
                        Text("現金／漏記補記帳戶")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Picker("現金補記帳戶", selection: $invoiceCashAccountId) {
                            ForEach(store.accounts) { acc in
                                Text(acc.name).tag(acc.id)
                            }
                        }
                        .labelsHidden()
                    }
                }

                HStack {
                    Button {
                        testInvoiceMcpConnectionNow()
                    } label: {
                        Label(isTestingInvoiceMcp ? "測試中..." : "測試載具 MCP 連線", systemImage: "checkmark.shield.fill")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(isTestingInvoiceMcp || (invoiceMcpTokenInput.trimmingCharacters(in: .whitespaces).isEmpty && !store.settingsStatus.has_invoice_mcp_token))

                    Spacer()

                    Text("發票存摺 › 隱私與通知 › 我的金鑰")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                if let msg = invoiceMcpTestFeedback {
                    Text(msg)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(invoiceMcpTestSuccess ? store.palette.secondaryAccent : .orange)
                }
            }
            .padding(14)
            .background(store.palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func statusChip(configured: Bool, configuredText: String, pendingText: String) -> some View {
        Text(configured ? "✅ \(configuredText)" : pendingText)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((configured ? Color.green : Color.white).opacity(0.15))
            .foregroundColor(configured ? .green : .secondary)
            .clipShape(Capsule())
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

            if step < 5 {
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
        imapEmailInput = store.settingsStatus.imap_email ?? ""

        let fallbackId = store.accounts.first?.id ?? 1
        let cashId = store.accounts.first(where: { $0.typeEnum == .cash || $0.name.contains("現金") || $0.name.contains("錢包") })?.id ?? fallbackId
        invoiceMcpEnabled = store.settingsStatus.invoice_mcp_enabled
        if let savedUrl = store.settingsStatus.invoice_mcp_url, !savedUrl.trimmingCharacters(in: .whitespaces).isEmpty {
            invoiceMcpUrlInput = savedUrl
        }
        invoiceCashAccountId = store.settingsStatus.invoice_cash_account_id ?? cashId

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

    private func testImapConnectionNow() {
        isTestingImap = true
        imapTestFeedback = nil
        let email = imapEmailInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let pwd = imapAppPasswordInput.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let res: ImapTestResponse = try await APIClient.shared.requestWithBody(
                    "/api/settings/test-imap",
                    method: "POST",
                    body: ImapTestRequest(
                        imap_email: email,
                        imap_app_password: pwd.isEmpty ? nil : pwd
                    )
                )
                imapTestSuccess = res.success
                imapTestFeedback = res.message
            } catch {
                imapTestSuccess = false
                imapTestFeedback = error.localizedDescription
            }
            isTestingImap = false
        }
    }

    private func testInvoiceMcpConnectionNow() {
        isTestingInvoiceMcp = true
        invoiceMcpTestFeedback = nil
        let url = nonEmptyOrNil(invoiceMcpUrlInput)
        let tok = nonEmptyOrNil(invoiceMcpTokenInput)
        Task {
            do {
                let res: InvoiceMcpTestResponse = try await APIClient.shared.requestWithBody(
                    "/api/settings/test-invoice-mcp",
                    method: "POST",
                    body: InvoiceMcpTestRequest(invoice_mcp_url: url, invoice_mcp_token: tok)
                )
                invoiceMcpTestSuccess = res.success
                invoiceMcpTestFeedback = res.message
            } catch {
                invoiceMcpTestSuccess = false
                invoiceMcpTestFeedback = error.localizedDescription
            }
            isTestingInvoiceMcp = false
        }
    }

    private func nonEmptyOrNil(_ s: String) -> String? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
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
            payment_methods: draftPaymentMethods,
            gemini_api_key: nonEmptyOrNil(geminiKeyInput),
            imap_email: nonEmptyOrNil(imapEmailInput),
            imap_app_password: nonEmptyOrNil(imapAppPasswordInput),
            id_card_password: nonEmptyOrNil(idCardPasswordInput),
            dbs_pdf_password: nonEmptyOrNil(dbsPdfPasswordInput),
            invoice_mcp_enabled: invoiceMcpEnabled || nonEmptyOrNil(invoiceMcpTokenInput) != nil,
            invoice_mcp_url: nonEmptyOrNil(invoiceMcpUrlInput),
            invoice_mcp_token: nonEmptyOrNil(invoiceMcpTokenInput),
            invoice_cash_account_id: invoiceCashAccountId > 0 ? invoiceCashAccountId : nil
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
