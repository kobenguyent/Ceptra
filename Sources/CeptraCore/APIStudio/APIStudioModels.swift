import Foundation

public enum APISourceFormat: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case ceptra = "ceptra"
    case postmanV21 = "postman_v21"
    case insomniaV4 = "insomnia_v4"
    case openAPI3 = "openapi_3"
    case har = "har_12"
    case httpFile = "http_file"
    case curl = "curl"

    public var displayName: String {
        switch self {
        case .ceptra: return "Ceptra API Studio"
        case .postmanV21: return "Postman v2.1"
        case .insomniaV4: return "Insomnia v4"
        case .openAPI3: return "OpenAPI"
        case .har: return "HAR 1.2"
        case .httpFile: return ".http File"
        case .curl: return "cURL"
        }
    }
}

public enum APIHTTPMethod: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case head = "HEAD"
    case options = "OPTIONS"

    public var id: String { rawValue }

    public static func from(raw: String) -> APIHTTPMethod {
        let upper = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return APIHTTPMethod(rawValue: upper) ?? .get
    }
}

public struct APIKeyValueItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var key: String
    public var value: String
    public var description: String
    public var isEnabled: Bool
    public var isSecret: Bool
    /// Optional local file path for multipart/form-data file uploads.
    public var filePath: String?

    public init(
        id: UUID = UUID(),
        key: String = "",
        value: String = "",
        description: String = "",
        isEnabled: Bool = true,
        isSecret: Bool = false,
        filePath: String? = nil
    ) {
        self.id = id
        self.key = key
        self.value = value
        self.description = description
        self.isEnabled = isEnabled
        self.isSecret = isSecret
        self.filePath = filePath
    }
}

public enum APIKeyLocation: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
    case header
    case query

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .header: return "Header"
        case .query: return "Query Param"
        }
    }
}

public struct APIAuthConfig: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
        case inherit
        case none
        case bearer
        case basic
        case apiKey
        case oauth2

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .inherit: return "Inherit"
            case .none: return "No Auth"
            case .bearer: return "Bearer Token"
            case .basic: return "Basic Auth"
            case .apiKey: return "API Key"
            case .oauth2: return "OAuth 2.0"
            }
        }
    }

    public var kind: Kind
    public var bearerToken: String
    public var basicUsername: String
    public var basicPassword: String
    public var apiKeyName: String
    public var apiKeyValue: String
    public var apiKeyIn: APIKeyLocation
    public var oauth2: APIOAuth2Config

    public init(
        kind: Kind = .inherit,
        bearerToken: String = "",
        basicUsername: String = "",
        basicPassword: String = "",
        apiKeyName: String = "X-API-Key",
        apiKeyValue: String = "",
        apiKeyIn: APIKeyLocation = .header,
        oauth2: APIOAuth2Config = APIOAuth2Config()
    ) {
        self.kind = kind
        self.bearerToken = bearerToken
        self.basicUsername = basicUsername
        self.basicPassword = basicPassword
        self.apiKeyName = apiKeyName
        self.apiKeyValue = apiKeyValue
        self.apiKeyIn = apiKeyIn
        self.oauth2 = oauth2
    }

    enum CodingKeys: String, CodingKey {
        case kind, bearerToken, basicUsername, basicPassword, apiKeyName, apiKeyValue, apiKeyIn, oauth2
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .inherit
        self.bearerToken = try c.decodeIfPresent(String.self, forKey: .bearerToken) ?? ""
        self.basicUsername = try c.decodeIfPresent(String.self, forKey: .basicUsername) ?? ""
        self.basicPassword = try c.decodeIfPresent(String.self, forKey: .basicPassword) ?? ""
        self.apiKeyName = try c.decodeIfPresent(String.self, forKey: .apiKeyName) ?? "X-API-Key"
        self.apiKeyValue = try c.decodeIfPresent(String.self, forKey: .apiKeyValue) ?? ""
        self.apiKeyIn = try c.decodeIfPresent(APIKeyLocation.self, forKey: .apiKeyIn) ?? .header
        self.oauth2 = try c.decodeIfPresent(APIOAuth2Config.self, forKey: .oauth2) ?? APIOAuth2Config()
    }

    public static let none = APIAuthConfig(kind: .none)
    public static let inherit = APIAuthConfig(kind: .inherit)

    public static func == (lhs: APIAuthConfig, rhs: APIAuthConfig) -> Bool {
        guard lhs.kind == rhs.kind else { return false }
        switch lhs.kind {
        case .inherit, .none:
            return true
        case .bearer:
            return lhs.bearerToken == rhs.bearerToken
        case .basic:
            return lhs.basicUsername == rhs.basicUsername && lhs.basicPassword == rhs.basicPassword
        case .apiKey:
            return lhs.apiKeyName == rhs.apiKeyName && lhs.apiKeyValue == rhs.apiKeyValue && lhs.apiKeyIn == rhs.apiKeyIn
        case .oauth2:
            return lhs.oauth2.isSemanticallyEqual(to: rhs.oauth2)
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        switch kind {
        case .inherit, .none:
            break
        case .bearer:
            hasher.combine(bearerToken)
        case .basic:
            hasher.combine(basicUsername)
            hasher.combine(basicPassword)
        case .apiKey:
            hasher.combine(apiKeyName)
            hasher.combine(apiKeyValue)
            hasher.combine(apiKeyIn)
        case .oauth2:
            oauth2.hashSemantic(into: &hasher)
        }
    }
}

public struct APIBodyConfig: Codable, Equatable, Hashable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
        case none
        case json
        case raw
        case formURLEncoded
        case multipartFormData
        case graphql

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .none: return "None"
            case .json: return "JSON"
            case .raw: return "Raw"
            case .formURLEncoded: return "Form URL-Encoded"
            case .multipartFormData: return "Multipart Form"
            case .graphql: return "GraphQL"
            }
        }
    }

    public var mode: Mode
    public var rawText: String
    public var rawContentType: String
    public var formItems: [APIKeyValueItem]
    public var graphqlQuery: String
    public var graphqlVariables: String

    public init(
        mode: Mode = .none,
        rawText: String = "",
        rawContentType: String = "text/plain",
        formItems: [APIKeyValueItem] = [],
        graphqlQuery: String = "",
        graphqlVariables: String = "{}"
    ) {
        self.mode = mode
        self.rawText = rawText
        self.rawContentType = rawContentType
        self.formItems = formItems
        self.graphqlQuery = graphqlQuery
        self.graphqlVariables = graphqlVariables
    }
}

public struct APIAssertionRule: Identifiable, Codable, Equatable, Hashable, Sendable {
    public enum Target: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
        case statusCode
        case responseTimeMs
        case bodyContains
        case jsonPath
        case header

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .statusCode: return "Status Code"
            case .responseTimeMs: return "Response Time (ms)"
            case .bodyContains: return "Body Text"
            case .jsonPath: return "JSONPath"
            case .header: return "Header"
            }
        }
    }

    public enum OperatorKind: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
        case equals
        case notEquals
        case contains
        case lessThan
        case greaterThan
        case exists
        case matchesRegex

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .equals: return "equals"
            case .notEquals: return "not equals"
            case .contains: return "contains"
            case .lessThan: return "<"
            case .greaterThan: return ">"
            case .exists: return "exists"
            case .matchesRegex: return "matches regex"
            }
        }
    }

    public var id: UUID
    public var isEnabled: Bool
    public var name: String
    public var target: Target
    public var property: String
    public var op: OperatorKind
    public var expectedValue: String

    public init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        name: String = "",
        target: Target = .statusCode,
        property: String = "",
        op: OperatorKind = .equals,
        expectedValue: String = "200"
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.name = name
        self.target = target
        self.property = property
        self.op = op
        self.expectedValue = expectedValue
    }

    public var displayTitle: String {
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        switch target {
        case .statusCode:
            return "Status \(op.displayName) \(expectedValue)"
        case .responseTimeMs:
            return "Latency \(op.displayName) \(expectedValue)ms"
        case .bodyContains:
            return "Body \(op.displayName) \"\(expectedValue)\""
        case .jsonPath:
            return op == .exists ? "\(property) exists" : "\(property) \(op.displayName) \(expectedValue)"
        case .header:
            return op == .exists ? "Header \(property) exists" : "Header \(property) \(op.displayName) \(expectedValue)"
        }
    }
}

