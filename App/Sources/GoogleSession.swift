import AuthenticationServices
import OpenTrainingCore
import Security

/// Signs in through the system's web login and keeps the tokens in the keychain.
@Observable
final class GoogleSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    let clientID: String
    private(set) var isSignedIn: Bool
    let keeper: TokenKeeper?
    private let oauth: GoogleOAuth?
    @ObservationIgnored private var session: ASWebAuthenticationSession?

    override init() {
        clientID = Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String ?? ""
        oauth = GoogleOAuth(clientID: clientID)
        if oauth != nil {
            // Sign-ins and sheets belong to one Google project. With another one, both start fresh.
            let known = Keychain.read("client").map { String(decoding: $0, as: UTF8.self) } ?? clientID
            if known != clientID {
                Keychain.tokens = nil
                Keychain.write("sheet", nil)
            }
            Keychain.write("client", Data(clientID.utf8))
        }
        isSignedIn = Keychain.read("tokens") != nil
        keeper = oauth.map { TokenKeeper(oauth: $0, load: { Keychain.tokens }, save: { Keychain.tokens = $0 }) }
    }

    var isConfigured: Bool { oauth != nil }

    /// Survives deleting the app, so a reinstall reconnects to the same sheet.
    var lastSheetID: String? {
        get { Keychain.read("sheet").map { String(decoding: $0, as: UTF8.self) } }
        set { Keychain.write("sheet", newValue.map { Data($0.utf8) }) }
    }

    func signIn() async throws {
        guard let oauth else { return }
        let attempt = oauth.begin()
        let callback: URL = try await withCheckedThrowingContinuation { done in
            let session = ASWebAuthenticationSession(url: attempt.url, callback: .customScheme(oauth.callbackScheme)) { @Sendable url, error in
                if let url { done.resume(returning: url) } else { done.resume(throwing: error ?? CancellationError()) }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { done.resume(throwing: SheetsError.signInNeeded) }
        }
        session = nil
        Keychain.tokens = try await oauth.finish(attempt, callback: callback)
        isSignedIn = true
    }

    func signOut() {
        Keychain.tokens = nil
        isSignedIn = false
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor(windowScene: scenes[0])
    }
}

nonisolated enum Keychain {
    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Bundle.main.bundleIdentifier ?? "OpenTraining", kSecAttrAccount: key]
    }

    static func read(_ key: String) -> Data? {
        var out: CFTypeRef?
        let q = query(key).merging([kSecReturnData: true]) { a, _ in a }
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func write(_ key: String, _ data: Data?) {
        SecItemDelete(query(key) as CFDictionary)
        guard let data else { return }
        SecItemAdd(query(key).merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { a, _ in a } as CFDictionary, nil)
    }

    static var tokens: GoogleOAuth.Tokens? {
        get { read("tokens").flatMap { try? JSONDecoder().decode(GoogleOAuth.Tokens.self, from: $0) } }
        set { write("tokens", newValue.flatMap { try? JSONEncoder().encode($0) }) }
    }
}
