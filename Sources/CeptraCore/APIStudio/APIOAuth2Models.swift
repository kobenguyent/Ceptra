import Foundation

// MARK: - OAuth 2.0 / OIDC Configuration Models

public enum APIOAuth2GrantType: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case authorizationCodePKCE = "authorization_code_pkce"
    case authorizationCode = "authorization_code"
    case clientCredentials = "client_credentials"
    case implicit = "implicit"
    case password = "password"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .authorizationCodePKCE: return "Auth Code + PKCE"
        case .authorizationCode: return "Authorization Code"
        case .clientCredentials: return "Client Credentials"
        case .implicit: return "Implicit"
        case .password: return "Password (ROPC)"
        }
    }

    public var usesBrowser: Bool {
        switch self {
        case .authorizationCodePKCE, .authorizationCode, .implicit:
            return true
        case .clientCredentials, .password:
            return false
        }
    }

    public var usesPKCE: Bool {
        self == .authorizationCodePKCE
    }
}

public enum APIOAuth2BrowserMode: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case systemBrowserLoopback = "system_browser_loopback"
    case inAppWebView = "in_app_webview"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .systemBrowserLoopback: return "System Browser (Loopback)"
        case .inAppWebView: return "In-App Browser (Any Redirect URI)"
        }
    }

    public var hint: String {
        switch self {
        case .systemBrowserLoopback:
            return "Opens your default browser (reuses Chrome/Arc/Safari SSO, 1Password & passkeys) and captures the callback on a local HTTP listener."
        case .inAppWebView:
            return "Opens an embedded browser sheet and intercepts any configured Redirect URI (even remote URLs you can't listen on locally)."
        }
    }
}

public enum APIOAuth2ClientAuthMethod: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case body = "body"
    case basicHeader = "basic_header"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .body: return "Send in Body"
        case .basicHeader: return "Basic Auth Header"
        }
    }
}

public enum APIOAuth2TokenField: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case accessToken = "access_token"
    case idToken = "id_token"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .accessToken: return "Access Token"
        case .idToken: return "ID Token (OIDC)"
        }
    }
}

public struct APIOAuth2Config: Codable, Equatable, Hashable, Sendable {
    public static let defaultRedirectURI = "http://127.0.0.1:49200/callback"

    public var configID: UUID
    public var grantType: APIOAuth2GrantType
    public var browserMode: APIOAuth2BrowserMode
    public var issuerURL: String
    public var authorizationURL: String
    public var tokenURL: String
    public var logoutURL: String
    public var clientID: String
    public var clientSecret: String
    public var redirectURI: String
    public var scope: String
    public var audience: String
    public var state: String
    public var username: String
    public var password: String
    public var clientAuthMethod: APIOAuth2ClientAuthMethod
    public var headerPrefix: String
    public var addTokenTo: APIKeyLocation
    public var queryParamName: String
    public var tokenField: APIOAuth2TokenField
    public var autoRefresh: Bool
    public var syncVariableName: String
    public var extraAuthParams: [APIKeyValueItem]

    public init(
        configID: UUID = UUID(),
        grantType: APIOAuth2GrantType = .authorizationCodePKCE,
        browserMode: APIOAuth2BrowserMode = .systemBrowserLoopback,
        issuerURL: String = "",
        authorizationURL: String = "",
        tokenURL: String = "",
        logoutURL: String = "",
        clientID: String = "",
        clientSecret: String = "",
        redirectURI: String = APIOAuth2Config.defaultRedirectURI,
        scope: String = "openid profile email",
        audience: String = "",
        state: String = "",
        username: String = "",
        password: String = "",
        clientAuthMethod: APIOAuth2ClientAuthMethod = .body,
        headerPrefix: String = "Bearer",
        addTokenTo: APIKeyLocation = .header,
        queryParamName: String = "access_token",
        tokenField: APIOAuth2TokenField = .accessToken,
        autoRefresh: Bool = true,
        syncVariableName: String = "",
        extraAuthParams: [APIKeyValueItem] = []
    ) {
        self.configID = configID
        self.grantType = grantType
        self.browserMode = browserMode
        self.issuerURL = issuerURL
        self.authorizationURL = authorizationURL
        self.tokenURL = tokenURL
        self.logoutURL = logoutURL
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.redirectURI = redirectURI
        self.scope = scope
        self.audience = audience
        self.state = state
        self.username = username
        self.password = password
        self.clientAuthMethod = clientAuthMethod
        self.headerPrefix = headerPrefix
        self.addTokenTo = addTokenTo
        self.queryParamName = queryParamName
        self.tokenField = tokenField
        self.autoRefresh = autoRefresh
        self.syncVariableName = syncVariableName
        self.extraAuthParams = extraAuthParams
    }

