import AuthenticationServices
import Foundation
import UIKit

enum GoogleAuthError: LocalizedError {
    case invalidStartURL
    case cancelled
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .invalidStartURL:
            return "無法建立 Google 登入網址，請檢查雲端伺服器位址設定"
        case .cancelled:
            return "已取消 Google 登入授權"
        case .serverError(let msg):
            return msg
        }
    }
}

struct GoogleOAuthResult {
    let token: String
    let isNewUser: Bool
}

@MainActor
final class GoogleWebAuthCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleWebAuthCoordinator()

    private var activeSession: ASWebAuthenticationSession?

    func authenticate(baseURL: String, bindToken: String? = nil, bindCurrent: Bool = false) async throws -> GoogleOAuthResult {
        var components = URLComponents(string: "\(baseURL)/api/auth/google/login/start")
        var queryItems: [URLQueryItem] = []
        if let tok = bindToken, !tok.isEmpty {
            queryItems.append(URLQueryItem(name: "bind_token", value: tok))
        } else if bindCurrent {
            queryItems.append(URLQueryItem(name: "bind_current", value: "true"))
        }
        if !queryItems.isEmpty {
            components?.queryItems = queryItems
        }

        guard let startURL = components?.url else {
            throw GoogleAuthError.invalidStartURL
        }

        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: startURL,
                callbackURLScheme: AppConstants.oauthCallbackScheme
            ) { [weak self] callbackURL, error in
                self?.activeSession = nil

                if let authErr = error as? ASWebAuthenticationSessionError,
                   authErr.code == .canceledLogin {
                    continuation.resume(throwing: GoogleAuthError.cancelled)
                    return
                }
                if let error = error {
                    continuation.resume(throwing: GoogleAuthError.serverError(error.localizedDescription))
                    return
                }
                guard let callbackURL = callbackURL,
                      let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
                    continuation.resume(throwing: GoogleAuthError.serverError("未收到有效的登入回調參數"))
                    return
                }

                let items = comps.queryItems ?? []
                if let errMsg = items.first(where: { $0.name == "error" })?.value, !errMsg.isEmpty {
                    continuation.resume(throwing: GoogleAuthError.serverError(errMsg))
                    return
                }
                guard let jwt = items.first(where: { $0.name == "token" })?.value, !jwt.isEmpty else {
                    continuation.resume(throwing: GoogleAuthError.serverError("登入回調缺少存取權杖"))
                    return
                }
                let isNew = items.first(where: { $0.name == "is_new_user" })?.value == "true"
                continuation.resume(returning: GoogleOAuthResult(token: jwt, isNewUser: isNew))
            }

            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            session.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let keyWin = scene.windows.first(where: { $0.isKeyWindow }) {
                return keyWin
            }
            if let firstWin = scene.windows.first {
                return firstWin
            }
        }
        return ASPresentationAnchor()
    }
}
