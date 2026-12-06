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

                    Image("CourageCash")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .stroke(store.palette.accent, lineWidth: 2)
                        )
                        .shadow(color: store.palette.accent.opacity(0.4), radius: 14, x: 0, y: 6)

                    VStack(spacing: 8) {
                        Text("英雄記帳")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("請選擇登入方式：使用 Gmail 同步雲端，或以 Guest 訪客體驗")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 14) {
                        // 1. Gmail (Google 帳號) 登入
                        Button {
                            localErrorText = nil
                            Task {
                                await store.signInWithGoogle(bindCurrentLedger: false)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "envelope.badge.person.crop.fill")
                                    .font(.system(size: 20, weight: .bold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(store.isSigningInWithGoogle ? "正在開啟 Google 授權..." : "使用 Google 帳號登入 (Gmail)")
                                        .font(.headline.weight(.bold))
                                    Text("永久保存帳本並支援多裝置即時同步")
                                        .font(.caption2)
                                        .foregroundColor(.black.opacity(0.65))
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 15)
                            .frame(maxWidth: .infinity)
                            .background(Color.white)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .disabled(isBusy)

                        HStack {
                            Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1)
                            Text("或")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1)
                        }
                        .padding(.vertical, 2)

                        // 2. Guest 訪客體驗登入 (雲端獨立隔離臨時帳號，可一鍵綁定 Gmail 轉正)
                        if store.authConfig?.allow_guest_login ?? true {
                            Button {
                                enterAsGuest()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.fill.questionmark")
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundColor(store.palette.secondaryAccent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(store.isSigningInAsGuest ? "正在建立專屬訪客帳本..." : "以 Guest 訪客身分開始")
                                            .font(.headline.weight(.bold))
                                            .foregroundColor(.white)
                                        Text("獨立隔離雲端帳本，免登入立即用；日後可一鍵綁定 Gmail 轉正")
                                            .font(.caption2)
                                            .foregroundColor(.white.opacity(0.72))
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.secondary)
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 15)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(store.palette.cardBackground)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(store.palette.accent.opacity(0.65), lineWidth: 1.5)
                                        )
                                )
                            }
                            .disabled(isBusy)
                        }

                        // 3. 管理者 / 既有帳密備援入口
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

                        if showPasswordForm {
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
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .disabled(isBusy || usernameInput.isEmpty || passwordInput.isEmpty)
                            }
                            .padding(16)
                            .background(store.palette.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