    enum CodingKeys: String, CodingKey {
        case configID, grantType, browserMode, issuerURL, authorizationURL, tokenURL, logoutURL
        case clientID, clientSecret, redirectURI, scope, audience, state, username, password
        case clientAuthMethod, headerPrefix, addTokenTo, queryParamName, tokenField
        case autoRefresh, syncVariableName, extraAuthParams
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.configID = try c.decodeIfPresent(UUID.self, forKey: .configID) ?? UUID()
        self.grantType = try c.decodeIfPresent(APIOAuth2GrantType.self, forKey: .grantType) ?? .authorizationCodePKCE
        self.browserMode = try c.decodeIfPresent(APIOAuth2BrowserMode.self, forKey: .browserMode) ?? .systemBrowserLoopback
        self.issuerURL = try c.decodeIfPresent(String.self, forKey: .issuerURL) ?? ""
        self.authorizationURL = try c.decodeIfPresent(String.self, forKey: .authorizationURL) ?? ""
        self.tokenURL = try c.decodeIfPresent(String.self, forKey: .tokenURL) ?? ""
        self.logoutURL = try c.decodeIfPresent(String.self, forKey: .logoutURL) ?? ""
        self.clientID = try c.decodeIfPresent(String.self, forKey: .clientID) ?? ""
        self.clientSecret = try c.decodeIfPresent(String.self, forKey: .clientSecret) ?? ""
        self.redirectURI = try c.decodeIfPresent(String.self, forKey: .redirectURI) ?? Self.defaultRedirectURI
        self.scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? "openid profile email"
        self.audience = try c.decodeIfPresent(String.self, forKey: .audience) ?? ""
        self.state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.clientAuthMethod = try c.decodeIfPresent(APIOAuth2ClientAuthMethod.self, forKey: .clientAuthMethod) ?? .body
        self.headerPrefix = try c.decodeIfPresent(String.self, forKey: .headerPrefix) ?? "Bearer"
        self.addTokenTo = try c.decodeIfPresent(APIKeyLocation.self, forKey: .addTokenTo) ?? .header
        self.queryParamName = try c.decodeIfPresent(String.self, forKey: .queryParamName) ?? "access_token"
        self.tokenField = try c.decodeIfPresent(APIOAuth2TokenField.self, forKey: .tokenField) ?? .accessToken
        self.autoRefresh = try c.decodeIfPresent(Bool.self, forKey: .autoRefresh) ?? true
        self.syncVariableName = try c.decodeIfPresent(String.self, forKey: .syncVariableName) ?? ""
        self.extraAuthParams = try c.decodeIfPresent([APIKeyValueItem].self, forKey: .extraAuthParams) ?? []
    }

    public func cacheKey(environmentID: UUID?) -> String {
        "\(configID.uuidString)::\(environmentID?.uuidString ?? "global")"
    }

    public func isSemanticallyEqual(to other: APIOAuth2Config) -> Bool {
        grantType == other.grantType &&
        browserMode == other.browserMode &&
        issuerURL == other.issuerURL &&
        authorizationURL == other.authorizationURL &&
        tokenURL == other.tokenURL &&
        logoutURL == other.logoutURL &&
        clientID == other.clientID &&
        clientSecret == other.clientSecret &&
        redirectURI == other.redirectURI &&
        scope == other.scope &&
        audience == other.audience &&
        state == other.state &&
        username == other.username &&
        password == other.password &&
        clientAuthMethod == other.clientAuthMethod &&
        headerPrefix == other.headerPrefix &&
        addTokenTo == other.addTokenTo &&
        queryParamName == other.queryParamName &&
        tokenField == other.tokenField &&
        autoRefresh == other.autoRefresh &&
        syncVariableName == other.syncVariableName &&
        extraAuthParams == other.extraAuthParams
    }