public struct APIVariableExtractor: Identifiable, Codable, Equatable, Hashable, Sendable {
    public enum Source: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
        case jsonPath
        case header
        case regex

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .jsonPath: return "JSONPath"
            case .header: return "Header"
            case .regex: return "Regex (Group 1)"
            }
        }
    }

    public enum Scope: String, Codable, CaseIterable, Identifiable, Equatable, Hashable, Sendable {
        case environment
        case collection

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .environment: return "Active Environment"
            case .collection: return "Collection"
            }
        }
    }

    public var id: UUID
    public var isEnabled: Bool
    public var source: Source
    public var expression: String
    public var targetVariableName: String
    public var scope: Scope

    public init(
        id: UUID = UUID(),
        isEnabled: Bool = true,
        source: Source = .jsonPath,
        expression: String = "$.id",
        targetVariableName: String = "",
        scope: Scope = .environment
    ) {
        self.id = id
        self.isEnabled = isEnabled
        self.source = source
        self.expression = expression
        self.targetVariableName = targetVariableName
        self.scope = scope
    }
}

public struct APIRequestItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var method: APIHTTPMethod
    public var url: String
    public var queryParams: [APIKeyValueItem]
    public var headers: [APIKeyValueItem]
    public var auth: APIAuthConfig
    public var body: APIBodyConfig
    public var assertions: [APIAssertionRule]
    public var extractors: [APIVariableExtractor]
    /// Preserves imported Postman/Insomnia pre-request scripts for lossless round-trip export.
    public var preRequestScript: String
    /// Preserves imported Postman/Insomnia post-response test scripts for lossless round-trip export.
    public var postResponseScript: String

    public init(
        id: UUID = UUID(),
        name: String = "New Request",
        description: String = "",
        method: APIHTTPMethod = .get,
        url: String = "",
        queryParams: [APIKeyValueItem] = [],
        headers: [APIKeyValueItem] = [],
        auth: APIAuthConfig = .inherit,
        body: APIBodyConfig = APIBodyConfig(),
        assertions: [APIAssertionRule] = [],
        extractors: [APIVariableExtractor] = [],
        preRequestScript: String = "",
        postResponseScript: String = ""
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.method = method
        self.url = url
        self.queryParams = queryParams
        self.headers = headers
        self.auth = auth
        self.body = body
        self.assertions = assertions
        self.extractors = extractors
        self.preRequestScript = preRequestScript
        self.postResponseScript = postResponseScript
    }
}

/// Represents a header inherited from an ancestor collection or folder along the hierarchy
/// (`Root Collection → Folder → Subfolder → Request`), including override attribution.
public struct APIInheritedHeader: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let item: APIKeyValueItem
    public let sourceName: String
    public let overriddenBy: String?

    public var isOverridden: Bool { overriddenBy != nil }

    public init(item: APIKeyValueItem, sourceName: String, overriddenBy: String? = nil) {
        self.id = "\(sourceName)::\(item.id.uuidString)"
        self.item = item
        self.sourceName = sourceName
        self.overriddenBy = overriddenBy
    }
}

