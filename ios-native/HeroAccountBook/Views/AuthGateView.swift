import SwiftUI

struct AuthGateView: View {
    @EnvironmentObject var store: AppStore

    @State private var showPasswordForm = false
    @State private var usernameInput = ""
    @State private var passwordInput = ""
    @State private var isSubmittingPassword = false
    @State private var localErrorText: String?

    private var isBusy: Bool {
        store.isSigningInWithGoogle || store.isSigningInAsGuest || isSubmittingPassword
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 20)

                    ThemeArtworkBadge(
                        style: store.themeStyle,
                        courageImageName: "CourageCash",
                        modernSystemImage: "wallet.pass.fill",
                        size: 76,
                        cornerRadius: DS.Radius.xl,
                        showBorder: true
                    )

                    VStack(spacing: 8) {
                        Text(store.palette.appTitle)
                            .font(.title.weight(.bold))
                        Text("請使用 Google 帳號 (Gmail) 登入或自動建立您的專屬獨立雲端帳本")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 12) {
                        // 1. Gmail (Google 帳號) 登入
                        Button {
                            localErrorText = nil
                            Task {
                                await store.signInWithGoogle(bindCurrentLedger: false)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "envelope.badge.person.crop.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(store.isSigningInWithGoogle ? "正在開啟 Google 授權..." : "使用 Google 帳號登入 (Gmail)")
                                        .font(.subheadline.weight(.semibold))
                                    Text("永久保存帳本並支援多裝置即時同步")
                                        .font(.caption2)
                                        .opacity(0.8)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(16)
                            .frame(maxWidth: .infinity)
                            .background(store.palette.accent)
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
                        }
                        .buttonStyle(TactileButtonStyle(haptic: true))
                        .disabled(isBusy)

                        // 2. [相容保留] Guest 訪客體驗登入 (僅於後端明確開啟 allow_guest_login 時顯示)
                        if store.authConfig?.allow_guest_login == true {
                            HStack {
                                Rectangle().fill(store.palette.hairline.opacity(0.5)).frame(height: 0.5)
                                Text("或")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Rectangle().fill(store.palette.hairline.opacity(0.5)).frame(height: 0.5)
                            }
                            .padding(.vertical, 4)

                            Button {
                                enterAsGuest()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.fill.questionmark")
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(store.palette.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(store.isSigningInAsGuest ? "正在建立專屬訪客帳本..." : "以 Guest 訪客身分開始")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(.primary)
                                        Text("獨立隔離雲端帳本，免登入立即用；日後可一鍵綁定 Gmail 轉正")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity)
                                .background(store.palette.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
                            }
                            .buttonStyle(TactileButtonStyle(haptic: true))
                            .disabled(isBusy)
                        }

                        // 3. [相容保留] 管理者 / 既有帳密備援入口 (僅於後端明確開啟 allow_password_login 時顯示)
                        if store.authConfig?.allow_password_login == true {
                            Button {
                                withAnimation { showPasswordForm.toggle() }
                            } label: {
                                Label(
                                    showPasswordForm ? "收起帳號密碼登入" : "管理員 / 既有帳號密碼登入",
                                    systemImage: "key.fill"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            }
                            .padding(.top, 8)
                        } else {
                            Label("多租戶安全隔離模式：每位使用者僅存取個人 Google 帳本", systemImage: "lock.shield.fill")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .padding(.top, 6)
                        }

                        if store.authConfig?.allow_password_login == true && showPasswordForm {
                            VStack(spacing: 12) {
                                TextField("帳號 (Username)", text: $usernameInput)
                                    .textFieldStyle(.roundedBorder)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()

                                SecureField("密碼 (Password)", text: $passwordInput)
                                    .textFieldStyle(.roundedBorder)

                                Button {
                                    loginWithPassword()
                                } label: {
                                    Text(isSubmittingPassword ? "驗證中..." : "登入帳本")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(store.palette.accent)
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                                }
                                .disabled(isBusy || usernameInput.isEmpty || passwordInput.isEmpty)
                            }
                            .padding(16)
                            .background(store.palette.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
                        }

                        if let err = localErrorText ?? store.bannerMessage {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.orange)
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .padding(24)
            }
            .dismissKeyboardOnTapOutside()
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
        }
    }

    private func enterAsGuest() {
        localErrorText = nil
        Task {
            do {
                try await store.loginAsGuest()
            } catch {
                localErrorText = error.localizedDescription
            }
        }
    }

    private func loginWithPassword() {
        localErrorText = nil
        isSubmittingPassword = true
        Task {
            do {
                try await store.login(username: usernameInput, password: passwordInput)
                store.requiresAuthentication = false
            } catch {
                localErrorText = error.localizedDescription
            }
            isSubmittingPassword = false
        }
    }
}
