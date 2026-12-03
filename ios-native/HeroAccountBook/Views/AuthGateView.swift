import SwiftUI

struct AuthGateView: View {
    @EnvironmentObject var store: AppStore

    @State private var showPasswordForm = false
    @State private var usernameInput = ""
    @State private var passwordInput = ""
    @State private var isSubmittingPassword = false
    @State private var localErrorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 24)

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
                        Text("多使用者獨立雲端帳本 · AI 單據辨識 · 智慧對帳")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 14) {
                        Button {
                            localErrorText = nil
                            Task {
                                await store.signInWithGoogle(bindCurrentLedger: false)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "envelope.badge.person.crop.fill")
                                    .font(.system(size: 18, weight: .bold))
                                Text(store.isSigningInWithGoogle ? "正在開啟 Google 授權..." : "使用 Google 帳號登入 (Gmail)")
                                    .font(.headline.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Color.white)
                            .foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .disabled(store.isSigningInWithGoogle)

                        Button {
                            withAnimation { showPasswordForm.toggle() }
                        } label: {
                            Label(
                                showPasswordForm ? "收起帳號密碼登入" : "改用傳統帳號密碼登入",
                                systemImage: "key.fill"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(store.palette.accent)
                        }
                        .padding(.top, 4)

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
                                .disabled(isSubmittingPassword || usernameInput.isEmpty || passwordInput.isEmpty)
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
