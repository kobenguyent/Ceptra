import CryptoKit
import Foundation
import Network
import Security

// MARK: - OAuth 2.0 / OIDC Errors

public enum APIOAuth2Error: LocalizedError, Equatable, Sendable {
    case missingConfiguration(String)
    case invalidURL(String)
    case discoveryFailed(String)
    case loopbackBindFailed(String)
    case cancelled
    case timedOut
    case stateMismatch
    case providerError(code: String, description: String?)
    case tokenExchangeFailed(statusCode: Int, message: String)
    case invalidTokenResponse(String)

    public var errorDescription: String? {
        switch self {
        case .missingConfiguration(let msg):
            return msg
        case .invalidURL(let url):
            return "Invalid OAuth 2.0 URL: \"\(url)\"."
        case .discoveryFailed(let msg):
            return "OIDC discovery failed: \(msg)"
        case .loopbackBindFailed(let msg):
            return msg
        case .cancelled:
            return "OAuth 2.0 login was cancelled."
        case .timedOut:
            return "Timed out waiting for browser authentication callback."
        case .stateMismatch:
            return "OAuth 2.0 state mismatch detected (possible CSRF or stale callback). Please retry login."
        case .providerError(let code, let description):
            if let description, !description.isEmpty {
                return "Identity provider returned \"\(code)\": \(description)"
            }
            return "Identity provider returned error: \"\(code)\"."
        case .tokenExchangeFailed(let statusCode, let message):
            return "Token endpoint returned HTTP \(statusCode): \(message)"
        case .invalidTokenResponse(let msg):
            return "Invalid token response: \(msg)"
        }
    }
}

// MARK: - Secure Local Token Store (Stored Outside Git Workspaces with 0600 Permissions)

public protocol APIOAuth2TokenStore: Sendable {
    func token(forKey key: String) -> APIOAuth2TokenBundle?
    func save(_ bundle: APIOAuth2TokenBundle, forKey key: String)
    func remove(forKey key: String)
    func allTokens() -> [String: APIOAuth2TokenBundle]
}

/// Persists OAuth 2.0 access/refresh/ID tokens in Application Support (`0600` owner-only permissions)
/// completely separate from `<workspace>/.ceptra/api-studio/studio.json` so live tokens are never committed to Git
/// and never trigger repeated Keychain prompts across ad-hoc local builds.
public final class FileBackedOAuth2TokenStore: APIOAuth2TokenStore, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private var cache: [String: APIOAuth2TokenBundle] = [:]
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = appSupport
                .appendingPathComponent("Ceptra", isDirectory: true)
                .appendingPathComponent("api-studio", isDirectory: true)
                .appendingPathComponent("oauth2-tokens.json")
        }

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        if let data = try? Data(contentsOf: self.fileURL),
           let decoded = try? dec.decode([String: APIOAuth2TokenBundle].self, from: data) {
            self.cache = decoded
        }
    }

    public func token(forKey key: String) -> APIOAuth2TokenBundle? {
        lock.lock()
        defer { lock.unlock() }
        return cache[key]
    }

    public func save(_ bundle: APIOAuth2TokenBundle, forKey key: String) {
        lock.lock()
        cache[key] = bundle
        let snapshot = cache
        lock.unlock()
        persist(snapshot)
    }

    public func remove(forKey key: String) {
        lock.lock()
        cache.removeValue(forKey: key)
        let snapshot = cache
        lock.unlock()
        persist(snapshot)
    }

    public func allTokens() -> [String: APIOAuth2TokenBundle] {
        lock.lock()
        defer { lock.unlock() }
        return cache
    }

    private func persist(_ snapshot: [String: APIOAuth2TokenBundle]) {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: fileURL.path)
        } catch {
            // Keep in-memory cache intact even if disk write fails
        }
    }
}

