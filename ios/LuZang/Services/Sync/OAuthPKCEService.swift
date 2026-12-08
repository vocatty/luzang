import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

enum OAuthDriveProvider {
    case googleDrive
    case dropbox
    case onedrive

    var displayName: String {
        switch self {
        case .googleDrive: return "Google Drive"
        case .dropbox: return "Dropbox"
        case .onedrive: return "Microsoft OneDrive"
        }
    }

    var authEndpoint: String {
        switch self {
        case .googleDrive: return "https://accounts.google.com/o/oauth2/v2/auth"
        case .dropbox: return "https://www.dropbox.com/oauth2/authorize"
        case .onedrive: return "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"
        }
    }

    var tokenEndpoint: String {
        switch self {
        case .googleDrive: return "https://oauth2.googleapis.com/token"
        case .dropbox: return "https://api.dropboxapi.com/oauth2/token"
        case .onedrive: return "https://login.microsoftonline.com/common/oauth2/v2.0/token"
        }
    }

    var scope: String {
        switch self {
        case .googleDrive: return "https://www.googleapis.com/auth/drive.file"
        case .dropbox: return "files.content.read files.content.write"
        case .onedrive: return "Files.ReadWrite offline_access"
        }
    }

    var accessTokenKey: String {
        switch self {
        case .googleDrive: return "storage_google_access_token"
        case .dropbox: return "storage_dropbox_token"
        case .onedrive: return "storage_onedrive_token"
        }
    }

    var refreshTokenKey: String {
        switch self {
        case .googleDrive: return "storage_google_refresh_token"
        case .dropbox: return "storage_dropbox_refresh_token"
        case .onedrive: return "storage_onedrive_refresh_token"
        }
    }

    var expiresAtKey: String {
        switch self {
        case .googleDrive: return "storage_google_expires_at"
        case .dropbox: return "storage_dropbox_expires_at"
        case .onedrive: return "storage_onedrive_expires_at"
        }
    }

    func redirectURI(scheme: String) -> String {
        let clean = scheme.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = clean.isEmpty ? "luzang" : clean
        switch self {
        case .googleDrive: return "\(s):/oauth2redirect"
        case .dropbox, .onedrive: return "\(s)://oauth2redirect"
        }
    }
}

enum OAuthPKCEError: LocalizedError {
    case missingClientId(String)
    case invalidURL
    case userCancelled
    case missingCode
    case tokenExchangeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingClientId(let name): return "請先填入 \(name) 的 Client ID / App Key 再進行一鍵登入。"
        case .invalidURL: return "OAuth 授權網址格式無效。"
        case .userCancelled: return "已取消登入授權。"
        case .missingCode: return "未取得授權碼，請重試。"
        case .tokenExchangeFailed(let msg): return "換取存取權杖失敗：\(msg)"
        }
    }
}