    public func hashSemantic(into hasher: inout Hasher) {
        hasher.combine(grantType)
        hasher.combine(browserMode)
        hasher.combine(issuerURL)
        hasher.combine(authorizationURL)
        hasher.combine(tokenURL)
        hasher.combine(logoutURL)
        hasher.combine(clientID)
        hasher.combine(clientSecret)
        hasher.combine(redirectURI)
        hasher.combine(scope)
        hasher.combine(audience)
        hasher.combine(state)
        hasher.combine(username)
        hasher.combine(password)
        hasher.combine(clientAuthMethod)
        hasher.combine(headerPrefix)
        hasher.combine(addTokenTo)
        hasher.combine(queryParamName)
        hasher.combine(tokenField)
        hasher.combine(autoRefresh)
        hasher.combine(syncVariableName)
        hasher.combine(extraAuthParams)
    }
}

// MARK: - OIDC Discovery Metadata

public struct APIOIDCConfiguration: Codable, Equatable, Sendable {
    public let issuer: String?
    public let authorizationEndpoint: String
    public let tokenEndpoint: String
    public let endSessionEndpoint: String?
    public let userinfoEndpoint: String?
    public let scopesSupported: [String]
    public let codeChallengeMethodsSupported: [String]

    enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case endSessionEndpoint = "end_session_endpoint"
        case userinfoEndpoint = "userinfo_endpoint"
        case scopesSupported = "scopes_supported"
        case codeChallengeMethodsSupported = "code_challenge_methods_supported"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.issuer = try c.decodeIfPresent(String.self, forKey: .issuer)
        self.authorizationEndpoint = try c.decode(String.self, forKey: .authorizationEndpoint)
        self.tokenEndpoint = try c.decode(String.self, forKey: .tokenEndpoint)
        self.endSessionEndpoint = try c.decodeIfPresent(String.self, forKey: .endSessionEndpoint)
        self.userinfoEndpoint = try c.decodeIfPresent(String.self, forKey: .userinfoEndpoint)
        self.scopesSupported = try c.decodeIfPresent([String].self, forKey: .scopesSupported) ?? []
        self.codeChallengeMethodsSupported = try c.decodeIfPresent([String].self, forKey: .codeChallengeMethodsSupported) ?? []
    }

    public init(
        issuer: String?,
        authorizationEndpoint: String,
        tokenEndpoint: String,
        endSessionEndpoint: String? = nil,
        userinfoEndpoint: String? = nil,
        scopesSupported: [String] = [],
        codeChallengeMethodsSupported: [String] = []
    ) {
        self.issuer = issuer
        self.authorizationEndpoint = authorizationEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.endSessionEndpoint = endSessionEndpoint
        self.userinfoEndpoint = userinfoEndpoint
        self.scopesSupported = scopesSupported
        self.codeChallengeMethodsSupported = codeChallengeMethodsSupported
    }
}

// MARK: - Cached Token Bundle & JWT Inspector

