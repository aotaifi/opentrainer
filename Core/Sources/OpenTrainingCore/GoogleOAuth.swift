import CryptoKit
import Foundation

/// Google sign-in for an installed iOS app: authorization code with PKCE, no client secret.
public struct GoogleOAuth: Sendable {
    /// Access only to files this app created or was given. It cannot see the rest of the Drive.
    public static let scope = "https://www.googleapis.com/auth/drive.file"

    public struct Tokens: Codable, Sendable, Equatable {
        public var accessToken: String
        public var refreshToken: String
        public var expires: Date
    }

    public struct Attempt: Sendable {
        public let url: URL
        let state: String
        let verifier: String
    }

    let clientID: String
    let transport: Transport

    public init?(clientID: String, transport: @escaping Transport = SheetsClient.urlSession) {
        guard clientID.hasSuffix(".apps.googleusercontent.com") else { return nil }
        self.clientID = clientID
        self.transport = transport
    }

    /// The reversed client ID, which Google registers for every iOS client.
    public var callbackScheme: String { clientID.split(separator: ".").reversed().joined(separator: ".") }
    var redirect: String { callbackScheme + ":/oauth2redirect" }

    static func random() -> String { base64url(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })) }
    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func challenge(_ verifier: String) -> String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    public func begin() -> Attempt {
        let state = Self.random(), verifier = Self.random()
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirect), .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scope), .init(name: "state", value: state),
            .init(name: "code_challenge", value: Self.challenge(verifier)), .init(name: "code_challenge_method", value: "S256"),
        ]
        return Attempt(url: c.url!, state: state, verifier: verifier)
    }

    public func finish(_ attempt: Attempt, callback: URL, now: Date = Date()) async throws -> Tokens {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == attempt.state, let code = value("code") else { throw SheetsError.signInNeeded }
        return try await request(["client_id": clientID, "code": code, "code_verifier": attempt.verifier,
                                  "grant_type": "authorization_code", "redirect_uri": redirect], keeping: nil, now: now)
    }

    public func refresh(_ tokens: Tokens, now: Date = Date()) async throws -> Tokens {
        try await request(["client_id": clientID, "grant_type": "refresh_token", "refresh_token": tokens.refreshToken], keeping: tokens.refreshToken, now: now)
    }

    private func request(_ form: [String: String], keeping old: String?, now: Date) async throws -> Tokens {
        struct Reply: Decodable { var access_token: String; var refresh_token: String?; var expires_in: Double }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)" }.joined(separator: "&").utf8)
        let data: Data, response: HTTPURLResponse
        do { (data, response) = try await transport(request) } catch is URLError { throw SheetsError.offline }
        // 400/401 means the grant is gone (revoked or expired); anything else is temporary.
        guard response.statusCode == 200 else { throw (400...401).contains(response.statusCode) ? SheetsError.signInNeeded : SheetsError.server(response.statusCode) }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), let refresh = reply.refresh_token ?? old else { throw SheetsError.unreadable("token") }
        return Tokens(accessToken: reply.access_token, refreshToken: refresh, expires: now + reply.expires_in)
    }
}

/// Keeps the tokens and renews the short-lived one when needed.
public actor TokenKeeper {
    private let oauth: GoogleOAuth
    private let load: @Sendable () -> GoogleOAuth.Tokens?
    private let save: @Sendable (GoogleOAuth.Tokens) -> Void

    public init(oauth: GoogleOAuth, load: @escaping @Sendable () -> GoogleOAuth.Tokens?, save: @escaping @Sendable (GoogleOAuth.Tokens) -> Void) {
        self.oauth = oauth; self.load = load; self.save = save
    }

    public func token(refresh: Bool) async throws -> String {
        guard let tokens = load() else { throw SheetsError.signInNeeded }
        if !refresh, tokens.expires > Date() + 60 { return tokens.accessToken }
        let new = try await oauth.refresh(tokens)
        save(new)
        return new.accessToken
    }
}