public final class InMemoryOAuth2TokenStore: APIOAuth2TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: APIOAuth2TokenBundle]

    public init(initial: [String: APIOAuth2TokenBundle] = [:]) {
        self.storage = initial
    }

    public func token(forKey key: String) -> APIOAuth2TokenBundle? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func save(_ bundle: APIOAuth2TokenBundle, forKey key: String) {
        lock.lock()
        storage[key] = bundle
        lock.unlock()
    }

    public func remove(forKey key: String) {
        lock.lock()
        storage.removeValue(forKey: key)
        lock.unlock()
    }

    public func allTokens() -> [String: APIOAuth2TokenBundle] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

public enum APIOAuth2TokenStoreShared {
    public static let `default`: any APIOAuth2TokenStore = FileBackedOAuth2TokenStore()
}

// MARK: - PKCE & Callback Types

public struct APIOAuth2PKCE: Equatable, Sendable {
    public let codeVerifier: String
    public let codeChallenge: String
    public let method: String

    public init(codeVerifier: String, codeChallenge: String, method: String = "S256") {
        self.codeVerifier = codeVerifier
        self.codeChallenge = codeChallenge
        self.method = method
    }
}

public enum APIOAuth2CallbackResult: Equatable, Sendable {
    case authorizationCode(code: String, state: String?)
    case implicitToken(APIOAuth2TokenBundle)
}

// MARK: - Loopback HTTP Callback Server (RFC 8252 Section 7.3)