public struct APIOAuth2TokenBundle: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var idToken: String?
    public var tokenType: String
    public var scope: String?
    public var obtainedAt: Date
    public var expiresAt: Date?
    public var refreshExpiresAt: Date?
    public var tokenURL: String?
    public var clientID: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        idToken: String? = nil,
        tokenType: String = "Bearer",
        scope: String? = nil,
        obtainedAt: Date = Date(),
        expiresAt: Date? = nil,
        refreshExpiresAt: Date? = nil,
        tokenURL: String? = nil,
        clientID: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.idToken = idToken
        self.tokenType = tokenType
        self.scope = scope
        self.obtainedAt = obtainedAt
        self.expiresAt = expiresAt
        self.refreshExpiresAt = refreshExpiresAt
        self.tokenURL = tokenURL
        self.clientID = clientID
    }

    public var hasRefreshToken: Bool {
        guard let rt = refreshToken, !rt.isEmpty else { return false }
        if let refreshExpiresAt, Date() >= refreshExpiresAt {
            return false
        }
        return true
    }

    public func isExpired(skewSeconds: TimeInterval = 30, now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return now.addingTimeInterval(skewSeconds) >= expiresAt
    }

    public func remainingSeconds(now: Date = Date()) -> Int? {
        guard let expiresAt else { return nil }
        return Int(expiresAt.timeIntervalSince(now).rounded())
    }

    public func effectiveToken(for field: APIOAuth2TokenField) -> String {
        switch field {
        case .accessToken:
            return accessToken
        case .idToken:
            if let idt = idToken, !idt.isEmpty { return idt }
            return accessToken
        }
    }

    public func inspectJWT(for field: APIOAuth2TokenField = .accessToken) -> APIJWTInspection? {
        APIJWTInspector.decode(effectiveToken(for: field))
    }
}

public struct APIJWTInspection: Equatable, Sendable {
    public let algorithm: String?
    public let keyID: String?
    public let subject: String?
    public let preferredUsername: String?
    public let email: String?
    public let issuer: String?
    public let audience: [String]
    public let authorizedParty: String?
    public let roles: [String]
    public let issuedAt: Date?
    public let expiresAt: Date?
    public let headerPrettyJSON: String
    public let payloadPrettyJSON: String

    public var displayPrincipal: String? {
        preferredUsername ?? email ?? subject
    }
}

public enum APIJWTInspector {
    public static func decode(_ token: String) -> APIJWTInspection? {
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".")
        guard parts.count >= 2,
              let headerData = decodeBase64URL(String(parts[0])),
              let payloadData = decodeBase64URL(String(parts[1])),
              let headerObj = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let payloadObj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }

        let headerPretty = prettyJSON(headerObj)
        let payloadPretty = prettyJSON(payloadObj)

        let alg = headerObj["alg"] as? String
        let kid = headerObj["kid"] as? String
        let sub = payloadObj["sub"] as? String
        let prefUser = (payloadObj["preferred_username"] as? String) ?? (payloadObj["name"] as? String)
        let email = payloadObj["email"] as? String
        let iss = payloadObj["iss"] as? String
        let azp = payloadObj["azp"] as? String

        var aud: [String] = []
        if let s = payloadObj["aud"] as? String {
            aud = [s]
        } else if let arr = payloadObj["aud"] as? [String] {
            aud = arr
        }

        // Extract Keycloak `realm_access.roles`, `resource_access.<client>.roles`, and generic `roles`
        var rolesSet: [String] = []
        var seenRoles: Set<String> = []
        func addRole(_ r: String) {
            if seenRoles.insert(r).inserted { rolesSet.append(r) }
        }
        if let realmAccess = payloadObj["realm_access"] as? [String: Any],
           let realmRoles = realmAccess["roles"] as? [String] {
            for r in realmRoles { addRole(r) }
        }
        if let resourceAccess = payloadObj["resource_access"] as? [String: Any] {
            for (client, val) in resourceAccess.sorted(by: { $0.key < $1.key }) {
                if let clientDict = val as? [String: Any],
                   let clientRoles = clientDict["roles"] as? [String] {
                    for r in clientRoles { addRole("\(client):\(r)") }
                }
            }
        }
        if let directRoles = payloadObj["roles"] as? [String] {
            for r in directRoles { addRole(r) }
        }

        let iat = (payloadObj["iat"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        let exp = (payloadObj["exp"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }

        return APIJWTInspection(
            algorithm: alg,
            keyID: kid,
            subject: sub,
            preferredUsername: prefUser,
            email: email,
            issuer: iss,
            audience: aud,
            authorizedParty: azp,
            roles: rolesSet,
            issuedAt: iat,
            expiresAt: exp,
            headerPrettyJSON: headerPretty,
            payloadPrettyJSON: payloadPretty
        )
    }

    public static func decodeBase64URL(_ input: String) -> Data? {
        var b64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 {
            b64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: b64)
    }

    private static func prettyJSON(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}
