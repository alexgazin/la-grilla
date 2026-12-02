import Foundation
import Security
import MusicDomain

/// 56 · How the app reaches Claude. Test builds can call the Claude API directly with the owner's
/// own key (kept in the Keychain, never in the project or the IPA); production goes through the
/// La Grilla server, which holds the key, checks an access code and a daily limit.
enum ClaudeRoute: String, CaseIterable, Identifiable, Sendable {
    case direct, server
    var id: String { rawValue }
    var title: String {
        switch self {
        case .direct: NSLocalizedString("My Claude key", comment: "AI connection")
        case .server: NSLocalizedString("La Grilla server", comment: "AI connection")
        }
    }
}

struct ClaudeSettings: Sendable, Equatable {
    var route: ClaudeRoute
    var model: ClaudeModelChoice
    var serverURL: String
    var accessCode: String

    static let routeKey = "ai.claude.route", modelKey = "ai.claude.model", serverKey = "ai.claude.server", codeKey = "ai.claude.code"

    static func load(_ defaults: UserDefaults = .standard) -> ClaudeSettings {
        ClaudeSettings(route: ClaudeRoute(rawValue: defaults.string(forKey: routeKey) ?? "") ?? .direct,
                       model: ClaudeModelChoice(rawValue: defaults.string(forKey: modelKey) ?? "") ?? .best,
                       serverURL: defaults.string(forKey: serverKey) ?? "",
                       accessCode: defaults.string(forKey: codeKey) ?? "")
    }
    /// 59 · Test access: `lagrilla://claude?code=…` (or the server's /join page) turns on the
    /// La Grilla server with that access code. The owner's Claude key stays on the server.
    @discardableResult
    static func acceptAccessLink(_ url: URL, defaults: UserDefaults = .standard) -> Bool {
        guard url.scheme?.lowercased() == "lagrilla", url.host?.lowercased() == "claude",
              let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value,
              isAccessCode(code) else { return false }
        var settings = load(defaults)
        settings.route = .server
        settings.accessCode = code
        settings.serverURL = ""
        settings.save(defaults)
        return true
    }

    static func isAccessCode(_ code: String) -> Bool {
        (4...64).contains(code.count) && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(route.rawValue, forKey: Self.routeKey)
        defaults.set(model.rawValue, forKey: Self.modelKey)
        defaults.set(serverURL.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.serverKey)
        defaults.set(accessCode.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.codeKey)
    }
}

/// The owner's Claude API key, stored only in this device's Keychain.
enum ClaudeKeychain {
    private static let service = "com.alexgazin.LaGrilla.claude", account = "api-key"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return key?.isEmpty == false ? key : nil
    }
    @discardableResult static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func delete() { SecItemDelete(query as CFDictionary) }
    static var hasKey: Bool { load() != nil }
}

enum ClaudeConnectionError: Error, LocalizedError, Equatable {
    case noKey, noServer, offline, unauthorized, limitReached, overloaded, server(String)
    var errorDescription: String? {
        switch self {
        case .noKey: NSLocalizedString("Add your Claude API key in Settings › Claude first.", comment: "AI connection")
        case .noServer: NSLocalizedString("Add the La Grilla server address and access code in Settings › Claude.", comment: "AI connection")
        case .offline: NSLocalizedString("No connection. The templates and the rules-based generator still work offline.", comment: "AI connection")
        case .unauthorized: NSLocalizedString("The key or access code was not accepted. Check it in Settings › Claude.", comment: "AI connection")
        case .limitReached: NSLocalizedString("Today's Claude limit is reached. Templates keep working.", comment: "AI connection")
        case .overloaded: NSLocalizedString("Claude is busy right now. Try again in a minute.", comment: "AI connection")
        case .server(let message): String(format: NSLocalizedString("Claude could not answer: %@", comment: "AI connection"), message)
        }
    }
}

enum ClaudeTransport {
    static let apiURL = URL(string: "https://api.anthropic.com/v1/messages")!

    /// True when a request can be sent with these settings.
    static func isConfigured(_ settings: ClaudeSettings) -> Bool {
        switch settings.route {
        case .direct: ClaudeKeychain.hasKey
        case .server: serverEndpoint(settings) != nil && !settings.accessCode.isEmpty
        }
    }

    /// The test server built into this build (Info.plist `GrillaClaudeServerURL`), used when the
    /// server field is empty.
    static var defaultServer: String {
        (Bundle.main.object(forInfoDictionaryKey: "GrillaClaudeServerURL") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func serverEndpoint(_ settings: ClaudeSettings) -> URL? {
        var text = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = defaultServer }
        guard !text.isEmpty else { return nil }
        if !text.hasPrefix("https://") { text = "https://" + text.replacingOccurrences(of: "http://", with: "") }
        if text.hasSuffix("/") { text.removeLast() }
        if !text.hasSuffix("/v1/messages") { text += "/v1/messages" }
        return URL(string: text)
    }

    /// Sends one Messages request body and returns the response body.
    static func send(_ body: Data, settings: ClaudeSettings) async throws -> Data {
        var request: URLRequest
        switch settings.route {
        case .direct:
            guard let key = ClaudeKeychain.load() else { throw ClaudeConnectionError.noKey }
            request = URLRequest(url: apiURL)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue(ClaudeComposerRequest.apiVersion, forHTTPHeaderField: "anthropic-version")
            request.setValue(ClaudeComposerRequest.fallbackBeta, forHTTPHeaderField: "anthropic-beta")
        case .server:
            guard let url = serverEndpoint(settings), !settings.accessCode.isEmpty else { throw ClaudeConnectionError.noServer }
            request = URLRequest(url: url)
            request.setValue(settings.accessCode, forHTTPHeaderField: "x-lagrilla-code")
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 150
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = body
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut, .dataNotAllowed: throw ClaudeConnectionError.offline
            default: throw ClaudeConnectionError.server(error.localizedDescription)
            }
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            switch status {
            case 401, 403: throw ClaudeConnectionError.unauthorized
            case 429: throw settings.route == .server ? ClaudeConnectionError.limitReached : ClaudeConnectionError.overloaded
            case 503, 529: throw ClaudeConnectionError.overloaded
            default: throw ClaudeConnectionError.server(ClaudeComposerResponse.errorMessage(data) ?? "HTTP \(status)")
            }
        }
        return data
    }
}