public struct APIFolder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var auth: APIAuthConfig
    public var headers: [APIKeyValueItem]
    public var preRequestScript: String
    public var postResponseScript: String
    public var folders: [APIFolder]
    public var requests: [APIRequestItem]

    public init(
        id: UUID = UUID(),
        name: String = "New Folder",
        description: String = "",
        auth: APIAuthConfig = .inherit,
        headers: [APIKeyValueItem] = [],
        preRequestScript: String = "",
        postResponseScript: String = "",
        folders: [APIFolder] = [],
        requests: [APIRequestItem] = []
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.auth = auth
        self.headers = headers
        self.preRequestScript = preRequestScript
        self.postResponseScript = postResponseScript
        self.folders = folders
        self.requests = requests
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, auth, headers, preRequestScript, postResponseScript, folders, requests
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "New Folder"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        auth = try c.decodeIfPresent(APIAuthConfig.self, forKey: .auth) ?? .inherit
        headers = try c.decodeIfPresent([APIKeyValueItem].self, forKey: .headers) ?? []
        preRequestScript = try c.decodeIfPresent(String.self, forKey: .preRequestScript) ?? ""
        postResponseScript = try c.decodeIfPresent(String.self, forKey: .postResponseScript) ?? ""
        folders = try c.decodeIfPresent([APIFolder].self, forKey: .folders) ?? []
        requests = try c.decodeIfPresent([APIRequestItem].self, forKey: .requests) ?? []
    }

    public var totalRequestCount: Int {
        requests.count + folders.reduce(0) { $0 + $1.totalRequestCount }
    }

    public var enabledHeaderCount: Int {
        headers.filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    public var hasScripts: Bool {
        !preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func allFolderIDs() -> [UUID] {
        [id] + folders.flatMap { $0.allFolderIDs() }
    }

    public func flattenedRequests(inheritedAuth: APIAuthConfig) -> [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)] {
        let resolvedAuth = auth.kind == .inherit ? inheritedAuth : auth
        var list: [(APIRequestItem, APIAuthConfig, String)] = requests.map { req in
            let reqAuth = req.auth.kind == .inherit ? resolvedAuth : req.auth
            return (req, reqAuth, name)
        }
        for sub in folders {
            for entry in sub.flattenedRequests(inheritedAuth: resolvedAuth) {
                list.append((entry.request, entry.effectiveAuth, "\(name) / \(entry.folderPath)"))
            }
        }
        return list
    }

    public func request(withID targetID: UUID, inheritedAuth: APIAuthConfig) -> (request: APIRequestItem, effectiveAuth: APIAuthConfig)? {
        let resolvedAuth = auth.kind == .inherit ? inheritedAuth : auth
        if let req = requests.first(where: { $0.id == targetID }) {
            let reqAuth = req.auth.kind == .inherit ? resolvedAuth : req.auth
            return (req, reqAuth)
        }
        for sub in folders {
            if let found = sub.request(withID: targetID, inheritedAuth: resolvedAuth) {
                return found
            }
        }
        return nil
    }

    public func inheritedAuthContext(
        forFolderID targetID: UUID,
        parentAuth: APIAuthConfig,
        parentSource: String
    ) -> (auth: APIAuthConfig, sourceName: String)? {
        if id == targetID {
            return (parentAuth, parentSource)
        }
        let nextAuth = auth.kind == .inherit ? parentAuth : auth
        let nextSource = auth.kind == .inherit ? parentSource : "Folder \"\(name)\""
        for sub in folders {
            if let found = sub.inheritedAuthContext(forFolderID: targetID, parentAuth: nextAuth, parentSource: nextSource) {
                return found
            }
        }
        return nil
    }

    public func inheritedAuthContext(
        forRequestID targetID: UUID,
        parentAuth: APIAuthConfig,
        parentSource: String
    ) -> (auth: APIAuthConfig, sourceName: String)? {
        let nextAuth = auth.kind == .inherit ? parentAuth : auth
        let nextSource = auth.kind == .inherit ? parentSource : "Folder \"\(name)\""
        if requests.contains(where: { $0.id == targetID }) {
            return (nextAuth, nextSource)
        }
        for sub in folders {
            if let found = sub.inheritedAuthContext(forRequestID: targetID, parentAuth: nextAuth, parentSource: nextSource) {
                return found
            }
        }
        return nil
    }

    public func ancestorScripts(forRequestID targetID: UUID) -> (preScripts: [String], postScripts: [String])? {
        let pre = preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [preRequestScript]
        let post = postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [postResponseScript]
        if requests.contains(where: { $0.id == targetID }) {
            return (pre, post)
        }
        for sub in folders {
            if let child = sub.ancestorScripts(forRequestID: targetID) {
                return (pre + child.preScripts, post + child.postScripts)
            }
        }
        return nil
    }

    public func ancestorScriptUnits(forRequestID targetID: UUID) -> (preScripts: [APIScriptUnit], postScripts: [APIScriptUnit])? {
        let pre: [APIScriptUnit] = preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : [APIScriptUnit(sourceLabel: "Folder: \(name) (Pre-request)", code: preRequestScript, scopeName: name)]
        let post: [APIScriptUnit] = postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : [APIScriptUnit(sourceLabel: "Folder: \(name) (Post-response)", code: postResponseScript, scopeName: name)]
        if requests.contains(where: { $0.id == targetID }) {
            return (pre, post)
        }
        for sub in folders {
            if let child = sub.ancestorScriptUnits(forRequestID: targetID) {
                return (pre + child.preScripts, post + child.postScripts)
            }
        }
        return nil
    }

    public func folderPathComponents(forRequestID targetID: UUID) -> [String]? {
        if requests.contains(where: { $0.id == targetID }) {
            return [name]
        }
        for sub in folders {
            if let child = sub.folderPathComponents(forRequestID: targetID) {
                return [name] + child
            }
        }
        return nil
    }

    public func ancestorHeaderLayers(forFolderID targetID: UUID) -> [(sourceName: String, headers: [APIKeyValueItem])]? {
        if id == targetID { return [] }
        let ownLayer = ("Folder: \(name)", headers)
        for sub in folders {
            if let child = sub.ancestorHeaderLayers(forFolderID: targetID) {
                return [ownLayer] + child
            }
        }
        return nil
    }

    public func ancestorHeaderLayers(forRequestID targetID: UUID) -> [(sourceName: String, headers: [APIKeyValueItem])]? {
        let ownLayer = ("Folder: \(name)", headers)
        if requests.contains(where: { $0.id == targetID }) {
            return [ownLayer]
        }
        for sub in folders {
            if let child = sub.ancestorHeaderLayers(forRequestID: targetID) {
                return [ownLayer] + child
            }
        }
        return nil
    }

    public func ancestorPath(forFolderID targetID: UUID) -> [String]? {
        if id == targetID { return [name] }
        for sub in folders {
            if let path = sub.ancestorPath(forFolderID: targetID) {
                return [name] + path
            }
        }
        return nil
    }

    @discardableResult
    public mutating func updateFolder(_ updated: APIFolder) -> Bool {
        if id == updated.id {
            name = updated.name
            description = updated.description
            auth = updated.auth
            headers = updated.headers
            preRequestScript = updated.preRequestScript
            postResponseScript = updated.postResponseScript
            return true
        }
        for idx in folders.indices {
            if folders[idx].updateFolder(updated) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func updateRequest(_ updated: APIRequestItem) -> Bool {
        if let idx = requests.firstIndex(where: { $0.id == updated.id }) {
            requests[idx] = updated
            return true
        }
        for idx in folders.indices {
            if folders[idx].updateRequest(updated) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func removeRequest(id targetID: UUID) -> Bool {
        if let idx = requests.firstIndex(where: { $0.id == targetID }) {
            requests.remove(at: idx)
            return true
        }
        for idx in folders.indices {
            if folders[idx].removeRequest(id: targetID) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func appendRequest(_ request: APIRequestItem, toFolderID targetFolderID: UUID) -> Bool {
        if id == targetFolderID {
            requests.append(request)
            return true
        }
        for idx in folders.indices {
            if folders[idx].appendRequest(request, toFolderID: targetFolderID) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func appendFolder(_ folder: APIFolder, toFolderID targetFolderID: UUID) -> Bool {
        if id == targetFolderID {
            folders.append(folder)
            return true
        }
        for idx in folders.indices {
            if folders[idx].appendFolder(folder, toFolderID: targetFolderID) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func removeFolder(id targetID: UUID) -> Bool {
        if let idx = folders.firstIndex(where: { $0.id == targetID }) {
            folders.remove(at: idx)
            return true
        }
        for idx in folders.indices {
            if folders[idx].removeFolder(id: targetID) {
                return true
            }
        }
        return false
    }

    public func folder(withID targetID: UUID) -> APIFolder? {
        if id == targetID { return self }
        for sub in folders {
            if let found = sub.folder(withID: targetID) {
                return found
            }
        }
        return nil
    }

    @discardableResult
    public mutating func renameFolder(id targetID: UUID, newName: String) -> Bool {
        if id == targetID {
            name = newName
            return true
        }
        for idx in folders.indices {
            if folders[idx].renameFolder(id: targetID, newName: newName) {
                return true
            }
        }
        return false
    }
}

public struct APICollection: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String
    public var sourceFormat: APISourceFormat
    public var auth: APIAuthConfig
    public var headers: [APIKeyValueItem]
    public var variables: [APIKeyValueItem]
    public var preRequestScript: String
    public var postResponseScript: String
    public var pinnedEnvironmentID: UUID?
    public var folders: [APIFolder]
    public var requests: [APIRequestItem]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "New Collection",
        description: String = "",
        sourceFormat: APISourceFormat = .ceptra,
        auth: APIAuthConfig = .none,
        headers: [APIKeyValueItem] = [],
        variables: [APIKeyValueItem] = [],
        preRequestScript: String = "",
        postResponseScript: String = "",
        pinnedEnvironmentID: UUID? = nil,
        folders: [APIFolder] = [],
        requests: [APIRequestItem] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.sourceFormat = sourceFormat
        self.auth = auth
        self.headers = headers
        self.variables = variables
        self.preRequestScript = preRequestScript
        self.postResponseScript = postResponseScript
        self.pinnedEnvironmentID = pinnedEnvironmentID
        self.folders = folders
        self.requests = requests
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, sourceFormat, auth, headers, variables, preRequestScript, postResponseScript, pinnedEnvironmentID, folders, requests, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "New Collection"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        sourceFormat = try c.decodeIfPresent(APISourceFormat.self, forKey: .sourceFormat) ?? .ceptra
        auth = try c.decodeIfPresent(APIAuthConfig.self, forKey: .auth) ?? .none
        headers = try c.decodeIfPresent([APIKeyValueItem].self, forKey: .headers) ?? []
        variables = try c.decodeIfPresent([APIKeyValueItem].self, forKey: .variables) ?? []
        preRequestScript = try c.decodeIfPresent(String.self, forKey: .preRequestScript) ?? ""
        postResponseScript = try c.decodeIfPresent(String.self, forKey: .postResponseScript) ?? ""
        pinnedEnvironmentID = try c.decodeIfPresent(UUID.self, forKey: .pinnedEnvironmentID)
        folders = try c.decodeIfPresent([APIFolder].self, forKey: .folders) ?? []
        requests = try c.decodeIfPresent([APIRequestItem].self, forKey: .requests) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public var totalRequestCount: Int {
        requests.count + folders.reduce(0) { $0 + $1.totalRequestCount }
    }

    public var enabledHeaderCount: Int {
        headers.filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    public var hasScripts: Bool {
        !preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Merges header layers from outermost (`Root Collection`) to innermost (`Request`),
    /// using case-insensitive header name matching so child layers override parent layers.
    public static func mergeHeaderLayers(_ layers: [[APIKeyValueItem]]) -> [APIKeyValueItem] {
        var result: [APIKeyValueItem] = []
        var indexByLowerKey: [String: Int] = [:]
        for layer in layers {
            for item in layer where item.isEnabled {
                let trimmedKey = item.key.trimmingCharacters(in: .whitespaces)
                guard !trimmedKey.isEmpty else { continue }
                let lower = trimmedKey.lowercased()
                if let existingIdx = indexByLowerKey[lower] {
                    result[existingIdx] = item
                } else {
                    indexByLowerKey[lower] = result.count
                    result.append(item)
                }
            }
        }
        return result
    }

    private static func annotateInheritedLayers(
        _ ancestorLayers: [(sourceName: String, headers: [APIKeyValueItem])],
        childLayer: (sourceName: String, headers: [APIKeyValueItem])?
    ) -> [APIInheritedHeader] {
        var allLayers = ancestorLayers
        if let childLayer {
            allLayers.append(childLayer)
        }

        // For each ancestor entry, check whether any later layer (or later entry in same layer) overrides it
        var annotated: [APIInheritedHeader] = []
        for (layerIdx, layer) in ancestorLayers.enumerated() {
            for (itemIdx, item) in layer.headers.enumerated() where item.isEnabled {
                let key = item.key.trimmingCharacters(in: .whitespaces).lowercased()
                guard !key.isEmpty else { continue }

                var winnerSource: String? = nil
                // Later duplicate in the same layer
                if itemIdx + 1 < layer.headers.count {
                    for later in layer.headers[(itemIdx + 1)...] where later.isEnabled {
                        if later.key.trimmingCharacters(in: .whitespaces).lowercased() == key {
                            winnerSource = layer.sourceName
                        }
                    }
                }
                // Later layer (deeper folder or current request/folder)
                if layerIdx + 1 < allLayers.count {
                    for laterLayer in allLayers[(layerIdx + 1)...] {
                        for later in laterLayer.headers where later.isEnabled {
                            if later.key.trimmingCharacters(in: .whitespaces).lowercased() == key {
                                winnerSource = laterLayer.sourceName
                            }
                        }
                    }
                }

                annotated.append(APIInheritedHeader(item: item, sourceName: layer.sourceName, overriddenBy: winnerSource))
            }
        }
        return annotated
    }

    /// Returns annotated headers inherited by `targetID` folder from the root collection and any outer parent folders.
    public func inheritedHeaders(forFolderID targetID: UUID) -> [APIInheritedHeader] {
        let rootLayer = ("Collection: \(name)", headers)
        for folder in folders {
            if let subLayers = folder.ancestorHeaderLayers(forFolderID: targetID) {
                let ownHeaders = self.folder(withID: targetID)?.headers ?? []
                return Self.annotateInheritedLayers(
                    [rootLayer] + subLayers,
                    childLayer: ("This Folder", ownHeaders)
                )
            }
        }
        return []
    }

    /// Returns annotated headers inherited by `targetID` request along `Collection → Folder → Subfolder`.
    public func inheritedHeaders(forRequestID targetID: UUID) -> [APIInheritedHeader] {
        let rootLayer = ("Collection: \(name)", headers)
        let ownHeaders = request(withID: targetID)?.request.headers ?? []
        if requests.contains(where: { $0.id == targetID }) {
            return Self.annotateInheritedLayers([rootLayer], childLayer: ("Request", ownHeaders))
        }
        for folder in folders {
            if let subLayers = folder.ancestorHeaderLayers(forRequestID: targetID) {
                return Self.annotateInheritedLayers([rootLayer] + subLayers, childLayer: ("Request", ownHeaders))
            }
        }
        return Self.annotateInheritedLayers([rootLayer], childLayer: ("Request", ownHeaders))
    }

    /// Returns merged winning headers from ancestor layers only (`Collection → Folder → Subfolder`) for `targetID` request.
    public func inheritedEffectiveHeaders(forRequestID targetID: UUID) -> [APIKeyValueItem] {
        var layers: [[APIKeyValueItem]] = [headers]
        if !requests.contains(where: { $0.id == targetID }) {
            for folder in folders {
                if let subLayers = folder.ancestorHeaderLayers(forRequestID: targetID) {
                    layers.append(contentsOf: subLayers.map(\.headers))
                    break
                }
            }
        }
        return Self.mergeHeaderLayers(layers)
    }

    /// Returns the final effective headers for `targetID` request (`Collection → Folder → Subfolder → Request`).
    public func effectiveHeaders(forRequestID targetID: UUID) -> [APIKeyValueItem] {
        let ancestorMerged = inheritedEffectiveHeaders(forRequestID: targetID)
        let ownHeaders = request(withID: targetID)?.request.headers ?? []
        return Self.mergeHeaderLayers([ancestorMerged, ownHeaders])
    }

    public func allFolderIDs() -> [UUID] {
        folders.flatMap { $0.allFolderIDs() }
    }

    public func inheritedAuthContext(forFolderID targetID: UUID) -> (auth: APIAuthConfig, sourceName: String)? {
        let baseAuth = auth.kind == .inherit ? APIAuthConfig.none : auth
        let baseSource = "Collection \"\(name)\""
        for folder in folders {
            if let found = folder.inheritedAuthContext(forFolderID: targetID, parentAuth: baseAuth, parentSource: baseSource) {
                return found
            }
        }
        return nil
    }

    public func inheritedAuthContext(forRequestID targetID: UUID) -> (auth: APIAuthConfig, sourceName: String)? {
        let baseAuth = auth.kind == .inherit ? APIAuthConfig.none : auth
        let baseSource = "Collection \"\(name)\""
        if requests.contains(where: { $0.id == targetID }) {
            return (baseAuth, baseSource)
        }
        for folder in folders {
            if let found = folder.inheritedAuthContext(forRequestID: targetID, parentAuth: baseAuth, parentSource: baseSource) {
                return found
            }
        }
        return nil
    }

    public func ancestorScripts(forRequestID targetID: UUID) -> (preScripts: [String], postScripts: [String]) {
        let colPre = preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [preRequestScript]
        let colPost = postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [postResponseScript]
        if requests.contains(where: { $0.id == targetID }) {
            return (colPre, colPost)
        }
        for folder in folders {
            if let folderScripts = folder.ancestorScripts(forRequestID: targetID) {
                return (colPre + folderScripts.preScripts, colPost + folderScripts.postScripts)
            }
        }
        return (colPre, colPost)
    }

    public func ancestorScriptUnits(forRequestID targetID: UUID) -> (preScripts: [APIScriptUnit], postScripts: [APIScriptUnit]) {
        let colPre: [APIScriptUnit] = preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : [APIScriptUnit(sourceLabel: "Collection: \(name) (Pre-request)", code: preRequestScript, scopeName: name)]
        let colPost: [APIScriptUnit] = postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? []
            : [APIScriptUnit(sourceLabel: "Collection: \(name) (Post-response)", code: postResponseScript, scopeName: name)]
        if requests.contains(where: { $0.id == targetID }) {
            return (colPre, colPost)
        }
        for folder in folders {
            if let folderScripts = folder.ancestorScriptUnits(forRequestID: targetID) {
                return (colPre + folderScripts.preScripts, colPost + folderScripts.postScripts)
            }
        }
        return (colPre, colPost)
    }

    public func folderPath(forRequestID targetID: UUID) -> String {
        if requests.contains(where: { $0.id == targetID }) {
            return ""
        }
        for folder in folders {
            if let comps = folder.folderPathComponents(forRequestID: targetID) {
                return comps.joined(separator: " / ")
            }
        }
        return ""
    }

    public func ancestorPath(forFolderID targetID: UUID) -> [String] {
        for folder in folders {
            if let path = folder.ancestorPath(forFolderID: targetID) {
                return [name] + path
            }
        }
        return [name]
    }

    @discardableResult
    public mutating func updateFolder(_ updated: APIFolder) -> Bool {
        for idx in folders.indices {
            if folders[idx].updateFolder(updated) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    public func flattenedRequests() -> [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)] {
        let baseAuth = auth.kind == .inherit ? APIAuthConfig.none : auth
        var list: [(APIRequestItem, APIAuthConfig, String)] = requests.map { req in
            let reqAuth = req.auth.kind == .inherit ? baseAuth : req.auth
            return (req, reqAuth, "")
        }
        for folder in folders {
            list.append(contentsOf: folder.flattenedRequests(inheritedAuth: baseAuth))
        }
        return list
    }

    public func request(withID targetID: UUID) -> (request: APIRequestItem, effectiveAuth: APIAuthConfig)? {
        let baseAuth = auth.kind == .inherit ? APIAuthConfig.none : auth
        if let req = requests.first(where: { $0.id == targetID }) {
            let reqAuth = req.auth.kind == .inherit ? baseAuth : req.auth
            return (req, reqAuth)
        }
        for folder in folders {
            if let found = folder.request(withID: targetID, inheritedAuth: baseAuth) {
                return found
            }
        }
        return nil
    }

    public func folder(withID targetID: UUID) -> APIFolder? {
        for folder in folders {
            if let found = folder.folder(withID: targetID) {
                return found
            }
        }
        return nil
    }

    @discardableResult
    public mutating func updateRequest(_ updated: APIRequestItem) -> Bool {
        if let idx = requests.firstIndex(where: { $0.id == updated.id }) {
            requests[idx] = updated
            updatedAt = Date()
            return true
        }
        for idx in folders.indices {
            if folders[idx].updateRequest(updated) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func removeRequest(id targetID: UUID) -> Bool {
        if let idx = requests.firstIndex(where: { $0.id == targetID }) {
            requests.remove(at: idx)
            updatedAt = Date()
            return true
        }
        for idx in folders.indices {
            if folders[idx].removeRequest(id: targetID) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func appendRequest(_ request: APIRequestItem, toFolderID folderID: UUID?) -> Bool {
        guard let folderID else {
            requests.append(request)
            updatedAt = Date()
            return true
        }
        for idx in folders.indices {
            if folders[idx].appendRequest(request, toFolderID: folderID) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func appendFolder(_ folder: APIFolder, toFolderID parentID: UUID?) -> Bool {
        guard let parentID else {
            folders.append(folder)
            updatedAt = Date()
            return true
        }
        for idx in folders.indices {
            if folders[idx].appendFolder(folder, toFolderID: parentID) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func removeFolder(id targetID: UUID) -> Bool {
        if let idx = folders.firstIndex(where: { $0.id == targetID }) {
            folders.remove(at: idx)
            updatedAt = Date()
            return true
        }
        for idx in folders.indices {
            if folders[idx].removeFolder(id: targetID) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    @discardableResult
    public mutating func renameFolder(id targetID: UUID, newName: String) -> Bool {
        for idx in folders.indices {
            if folders[idx].renameFolder(id: targetID, newName: newName) {
                updatedAt = Date()
                return true
            }
        }
        return false
    }

    public mutating func setVariable(key: String, value: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Update the last enabled row (which wins during variable merge) before falling back to a disabled row
        if let idx = variables.lastIndex(where: { $0.isEnabled && $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed })
            ?? variables.lastIndex(where: { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }) {
            variables[idx].key = trimmed
            variables[idx].value = value
            variables[idx].isEnabled = true
        } else {
            variables.append(APIKeyValueItem(key: trimmed, value: value))
        }
        updatedAt = Date()
    }
    public mutating func unsetVariable(key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        variables.removeAll { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }
        updatedAt = Date()
    }
}

public struct APIEnvironmentVariable: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var key: String
    /// Shared/default value exported to teammates (when not secret).
    public var initialValue: String
    /// Local override value used during execution (takes precedence over `initialValue`).
    public var currentValue: String
    public var isEnabled: Bool
    public var isSecret: Bool

    public init(
        id: UUID = UUID(),
        key: String = "",
        initialValue: String = "",
        currentValue: String? = nil,
        isEnabled: Bool = true,
        isSecret: Bool = false
    ) {
        self.id = id
        self.key = key
        self.initialValue = initialValue
        self.currentValue = currentValue ?? initialValue
        self.isEnabled = isEnabled
        self.isSecret = isSecret
    }

    public var effectiveValue: String {
        currentValue.isEmpty ? initialValue : currentValue
    }
}

public struct APIEnvironment: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var sourceFormat: APISourceFormat
    public var variables: [APIEnvironmentVariable]
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String = "Default Environment",
        sourceFormat: APISourceFormat = .ceptra,
        variables: [APIEnvironmentVariable] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.sourceFormat = sourceFormat
        self.variables = variables
        self.updatedAt = updatedAt
    }

    public mutating func setVariable(key: String, value: String, isSecret: Bool = false) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let idx = variables.lastIndex(where: { $0.isEnabled && $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed })
            ?? variables.lastIndex(where: { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }) {
            variables[idx].key = trimmed
            variables[idx].currentValue = value
            variables[idx].isEnabled = true
        } else {
            variables.append(APIEnvironmentVariable(key: trimmed, initialValue: isSecret ? "" : value, currentValue: value, isEnabled: true, isSecret: isSecret))
        }
        updatedAt = Date()
    }
    public mutating func unsetVariable(key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        variables.removeAll { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed }
        updatedAt = Date()
    }
}

public struct APICookieItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public var domain: String
    public var path: String
    public var attributes: String

    public init(
        id: UUID = UUID(),
        name: String,
        value: String,
        domain: String = "",
        path: String = "/",
        attributes: String = ""
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.attributes = attributes
    }
}

public struct APIAssertionResult: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let title: String
    public let passed: Bool
    public let expected: String?
    public let actual: String?
    public let message: String?

    public init(
        id: UUID = UUID(),
        title: String,
        passed: Bool,
        expected: String? = nil,
        actual: String? = nil,
        message: String? = nil
    ) {
        self.id = id
        self.title = title
        self.passed = passed
        self.expected = expected
        self.actual = actual
        self.message = message
    }
}

public struct APIScriptLogEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    public enum Level: String, Codable, Equatable, Hashable, Sendable {
        case log
        case info
        case warn
        case error
    }

    public let id: UUID
    public let level: Level
    public let source: String
    public let message: String
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        level: Level = .log,
        source: String = "Script",
        message: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.level = level
        self.source = source
        self.message = message
        self.timestamp = timestamp
    }
}

public struct APIExecutionResult: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let requestID: UUID
    public let requestName: String
    public let folderPath: String
    public let method: APIHTTPMethod
    public let resolvedURL: String
    public let requestHeaders: [String: String]
    public let requestBody: String?
    public let statusCode: Int?
    public let statusText: String?
    public let responseHeaders: [APIKeyValueItem]
    public let cookies: [APICookieItem]
    public let responseBody: String
    public let prettyResponseBody: String
    public let responseBodyByteCount: Int
    public let isBinaryResponse: Bool
    public let durationMs: Int
    public let timings: TimeTravelNetworkTimings?
    public let assertionResults: [APIAssertionResult]
    public let extractedVariables: [String: String]
    public let environmentUpdates: [String: String]
    public let environmentUnsets: [String]
    public let collectionUpdates: [String: String]
    public let collectionUnsets: [String]
    public let scriptLogs: [APIScriptLogEntry]
    public let isSkipped: Bool
    public let hasNextRequestOverride: Bool
    public let nextRequestOverride: String?
    public let errorMessage: String?
    public let startedAt: Date
    public let finishedAt: Date

    public init(
        id: UUID = UUID(),
        requestID: UUID,
        requestName: String,
        folderPath: String = "",
        method: APIHTTPMethod,
        resolvedURL: String,
        requestHeaders: [String: String] = [:],
        requestBody: String? = nil,
        statusCode: Int? = nil,
        statusText: String? = nil,
        responseHeaders: [APIKeyValueItem] = [],
        cookies: [APICookieItem] = [],
        responseBody: String = "",
        prettyResponseBody: String = "",
        responseBodyByteCount: Int = 0,
        isBinaryResponse: Bool = false,
        durationMs: Int = 0,
        timings: TimeTravelNetworkTimings? = nil,
        assertionResults: [APIAssertionResult] = [],
        extractedVariables: [String: String] = [:],
        environmentUpdates: [String: String] = [:],
        environmentUnsets: [String] = [],
        collectionUpdates: [String: String] = [:],
        collectionUnsets: [String] = [],
        scriptLogs: [APIScriptLogEntry] = [],
        isSkipped: Bool = false,
        hasNextRequestOverride: Bool = false,
        nextRequestOverride: String? = nil,
        errorMessage: String? = nil,
        startedAt: Date = Date(),
        finishedAt: Date = Date()
    ) {
        self.id = id
        self.requestID = requestID
        self.requestName = requestName
        self.folderPath = folderPath
        self.method = method
        self.resolvedURL = resolvedURL
        self.requestHeaders = requestHeaders
        self.requestBody = requestBody
        self.statusCode = statusCode
        self.statusText = statusText
        self.responseHeaders = responseHeaders
        self.cookies = cookies
        self.responseBody = responseBody
        self.prettyResponseBody = prettyResponseBody
        self.responseBodyByteCount = responseBodyByteCount
        self.isBinaryResponse = isBinaryResponse
        self.durationMs = durationMs
        self.timings = timings
        self.assertionResults = assertionResults
        self.extractedVariables = extractedVariables
        self.environmentUpdates = environmentUpdates
        self.environmentUnsets = environmentUnsets
        self.collectionUpdates = collectionUpdates
        self.collectionUnsets = collectionUnsets
        self.scriptLogs = scriptLogs
        self.isSkipped = isSkipped
        self.hasNextRequestOverride = hasNextRequestOverride
        self.nextRequestOverride = nextRequestOverride
        self.errorMessage = errorMessage
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, requestID, requestName, folderPath, method, resolvedURL, requestHeaders, requestBody
        case statusCode, statusText, responseHeaders, cookies, responseBody, prettyResponseBody
        case responseBodyByteCount, isBinaryResponse, durationMs, timings, assertionResults
        case extractedVariables, environmentUpdates, environmentUnsets, collectionUpdates
        case collectionUnsets, scriptLogs, isSkipped, hasNextRequestOverride, nextRequestOverride
        case errorMessage, startedAt, finishedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        requestID = try c.decode(UUID.self, forKey: .requestID)
        requestName = try c.decode(String.self, forKey: .requestName)
        folderPath = try c.decodeIfPresent(String.self, forKey: .folderPath) ?? ""
        method = try c.decode(APIHTTPMethod.self, forKey: .method)
        resolvedURL = try c.decode(String.self, forKey: .resolvedURL)
        requestHeaders = try c.decodeIfPresent([String: String].self, forKey: .requestHeaders) ?? [:]
        requestBody = try c.decodeIfPresent(String.self, forKey: .requestBody)
        statusCode = try c.decodeIfPresent(Int.self, forKey: .statusCode)
        statusText = try c.decodeIfPresent(String.self, forKey: .statusText)
        responseHeaders = try c.decodeIfPresent([APIKeyValueItem].self, forKey: .responseHeaders) ?? []
        cookies = try c.decodeIfPresent([APICookieItem].self, forKey: .cookies) ?? []
        responseBody = try c.decodeIfPresent(String.self, forKey: .responseBody) ?? ""
        prettyResponseBody = try c.decodeIfPresent(String.self, forKey: .prettyResponseBody) ?? ""
        responseBodyByteCount = try c.decodeIfPresent(Int.self, forKey: .responseBodyByteCount) ?? 0
        isBinaryResponse = try c.decodeIfPresent(Bool.self, forKey: .isBinaryResponse) ?? false
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs) ?? 0
        timings = try c.decodeIfPresent(TimeTravelNetworkTimings.self, forKey: .timings)
        assertionResults = try c.decodeIfPresent([APIAssertionResult].self, forKey: .assertionResults) ?? []
        extractedVariables = try c.decodeIfPresent([String: String].self, forKey: .extractedVariables) ?? [:]
        environmentUpdates = try c.decodeIfPresent([String: String].self, forKey: .environmentUpdates) ?? [:]
        environmentUnsets = try c.decodeIfPresent([String].self, forKey: .environmentUnsets) ?? []
        collectionUpdates = try c.decodeIfPresent([String: String].self, forKey: .collectionUpdates) ?? [:]
        collectionUnsets = try c.decodeIfPresent([String].self, forKey: .collectionUnsets) ?? []
        scriptLogs = try c.decodeIfPresent([APIScriptLogEntry].self, forKey: .scriptLogs) ?? []
        isSkipped = try c.decodeIfPresent(Bool.self, forKey: .isSkipped) ?? false
        hasNextRequestOverride = try c.decodeIfPresent(Bool.self, forKey: .hasNextRequestOverride) ?? false
        nextRequestOverride = try c.decodeIfPresent(String.self, forKey: .nextRequestOverride)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt) ?? Date()
    }

    public var allAssertionsPassed: Bool {
        assertionResults.allSatisfy(\.passed)
    }

    public var isSuccess: Bool {
        guard !isSkipped else { return false }
        guard errorMessage == nil else { return false }
        if !assertionResults.isEmpty {
            return allAssertionsPassed
        }
        guard let statusCode else { return false }
        return (200..<400).contains(statusCode)
    }

    public func appendingLog(_ entry: APIScriptLogEntry) -> APIExecutionResult {
        APIExecutionResult(
            id: id,
            requestID: requestID,
            requestName: requestName,
            folderPath: folderPath,
            method: method,
            resolvedURL: resolvedURL,
            requestHeaders: requestHeaders,
            requestBody: requestBody,
            statusCode: statusCode,
            statusText: statusText,
            responseHeaders: responseHeaders,
            cookies: cookies,
            responseBody: responseBody,
            prettyResponseBody: prettyResponseBody,
            responseBodyByteCount: responseBodyByteCount,
            isBinaryResponse: isBinaryResponse,
            durationMs: durationMs,
            timings: timings,
            assertionResults: assertionResults,
            extractedVariables: extractedVariables,
            environmentUpdates: environmentUpdates,
            environmentUnsets: environmentUnsets,
            collectionUpdates: collectionUpdates,
            collectionUnsets: collectionUnsets,
            scriptLogs: scriptLogs + [entry],
            isSkipped: isSkipped,
            hasNextRequestOverride: hasNextRequestOverride,
            nextRequestOverride: nextRequestOverride,
            errorMessage: errorMessage,
            startedAt: startedAt,
            finishedAt: finishedAt
        )
    }
}

public enum APIRunResultFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case passed = "Passed"
    case failed = "Failed"
    case skipped = "Skipped"
    public var id: String { rawValue }
}

public enum APIRunResultSort: String, CaseIterable, Identifiable, Sendable {
    case executionOrder = "Execution Order"
    case slowestFirst = "Slowest First"
    case statusFirst = "Failures First"
    public var id: String { rawValue }
}

public struct APICollectionRunDiff: Equatable, Sendable {
    public let previousRunID: UUID
    public let durationDeltaMs: Int
    public let passRateDelta: Double
    public let newlyFailedRequests: [String]
    public let newlyFixedRequests: [String]
    public let statusChanges: [(requestName: String, from: Int?, to: Int?)]

    public static func == (lhs: APICollectionRunDiff, rhs: APICollectionRunDiff) -> Bool {
        lhs.previousRunID == rhs.previousRunID
            && lhs.durationDeltaMs == rhs.durationDeltaMs
            && abs(lhs.passRateDelta - rhs.passRateDelta) < 0.001
            && lhs.newlyFailedRequests == rhs.newlyFailedRequests
            && lhs.newlyFixedRequests == rhs.newlyFixedRequests
            && lhs.statusChanges.count == rhs.statusChanges.count
            && zip(lhs.statusChanges, rhs.statusChanges).allSatisfy { $0.requestName == $1.requestName && $0.from == $1.from && $0.to == $1.to }
    }
}

public struct APICollectionRunTrend: Equatable, Sendable {
    public let totalRuns: Int
    public let passingRuns: Int
    public let averagePassRate: Double
    public let averageDurationMs: Int
    public let fastestDurationMs: Int
    public let slowestDurationMs: Int
}

public enum APICollectionRunAnalytics {
    public static func diff(current: APICollectionRunSummary, previous: APICollectionRunSummary) -> APICollectionRunDiff {
        var prevByKey: [String: APIExecutionResult] = [:]
        for r in previous.results {
            prevByKey[r.requestID.uuidString] = r
            prevByKey["name:\(r.requestName)"] = r
        }

        var newlyFailed: [String] = []
        var newlyFixed: [String] = []
        var statusChanges: [(requestName: String, from: Int?, to: Int?)] = []
        var seenFailed: Set<String> = []
        var seenFixed: Set<String> = []

        for r in current.results {
            guard let prev = prevByKey[r.requestID.uuidString] ?? prevByKey["name:\(r.requestName)"] else { continue }
            let curFailed = !r.isSkipped && !r.isSuccess
            let prevFailed = !prev.isSkipped && !prev.isSuccess
            if curFailed && !prevFailed && seenFailed.insert(r.requestName).inserted {
                newlyFailed.append(r.requestName)
            } else if !curFailed && !r.isSkipped && prevFailed && seenFixed.insert(r.requestName).inserted {
                newlyFixed.append(r.requestName)
            }
            if r.statusCode != prev.statusCode {
                statusChanges.append((r.requestName, prev.statusCode, r.statusCode))
            }
        }

        return APICollectionRunDiff(
            previousRunID: previous.id,
            durationDeltaMs: current.totalDurationMs - previous.totalDurationMs,
            passRateDelta: current.passRate - previous.passRate,
            newlyFailedRequests: newlyFailed,
            newlyFixedRequests: newlyFixed,
            statusChanges: statusChanges
        )
    }

    public static func trend(for runs: [APICollectionRunSummary]) -> APICollectionRunTrend {
        guard !runs.isEmpty else {
            return APICollectionRunTrend(totalRuns: 0, passingRuns: 0, averagePassRate: 0, averageDurationMs: 0, fastestDurationMs: 0, slowestDurationMs: 0)
        }
        let passing = runs.filter { $0.failedCount == 0 && $0.totalCount > 0 }.count
        let avgPass = runs.reduce(0.0) { $0 + $1.passRate } / Double(runs.count)
        let durations = runs.map(\.totalDurationMs)
        let avgDur = durations.reduce(0, +) / max(1, durations.count)
        return APICollectionRunTrend(
            totalRuns: runs.count,
            passingRuns: passing,
            averagePassRate: avgPass,
            averageDurationMs: avgDur,
            fastestDurationMs: durations.min() ?? 0,
            slowestDurationMs: durations.max() ?? 0
        )
    }

    public static func filterAndSort(
        _ results: [APIExecutionResult],
        filter: APIRunResultFilter,
        sort: APIRunResultSort = .executionOrder,
        query: String = ""
    ) -> [APIExecutionResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out = results.filter { item in
            switch filter {
            case .all: break
            case .passed: if item.isSkipped || !item.isSuccess { return false }
            case .failed: if item.isSkipped || item.isSuccess { return false }
            case .skipped: if !item.isSkipped { return false }
            }
            guard !trimmed.isEmpty else { return true }
            if item.requestName.lowercased().contains(trimmed) { return true }
            if item.folderPath.lowercased().contains(trimmed) { return true }
            if item.resolvedURL.lowercased().contains(trimmed) { return true }
            if item.method.rawValue.lowercased().contains(trimmed) { return true }
            if let code = item.statusCode, String(code).contains(trimmed) { return true }
            if item.errorMessage?.lowercased().contains(trimmed) == true { return true }
            return false
        }

        switch sort {
        case .executionOrder:
            break
        case .slowestFirst:
            out.sort { $0.durationMs > $1.durationMs }
        case .statusFirst:
            func rank(_ r: APIExecutionResult) -> Int {
                if !r.isSkipped && !r.isSuccess { return 0 }
                if r.isSkipped { return 1 }
                return 2
            }
            out.sort { rank($0) < rank($1) }
        }
        return out
    }
}

public struct APICollectionRunSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let collectionID: UUID
    public let folderID: UUID?
    public let collectionName: String
    public let environmentName: String?
    public let startedAt: Date
    public let finishedAt: Date
    public let results: [APIExecutionResult]

    public init(
        id: UUID = UUID(),
        collectionID: UUID,
        folderID: UUID? = nil,
        collectionName: String,
        environmentName: String? = nil,
        startedAt: Date,
        finishedAt: Date,
        results: [APIExecutionResult]
    ) {
        self.id = id
        self.collectionID = collectionID
        self.folderID = folderID
        self.collectionName = collectionName
        self.environmentName = environmentName
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.results = results
    }

    private enum CodingKeys: String, CodingKey {
        case id, collectionID, folderID, collectionName, environmentName, startedAt, finishedAt, results
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        collectionID = try c.decode(UUID.self, forKey: .collectionID)
        folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        collectionName = try c.decode(String.self, forKey: .collectionName)
        environmentName = try c.decodeIfPresent(String.self, forKey: .environmentName)
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt) ?? startedAt
        results = try c.decodeIfPresent([APIExecutionResult].self, forKey: .results) ?? []
    }

    public var totalCount: Int { results.count }
    public var passedCount: Int { results.filter { !$0.isSkipped && $0.isSuccess }.count }
    public var skippedCount: Int { results.filter(\.isSkipped).count }
    public var failedCount: Int { results.filter { !$0.isSkipped && !$0.isSuccess }.count }
    public var totalDurationMs: Int { results.reduce(0) { $0 + $1.durationMs } }
    public var totalAssertionsPassed: Int { results.flatMap(\.assertionResults).filter(\.passed).count }
    public var totalAssertionsFailed: Int { results.flatMap(\.assertionResults).filter { !$0.passed }.count }
    public var totalAssertionsCount: Int { totalAssertionsPassed + totalAssertionsFailed }
    public var totalBytesReceived: Int { results.reduce(0) { $0 + $1.responseBodyByteCount } }
    public var allPassed: Bool { failedCount == 0 && totalCount > 0 }

    public var passRate: Double {
        let evaluated = passedCount + failedCount
        guard evaluated > 0 else { return totalCount > 0 ? 100.0 : 0.0 }
        return (Double(passedCount) / Double(evaluated)) * 100.0
    }

    public var avgDurationMs: Int {
        let executed = results.filter { !$0.isSkipped }
        guard !executed.isEmpty else { return 0 }
        return executed.reduce(0) { $0 + $1.durationMs } / executed.count
    }

    public var p95DurationMs: Int {
        let sorted = results.filter { !$0.isSkipped }.map(\.durationMs).sorted()
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1))
        return sorted[idx]
    }

    public var status: ExecutionStatus {
        if failedCount > 0 { return .failed }
        if passedCount > 0 { return .passed }
        if skippedCount > 0 { return .skipped }
        return .idle
    }

    /// Converts this API Collection Run into Ceptra's native Time-Travel Replay Report & Trace Bundle
    /// so users can inspect it in Replay Inspector or export a standalone interactive HTML Replay report.
    public func toTimeTravelReport(projectPath: String, projectName: String) -> (TestRunReport, TimeTravelTraceBundle) {
        let sensitiveHeaderRegex = try? NSRegularExpression(
            pattern: "^(authorization|proxy-authorization|cookie|set-cookie|x-api-key|api-key|x-auth-token|x-access-token)$",
            options: [.caseInsensitive]
        )

        func redact(_ headers: [String: String]) -> [String: String] {
            var out: [String: String] = [:]
            for (k, v) in headers {
                let range = NSRange(location: 0, length: (k as NSString).length)
                if sensitiveHeaderRegex?.firstMatch(in: k, range: range) != nil {
                    out[k] = "[REDACTED]"
                } else {
                    out[k] = v
                }
            }
            return out
        }

        let scenarios: [ExecutedScenarioRecord] = results.map { res in
            let reqID = UUID().uuidString
            var resHeaderDict: [String: String] = [:]
            for h in res.responseHeaders {
                resHeaderDict[h.key] = h.value
            }

            let netEntry = TimeTravelNetworkEntry(
                id: reqID,
                method: res.method.rawValue,
                url: res.resolvedURL,
                resourceType: "api",
                source: "rest",
                status: res.statusCode,
                statusText: res.statusText,
                startedAt: res.startedAt,
                durationMs: res.durationMs,
                requestSizeBytes: res.requestBody?.utf8.count,
                responseSizeBytes: res.responseBodyByteCount,
                timings: res.timings,
                requestHeaders: redact(res.requestHeaders),
                responseHeaders: redact(resHeaderDict),
                requestBody: res.requestBody,
                responseBody: res.isBinaryResponse ? nil : res.responseBody,
                errorText: res.errorMessage
            )

            var steps: [ExecutedStepRecord] = [
                ExecutedStepRecord(
                    text: res.isSkipped ? "Skipped: \(res.method.rawValue) \(res.resolvedURL)" : "\(res.method.rawValue) \(res.resolvedURL)",
                    depth: 0,
                    status: res.isSkipped ? .skipped : ((res.errorMessage == nil && (res.statusCode ?? 500) < 500) ? .passed : .failed),
                    durationMs: res.durationMs,
                    startedAt: res.startedAt,
                    finishedAt: res.finishedAt,
                    errorMessage: res.errorMessage,
                    diagnostics: res.isSkipped ? nil : TimeTravelStepDiagnostics(networkRequests: [netEntry])
                )
            ]

            for assertion in res.assertionResults {
                steps.append(ExecutedStepRecord(
                    text: assertion.title,
                    depth: 0,
                    status: assertion.passed ? .passed : .failed,
                    durationMs: 0,
                    startedAt: res.finishedAt,
                    finishedAt: res.finishedAt,
                    errorMessage: assertion.passed ? nil : (assertion.message ?? "Assertion failed"),
                    diagnostics: TimeTravelStepDiagnostics(
                        assertion: TimeTravelAssertionRecord(
                            method: assertion.title,
                            passed: assertion.passed,
                            expected: assertion.expected,
                            actual: assertion.actual,
                            message: assertion.message,
                            relatedRequestId: reqID
                        )
                    )
                ))
            }

            let feature = res.folderPath.isEmpty ? collectionName : "\(collectionName) › \(res.folderPath)"
            let firstFailure = res.errorMessage ?? res.assertionResults.first(where: { !$0.passed })?.message
            return ExecutedScenarioRecord(
                featureTitle: feature,
                scenarioTitle: res.requestName,
                status: res.isSkipped ? .skipped : (res.isSuccess ? .passed : .failed),
                durationMs: res.durationMs,
                startedAt: res.startedAt,
                finishedAt: res.finishedAt,
                tags: ["@api"],
                steps: steps,
                errorMessage: firstFailure
            )
        }

        let skippedSuffix = skippedCount > 0 ? ", \(skippedCount) skipped" : ""
        let summaryLine = "\(collectionName): \(passedCount) passed, \(failedCount) failed\(skippedSuffix) in \(totalDurationMs)ms"
        let report = TestRunReport(
            projectPath: projectPath,
            projectName: projectName,
            label: "API Collection · \(collectionName)",
            commandLine: "Ceptra API Studio · \(collectionName)" + (environmentName.map { " (\($0))" } ?? ""),
            startedAt: startedAt,
            finishedAt: finishedAt,
            exitCode: failedCount == 0 ? 0 : 1,
            passedCount: passedCount,
            failedCount: failedCount,
            skippedCount: skippedCount,
            durationMs: totalDurationMs,
            scenarios: scenarios,
            rawOutput: summaryLine
        )
        let bundle = TimeTravelTraceBundle(reportID: report.id, scenarios: scenarios)
        return (report, bundle)
    }
}

public enum APIStudioTabTarget: Codable, Equatable, Hashable, Sendable {
    case collection(UUID)
    case folder(collectionID: UUID, folderID: UUID)
    case request(collectionID: UUID, requestID: UUID)

    public var collectionID: UUID {
        switch self {
        case .collection(let cid): return cid
        case .folder(let cid, _): return cid
        case .request(let cid, _): return cid
        }
    }

    public var folderID: UUID? {
        if case .folder(_, let fid) = self { return fid }
        return nil
    }

    public var requestID: UUID? {
        if case .request(_, let rid) = self { return rid }
        return nil
    }

    public var stableKey: String {
        switch self {
        case .collection(let cid): return "col:\(cid.uuidString)"
        case .folder(let cid, let fid): return "fld:\(cid.uuidString):\(fid.uuidString)"
        case .request(let cid, let rid): return "req:\(cid.uuidString):\(rid.uuidString)"
        }
    }
}

public struct APIStudioTab: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var target: APIStudioTabTarget
    public var requestSubTabRaw: String
    public var responseSubTabRaw: String

    public init(
        id: UUID = UUID(),
        target: APIStudioTabTarget,
        requestSubTabRaw: String = "Params",
        responseSubTabRaw: String = "Body"
    ) {
        self.id = id
        self.target = target
        self.requestSubTabRaw = requestSubTabRaw
        self.responseSubTabRaw = responseSubTabRaw
    }

    private enum CodingKeys: String, CodingKey {
        case id, target, requestSubTabRaw, responseSubTabRaw
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        target = try c.decode(APIStudioTabTarget.self, forKey: .target)
        requestSubTabRaw = try c.decodeIfPresent(String.self, forKey: .requestSubTabRaw) ?? "Params"
        responseSubTabRaw = try c.decodeIfPresent(String.self, forKey: .responseSubTabRaw) ?? "Body"
    }
}

public struct APIStudioTabDisplayInfo: Equatable, Hashable, Sendable {
    public let title: String
    public let relativePath: String
    public let method: APIHTTPMethod?

    public init(title: String, relativePath: String, method: APIHTTPMethod? = nil) {
        self.title = title
        self.relativePath = relativePath
        self.method = method
    }
}

public enum APIStudioTabManager {
    public static func isValid(target: APIStudioTabTarget, in collections: [APICollection]) -> Bool {
        guard let col = collections.first(where: { $0.id == target.collectionID }) else { return false }
        switch target {
        case .collection:
            return true
        case .folder(_, let fid):
            return col.folder(withID: fid) != nil
        case .request(_, let rid):
            return col.request(withID: rid) != nil
        }
    }

    public static func displayInfo(for target: APIStudioTabTarget, in collections: [APICollection]) -> APIStudioTabDisplayInfo? {
        guard let col = collections.first(where: { $0.id == target.collectionID }) else { return nil }
        switch target {
        case .collection:
            return APIStudioTabDisplayInfo(title: col.name, relativePath: col.name, method: nil)
        case .folder(_, let fid):
            guard let folder = col.folder(withID: fid) else { return nil }
            let path = col.ancestorPath(forFolderID: fid).joined(separator: "/")
            return APIStudioTabDisplayInfo(title: folder.name, relativePath: path, method: nil)
        case .request(_, let rid):
            guard let found = col.request(withID: rid) else { return nil }
            let folderPath = col.folderPath(forRequestID: rid)
            let parts = [col.name]
                + (folderPath.isEmpty ? [] : folderPath.components(separatedBy: " / "))
                + [found.request.name]
            return APIStudioTabDisplayInfo(
                title: found.request.name,
                relativePath: parts.joined(separator: "/"),
                method: found.request.method
            )
        }
    }

    /// Removes tabs whose target no longer exists in `collections`, deduplicates by `target`,
    /// and ensures `activeTabID` points to a surviving tab (if any remain).
    public static func sanitizedTabs(
        _ tabs: [APIStudioTab],
        activeTabID: UUID?,
        collections: [APICollection]
    ) -> (tabs: [APIStudioTab], activeTabID: UUID?) {
        var surviving: [APIStudioTab] = []
        var seenTargets: Set<APIStudioTabTarget> = []
        var oldActiveIdx: Int? = nil

        for (idx, tab) in tabs.enumerated() {
            if tab.id == activeTabID { oldActiveIdx = idx }
            guard isValid(target: tab.target, in: collections),
                  seenTargets.insert(tab.target).inserted else { continue }
            surviving.append(tab)
        }

        let resolvedActive: UUID?
        if let activeTabID, surviving.contains(where: { $0.id == activeTabID }) {
            resolvedActive = activeTabID
        } else if let oldActiveIdx, !surviving.isEmpty {
            let clamped = min(max(0, oldActiveIdx - 1), surviving.count - 1)
            resolvedActive = surviving[clamped].id
        } else {
            resolvedActive = surviving.first?.id
        }
        return (surviving, resolvedActive)
    }
}

public struct APIStudioWorkspaceData: Codable, Equatable, Sendable {
    public var version: Int
    public var collections: [APICollection]
    public var environments: [APIEnvironment]
    public var activeEnvironmentID: UUID?
    public var openTabs: [APIStudioTab]
    public var activeTabID: UUID?

    public init(
        version: Int = 1,
        collections: [APICollection] = [],
        environments: [APIEnvironment] = [],
        activeEnvironmentID: UUID? = nil,
        openTabs: [APIStudioTab] = [],
        activeTabID: UUID? = nil
    ) {
        self.version = version
        self.collections = collections
        self.environments = environments
        self.activeEnvironmentID = activeEnvironmentID
        self.openTabs = openTabs
        self.activeTabID = activeTabID
    }

    private enum CodingKeys: String, CodingKey {
        case version, collections, environments, activeEnvironmentID, openTabs, activeTabID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        collections = try c.decodeIfPresent([APICollection].self, forKey: .collections) ?? []
        environments = try c.decodeIfPresent([APIEnvironment].self, forKey: .environments) ?? []
        activeEnvironmentID = try c.decodeIfPresent(UUID.self, forKey: .activeEnvironmentID)
        openTabs = try c.decodeIfPresent([APIStudioTab].self, forKey: .openTabs) ?? []
        activeTabID = try c.decodeIfPresent(UUID.self, forKey: .activeTabID)
    }
}

public struct APIImportOutcome: Sendable {
    public let detectedFormat: APISourceFormat
    public let collections: [APICollection]
    public let environments: [APIEnvironment]
    public let warnings: [String]

    public init(
        detectedFormat: APISourceFormat,
        collections: [APICollection] = [],
        environments: [APIEnvironment] = [],
        warnings: [String] = []
    ) {
        self.detectedFormat = detectedFormat
        self.collections = collections
        self.environments = environments
        self.warnings = warnings
    }
}
