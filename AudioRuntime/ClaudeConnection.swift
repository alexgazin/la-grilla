import Foundation
import Security
import MusicDomain

/// 56 · How the app reaches Claude. Test builds can call the Claude API directly with the owner's
/// own key (kept in the Keychain, never in the project or the IPA); production goes through the
/// La Grilla server, which holds the key, checks an access code and a daily limit.
/// 59 · A test IPA can carry a tester access code for that server (`GrillaClaudeAccessCode`), so
/// Claude works straight from the IPA with no key and no link; see `ClaudeSettings.resolved`.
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

    /// What the musician chose (Settings › Claude shows this). Requests use `effective`.
    static func load(_ defaults: UserDefaults = .standard) -> ClaudeSettings {
        ClaudeSettings(route: ClaudeRoute(rawValue: defaults.string(forKey: routeKey) ?? "") ?? defaultRoute(builtInCode: ClaudeTransport.builtInCode),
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

    /// 59 · With nothing chosen yet, a build with a tester code starts on the La Grilla server.
    static func defaultRoute(builtInCode: String) -> ClaudeRoute { builtInCode.isEmpty ? .direct : .server }

    /// 59 · The connection a request really uses:
    /// 1. the musician's own key ("My Claude key" with a key in the Keychain) or their own access
    ///    code (typed, or from a tester link) wins;
    /// 2. otherwise the tester code built into this build, sent only to the built-in server;
    /// 3. otherwise what was chosen, which is not configured.
    func resolved(hasKey: @autoclosure () -> Bool, builtInCode: String, builtInServer: String) -> ClaudeSettings {
        if route == .direct, hasKey() { return self }
        var settings = self
        let ownCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ownCode.isEmpty, route == .server || ClaudeTransport.endpoint(serverURL, builtIn: builtInServer) != nil {
            settings.route = .server
            return settings
        }
        guard !builtInCode.isEmpty, !builtInServer.isEmpty else { return self }
        settings.route = .server
        settings.serverURL = ""
        settings.accessCode = builtInCode
        return settings
    }

    /// The settings a request uses: `resolved` with this device's Keychain and this build's code.
    var effective: ClaudeSettings {
        resolved(hasKey: ClaudeKeychain.hasKey, builtInCode: ClaudeTransport.builtInCode, builtInServer: ClaudeTransport.defaultServer)
    }

    /// 59 · An access code (built in or from a link) on the built-in server: Settings say
    /// "Claude connected · built-in access" (or "· access code"). Ask it of the effective settings.
    func usesTestAccess(builtInServer: String) -> Bool {
        route == .server && !accessCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !builtInServer.isEmpty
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

    /// True when a request can be sent with these settings (resolved: own key, own code or the
    /// built-in tester code).
    static func isConfigured(_ chosen: ClaudeSettings) -> Bool {
        let settings = chosen.effective
        return switch settings.route {
        case .direct: ClaudeKeychain.hasKey
        case .server: serverEndpoint(settings) != nil && !settings.accessCode.isEmpty
        }
    }

    /// The test server built into this build (Info.plist `GrillaClaudeServerURL`), used when the
    /// server field is empty.
    static var defaultServer: String {
        (Bundle.main.object(forInfoDictionaryKey: "GrillaClaudeServerURL") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// 59 · The tester access code built into a test IPA (Info.plist `GrillaClaudeAccessCode`). The
    /// server can revoke it and caps it per day; the owner's Claude key never leaves the server.
    /// UI tests ignore it unless launched with `--builtin-claude`, so they still see "not connected".
    static var builtInCode: String {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--uitesting"), !arguments.contains("--builtin-claude") { return "" }
        let code = (Bundle.main.object(forInfoDictionaryKey: "GrillaClaudeAccessCode") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return ClaudeSettings.isAccessCode(code) ? code : ""
    }

    static func serverEndpoint(_ settings: ClaudeSettings) -> URL? {
        endpoint(settings.serverURL, builtIn: defaultServer)
    }

    /// The Messages endpoint for a server address, or the built-in server when it is empty.
    static func endpoint(_ serverURL: String, builtIn: String) -> URL? {
        var text = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = builtIn.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !text.isEmpty else { return nil }
        if !text.hasPrefix("https://") { text = "https://" + text.replacingOccurrences(of: "http://", with: "") }
        if text.hasSuffix("/") { text.removeLast() }
        if !text.hasSuffix("/v1/messages") { text += "/v1/messages" }
        return URL(string: text)
    }

    /// 84 · The musician may look at another app, or the phone may lock, while Claude writes: the request has the time iOS gives to an app
    /// that was left, and when iOS cut its connection meanwhile it is asked once more as soon as the app is back.
    @MainActor private static func exchange(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        let time = BackgroundTime("Claude"), leaves = BackgroundTime.leaves
        defer { time.end() }
        do { return try await answer(request) }
        catch let error as URLError where [.networkConnectionLost, .notConnectedToInternet, .timedOut].contains(error.code) && BackgroundTime.leaves != leaves {
            time.end()
            try await BackgroundTime.untilBack()
            return try await answer(request)
        }
    }
    private static func answer(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Sends one Messages request body and returns the response body.
    static func send(_ body: Data, settings chosen: ClaudeSettings) async throws -> Data {
        let settings = chosen.effective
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
        let data: Data, status: Int
        do { (data, status) = try await exchange(request) } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut, .dataNotAllowed: throw ClaudeConnectionError.offline
            default: throw ClaudeConnectionError.server(error.localizedDescription)
            }
        }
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