/// 通用 OAuth 2.0 + PKCE 一鍵登入服務（支援 Google Drive、Dropbox、OneDrive）
@MainActor
final class OAuthPKCEService: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = OAuthPKCEService()
    private var activeSession: ASWebAuthenticationSession?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
    }

    func signIn(provider: OAuthDriveProvider, clientId: String, redirectScheme: String) async throws -> String {
        let trimmedClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientId.isEmpty else {
            throw OAuthPKCEError.missingClientId(provider.displayName)
        }

        let scheme = redirectScheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "luzang" : redirectScheme
        let redirectUri = provider.redirectURI(scheme: scheme)
        let verifier = generateCodeVerifier()
        let challenge = generateCodeChallenge(from: verifier)

        var comps = URLComponents(string: provider.authEndpoint)
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: trimmedClientId),
            URLQueryItem(name: "redirect_uri", value: redirectUri),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: provider.scope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        if provider == .googleDrive {
            queryItems.append(URLQueryItem(name: "access_type", value: "offline"))
            queryItems.append(URLQueryItem(name: "prompt", value: "consent"))
        } else if provider == .dropbox {
            queryItems.append(URLQueryItem(name: "token_access_type", value: "offline"))
        }
        comps?.queryItems = queryItems

        guard let authURL = comps?.url else {
            throw OAuthPKCEError.invalidURL
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: scheme) { url, error in
                if let error {
                    let nsErr = error as NSError
                    if nsErr.domain == ASWebAuthenticationSessionErrorDomain,
                       nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        cont.resume(throwing: OAuthPKCEError.userCancelled)
                    } else {
                        cont.resume(throwing: error)
                    }
                    return
                }
                guard let url else {
                    cont.resume(throwing: OAuthPKCEError.missingCode)
                    return
                }
                cont.resume(returning: url)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            session.start()
        }
        self.activeSession = nil

        guard let cbComps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
              let code = cbComps.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw OAuthPKCEError.missingCode
        }

        return try await exchangeCodeForToken(
            provider: provider,
            clientId: trimmedClientId,
            code: code,
            redirectUri: redirectUri,
            verifier: verifier
        )
    }

    nonisolated static func refreshTokenIfNeeded(provider: OAuthDriveProvider, clientId: String) async -> String? {
        let currentToken = KeychainHelper.load(key: provider.accessTokenKey)
        let expiresStr = KeychainHelper.load(key: provider.expiresAtKey)
        let refreshToken = KeychainHelper.load(key: provider.refreshTokenKey)
        let trimmedClientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)

        if let expiresAt = Double(expiresStr), Date().timeIntervalSince1970 < (expiresAt - 60), !currentToken.isEmpty {
            return currentToken
        }
        guard !refreshToken.isEmpty, !trimmedClientId.isEmpty,
              let url = URL(string: provider.tokenEndpoint) else {
            return currentToken.isEmpty ? nil : currentToken
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var params = [
            "client_id": trimmedClientId,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken
        ]
        if provider == .onedrive {
            params["scope"] = provider.scope
        }
        req.httpBody = formEncoded(params)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newAccess = json["access_token"] as? String, !newAccess.isEmpty else {
            return currentToken.isEmpty ? nil : currentToken
        }

        KeychainHelper.save(newAccess, key: provider.accessTokenKey)
        if let newRefresh = json["refresh_token"] as? String, !newRefresh.isEmpty {
            KeychainHelper.save(newRefresh, key: provider.refreshTokenKey)
        }
        if let expiresIn = json["expires_in"] as? Double {
            KeychainHelper.save(String(Date().timeIntervalSince1970 + expiresIn), key: provider.expiresAtKey)
        }
        return newAccess
    }

    private func exchangeCodeForToken(
        provider: OAuthDriveProvider,
        clientId: String,
        code: String,
        redirectUri: String,
        verifier: String
    ) async throws -> String {
        guard let url = URL(string: provider.tokenEndpoint) else {
            throw OAuthPKCEError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var params = [
            "client_id": clientId,
            "code": code,
            "redirect_uri": redirectUri,
            "grant_type": "authorization_code",
            "code_verifier": verifier
        ]
        if provider == .onedrive {
            params["scope"] = provider.scope
        }
        req.httpBody = Self.formEncoded(params)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let status = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String, !accessToken.isEmpty else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP Error"
            throw OAuthPKCEError.tokenExchangeFailed(String(msg.prefix(160)))
        }

        KeychainHelper.save(accessToken, key: provider.accessTokenKey)
        if let refreshToken = json["refresh_token"] as? String, !refreshToken.isEmpty {
            KeychainHelper.save(refreshToken, key: provider.refreshTokenKey)
        }
        if let expiresIn = json["expires_in"] as? Double {
            KeychainHelper.save(String(Date().timeIntervalSince1970 + expiresIn), key: provider.expiresAtKey)
        }
        return accessToken
    }

    private func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func generateCodeChallenge(from verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    nonisolated private static func formEncoded(_ params: [String: String]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let body = params.map { key, val in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = val.addingPercentEncoding(withAllowedCharacters: allowed) ?? val
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return body.data(using: .utf8)
    }
}
