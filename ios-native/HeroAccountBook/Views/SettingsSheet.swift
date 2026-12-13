import SwiftUI
import UIKit

struct SettingsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var serverURLInput = ""
    @State private var pingResultText: String?
    @State private var isPinging = false

    @State private var usernameInput = ""
    @State private var passwordInput = ""
    @State private var isLoggingIn = false
    @State private var authErrorText: String?

    @State private var geminiKeyInput = ""
    @State private var imapEmailInput = ""
    @State private var imapPasswordInput = ""
    @State private var idCardPasswordInput = ""
    @State private var dbsPdfPasswordInput = ""
    @State private var googleClientIdInput = ""
    @State private var googleClientSecretInput = ""
    @State private var monthlySalaryInput = ""
    @State private var autoDebitBills = false
    @State private var autoSalaryIncome = false
    @State private var deductLaborHealth = false
    @State private var showDeductionsInChart = true
    @State private var healthDependents = 1
    @State private var pensionRate = 0.0
    @State private var taxRate = 0.0

    @State private var invoiceMcpEnabled = false
    @State private var invoiceMcpUrlInput = "https://mdata-mcp.invos.com.tw/invoice/mcp"
    @State private var invoiceMcpTokenInput = ""
    @State private var invoiceCashAccountId = 0
    @State private var isTestingInvoiceMcp = false
    @State private var invoiceMcpTestFeedback: String?
    @State private var invoiceMcpTestSuccess = false

    @State private var isSavingSettings = false
    @State private var showPaymentMethodsSheet = false
    @State private var showOnboardingWizard = false
    @State private var showRegenerateWebhookAlert = false

    var body: some View {
        NavigationStack {
            List {
                profileHeaderSection
                generalPreferencesSection
                automationIntegrationsSection
                cloudAndSecuritySection
                versionSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .dismissKeyboardOnTapOutside()
            .navigationTitle("系統與雲端設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        UIApplication.hideKeyboard()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                syncDraftStateFromStore()
            }
            .sheet(isPresented: $showPaymentMethodsSheet) {
                PaymentMethodsManageSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showOnboardingWizard) {
                OnboardingWizardView()
                    .environmentObject(store)
            }
            .alert("重新產生 Webhook 金鑰？", isPresented: $showRegenerateWebhookAlert) {
                Button("取消", role: .cancel) {}
                Button("確認重新產生", role: .destructive) {
                    Task { await store.regenerateWebhookToken() }
                }
            } message: {
                Text("重新產生後，原本貼在 iOS 捷徑中的舊網址將立即失效，需要重新複製貼上新網址。")
            }
        }
    }

    // MARK: - Top Account & Cloud Status Card

    private var profileHeaderSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [store.palette.accent, store.palette.secondaryAccent],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 52, height: 52)
                        Image(systemName: store.currentUser?.isGuestAccount == true ? "person.fill.questionmark" : "person.crop.circle.badge.checkmark")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.white)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.currentUser?.effectiveName ?? "個人帳本")
                            .font(.headline.weight(.bold))
                            .foregroundColor(.white)
                        if let email = store.currentUser?.email, !email.isEmpty {
                            Text(email)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        } else if let username = store.currentUser?.username {
                            Text("@\(username)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer(minLength: 8)

                    Button {
                        Task { await store.signInWithGoogle(bindCurrentLedger: true) }
                    } label: {
                        Text(store.currentUser?.isGoogleLinked == true ? "切換" : "綁定 Google")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(store.palette.accent.opacity(0.22))
                            .foregroundColor(store.palette.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isSigningInWithGoogle)
                }

                // Quick Status Summary Strip
                HStack(spacing: 8) {
                    miniStatusChip(
                        title: store.isOnline ? "雲端正常" : "離線快取",
                        isActive: store.isOnline,
                        activeColor: .green
                    )
                    miniStatusChip(
                        title: store.settingsStatus.has_gemini_api_key ? "AI 已就緒" : "未設 AI",
                        isActive: store.settingsStatus.has_gemini_api_key,
                        activeColor: .purple
                    )
                    miniStatusChip(
                        title: store.settingsStatus.has_invoice_mcp_token ? "載具已連" : "未設載具",
                        isActive: store.settingsStatus.has_invoice_mcp_token,
                        activeColor: .mint
                    )
                }
            }
            .padding(.vertical, 6)
            .listRowBackground(store.palette.cardBackground)
        }
    }

    // MARK: - Section 1: General & Appearance

    private var generalPreferencesSection: some View {
        Section {
            HStack(spacing: 12) {
                settingsIconBadge("slider.horizontal.3", color: .blue)
                Picker("記帳模式", selection: Binding(
                    get: { store.appMode },
                    set: { newMode in
                        Task { await store.switchAppMode(newMode) }
                    }
                )) {
                    ForEach(AppConstants.AppUsageMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }
            .listRowBackground(store.palette.cardBackground)

            HStack(spacing: 12) {
                settingsIconBadge("paintpalette.fill", color: .pink)
                Picker("外觀主題", selection: $store.themeStyle) {
                    ForEach(AppConstants.ThemeStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
            }
            .listRowBackground(store.palette.cardBackground)

            Button {
                showPaymentMethodsSheet = true
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("creditcard.and.123", color: .indigo)
                    Text("支付方式與扣款帳戶")
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(store.paymentMethods.count) 組")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.secondary)
                }
            }
            .listRowBackground(store.palette.cardBackground)

            Button {
                showOnboardingWizard = true
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("sparkles.rectangle.stack.fill", color: .teal)
                    Text("重新執行初始設定引導")
                        .foregroundColor(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.secondary)
                }
            }
            .listRowBackground(store.palette.cardBackground)
        } header: {
            Text("一般與外觀")
        } footer: {
            Text(store.appMode.subtitle)
        }
    }

    // MARK: - Section 2: Automation & Integrations

    private var automationIntegrationsSection: some View {
        Section {
            NavigationLink {
                invoiceMcpSettingsView
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("barcode.viewfinder", color: .green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("個人發票載具 MCP")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                        Text("明細補齊、現金補記與刷卡去重")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    statusPill(
                        configured: store.settingsStatus.has_invoice_mcp_token,
                        activeText: store.settingsStatus.invoice_mcp_enabled ? "已啟用" : "已設定",
                        inactiveText: "未設定"
                    )
                }
            }
            .listRowBackground(store.palette.cardBackground)

            NavigationLink {
                cloudKeysAndScheduleView
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("sparkles", color: .purple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 金鑰、帳單信箱與薪資")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                        Text("Gemini BYOK、Gmail IMAP、PDF 密碼")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    let readyCount = [
                        store.settingsStatus.has_gemini_api_key,
                        store.settingsStatus.is_imap_configured,
                        store.settingsStatus.has_pdf_password
                    ].filter { $0 }.count
                    statusPill(
                        configured: readyCount > 0,
                        activeText: "\(readyCount)/3 已設",
                        inactiveText: "待設定"
                    )
                }
            }
            .listRowBackground(store.palette.cardBackground)

            NavigationLink {
                webhookSettingsView
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("bolt.horizontal.circle.fill", color: .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("iOS 捷徑自動記帳 Webhook")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                        Text("Apple Pay / 銀行推播即時入帳網址")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    statusPill(
                        configured: personalWebhookURL != nil,
                        activeText: "已備妥",
                        inactiveText: "未同步"
                    )
                }
            }
            .listRowBackground(store.palette.cardBackground)
        } header: {
            Text("自動化與智慧整合")
        }
    }

    // MARK: - Section 3: Cloud Connection & Security

    private var cloudAndSecuritySection: some View {
        Section {
            NavigationLink {
                serverConnectionView
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("server.rack", color: .cyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fly.io 雲端伺服器")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                        Text(store.serverURL.replacingOccurrences(of: "https://", with: ""))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let ping = pingResultText {
                        Text(ping)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(store.palette.secondaryAccent)
                    }
                }
            }
            .listRowBackground(store.palette.cardBackground)

            if (store.currentUser?.id ?? 0) == 1 {
                NavigationLink {
                    adminSecurityView
                } label: {
                    HStack(spacing: 12) {
                        settingsIconBadge("lock.shield.fill", color: .mint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("多租戶安全與管理員設定")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(.white)
                            Text("隱私鎖與 Google OAuth 憑證")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        statusPill(
                            configured: store.authConfig?.strict_multi_user_auth ?? true,
                            activeText: "已鎖定",
                            inactiveText: "寬鬆"
                        )
                    }
                }
                .listRowBackground(store.palette.cardBackground)
            }

            Button(role: .destructive) {
                UIApplication.hideKeyboard()
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    store.signOutToAuthGate()
                }
            } label: {
                HStack(spacing: 12) {
                    settingsIconBadge("rectangle.portrait.and.arrow.right", color: .red)
                    Text("登出目前帳號 / 切換使用者")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .listRowBackground(store.palette.cardBackground)
        } header: {
            Text("雲端連線與帳號安全")
        }
    }

    // MARK: - Section 4: Version

    private var versionSection: some View {
        Section {
            HStack {
                Text(store.palette.settingsVersionLabel)
                    .font(.subheadline)
                Spacer()
                Text(AppConstants.appVersion)
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            .listRowBackground(store.palette.cardBackground)
        }
    }

    // MARK: - Sub-Page 1: Personal Invoice MCP

    private var invoiceMcpSettingsView: some View {
        Form {
            Section {
                Toggle("啟用每日自動同步載具發票", isOn: $invoiceMcpEnabled)

                if !store.accounts.isEmpty {
                    Picker("現金／漏記補記帳戶", selection: $invoiceCashAccountId) {
                        ForEach(store.accounts) { acc in
                            Text(acc.name).tag(acc.id)
                        }
                    }
                }

                if let lastSynced = store.settingsStatus.invoice_last_synced_at, !lastSynced.isEmpty {
                    HStack {
                        Text("上次載具同步")
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(lastSynced)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
            } header: {
                Text("同步策略與入帳帳戶")
            }
            .listRowBackground(store.palette.cardBackground)

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MCP 伺服器網址")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    TextField("https://mdata-mcp.invos.com.tw/invoice/mcp", text: $invoiceMcpUrlInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("發票載具唯讀金鑰 (inv_)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if store.settingsStatus.has_invoice_mcp_token {
                            Text("🔒 已加密 (\(store.settingsStatus.invoice_mcp_token ?? "****"))")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.green)
                        }
                    }
                    SecureField("輸入 inv_ 開頭載具金鑰（留空維持不變）", text: $invoiceMcpTokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let feedback = invoiceMcpTestFeedback {
                    Label(feedback, systemImage: invoiceMcpTestSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(invoiceMcpTestSuccess ? .green : .orange)
                }
            } header: {
                Text("發票存摺 MCP 連線憑證")
            } footer: {
                Text("於「發票存摺 App › 個人設定 › 隱私與通知 › 我的金鑰」產生唯讀金鑰。系統會自動補齊刷卡品項明細與分類、補記現金消費，並自動比對去重。")
            }
            .listRowBackground(store.palette.cardBackground)

            Section {
                Button {
                    UIApplication.hideKeyboard()
                    saveCloudSettings()
                } label: {
                    HStack {
                        Spacer()
                        Text(isSavingSettings ? "加密儲存中..." : "儲存發票載具設定")
                            .fontWeight(.bold)
                        Spacer()
                    }
                }
                .disabled(isSavingSettings)

                Button {
                    UIApplication.hideKeyboard()
                    testInvoiceMcpNow()
                } label: {
                    HStack {
                        Spacer()
                        Label(isTestingInvoiceMcp ? "測試連線中..." : "測試載具 MCP 連線", systemImage: "checkmark.shield.fill")
                        Spacer()
                    }
                }
                .disabled(isTestingInvoiceMcp)

                Button {
                    UIApplication.hideKeyboard()
                    Task {
                        if !invoiceMcpTokenInput.trimmingCharacters(in: .whitespaces).isEmpty {
                            await saveCloudSettingsAsync()
                        }
                        _ = await store.syncInvoicesFromMcp(days: 30)
                    }
                } label: {
                    HStack {
                        Spacer()
                        Label(store.isSyncingInvoices ? "同步比對中..." : "立即同步近 30 天發票明細", systemImage: "arrow.triangle.2.circlepath")
                            .fontWeight(.bold)
                            .foregroundColor(store.palette.secondaryAccent)
                        Spacer()
                    }
                }
                .disabled(store.isSyncingInvoices || (!store.settingsStatus.has_invoice_mcp_token && invoiceMcpTokenInput.trimmingCharacters(in: .whitespaces).isEmpty))
            }
            .listRowBackground(store.palette.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(store.palette.backgroundPrimary.ignoresSafeArea())
        .dismissKeyboardOnTapOutside()
        .navigationTitle("個人發票載具 MCP")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
            }
        }
    }

    // MARK: - Sub-Page 2: AI Keys, Gmail IMAP & Salary

    private var cloudKeysAndScheduleView: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Gemini API Key (自備 BYOK)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if store.settingsStatus.has_gemini_api_key {
                            Text("🔒 \(store.settingsStatus.gemini_api_key ?? "****")")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.green)
                        }
                    }
                    SecureField("輸入新 Gemini API Key（留空維持既有金鑰）", text: $geminiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let url = URL(string: "https://aistudio.google.com/apikey") {
                    Link(destination: url) {
                        Label("前往 Google AI Studio 申請免費金鑰", systemImage: "safari")
                            .font(.caption.weight(.semibold))
                    }
                }
            } header: {
                Text("AI 辨識與顧問金鑰")
            }
            .listRowBackground(store.palette.cardBackground)

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Gmail 收信信箱 (IMAP)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if store.settingsStatus.is_imap_configured {
                            Text("🔒 已加密保存")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.green)
                        }
                    }
                    TextField("yourname@gmail.com", text: $imapEmailInput)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                SecureField("Gmail 16 碼應用程式密碼（留空維持不變）", text: $imapPasswordInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("信用卡帳單 PDF 預設解密密碼")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        if store.settingsStatus.has_pdf_password {
                            Text("🔒 已加密保存")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.green)
                        }
                    }
                    SecureField("預設密碼 1：身分證字號（留空維持不變）", text: $idCardPasswordInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    SecureField("備用密碼 2：特定銀行密碼（選填）", text: $dbsPdfPasswordInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("信用卡電子帳單收信與解密")
            }
            .listRowBackground(store.palette.cardBackground)

            if !store.isExpenseOnlyMode {
                Section {
                    HStack {
                        Text("基準月薪 (NT$)")
                        Spacer()
                        TextField("50000", text: $monthlySalaryInput)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 120)
                    }
                    Toggle("每月發薪日自動入帳薪資", isOn: $autoSalaryIncome)
                    Toggle("計算薪資法定扣繳（勞保／健保／勞退／稅）", isOn: $deductLaborHealth)

                    if deductLaborHealth {
                        Toggle("將法定扣繳計入趨勢圖表支出", isOn: $showDeductionsInChart)

                        Stepper("健保加保人數（含本人）：\(healthDependents) 人", value: $healthDependents, in: 1...6)

                        Picker("勞退自提比率", selection: $pensionRate) {
                            Text("0%（未自提）").tag(0.0)
                            Text("1%").tag(0.01)
                            Text("2%").tag(0.02)
                            Text("3%").tag(0.03)
                            Text("4%").tag(0.04)
                            Text("5%").tag(0.05)
                            Text("6%（滿額）").tag(0.06)
                        }

                        Picker("預扣所得稅率", selection: $taxRate) {
                            Text("0%（不預扣）").tag(0.0)
                            Text("5%").tag(0.05)
                            Text("12%").tag(0.12)
                        }

                        let totalStatutory = store.settingsStatus.labor_insurance_fee
                            + store.settingsStatus.health_insurance_fee
                            + store.settingsStatus.pension_fee
                            + store.settingsStatus.tax_fee
                        if totalStatutory > 0 {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("目前雲端法定扣繳合計")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Text(Formatters.twd(totalStatutory))
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.orange)
                                }
                                Text("勞保 \(Formatters.twd(store.settingsStatus.labor_insurance_fee)) · 健保 \(Formatters.twd(store.settingsStatus.health_insurance_fee)) · 勞退 \(Formatters.twd(store.settingsStatus.pension_fee)) · 稅 \(Formatters.twd(store.settingsStatus.tax_fee))")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("薪資與法定扣繳排程")
                } footer: {
                    Text("關閉「計算薪資法定扣繳」或「將法定扣繳計入趨勢圖表支出」並儲存後，財務趨勢報表的每月支出將不再額外計入勞健保、勞退與所得稅。")
                }
                .listRowBackground(store.palette.cardBackground)
            }

            Section {
                Button {
                    UIApplication.hideKeyboard()
                    saveCloudSettings()
                } label: {
                    HStack {
                        Spacer()
                        Text(isSavingSettings ? "加密同步設定中..." : "儲存雲端排程與金鑰設定")
                            .fontWeight(.bold)
                        Spacer()
                    }
                }
                .disabled(isSavingSettings)
            } footer: {
                Text("所有敏感金鑰均依使用者帳號獨立加密儲存於雲端資料庫，絕不與其他使用者共用。")
            }
            .listRowBackground(store.palette.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(store.palette.backgroundPrimary.ignoresSafeArea())
        .dismissKeyboardOnTapOutside()
        .navigationTitle("AI 金鑰與自動排程")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
            }
        }
    }

    // MARK: - Sub-Page 3: iOS Shortcuts Webhook

    private var webhookSettingsView: some View {
        Form {
            Section {
                let personalURL = personalWebhookURL
                VStack(alignment: .leading, spacing: 8) {
                    Text("個人專屬捷徑網址")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                    if let urlText = personalURL {
                        Text(urlText)
                            .font(.caption.monospaced())
                            .foregroundColor(.white)
                            .textSelection(.enabled)
                    } else {
                        Text("尚未取得專屬金鑰，請先於「Fly.io 雲端伺服器」同步連線")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
                .padding(.vertical, 4)

                Button {
                    guard let urlText = personalWebhookURL else { return }
                    UIPasteboard.general.string = urlText
                    store.showBanner("已複製含個人金鑰的 Webhook 網址")
                } label: {
                    HStack {
                        Spacer()
                        Label("複製專屬捷徑網址", systemImage: "doc.on.doc.fill")
                            .fontWeight(.bold)
                        Spacer()
                    }
                }
                .disabled(personalWebhookURL == nil)
            } header: {
                Text("Apple Pay / 推播自動記帳")
            } footer: {
                Text("網址已內含個人專屬金鑰 (?token=...)，請貼入 iOS「捷徑」自動化 POST 請求，切勿外流或與他人共用。")
            }
            .listRowBackground(store.palette.cardBackground)

            Section {
                Button(role: .destructive) {
                    showRegenerateWebhookAlert = true
                } label: {
                    Label("重新產生個人 Webhook 金鑰（使舊網址失效）", systemImage: "arrow.triangle.2.circlepath")
                }
            } header: {
                Text("金鑰安全管理")
            }
            .listRowBackground(store.palette.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(store.palette.backgroundPrimary.ignoresSafeArea())
        .navigationTitle("iOS 捷徑 Webhook")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Sub-Page 4: Server Connection

    private var serverConnectionView: some View {
        Form {
            Section {
                TextField("https://hero-account-book-leo.fly.dev", text: $serverURLInput)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button {
                    UIApplication.hideKeyboard()
                    saveAndPingServer()
                } label: {
                    HStack {
                        Text(isPinging ? "測速連線中..." : "儲存並測試雲端連線")
                            .fontWeight(.semibold)
                        Spacer()
                        if let ping = pingResultText {
                            Text(ping)
                                .font(.caption.weight(.bold))
                                .foregroundColor(store.palette.secondaryAccent)
                        }
                    }
                }
                .disabled(isPinging)
            } header: {
                Text("Fly.io 雲端節點位址")
            } footer: {
                Text("預設指向專屬東京節點：\(AppConstants.defaultServerURL)")
            }
            .listRowBackground(store.palette.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(store.palette.backgroundPrimary.ignoresSafeArea())
        .dismissKeyboardOnTapOutside()
        .navigationTitle("Fly.io 雲端伺服器")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
            }
        }
    }

    // MARK: - Sub-Page 5: Admin & Multi-Tenant Security

    private var adminSecurityView: some View {
        Form {
            Section {
                Toggle(
                    "多使用者隱私鎖（未登入禁止回退）",
                    isOn: Binding(
                        get: { store.authConfig?.strict_multi_user_auth ?? true },
                        set: { enabled in
                            Task { await store.updateStrictSecurityMode(enabled) }
                        }
                    )
                )
            } header: {
                Text("存取安全")
            }
            .listRowBackground(store.palette.cardBackground)

            Section {
                TextField("Google OAuth Client ID（留空維持不變）", text: $googleClientIdInput)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Google OAuth Client Secret（留空維持不變）", text: $googleClientSecretInput)
                    .font(.caption)

                HStack {
                    Text("Google Redirect URI")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("複製回調網址") {
                        let cb = store.authConfig?.google_callback_uri ?? "\(APIClient.shared.baseURLString)/api/auth/google/callback"
                        UIPasteboard.general.string = cb
                        store.showBanner("已複製 Google Redirect URI，請貼入 Google Cloud Console")
                    }
                    .font(.caption.weight(.bold))
                }

                Button(isSavingSettings ? "儲存中..." : "儲存 OAuth 憑證設定") {
                    UIApplication.hideKeyboard()
                    saveCloudSettings()
                }
                .fontWeight(.bold)
                .disabled(isSavingSettings)
            } header: {
                Text("Google OAuth 憑證（僅主管理員）")
            }
            .listRowBackground(store.palette.cardBackground)

            if store.authConfig?.allow_password_login == true {
                Section {
                    TextField("帳號 (Username)", text: $usernameInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密碼 (Password)", text: $passwordInput)

                    if let err = authErrorText {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    Button(isLoggingIn ? "登入驗證中..." : "以帳號密碼切換帳本") {
                        UIApplication.hideKeyboard()
                        performLogin()
                    }
                    .disabled(isLoggingIn || usernameInput.isEmpty || passwordInput.isEmpty)
                } header: {
                    Text("備援帳號密碼登入")
                }
                .listRowBackground(store.palette.cardBackground)
            }
        }
        .scrollContentBackground(.hidden)
        .background(store.palette.backgroundPrimary.ignoresSafeArea())
        .dismissKeyboardOnTapOutside()
        .navigationTitle("多租戶與管理員設定")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { UIApplication.hideKeyboard() }.fontWeight(.bold)
            }
        }
    }

    // MARK: - Reusable UI Components

    private func settingsIconBadge(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func statusPill(configured: Bool, activeText: String, inactiveText: String) -> some View {
        Text(configured ? activeText : inactiveText)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background((configured ? Color.green : Color.secondary).opacity(0.18))
            .foregroundColor(configured ? .green : .secondary)
            .clipShape(Capsule())
    }

    private func miniStatusChip(title: String, isActive: Bool, activeColor: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(isActive ? activeColor : Color.secondary.opacity(0.5))
                .frame(width: 6, height: 6)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundColor(isActive ? .white : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
    }

    // MARK: - State & Actions

    private func syncDraftStateFromStore() {
        serverURLInput = store.serverURL
        imapEmailInput = store.settingsStatus.imap_email ?? ""
        monthlySalaryInput = String(format: "%.0f", store.settingsStatus.monthly_salary)
        autoDebitBills = store.settingsStatus.auto_debit_bills
        autoSalaryIncome = store.settingsStatus.auto_salary_income
        deductLaborHealth = store.settingsStatus.deduct_labor_health
        showDeductionsInChart = store.settingsStatus.show_deductions_in_chart
        healthDependents = max(1, store.settingsStatus.health_insurance_dependents)
        pensionRate = store.settingsStatus.pension_rate
        taxRate = store.settingsStatus.tax_rate
        invoiceMcpEnabled = store.settingsStatus.invoice_mcp_enabled
        if let url = store.settingsStatus.invoice_mcp_url, !url.trimmingCharacters(in: .whitespaces).isEmpty {
            invoiceMcpUrlInput = url
        }
        let fallbackCashId = store.accounts.first(where: { $0.typeEnum == .cash || $0.name.contains("現金") || $0.name.contains("錢包") })?.id ?? (store.accounts.first?.id ?? 0)
        invoiceCashAccountId = store.settingsStatus.invoice_cash_account_id ?? fallbackCashId
    }

    private var personalWebhookURL: String? {
        if let path = store.settingsStatus.webhook_url, !path.trimmingCharacters(in: .whitespaces).isEmpty {
            return "\(APIClient.shared.baseURLString)\(path)"
        }
        if let tok = store.settingsStatus.webhook_token, !tok.trimmingCharacters(in: .whitespaces).isEmpty {
            return "\(APIClient.shared.baseURLString)/api/webhook/apple-pay?token=\(tok)"
        }
        return nil
    }

    private func saveAndPingServer() {
        let cleaned = serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        store.serverURL = cleaned.isEmpty ? AppConstants.defaultServerURL : cleaned
        isPinging = true
        pingResultText = nil
        Task {
            do {
                let ms = try await APIClient.shared.pingLatencyMs()
                pingResultText = "連線正常 (\(ms) ms)"
                await store.refreshAll(silent: true)
            } catch {
                pingResultText = "連線失敗"
            }
            isPinging = false
        }
    }

    private func performLogin() {
        authErrorText = nil
        isLoggingIn = true
        Task {
            do {
                try await store.login(username: usernameInput, password: passwordInput)
                passwordInput = ""
            } catch {
                authErrorText = error.localizedDescription
            }
            isLoggingIn = false
        }
    }

    private func testInvoiceMcpNow() {
        isTestingInvoiceMcp = true
        invoiceMcpTestFeedback = nil
        let urlTrimmed = invoiceMcpUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokTrimmed = invoiceMcpTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let res: InvoiceMcpTestResponse = try await APIClient.shared.requestWithBody(
                    "/api/settings/test-invoice-mcp",
                    method: "POST",
                    body: InvoiceMcpTestRequest(
                        invoice_mcp_url: urlTrimmed.isEmpty ? nil : urlTrimmed,
                        invoice_mcp_token: tokTrimmed.isEmpty ? nil : tokTrimmed
                    )
                )
                invoiceMcpTestSuccess = res.success
                invoiceMcpTestFeedback = res.message
            } catch {
                invoiceMcpTestSuccess = false
                invoiceMcpTestFeedback = "連線失敗：\(error.localizedDescription)"
            }
            isTestingInvoiceMcp = false
        }
    }

    private func saveCloudSettings() {
        Task {
            await saveCloudSettingsAsync()
        }
    }

    private func saveCloudSettingsAsync() async {
        isSavingSettings = true
        var req = SettingsUpdateRequest()
        if !googleClientIdInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.google_client_id = googleClientIdInput.trimmingCharacters(in: .whitespaces)
        }
        if !googleClientSecretInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.google_client_secret = googleClientSecretInput.trimmingCharacters(in: .whitespaces)
        }
        if !geminiKeyInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.gemini_api_key = geminiKeyInput.trimmingCharacters(in: .whitespaces)
        }
        if !imapEmailInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.imap_email = imapEmailInput.trimmingCharacters(in: .whitespaces)
        }
        if !imapPasswordInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.imap_app_password = imapPasswordInput.trimmingCharacters(in: .whitespaces)
        }
        if !idCardPasswordInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.id_card_password = idCardPasswordInput.trimmingCharacters(in: .whitespaces)
        }
        if !dbsPdfPasswordInput.trimmingCharacters(in: .whitespaces).isEmpty {
            req.dbs_pdf_password = dbsPdfPasswordInput.trimmingCharacters(in: .whitespaces)
        }
        if let sal = Double(monthlySalaryInput), sal > 0 {
            req.monthly_salary = sal
        }
        req.auto_debit_bills = autoDebitBills
        req.auto_salary_income = autoSalaryIncome
        req.deduct_labor_health = deductLaborHealth
        req.show_deductions_in_chart = showDeductionsInChart
        req.health_insurance_dependents = healthDependents
        req.pension_rate = pensionRate
        req.tax_rate = taxRate
        let mcpUrlTrimmed = invoiceMcpUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mcpUrlTrimmed.isEmpty {
            req.invoice_mcp_url = mcpUrlTrimmed
        }
        let mcpTokTrimmed = invoiceMcpTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !mcpTokTrimmed.isEmpty {
            req.invoice_mcp_token = mcpTokTrimmed
        }
        req.invoice_mcp_enabled = invoiceMcpEnabled || !mcpTokTrimmed.isEmpty
        if invoiceCashAccountId > 0 {
            req.invoice_cash_account_id = invoiceCashAccountId
        }

        let ok = await store.updateSettings(req)
        if ok {
            geminiKeyInput = ""
            imapPasswordInput = ""
            idCardPasswordInput = ""
            dbsPdfPasswordInput = ""
            googleClientSecretInput = ""
            invoiceMcpTokenInput = ""
            if req.invoice_mcp_enabled == true {
                invoiceMcpEnabled = true
            }
        }
        isSavingSettings = false
    }
}
