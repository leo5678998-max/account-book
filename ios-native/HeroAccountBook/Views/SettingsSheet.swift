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
    @State private var monthlySalaryInput = ""
    @State private var autoDebitBills = false
    @State private var autoSalaryIncome = false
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
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apple Pay 自動記帳捷徑網址")
                                .font(.subheadline.weight(.medium))
                            Text("\(APIClient.shared.baseURLString)/")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("複製網址") {
                            UIPasteboard.general.string = "\(APIClient.shared.baseURLString)/"
                            store.showBanner("已複製永久雲端 Webhook 網址")
                        }
                        .buttonStyle(.bordered)
                        .font(.caption.weight(.bold))
                    }
                } header: {
                    Text("iOS 捷徑自動化 Webhook")
                }

                Section("帳本使用者登入 / 切換") {
                    if let user = store.currentUser {
                        HStack {
                            Label("目前帳本：\(user.effectiveName) (@\(user.username))", systemImage: "person.crop.circle.badge.checkmark")
                                .font(.subheadline)
                            Spacer()
                        }
                    }

                    TextField("帳號 (Username)", text: $usernameInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密碼 (Password)", text: $passwordInput)

                    if let err = authErrorText {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    Button(isLoggingIn ? "登入驗證中..." : "登入切換帳本") {
                        performLogin()
                    }
                    .disabled(isLoggingIn || usernameInput.isEmpty || passwordInput.isEmpty)
                }

                Section("雲端自動化與 AI 金鑰配置") {
                    SecureField("Gemini API Key（留空則維持既有金鑰）", text: $geminiKeyInput)
                    TextField("Gmail 收信信箱 (IMAP)", text: $imapEmailInput)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                    SecureField("Gmail 16 碼應用程式密碼（留空維持不變）", text: $imapPasswordInput)
                    SecureField("帳單預設密碼 1：身分證字號（留空維持不變）", text: $idCardPasswordInput)
                    SecureField("帳單預設密碼 2：特定銀行密碼（選填）", text: $dbsPdfPasswordInput)
                    if !store.isExpenseOnlyMode {
                        TextField("基準月薪 (NT$)", text: $monthlySalaryInput)
                            .keyboardType(.numberPad)
                        Toggle("每月發薪日自動入帳薪資", isOn: $autoSalaryIncome)
                    }

                    Button(isSavingSettings ? "同步設定中..." : "儲存雲端排程與金鑰設定") {
                        saveCloudSettings()
                    }
                    .fontWeight(.bold)
                    .disabled(isSavingSettings)
                }

                Section("版本資訊") {
                    HStack {
                        Text("英雄記帳 iOS 原生版")
                        Spacer()
                        Text(AppConstants.appVersion)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("系統與雲端設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                serverURLInput = store.serverURL
                imapEmailInput = store.settingsStatus.imap_email ?? ""
                monthlySalaryInput = String(format: "%.0f", store.settingsStatus.monthly_salary)
                autoDebitBills = store.settingsStatus.auto_debit_bills
                autoSalaryIncome = store.settingsStatus.auto_salary_income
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

    private func saveCloudSettings() {
        isSavingSettings = true
        var req = SettingsUpdateRequest()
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

        Task {
            _ = await store.updateSettings(req)
            isSavingSettings = false
        }
    }
}