/// Lightweight ephemeral HTTP listener bound strictly to `127.0.0.1` via Apple's `Network` framework.
/// Supports fixed ports (e.g. `49200` or `3000`) or dynamic OS-assigned ports (`0`), ignores `/favicon.ico`,
/// returns a styled confirmation page to the browser, and tears down immediately once the callback arrives.
public final class APIOAuth2LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.ceptra.oauth2.loopback", qos: .userInitiated)
    private let expectedPath: String
    private let originalSchemeHost: String
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var completed = false
    private var boundPortValue: UInt16 = 0

    public var boundPort: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return boundPortValue
    }

    public var effectiveRedirectURI: String {
        let port = boundPort
        let pathPart = expectedPath.hasPrefix("/") ? expectedPath : "/\(expectedPath)"
        return "\(originalSchemeHost):\(port)\(pathPart)"
    }

    public static func start(forRedirectURI redirectURI: String) async throws -> APIOAuth2LoopbackServer {
        guard let comps = URLComponents(string: redirectURI.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = comps.scheme?.lowercased(), scheme == "http",
              let host = comps.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost" || host == "[::1]" || host == "::1" else {
            throw APIOAuth2Error.loopbackBindFailed(
                "System Browser (Loopback) requires an http://127.0.0.1:<port>/... or http://localhost:<port>/... Redirect URI. For remote Redirect URIs, switch Browser Mode to \"In-App Browser\"."
            )
        }

        let requestedPort = comps.port ?? 0
        guard requestedPort >= 0 && requestedPort <= 65535 else {
            throw APIOAuth2Error.loopbackBindFailed("Invalid loopback port \(requestedPort) in Redirect URI.")
        }

        let nwPort: NWEndpoint.Port = requestedPort == 0
            ? .any
            : (NWEndpoint.Port(rawValue: UInt16(requestedPort)) ?? .any)

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

        let listener: NWListener
        do {
            listener = try NWListener(using: params)
        } catch {
            throw APIOAuth2Error.loopbackBindFailed(
                "Could not bind local callback listener on port \(requestedPort): \(error.localizedDescription). Try another port, port 0 (auto), or switch to In-App Browser mode."
            )
        }

        let schemeHost = "http://\(comps.host ?? "127.0.0.1")"
        let path = comps.path.isEmpty ? "/callback" : comps.path
        let server = APIOAuth2LoopbackServer(listener: listener, expectedPath: path, originalSchemeHost: schemeHost)
        try await server.waitUntilReady(requestedPort: requestedPort)
        return server
    }

    private init(listener: NWListener, expectedPath: String, originalSchemeHost: String) {
        self.listener = listener
        self.expectedPath = expectedPath
        self.originalSchemeHost = originalSchemeHost
    }

    private func waitUntilReady(requestedPort: Int) async throws {
        try await withCheckedThrowingContinuation { (readyCont: CheckedContinuation<Void, Error>) in
            final class ReadyBox: @unchecked Sendable {
                private let lock = NSLock()
                var resumed = false
                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !resumed else { return false }
                    resumed = true
                    return true
                }
            }
            let readyBox = ReadyBox()

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = self.listener.port?.rawValue {
                        self.lock.lock()
                        self.boundPortValue = port
                        self.lock.unlock()
                    }
                    if readyBox.claim() {
                        readyCont.resume()
                    }
                case .failed(let err):
                    if readyBox.claim() {
                        readyCont.resume(throwing: APIOAuth2Error.loopbackBindFailed(
                            "Could not start loopback callback server on port \(requestedPort): \(err.localizedDescription). If another dev server is using this port, change the port or use In-App Browser mode."
                        ))
                    } else {
                        self.finish(with: .failure(APIOAuth2Error.loopbackBindFailed(err.localizedDescription)))
                    }
                case .cancelled:
                    if readyBox.claim() {
                        readyCont.resume(throwing: APIOAuth2Error.cancelled)
                    } else {
                        self.finish(with: .failure(APIOAuth2Error.cancelled))
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            listener.start(queue: queue)
        }
    }

    /// Suspends until the browser hits the callback endpoint, cancels, or times out.
    public func waitForCallback(timeoutSeconds: TimeInterval = 300) async throws -> URL {
        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(1, timeoutSeconds) * 1_000_000_000))
            if !Task.isCancelled {
                self.finish(with: .failure(APIOAuth2Error.timedOut))
            }
        }
        defer {
            timeoutTask.cancel()
            stop()
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                lock.lock()
                if completed {
                    lock.unlock()
                    cont.resume(throwing: APIOAuth2Error.cancelled)
                    return
                }
                continuation = cont
                lock.unlock()
            }
        } onCancel: {
            self.finish(with: .failure(APIOAuth2Error.cancelled))
        }
    }

    public func stop() {
        listener.cancel()
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        let cont = continuation
        continuation = nil
        lock.unlock()

        listener.cancel()
        if let cont {
            cont.resume(with: result)
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, error in
            guard let self else {
                connection.cancel()
                return
            }
            guard error == nil, let data, let rawRequest = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            // Parse first HTTP request line: `GET /callback?code=...&state=... HTTP/1.1`
            guard let firstLine = rawRequest.split(separator: "\r\n", maxSplits: 1).first ?? rawRequest.split(separator: "\n", maxSplits: 1).first else {
                connection.cancel()
                return
            }
            let tokens = firstLine.split(separator: " ")
            guard tokens.count >= 2 else {
                connection.cancel()
                return
            }
            let targetPathAndQuery = String(tokens[1])

            // Ignore browser automatic favicon / apple-touch-icon probes without aborting login
            if targetPathAndQuery.hasPrefix("/favicon") || targetPathAndQuery.hasPrefix("/apple-touch-icon") {
                let noContent = "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(noContent.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }

            let fullURLString = "\(self.originalSchemeHost):\(self.boundPort)\(targetPathAndQuery.hasPrefix("/") ? targetPathAndQuery : "/\(targetPathAndQuery)")"
            guard let parsedURL = URL(string: fullURLString) else {
                let bad = "HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\nInvalid callback URL."
                connection.send(content: Data(bad.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }

            // If user hit root path or mismatched path without OAuth params, ignore politely
            let comps = URLComponents(url: parsedURL, resolvingAgainstBaseURL: false)
            let hasOAuthParam = (comps?.queryItems ?? []).contains(where: {
                $0.name == "code" || $0.name == "error" || $0.name == "access_token"
            })
            let normalizedReqPath = (comps?.path ?? "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let normalizedExpectedPath = self.expectedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

            if !hasOAuthParam && normalizedReqPath != normalizedExpectedPath {
                let notFound = "HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\nWaiting for OAuth callback on /\(normalizedExpectedPath)"
                connection.send(content: Data(notFound.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }

            let hasError = (comps?.queryItems ?? []).contains(where: { $0.name == "error" })
            let htmlBody = Self.confirmationHTML(isError: hasError)
            let bodyData = Data(htmlBody.utf8)
            let httpHeader = """
            HTTP/1.1 200 OK\r
            Content-Type: text/html; charset=utf-8\r
            Content-Length: \(bodyData.count)\r
            Cache-Control: no-store\r
            Connection: close\r
            \r\n
            """
            var responseData = Data(httpHeader.utf8)
            responseData.append(bodyData)

            connection.send(content: responseData, completion: .contentProcessed { [weak self] _ in
                connection.cancel()
                self?.finish(with: .success(parsedURL))
            })
        }
    }

    private static func confirmationHTML(isError: Bool) -> String {
        let title = isError ? "Authentication Failed" : "Signed in to Ceptra"
        let subtitle = isError
            ? "The identity provider returned an error. Return to Ceptra API Studio for details."
            : "Authorization complete. You can close this tab and return to Ceptra API Studio."
        let accent = isError ? "#f87171" : "#22d3ee"
        let icon = isError ? "✕" : "✓"
        return """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <title>\(title) — Ceptra</title>
          <style>
            :root { color-scheme: dark light; }
            body {
              margin: 0; min-height: 100vh; display: grid; place-items: center;
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
              background: #0d1016; color: #e8ecf4;
            }
            @media (prefers-color-scheme: light) {
              body { background: #f8fafc; color: #0f172a; }
              .card { background: #ffffff !important; border-color: #e2e8f0 !important; }
              .sub { color: #475569 !important; }
            }
            .card {
              max-width: 420px; padding: 28px 32px; border-radius: 14px; text-align: center;
              background: #151923; border: 1px solid #262e3f; box-shadow: 0 20px 50px rgba(0,0,0,.28);
            }
            .badge {
              width: 48px; height: 48px; border-radius: 50%; margin: 0 auto 14px;
              display: grid; place-items: center; font-size: 22px; font-weight: 700;
              color: \(accent); background: rgba(34,211,238,.12); border: 1px solid \(accent);
            }
            h1 { margin: 0 0 8px; font-size: 18px; }
            .sub { margin: 0; font-size: 13px; line-height: 1.5; color: #94a3b8; }
          </style>
        </head>
        <body>
          <div class="card">
            <div class="badge">\(icon)</div>
            <h1>\(title)</h1>
            <p class="sub">\(subtitle)</p>
          </div>
          <script>setTimeout(() => { try { window.close(); } catch (e) {} }, 1200);</script>
        </body>
        </html>
        """
    }
}

// MARK: - OAuth 2.0 / OIDC Core Manager

public enum APIOAuth2Manager {

    // MARK: PKCE & Random State

    public static func generatePKCE() -> APIOAuth2PKCE {
        let verifier = randomBase64URLString(byteCount: 48)
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URLEncode(Data(digest))
        return APIOAuth2PKCE(codeVerifier: verifier, codeChallenge: challenge, method: "S256")
    }

    public static func generateState() -> String {
        randomBase64URLString(byteCount: 24)
    }

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func randomBase64URLString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status == errSecSuccess {
            return base64URLEncode(Data(bytes))
        }
        // Fallback to SystemRandomNumberGenerator if SecRandomCopyBytes fails
        var rng = SystemRandomNumberGenerator()
        for i in 0..<byteCount { bytes[i] = UInt8.random(in: 0...255, using: &rng) }
        return base64URLEncode(Data(bytes))
    }

    // MARK: OIDC Discovery (Keycloak / Okta / Auth0 / Entra / Google)

    public static func discoveryURL(forIssuer rawIssuer: String) throws -> URL {
        let trimmed = rawIssuer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Enter an Issuer / Keycloak Realm URL (e.g. https://keycloak.example.com/realms/my-realm).")
        }
        let finalString: String
        if trimmed.lowercased().contains("/.well-known/openid-configuration") {
            finalString = trimmed
        } else {
            let noSlash = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
            finalString = "\(noSlash)/.well-known/openid-configuration"
        }
        guard let url = URL(string: finalString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw APIOAuth2Error.invalidURL(finalString)
        }
        return url
    }

    public static func discoverOIDC(issuerURL: String, variables: [String: String] = [:]) async throws -> APIOIDCConfiguration {
        let resolved = APIVariableResolver.resolve(issuerURL, variables: variables)
        let url = try discoveryURL(forIssuer: resolved)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let session = makeEphemeralSession(timeoutSeconds: 15)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIOAuth2Error.discoveryFailed("Non-HTTP response from \(url.absoluteString)")
        }
        guard (200...299).contains(http.statusCode) else {
            let bodySnippet = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw APIOAuth2Error.discoveryFailed("HTTP \(http.statusCode) from \(url.absoluteString)\(bodySnippet.isEmpty ? "" : " — \(bodySnippet)")")
        }
        do {
            return try JSONDecoder().decode(APIOIDCConfiguration.self, from: data)
        } catch {
            throw APIOAuth2Error.discoveryFailed("Could not parse OpenID configuration JSON: \(error.localizedDescription)")
        }
    }

    // MARK: Authorize URL Construction & Callback Parsing

    public static func buildAuthorizationURL(
        config: APIOAuth2Config,
        variables: [String: String],
        pkce: APIOAuth2PKCE?,
        state: String,
        overrideRedirectURI: String? = nil,
        forcePromptLogin: Bool = false
    ) throws -> URL {
        let authURLRaw = APIVariableResolver.resolve(config.authorizationURL, variables: variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authURLRaw.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Authorization URL is required (or use OIDC Discover with your Keycloak Realm URL).")
        }
        guard var comps = URLComponents(string: authURLRaw),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw APIOAuth2Error.invalidURL(authURLRaw)
        }

        let clientID = APIVariableResolver.resolve(config.clientID, variables: variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Client ID is required.")
        }

        let redirectURI = (overrideRedirectURI ?? APIVariableResolver.resolve(config.redirectURI, variables: variables))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !redirectURI.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Redirect URI is required.")
        }

        var items = comps.queryItems ?? []
        func setParam(_ name: String, _ value: String) {
            items.removeAll { $0.name == name }
            items.append(URLQueryItem(name: name, value: value))
        }

        setParam("response_type", config.grantType == .implicit ? "token" : "code")
        setParam("client_id", clientID)
        setParam("redirect_uri", redirectURI)

        let scope = APIVariableResolver.resolve(config.scope, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !scope.isEmpty {
            setParam("scope", scope)
        }
        if !state.isEmpty {
            setParam("state", state)
        }
        if config.grantType.usesPKCE, let pkce {
            setParam("code_challenge", pkce.codeChallenge)
            setParam("code_challenge_method", pkce.method)
        }
        let audience = APIVariableResolver.resolve(config.audience, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !audience.isEmpty {
            setParam("audience", audience)
        }
        if forcePromptLogin {
            setParam("prompt", "login")
        }
        for extra in config.extraAuthParams where extra.isEnabled {
            let k = APIVariableResolver.resolve(extra.key, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty else { continue }
            let v = APIVariableResolver.resolve(extra.value, variables: variables)
            setParam(k, v)
        }

        comps.queryItems = items
        guard let url = comps.url else {
            throw APIOAuth2Error.invalidURL(authURLRaw)
        }
        return url
    }

    public static func buildLogoutURL(
        config: APIOAuth2Config,
        variables: [String: String],
        tokenBundle: APIOAuth2TokenBundle?
    ) -> URL? {
        let raw = APIVariableResolver.resolve(config.logoutURL, variables: variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, var comps = URLComponents(string: raw) else { return nil }
        var items = comps.queryItems ?? []
        let clientID = APIVariableResolver.resolve(config.clientID, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !clientID.isEmpty {
            items.append(URLQueryItem(name: "client_id", value: clientID))
        }
        if let idToken = tokenBundle?.idToken, !idToken.isEmpty {
            items.append(URLQueryItem(name: "id_token_hint", value: idToken))
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url
    }

    /// Parses OAuth 2.0 callback parameters from either URL query string (`?code=...`) or URL fragment (`#access_token=...` / `#code=...`).
    public static func parseCallbackURL(
        _ callbackURL: URL,
        expectedState: String?,
        grantType: APIOAuth2GrantType,
        tokenURL: String? = nil,
        clientID: String? = nil
    ) throws -> APIOAuth2CallbackResult {
        var params: [String: String] = [:]
        if let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) {
            for item in comps.queryItems ?? [] {
                params[item.name] = item.value ?? ""
            }
            if let fragment = comps.fragment, !fragment.isEmpty {
                var fragComps = URLComponents()
                fragComps.percentEncodedQuery = fragment
                for item in fragComps.queryItems ?? [] where params[item.name] == nil {
                    params[item.name] = item.value ?? ""
                }
            }
        }

        if let errCode = params["error"], !errCode.isEmpty {
            throw APIOAuth2Error.providerError(code: errCode, description: params["error_description"])
        }

        if let expected = expectedState, !expected.isEmpty {
            guard params["state"] == expected else {
                throw APIOAuth2Error.stateMismatch
            }
        }

        if let code = params["code"], !code.isEmpty {
            return .authorizationCode(code: code, state: params["state"])
        }

        if let accessToken = params["access_token"], !accessToken.isEmpty {
            let now = Date()
            let expiresIn = params["expires_in"].flatMap(Double.init)
            let bundle = APIOAuth2TokenBundle(
                accessToken: accessToken,
                refreshToken: params["refresh_token"],
                idToken: params["id_token"],
                tokenType: params["token_type"] ?? "Bearer",
                scope: params["scope"],
                obtainedAt: now,
                expiresAt: expiresIn.map { now.addingTimeInterval($0) },
                tokenURL: tokenURL,
                clientID: clientID
            )
            return .implicitToken(bundle)
        }

        throw APIOAuth2Error.invalidTokenResponse("Callback URL did not contain an authorization code or access_token.")
    }

    /// Returns true if `candidate` matches the target `redirectURI` (scheme, host, port, and path).
    public static func matchesRedirectURI(candidate: URL, expectedRedirectURI: String) -> Bool {
        guard let expectedURL = URL(string: expectedRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines)),
              let cComps = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
              let eComps = URLComponents(url: expectedURL, resolvingAgainstBaseURL: false) else {
            return false
        }
        guard (cComps.scheme?.lowercased() ?? "") == (eComps.scheme?.lowercased() ?? "") else { return false }
        let cHost = (cComps.host?.lowercased() ?? "")
        let eHost = (eComps.host?.lowercased() ?? "")
        let hostMatches = cHost == eHost
            || ((cHost == "127.0.0.1" || cHost == "localhost") && (eHost == "127.0.0.1" || eHost == "localhost"))
        guard hostMatches else { return false }

        if let ePort = eComps.port, ePort != 0 {
            let cPort = cComps.port ?? (cComps.scheme?.lowercased() == "https" ? 443 : 80)
            guard cPort == ePort else { return false }
        }

        let cPath = cComps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let ePath = eComps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return cPath == ePath
    }

    // MARK: Token Endpoint Exchanges

    public static func exchangeAuthorizationCode(
        config: APIOAuth2Config,
        variables: [String: String],
        code: String,
        redirectURI: String,
        pkceVerifier: String?
    ) async throws -> APIOAuth2TokenBundle {
        var form: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirectURI)
        ]
        if let pkceVerifier, !pkceVerifier.isEmpty {
            form.append(("code_verifier", pkceVerifier))
        }
        return try await postTokenRequest(config: config, variables: variables, formFields: form)
    }

    public static func fetchClientCredentialsToken(
        config: APIOAuth2Config,
        variables: [String: String]
    ) async throws -> APIOAuth2TokenBundle {
        var form: [(String, String)] = [
            ("grant_type", "client_credentials")
        ]
        let scope = APIVariableResolver.resolve(config.scope, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !scope.isEmpty {
            form.append(("scope", scope))
        }
        let audience = APIVariableResolver.resolve(config.audience, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !audience.isEmpty {
            form.append(("audience", audience))
        }
        return try await postTokenRequest(config: config, variables: variables, formFields: form)
    }

    public static func fetchPasswordToken(
        config: APIOAuth2Config,
        variables: [String: String]
    ) async throws -> APIOAuth2TokenBundle {
        let username = APIVariableResolver.resolve(config.username, variables: variables)
        let password = APIVariableResolver.resolve(config.password, variables: variables)
        guard !username.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Username is required for Password (ROPC) grant.")
        }
        var form: [(String, String)] = [
            ("grant_type", "password"),
            ("username", username),
            ("password", password)
        ]
        let scope = APIVariableResolver.resolve(config.scope, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !scope.isEmpty {
            form.append(("scope", scope))
        }
        return try await postTokenRequest(config: config, variables: variables, formFields: form)
    }

    public static func refreshToken(
        config: APIOAuth2Config,
        variables: [String: String],
        existingBundle: APIOAuth2TokenBundle
    ) async throws -> APIOAuth2TokenBundle {
        guard let rt = existingBundle.refreshToken, !rt.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("No refresh_token is available. Click \"Get New Token\" to sign in again.")
        }
        var form: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", rt)
        ]
        let scope = APIVariableResolver.resolve(config.scope, variables: variables).trimmingCharacters(in: .whitespacesAndNewlines)
        if !scope.isEmpty {
            form.append(("scope", scope))
        }
        var refreshed = try await postTokenRequest(config: config, variables: variables, formFields: form)
        // Preserve previous refresh_token / id_token if provider doesn't rotate them
        if refreshed.refreshToken == nil || refreshed.refreshToken?.isEmpty == true {
            refreshed.refreshToken = rt
        }
        if refreshed.idToken == nil || refreshed.idToken?.isEmpty == true {
            refreshed.idToken = existingBundle.idToken
        }
        return refreshed
    }

    // MARK: Automatic Pre-Request Token Resolution & Silent Refresh

    /// Resolves a valid token for `config` (reading cached bundle, silently refreshing if near expiry,
    /// or headlessly fetching for Client Credentials / Password grants).
    public static func resolveValidToken(
        config: APIOAuth2Config,
        variables: [String: String],
        environmentID: UUID?,
        tokenStore: any APIOAuth2TokenStore = APIOAuth2TokenStoreShared.default
    ) async -> (token: String?, refreshedBundle: APIOAuth2TokenBundle?, warning: String?) {
        let key = config.cacheKey(environmentID: environmentID)
        let cached = tokenStore.token(forKey: key)

        if let cached, !cached.isExpired(skewSeconds: 30) {
            return (cached.effectiveToken(for: config.tokenField), nil, nil)
        }

        // Attempt silent refresh when expired & autoRefresh is enabled
        if let cached, config.autoRefresh, cached.hasRefreshToken {
            do {
                let fresh = try await refreshToken(config: config, variables: variables, existingBundle: cached)
                tokenStore.save(fresh, forKey: key)
                return (fresh.effectiveToken(for: config.tokenField), fresh, nil)
            } catch {
                // Fall through to headless fetch or return expired warning
                if config.grantType == .clientCredentials || config.grantType == .password {
                    // Will retry headless fetch below
                } else {
                    return (
                        cached.effectiveToken(for: config.tokenField),
                        nil,
                        "OAuth 2.0 auto-refresh failed (\(error.localizedDescription)); using cached token."
                    )
                }
            }
        }

        // Headless grants can fetch automatically without user interaction
        if config.grantType == .clientCredentials {
            do {
                let fresh = try await fetchClientCredentialsToken(config: config, variables: variables)
                tokenStore.save(fresh, forKey: key)
                return (fresh.effectiveToken(for: config.tokenField), fresh, nil)
            } catch {
                return (nil, nil, "OAuth 2.0 Client Credentials fetch failed: \(error.localizedDescription)")
            }
        }

        if config.grantType == .password {
            do {
                let fresh = try await fetchPasswordToken(config: config, variables: variables)
                tokenStore.save(fresh, forKey: key)
                return (fresh.effectiveToken(for: config.tokenField), fresh, nil)
            } catch {
                return (nil, nil, "OAuth 2.0 Password grant failed: \(error.localizedDescription)")
            }
        }

        if let cached {
            return (cached.effectiveToken(for: config.tokenField), nil, "OAuth 2.0 token is expired. Click \"Get New Token\" in Auth settings to re-authenticate.")
        }
        return (nil, nil, nil)
    }

    // MARK: Internal Form POST Helper

    private static func postTokenRequest(
        config: APIOAuth2Config,
        variables: [String: String],
        formFields: [(String, String)]
    ) async throws -> APIOAuth2TokenBundle {
        let tokenURLRaw = APIVariableResolver.resolve(config.tokenURL, variables: variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tokenURLRaw.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Token URL is required (or click Discover with your Keycloak Realm URL).")
        }
        guard let url = URL(string: tokenURLRaw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw APIOAuth2Error.invalidURL(tokenURLRaw)
        }

        let clientID = APIVariableResolver.resolve(config.clientID, variables: variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            throw APIOAuth2Error.missingConfiguration("Client ID is required.")
        }
        let clientSecret = APIVariableResolver.resolve(config.clientSecret, variables: variables)

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        var bodyFields = formFields
        switch config.clientAuthMethod {
        case .body:
            bodyFields.append(("client_id", clientID))
            if !clientSecret.isEmpty {
                bodyFields.append(("client_secret", clientSecret))
            }
        case .basicHeader:
            let basicCreds = Data("\(clientID):\(clientSecret)".utf8).base64EncodedString()
            req.setValue("Basic \(basicCreds)", forHTTPHeaderField: "Authorization")
        }

        let encodedBody = bodyFields
            .map { "\(APIRequestRunner.formEncode($0.0))=\(APIRequestRunner.formEncode($0.1))" }
            .joined(separator: "&")
        req.httpBody = Data(encodedBody.utf8)

        let session = makeEphemeralSession(timeoutSeconds: 20)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw APIOAuth2Error.invalidTokenResponse("Received non-HTTP response from token endpoint.")
        }

        let jsonObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200...299).contains(http.statusCode) else {
            let errCode = jsonObj?["error"] as? String
            let errDesc = jsonObj?["error_description"] as? String
            if let errCode {
                let msg = errDesc.map { "\(errCode) — \($0)" } ?? errCode
                throw APIOAuth2Error.tokenExchangeFailed(statusCode: http.statusCode, message: msg)
            }
            let snippet = String(data: data.prefix(400), encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw APIOAuth2Error.tokenExchangeFailed(statusCode: http.statusCode, message: snippet)
        }

        guard let jsonObj, let accessToken = jsonObj["access_token"] as? String, !accessToken.isEmpty else {
            throw APIOAuth2Error.invalidTokenResponse("Token endpoint JSON did not include a non-empty \"access_token\".")
        }

        let now = Date()
        let expiresIn = numericDouble(jsonObj["expires_in"])
        let refreshExpiresIn = numericDouble(jsonObj["refresh_expires_in"])
        let jwtExp = APIJWTInspector.decode(accessToken)?.expiresAt

        return APIOAuth2TokenBundle(
            accessToken: accessToken,
            refreshToken: jsonObj["refresh_token"] as? String,
            idToken: jsonObj["id_token"] as? String,
            tokenType: (jsonObj["token_type"] as? String) ?? "Bearer",
            scope: jsonObj["scope"] as? String,
            obtainedAt: now,
            expiresAt: expiresIn.map { now.addingTimeInterval($0) } ?? jwtExp,
            refreshExpiresAt: refreshExpiresIn.map { now.addingTimeInterval($0) },
            tokenURL: tokenURLRaw,
            clientID: clientID
        )
    }

    private static func numericDouble(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s) }
        return nil
    }

    private static func makeEphemeralSession(timeoutSeconds: TimeInterval) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutSeconds
        cfg.timeoutIntervalForResource = timeoutSeconds * 2
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        return URLSession(configuration: cfg)
    }
}
