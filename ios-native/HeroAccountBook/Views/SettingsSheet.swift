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
    @State private var invoiceMcpEnabled = false
    @State private var invoiceMcpUrlInput = "https://mdata-mcp.invos.com.tw/invoice/mcp"
    @State private var invoiceMcpTokenInput = ""
    @State private var invoiceCashAccountId = 0
    @State private var isTestingInvoiceMcp = false
    @State private var invoiceMcpTestFeedback: String?
    @State private var isSavingSettings = false
    @State private var showPaymentMethodsSheet = false
    @State private var showOnboardingWizard = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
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

                    Button {
                        showPaymentMethodsSheet = true
                    } label: {
                        HStack {
                            Label("支付方式與扣款帳戶綁定", systemImage: "creditcard.and.123")
                            Spacer()
                            Text("\(store.paymentMethods.count) 組")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        showOnboardingWizard = true
                    } label: {
                        Label("重新執行初始設定引導精靈", systemImage: "sparkles.rectangle.stack.fill")
                    }
                } header: {
                    Text("記帳模式與支付綁定")
                } footer: {
                    Text(store.appMode.subtitle)
                }

                Section("視覺主題風格") {
                    Picker("App 外觀主題", selection: $store.themeStyle) {
                        ForEach(AppConstants.ThemeStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                }

                Section {
                    TextField("https://hero-account-book-leo.fly.dev", text: $serverURLInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    HStack {
                        Button(isPinging ? "測速中..." : "儲存並測試雲端連線") {
                            saveAndPingServer()
                        }
                        .fontWeight(.semibold)

                        Spacer()
                        if let ping = pingResultText {
                            Text(ping)
                                .font(.caption.weight(.bold))
                                .foregroundColor(store.palette.secondaryAccent)
                        }
                    }
                } header: {
                    Text("Fly.io 雲端伺服器位址")
                } footer: {
                    Text("預設已指向您的 24/7 專屬東京節點：\(AppConstants.defaultServerURL)")
                }

                Section {
                    let personalURL = personalWebhookURL
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Apple Pay 自動記帳個人專屬捷徑網址")
                                .font(.subheadline.weight(.medium))
                            if let urlText = personalURL {
                                Text(urlText)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(2)
                            } else {
                                Text("尚未取得專屬金鑰，請先點擊上方「儲存並測試雲端連線」同步設定")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                            }
                        }
                        Spacer()
                        Button("複製專屬網址") {
                            guard let urlText = personalURL else { return }
                            UIPasteboard.general.string = urlText
                            store.showBanner("已複製含個人金鑰的 Webhook 網址")
                        }
                        .buttonStyle(.bordered)
                        .font(.caption.weight(.bold))
                        .disabled(personalURL == nil)
                    }

                    Button(role: .destructive) {
                        Task { await store.regenerateWebhookToken() }
                    } label: {
                        Label("重新產生個人 Webhook 金鑰（使舊網址失效）", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                    }
                } header: {
                    Text("iOS 捷徑自動化 Webhook")
                } footer: {
                    Text("此網址已內含您的個人專屬身分金鑰 (?token=...)，請貼入 iOS 捷徑自動化並妥善保管，切勿與他人共用。")
                }

                Section {
                    if let user = store.currentUser {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("目前帳本：\(user.effectiveName) (@\(user.username))", systemImage: user.isGuestAccount ? "person.fill.questionmark" : "person.crop.circle.badge.checkmark")
                                .font(.subheadline.weight(.semibold))
                            if let email = user.email, !email.isEmpty {
                                Text("✅ 已綁定 Google 信箱：\(email)")
                                    .font(.caption)
                                    .foregroundColor(.green)
                            } else if user.isGuestAccount {
                                Text("⏳ 目前為 Guest 訪客臨時帳本（綁定 Gmail 即可保留目前紀錄並轉為正式帳號）")
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    Button {
                        Task { await store.signInWithGoogle(bindCurrentLedger: true) }
                    } label: {
                        HStack {
                            Image(systemName: "envelope.badge.person.crop.fill")
                            Text(
                                store.currentUser?.isGoogleLinked == true
                                ? "切換或重新連結 Google 帳號"
                                : (store.currentUser?.isGuestAccount == true ? "升級綁定 Gmail（保留目前訪客資料）" : "使用 Google 帳號登入並綁定此帳本")
                            )
                                .fontWeight(.bold)
                        }
                    }
                    .disabled(store.isSigningInWithGoogle)

                    if (store.currentUser?.id ?? 0) == 1 {
                        Toggle(
                            "多使用者隱私鎖（未登入禁止回退存取）",
                            isOn: Binding(
                                get: { store.authConfig?.strict_multi_user_auth ?? true },
                                set: { enabled in
                                    Task { await store.updateStrictSecurityMode(enabled) }
                                }
                            )
                        )

                        DisclosureGroup("管理員進階設定（Google OAuth 憑證）") {
                            if store.authConfig?.allow_password_login == true {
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
                                    performLogin()
                                }
                                .disabled(isLoggingIn || usernameInput.isEmpty || passwordInput.isEmpty)

                                Divider()
                            }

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
                        }
                    }

                    Button(role: .destructive) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            store.signOutToAuthGate()
                        }
                    } label: {
                        Label("登出目前帳號 / 切換其他使用者", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } header: {
                    Text("Google 帳號登入與多租戶安全")
                } footer: {
                    Text("若您的 Google Cloud OAuth 尚未加入雲端網址，請點上方「複製回調網址」加入 Google Cloud Console 的「已授權的重新導向 URI」。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Gemini API Key (自備 BYOK)")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            if store.settingsStatus.has_gemini_api_key {
                                Text("🔒 已加密 (\(store.settingsStatus.gemini_api_key ?? "****"))")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.green)
                            }
                        }
                        SecureField("輸入新 Gemini API Key（留空維持既有金鑰）", text: $geminiKeyInput)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Gmail IMAP 信箱與 16 碼應用程式密碼")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            if store.settingsStatus.is_imap_configured {
                                Text("🔒 已加密保存")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.green)
                            }
                        }
                        TextField("Gmail 收信信箱 (IMAP)", text: $imapEmailInput)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                        SecureField("Gmail 16 碼應用程式密碼（留空維持不變）", text: $imapPasswordInput)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("信用卡帳單預設解密密碼")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            if store.settingsStatus.has_pdf_password {
                                Text("🔒 已加密保存")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.green)
                            }
                        }
                        SecureField("帳單預設密碼 1：身分證字號（留空維持不變）", text: $idCardPasswordInput)
                        SecureField("帳單預設密碼 2：特定銀行密碼（選填）", text: $dbsPdfPasswordInput)
                    }

                    if !store.isExpenseOnlyMode {
                        TextField("基準月薪 (NT$)", text: $monthlySalaryInput)
                            .keyboardType(.numberPad)
                        Toggle("每月發薪日自動入帳薪資", isOn: $autoSalaryIncome)
                    }

                    Button(isSavingSettings ? "加密同步設定中..." : "儲存雲端排程與金鑰設定") {
                        saveCloudSettings()
                    }
                    .fontWeight(.bold)
                    .disabled(isSavingSettings)
                } header: {
                    Text("個人金鑰 (BYOK) 與自動化排程")
                } footer: {
                    Text("系統採 BYOK 模式：您的 Gemini API Key、Gmail 16 碼應用程式密碼與帳單解密密碼均以獨立帳戶隔離並加密儲存於雲端，絕不與他人共用。")
                }

                Section {
                    Toggle("啟用發票載具 MCP 自動同步", isOn: $invoiceMcpEnabled)

                    TextField("MCP 伺服器網址", text: $invoiceMcpUrlInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("個人發票載具唯讀金鑰")
                                .font(.caption.weight(.semibold))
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

                    if !store.accounts.isEmpty {
                        Picker("現金／漏記補記帳戶", selection: $invoiceCashAccountId) {
                            ForEach(store.accounts) { acc in
                                Text(acc.name).tag(acc.id)
                            }
                        }
                    }

                    if let lastSynced = store.settingsStatus.invoice_last_synced_at, !lastSynced.isEmpty {
                        HStack {
                            Text("上次載具同步時間")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(lastSynced)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        Button(isTestingInvoiceMcp ? "測試中..." : "測試載具 MCP 連線") {
                            testInvoiceMcpNow()
                        }
                        .disabled(isTestingInvoiceMcp)

                        Spacer()

                        Button(store.isSyncingInvoices ? "同步比對中..." : "立即同步發票明細") {
                            Task {
                                if !invoiceMcpTokenInput.trimmingCharacters(in: .whitespaces).isEmpty {
                                    await saveCloudSettingsAsync()
                                }
                                _ = await store.syncInvoicesFromMcp(days: 30)
                            }
                        }
                        .fontWeight(.bold)
                        .disabled(store.isSyncingInvoices || (!store.settingsStatus.has_invoice_mcp_token && invoiceMcpTokenInput.trimmingCharacters(in: .whitespaces).isEmpty))
                    }

                    if let feedback = invoiceMcpTestFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundColor(store.palette.secondaryAccent)
                    }
                } header: {
                    Text("個人發票載具 MCP (發票存摺)")
                } footer: {
                    Text("串接發票存摺 MCP（Streamable HTTP）後，會自動：\n1. 與刷卡／Apple Pay 推播自動比對去重，不重複扣款\n2. 補齊原本推播看不到的購買商品明細與分類\n3. 將未刷卡推播的現金／悠遊卡載具消費自動補記至指定帳戶（更改設定後請記得點擊上方「儲存雲端排程與金鑰設定」）")
                }

                Section("版本資訊") {
                    HStack {
                        Text(store.palette.settingsVersionLabel)
                        Spacer()
                        Text(AppConstants.appVersion)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .dismissKeyboardOnTapOutside()
            .navigationTitle("系統與雲端設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        UIApplication.hideKeyboard()
                        dismiss()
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
                serverURLInput = store.serverURL
                imapEmailInput = store.settingsStatus.imap_email ?? ""
                monthlySalaryInput = String(format: "%.0f", store.settingsStatus.monthly_salary)
                autoDebitBills = store.settingsStatus.auto_debit_bills
                autoSalaryIncome = store.settingsStatus.auto_salary_income
                invoiceMcpEnabled = store.settingsStatus.invoice_mcp_enabled
                if let url = store.settingsStatus.invoice_mcp_url, !url.trimmingCharacters(in: .whitespaces).isEmpty {
                    invoiceMcpUrlInput = url
                }
                let fallbackCashId = store.accounts.first(where: { $0.typeEnum == .cash || $0.name.contains("現金") || $0.name.contains("錢包") })?.id ?? (store.accounts.first?.id ?? 0)
                invoiceCashAccountId = store.settingsStatus.invoice_cash_account_id ?? fallbackCashId
            }
            .sheet(isPresented: $showPaymentMethodsSheet) {
                PaymentMethodsManageSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showOnboardingWizard) {
                OnboardingWizardView()
                    .environmentObject(store)
            }
        }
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
                invoiceMcpTestFeedback = res.message
            } catch {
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
