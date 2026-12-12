import Foundation

public struct APIRunOptions: Equatable, Sendable {
    public var timeoutSeconds: TimeInterval
    public var followRedirects: Bool
    public var delayBetweenRequestsMs: Int
    public var stopOnError: Bool

    public init(
        timeoutSeconds: TimeInterval = 30,
        followRedirects: Bool = true,
        delayBetweenRequestsMs: Int = 0,
        stopOnError: Bool = false
    ) {
        self.timeoutSeconds = timeoutSeconds
        self.followRedirects = followRedirects
        self.delayBetweenRequestsMs = delayBetweenRequestsMs
        self.stopOnError = stopOnError
    }
}

/// Zero-dependency native Swift HTTP client & collection runner built on `URLSession`
/// with real DNS/TCP/TLS/TTFB/Download transaction timing metrics, assertion evaluation,
/// and variable chaining between requests.
public enum APIRequestRunner {
    private static let maxBodyDisplayBytes = 2 * 1024 * 1024
    private static let maxSubRequestDepth = 3

    private final class SubRequestResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value: APIExecutionResult?

        func store(_ result: APIExecutionResult) {
            lock.lock()
            value = result
            lock.unlock()
        }

        func load() -> APIExecutionResult? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    public static func execute(
        request: APIRequestItem,
        effectiveAuth: APIAuthConfig,
        variables: [String: String],
        collectionVariables: [String: String]? = nil,
        environmentVariables: [String: String]? = nil,
        environmentID: UUID? = nil,
        oauth2TokenStore: any APIOAuth2TokenStore = APIOAuth2TokenStoreShared.default,
        collectionName: String? = nil,
        folderPath: String = "",
        inheritedHeaders: [APIKeyValueItem] = [],
        inheritedPreRequestScripts: [APIScriptUnit] = [],
        inheritedPostResponseScripts: [APIScriptUnit] = [],
        currentCollection: APICollection? = nil,
        availableCollections: [APICollection] = [],
        subRequestDepth: Int = 0,
        options: APIRunOptions = APIRunOptions()
    ) async -> APIExecutionResult {
        let startedAt = Date()

        // 0. Run Pre-request Scripts (Collection -> Folder -> Subfolder -> Request) via JavaScriptCore
        var envVars = environmentVariables ?? variables
        var colVars = collectionVariables ?? [:]
        var localVars: [String: String] = [:]
        if environmentVariables != nil || collectionVariables != nil {
            for (k, v) in variables where envVars[k] == nil && colVars[k] == nil {
                localVars[k] = v
            }
        }

        func currentMergedVariables() -> [String: String] {
            var merged = colVars
            for (k, v) in envVars { merged[k] = v }
            for (k, v) in localVars { merged[k] = v }
            return merged
        }

        var locationPath: [String] = []
        if let colName = collectionName ?? currentCollection?.name, !colName.isEmpty {
            locationPath.append(colName)
        }
        if !folderPath.isEmpty {
            for segment in folderPath.components(separatedBy: " / ") where !segment.isEmpty {
                locationPath.append(segment)
            }
        }
        locationPath.append(request.name)

        let searchCollections: [APICollection] = {
            var list: [APICollection] = []
            var seen: Set<UUID> = []
            if let currentCollection, seen.insert(currentCollection.id).inserted {
                list.append(currentCollection)
            }
            for col in availableCollections where seen.insert(col.id).inserted {
                list.append(col)
            }
            return list
        }()

        let runRequestHandler: (@Sendable (APIScriptSubRequestSpec) -> APIScriptSubRequestResult)? = searchCollections.isEmpty
            ? nil
            : makeSubRequestHandler(
                currentCollectionID: currentCollection?.id,
                searchCollections: searchCollections,
                subRequestDepth: subRequestDepth,
                options: options
            )

        var activeVars = currentMergedVariables()
        var preScriptLogs: [APIScriptLogEntry] = []
        var preScriptAssertions: [APIAssertionResult] = []
        var accumulatedEnvUpdates: [String: String] = [:]
        var accumulatedEnvUnsets: Set<String> = []
        var accumulatedColUpdates: [String: String] = [:]
        var accumulatedColUnsets: Set<String> = []
        var hasNextRequestOverride = false
        var nextRequestOverride: String? = nil

        // Build merged headers (Root Collection → Folder → Subfolder → Request, case-insensitive override)
        let mergedHeaderItems = APICollection.mergeHeaderLayers([inheritedHeaders, request.headers])

        func resolveHeaderDict(from items: [APIKeyValueItem], using vars: [String: String]) -> [String: String] {
            var dict: [String: String] = [:]
            var keyByLower: [String: String] = [:]
            for h in items where h.isEnabled {
                let k = APIVariableResolver.resolve(h.key, variables: vars).trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                let lower = k.lowercased()
                if let prevKey = keyByLower[lower], prevKey != k {
                    dict.removeValue(forKey: prevKey)
                }
                keyByLower[lower] = k
                dict[k] = APIVariableResolver.resolve(h.value, variables: vars)
            }
            return dict
        }

        // Initial headers visible to `pm.request.headers`
        let initialHeaders = resolveHeaderDict(from: mergedHeaderItems, using: activeVars)

        var preScripts = inheritedPreRequestScripts
        if !request.preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preScripts.append(APIScriptUnit(sourceLabel: "Request: \(request.name) (Pre-request)", code: request.preRequestScript, scopeName: request.name))
        }

        var workingURLTemplate = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
        var scriptQueryMutatedURL: String? = nil
        var scriptHeaderUpserts: [String: String] = [:]
        var scriptHeaderRemovals: Set<String> = []

        if !preScripts.isEmpty {
            let preBodyRaw: String = {
                switch request.body.mode {
                case .json, .raw: return request.body.rawText
                case .graphql: return request.body.graphqlQuery
                default: return ""
                }
            }()
            let preCtx = APIScriptExecutionContext(
                phase: .preRequest,
                requestID: request.id,
                requestName: request.name,
                locationPath: locationPath,
                method: request.method.rawValue,
                url: APIVariableResolver.resolve(workingURLTemplate, variables: activeVars),
                headers: initialHeaders,
                bodyMode: request.body.mode.rawValue,
                rawBody: APIVariableResolver.resolve(preBodyRaw, variables: activeVars),
                authType: effectiveAuth.kind.rawValue,
                environmentVariables: envVars,
                collectionVariables: colVars,
                localVariables: localVars
            )
            let preOutcome = await APIScriptRuntime.run(
                scripts: preScripts,
                context: preCtx,
                runRequestHandler: runRequestHandler
            )
            envVars = preOutcome.environmentVariables
            colVars = preOutcome.collectionVariables
            localVars = preOutcome.localVariables
            activeVars = currentMergedVariables()
            preScriptLogs.append(contentsOf: preOutcome.logs)
            preScriptAssertions.append(contentsOf: preOutcome.assertions)
            for (k, v) in preOutcome.environmentUpdates {
                accumulatedEnvUpdates[k] = v
                accumulatedEnvUnsets.remove(k)
            }
            for k in preOutcome.environmentUnsets {
                accumulatedEnvUpdates.removeValue(forKey: k)
                accumulatedEnvUnsets.insert(k)
            }
            for (k, v) in preOutcome.collectionUpdates {
                accumulatedColUpdates[k] = v
                accumulatedColUnsets.remove(k)
            }
            for k in preOutcome.collectionUnsets {
                accumulatedColUpdates.removeValue(forKey: k)
                accumulatedColUnsets.insert(k)
            }
            if preOutcome.hasNextRequestOverride {
                hasNextRequestOverride = true
                nextRequestOverride = preOutcome.nextRequestOverride
            }
            if let updatedURL = preOutcome.mutatedURL, !updatedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let trimmed = updatedURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if preOutcome.didReplaceURLBase {
                    workingURLTemplate = trimmed
                } else {
                    scriptQueryMutatedURL = trimmed
                }
            }
            scriptHeaderUpserts = preOutcome.headerUpserts
            scriptHeaderRemovals = Set(preOutcome.headerRemovals.map { $0.lowercased() })

            // Honor `pm.execution.skipRequest()`: abort HTTP send and skip post-response scripts
            if preOutcome.requestSkipped {
                let skippedURL = APIVariableResolver.resolve(workingURLTemplate, variables: activeVars)
                return APIExecutionResult(
                    requestID: request.id,
                    requestName: request.name,
                    folderPath: folderPath,
                    method: request.method,
                    resolvedURL: skippedURL,
                    assertionResults: preScriptAssertions,
                    extractedVariables: accumulatedEnvUpdates.merging(accumulatedColUpdates) { envVal, _ in envVal },
                    environmentUpdates: accumulatedEnvUpdates,
                    environmentUnsets: Array(accumulatedEnvUnsets),
                    collectionUpdates: accumulatedColUpdates,
                    collectionUnsets: Array(accumulatedColUnsets),
                    scriptLogs: preScriptLogs,
                    isSkipped: true,
                    hasNextRequestOverride: hasNextRequestOverride,
                    nextRequestOverride: nextRequestOverride,
                    errorMessage: nil,
                    startedAt: startedAt,
                    finishedAt: Date()
                )
            }
        }

        // 1. Resolve URL & enabled query params using post-pre-request variables
        var resolvedBase = APIVariableResolver.resolve(workingURLTemplate, variables: activeVars)
        if let queryOnlyURL = scriptQueryMutatedURL {
            resolvedBase = applyScriptQueryString(from: queryOnlyURL, onto: resolvedBase, variables: activeVars)
        }
        var resolvedParams: [APIKeyValueItem] = request.queryParams
            .filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { item in
                APIKeyValueItem(
                    key: APIVariableResolver.resolve(item.key, variables: activeVars),
                    value: APIVariableResolver.resolve(item.value, variables: activeVars)
                )
            }

        // Resolve OAuth 2.0 token (with silent auto-refresh if near expiry or headless fetch for Client Credentials / Password)
        var resolvedOAuth2Token: String? = nil
        if effectiveAuth.kind == .oauth2 {
            let oauthRes = await APIOAuth2Manager.resolveValidToken(
                config: effectiveAuth.oauth2,
                variables: activeVars,
                environmentID: environmentID,
                tokenStore: oauth2TokenStore
            )
            resolvedOAuth2Token = oauthRes.token
            if let warn = oauthRes.warning {
                preScriptLogs.append(APIScriptLogEntry(level: .warn, source: "OAuth 2.0", message: warn))
            }
            if let freshBundle = oauthRes.refreshedBundle {
                let syncVar = effectiveAuth.oauth2.syncVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !syncVar.isEmpty {
                    let tok = freshBundle.effectiveToken(for: effectiveAuth.oauth2.tokenField)
                    envVars[syncVar] = tok
                    accumulatedEnvUpdates[syncVar] = tok
                    accumulatedEnvUnsets.remove(syncVar)
                    activeVars = currentMergedVariables()
                }
            }
        }

        // Apply API key or OAuth 2.0 token in query if configured
        if effectiveAuth.kind == .apiKey && effectiveAuth.apiKeyIn == .query {
            let k = APIVariableResolver.resolve(effectiveAuth.apiKeyName, variables: activeVars).trimmingCharacters(in: .whitespaces)
            let v = APIVariableResolver.resolve(effectiveAuth.apiKeyValue, variables: activeVars)
            if !k.isEmpty {
                resolvedParams.append(APIKeyValueItem(key: k, value: v))
            }
        } else if effectiveAuth.kind == .oauth2 && effectiveAuth.oauth2.addTokenTo == .query,
                  let tok = resolvedOAuth2Token, !tok.isEmpty {
            let paramName = APIVariableResolver.resolve(effectiveAuth.oauth2.queryParamName, variables: activeVars).trimmingCharacters(in: .whitespaces)
            resolvedParams.append(APIKeyValueItem(key: paramName.isEmpty ? "access_token" : paramName, value: tok))
        }

        let resolvedURLString = buildFinalURLString(base: resolvedBase, queryParams: resolvedParams)
        guard let url = URL(string: resolvedURLString), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return APIExecutionResult(
                requestID: request.id,
                requestName: request.name,
                folderPath: folderPath,
                method: request.method,
                resolvedURL: resolvedURLString,
                assertionResults: preScriptAssertions,
                extractedVariables: accumulatedEnvUpdates.merging(accumulatedColUpdates) { envVal, _ in envVal },
                environmentUpdates: accumulatedEnvUpdates,
                environmentUnsets: Array(accumulatedEnvUnsets),
                collectionUpdates: accumulatedColUpdates,
                collectionUnsets: Array(accumulatedColUnsets),
                scriptLogs: preScriptLogs,
                hasNextRequestOverride: hasNextRequestOverride,
                nextRequestOverride: nextRequestOverride,
                errorMessage: "Invalid HTTP/HTTPS URL: \"\(resolvedURLString)\". Check your URL or active environment variables.",
                startedAt: startedAt,
                finishedAt: Date()
            )
        }

        // 2. Build headers + Auth (respecting hierarchy Root → Folder → Subfolder → Request, fresh post-script vars, and explicit `pm.request.headers` deltas)
        var headers = resolveHeaderDict(from: mergedHeaderItems, using: activeVars)
        if !scriptHeaderRemovals.isEmpty {
            for existingKey in Array(headers.keys) where scriptHeaderRemovals.contains(existingKey.lowercased()) {
                headers.removeValue(forKey: existingKey)
            }
        }
        if !scriptHeaderUpserts.isEmpty {
            var keyByLower: [String: String] = [:]
            for k in headers.keys { keyByLower[k.lowercased()] = k }
            for (rawK, rawV) in scriptHeaderUpserts {
                let k = APIVariableResolver.resolve(rawK, variables: activeVars).trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                let lower = k.lowercased()
                if let prevKey = keyByLower[lower], prevKey != k {
                    headers.removeValue(forKey: prevKey)
                }
                keyByLower[lower] = k
                headers[k] = APIVariableResolver.resolve(rawV, variables: activeVars)
            }
        }
        switch effectiveAuth.kind {
        case .bearer:
            let token = APIVariableResolver.resolve(effectiveAuth.bearerToken, variables: activeVars)
            if !token.isEmpty && !headers.keys.contains(where: { $0.lowercased() == "authorization" }) {
                headers["Authorization"] = "Bearer \(token)"
            }
        case .basic:
            let user = APIVariableResolver.resolve(effectiveAuth.basicUsername, variables: activeVars)
            let pass = APIVariableResolver.resolve(effectiveAuth.basicPassword, variables: activeVars)
            let encoded = Data("\(user):\(pass)".utf8).base64EncodedString()
            if !headers.keys.contains(where: { $0.lowercased() == "authorization" }) {
                headers["Authorization"] = "Basic \(encoded)"
            }
        case .apiKey where effectiveAuth.apiKeyIn == .header:
            let name = APIVariableResolver.resolve(effectiveAuth.apiKeyName, variables: activeVars).trimmingCharacters(in: .whitespaces)
            let val = APIVariableResolver.resolve(effectiveAuth.apiKeyValue, variables: activeVars)
            if !name.isEmpty && !headers.keys.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                headers[name] = val
            }
        case .oauth2 where effectiveAuth.oauth2.addTokenTo == .header:
            if let tok = resolvedOAuth2Token, !tok.isEmpty,
               !headers.keys.contains(where: { $0.lowercased() == "authorization" }) {
                let prefix = APIVariableResolver.resolve(effectiveAuth.oauth2.headerPrefix, variables: activeVars).trimmingCharacters(in: .whitespaces)
                headers["Authorization"] = prefix.isEmpty ? tok : "\(prefix) \(tok)"
            }
        default:
            break
        }

        // 3. Build HTTP body
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: options.timeoutSeconds)
        urlRequest.httpMethod = request.method.rawValue

        var sentBodyPreview: String? = nil
        if request.method != .get && request.method != .head {
            switch request.body.mode {
            case .none:
                break
            case .json:
                let resolved = APIVariableResolver.resolve(request.body.rawText, variables: activeVars)
                urlRequest.httpBody = Data(resolved.utf8)
                sentBodyPreview = resolved
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = "application/json"
                }
            case .raw:
                let resolved = APIVariableResolver.resolve(request.body.rawText, variables: activeVars)
                urlRequest.httpBody = Data(resolved.utf8)
                sentBodyPreview = resolved
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = request.body.rawContentType
                }
            case .formURLEncoded:
                let pairs = request.body.formItems
                    .filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
                    .map { item -> String in
                        let k = formEncode(APIVariableResolver.resolve(item.key, variables: activeVars))
                        let v = formEncode(APIVariableResolver.resolve(item.value, variables: activeVars))
                        return "\(k)=\(v)"
                    }
                let encoded = pairs.joined(separator: "&")
                urlRequest.httpBody = Data(encoded.utf8)
                sentBodyPreview = encoded
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = "application/x-www-form-urlencoded"
                }
            case .multipartFormData:
                let boundary = "CeptraBoundary-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))"
                var data = Data()
                var previewParts: [String] = []
                for item in request.body.formItems where item.isEnabled && !item.key.trimmingCharacters(in: .whitespaces).isEmpty {
                    let k = APIVariableResolver.resolve(item.key, variables: activeVars)
                    data.append(Data("--\(boundary)\r\n".utf8))
                    if let filePath = item.filePath, !filePath.isEmpty {
                        let resolvedPath = APIVariableResolver.resolve(filePath, variables: activeVars)
                        let fileURL = URL(fileURLWithPath: resolvedPath)
                        let fileName = fileURL.lastPathComponent
                        let fileBytes = (try? Data(contentsOf: fileURL)) ?? Data()
                        data.append(Data("Content-Disposition: form-data; name=\"\(k)\"; filename=\"\(fileName)\"\r\n".utf8))
                        data.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
                        data.append(fileBytes)
                        data.append(Data("\r\n".utf8))
                        previewParts.append("\(k)=@\(fileName) (\(fileBytes.count) bytes)")
                    } else {
                        let v = APIVariableResolver.resolve(item.value, variables: activeVars)
                        data.append(Data("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".utf8))
                        data.append(Data("\(v)\r\n".utf8))
                        previewParts.append("\(k)=\(v)")
                    }
                }
                data.append(Data("--\(boundary)--\r\n".utf8))
                urlRequest.httpBody = data
                sentBodyPreview = previewParts.joined(separator: "\n")
                headers["Content-Type"] = "multipart/form-data; boundary=\(boundary)"
            case .graphql:
                let query = APIVariableResolver.resolve(request.body.graphqlQuery, variables: activeVars)
                let varsRaw = APIVariableResolver.resolve(request.body.graphqlVariables, variables: activeVars).trimmingCharacters(in: .whitespacesAndNewlines)
                var gqlObj: [String: Any] = ["query": query]
                if !varsRaw.isEmpty, let vd = varsRaw.data(using: .utf8),
                   let parsedVars = try? JSONSerialization.jsonObject(with: vd) {
                    gqlObj["variables"] = parsedVars
                }
                if let bodyData = try? JSONSerialization.data(withJSONObject: gqlObj, options: [.sortedKeys]) {
                    urlRequest.httpBody = bodyData
                    sentBodyPreview = String(data: bodyData, encoding: .utf8)
                }
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = "application/json"
                }
            }
        }

        for (k, v) in headers {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }

        // 4. Execute via ephemeral URLSession capturing transaction timing metrics
        let collector = TimingSessionDelegate(followRedirects: options.followRedirects)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = options.timeoutSeconds
        config.timeoutIntervalForResource = max(options.timeoutSeconds * 2, 60)
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: collector, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let monoStart = DispatchTime.now().uptimeNanoseconds
        do {
            let (data, response) = try await session.data(for: urlRequest)
            let finishedAt = Date()
            let elapsedMs = max(0, Int((DispatchTime.now().uptimeNanoseconds - monoStart) / 1_000_000))

            guard let http = response as? HTTPURLResponse else {
                return APIExecutionResult(
                    requestID: request.id,
                    requestName: request.name,
                    folderPath: folderPath,
                    method: request.method,
                    resolvedURL: resolvedURLString,
                    requestHeaders: headers,
                    requestBody: sentBodyPreview,
                    durationMs: elapsedMs,
                    assertionResults: preScriptAssertions,
                    extractedVariables: accumulatedEnvUpdates.merging(accumulatedColUpdates) { envVal, _ in envVal },
                    environmentUpdates: accumulatedEnvUpdates,
                    environmentUnsets: Array(accumulatedEnvUnsets),
                    collectionUpdates: accumulatedColUpdates,
                    collectionUnsets: Array(accumulatedColUnsets),
                    scriptLogs: preScriptLogs,
                    hasNextRequestOverride: hasNextRequestOverride,
                    nextRequestOverride: nextRequestOverride,
                    errorMessage: "Received non-HTTP response.",
                    startedAt: startedAt,
                    finishedAt: finishedAt
                )
            }

            let responseHeaders: [APIKeyValueItem] = http.allHeaderFields
                .compactMap { k, v -> APIKeyValueItem? in
                    guard let ks = k as? String else { return nil }
                    return APIKeyValueItem(key: ks, value: String(describing: v))
                }
                .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }

            let cookies = parseCookies(from: http, url: url)
            let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            let isBinary = isLikelyBinary(contentType: contentType, data: data)
            let statusText = HTTPURLResponse.localizedString(forStatusCode: http.statusCode).capitalized

            let bodyText: String
            let prettyText: String
            if isBinary {
                bodyText = "[Binary payload: \(data.count) bytes, Content-Type: \(contentType.isEmpty ? "application/octet-stream" : contentType)]"
                prettyText = bodyText
            } else {
                let slice = data.count > maxBodyDisplayBytes ? data.prefix(maxBodyDisplayBytes) : data
                let decoded = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
                let suffix = data.count > maxBodyDisplayBytes ? "\n\n/* Truncated at 2 MB (\(data.count) bytes total) */" : ""
                bodyText = decoded + suffix
                prettyText = prettyPrintIfJSON(decoded) + suffix
            }

            // 5. Run Post-response / Test Scripts (Collection -> Folder -> Subfolder -> Request) via JavaScriptCore
            var postScripts = inheritedPostResponseScripts
            if !request.postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                postScripts.append(APIScriptUnit(sourceLabel: "Request: \(request.name) (Post-response)", code: request.postResponseScript, scopeName: request.name))
            }

            var scriptAssertions = preScriptAssertions
            var allScriptLogs = preScriptLogs

            if !postScripts.isEmpty {
                let responseSnapshot = APIScriptResponseSnapshot(
                    statusCode: http.statusCode,
                    statusText: statusText,
                    headers: responseHeaders,
                    cookies: cookies,
                    body: bodyText,
                    responseTimeMs: elapsedMs,
                    responseSizeBytes: data.count
                )
                let postCtx = APIScriptExecutionContext(
                    phase: .postResponse,
                    requestID: request.id,
                    requestName: request.name,
                    locationPath: locationPath,
                    method: request.method.rawValue,
                    url: http.url?.absoluteString ?? resolvedURLString,
                    headers: headers,
                    bodyMode: request.body.mode.rawValue,
                    rawBody: sentBodyPreview ?? "",
                    authType: effectiveAuth.kind.rawValue,
                    environmentVariables: envVars,
                    collectionVariables: colVars,
                    localVariables: localVars,
                    response: responseSnapshot
                )
                let postOutcome = await APIScriptRuntime.run(
                    scripts: postScripts,
                    context: postCtx,
                    runRequestHandler: runRequestHandler
                )
                envVars = postOutcome.environmentVariables
                colVars = postOutcome.collectionVariables
                localVars = postOutcome.localVariables
                activeVars = currentMergedVariables()
                allScriptLogs.append(contentsOf: postOutcome.logs)
                scriptAssertions.append(contentsOf: postOutcome.assertions)
                for (k, v) in postOutcome.environmentUpdates {
                    accumulatedEnvUpdates[k] = v
                    accumulatedEnvUnsets.remove(k)
                }
                for k in postOutcome.environmentUnsets {
                    accumulatedEnvUpdates.removeValue(forKey: k)
                    accumulatedEnvUnsets.insert(k)
                }
                for (k, v) in postOutcome.collectionUpdates {
                    accumulatedColUpdates[k] = v
                    accumulatedColUnsets.remove(k)
                }
                for k in postOutcome.collectionUnsets {
                    accumulatedColUpdates.removeValue(forKey: k)
                    accumulatedColUnsets.insert(k)
                }
                if postOutcome.hasNextRequestOverride {
                    hasNextRequestOverride = true
                    nextRequestOverride = postOutcome.nextRequestOverride
                }
            }

            let timings = collector.buildTimings(fallbackTotalMs: elapsedMs)

            // Combine declarative Assertions + live `pm.test(...)` results (avoiding duplicates on imported Postman requests)
            let declarativeAssertions = evaluateAssertions(
                rules: request.assertions,
                statusCode: http.statusCode,
                durationMs: elapsedMs,
                headers: responseHeaders,
                body: bodyText,
                variables: activeVars
            )
            let scriptTitles = Set(scriptAssertions.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            var combinedAssertions: [APIAssertionResult] = declarativeAssertions.filter { decl in
                !scriptTitles.contains(decl.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
            combinedAssertions.append(contentsOf: scriptAssertions)

            // Combine declarative Extractors + script variable mutations
            var extracted = extractVariables(
                extractors: request.extractors,
                headers: responseHeaders,
                body: bodyText
            )
            for ext in request.extractors where ext.isEnabled {
                let key = ext.targetVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let val = extracted[key], !key.isEmpty else { continue }
                switch ext.scope {
                case .environment:
                    if accumulatedEnvUpdates[key] == nil && !accumulatedEnvUnsets.contains(key) {
                        accumulatedEnvUpdates[key] = val
                    }
                case .collection:
                    if accumulatedColUpdates[key] == nil && !accumulatedColUnsets.contains(key) {
                        accumulatedColUpdates[key] = val
                    }
                }
            }
            for (k, v) in accumulatedColUpdates { extracted[k] = v }
            for (k, v) in accumulatedEnvUpdates { extracted[k] = v }

            return APIExecutionResult(
                requestID: request.id,
                requestName: request.name,
                folderPath: folderPath,
                method: request.method,
                resolvedURL: http.url?.absoluteString ?? resolvedURLString,
                requestHeaders: headers,
                requestBody: sentBodyPreview,
                statusCode: http.statusCode,
                statusText: statusText,
                responseHeaders: responseHeaders,
                cookies: cookies,
                responseBody: bodyText,
                prettyResponseBody: prettyText,
                responseBodyByteCount: data.count,
                isBinaryResponse: isBinary,
                durationMs: elapsedMs,
                timings: timings,
                assertionResults: combinedAssertions,
                extractedVariables: extracted,
                environmentUpdates: accumulatedEnvUpdates,
                environmentUnsets: Array(accumulatedEnvUnsets),
                collectionUpdates: accumulatedColUpdates,
                collectionUnsets: Array(accumulatedColUnsets),
                scriptLogs: allScriptLogs,
                hasNextRequestOverride: hasNextRequestOverride,
                nextRequestOverride: nextRequestOverride,
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        } catch {
            let finishedAt = Date()
            let elapsedMs = max(0, Int((DispatchTime.now().uptimeNanoseconds - monoStart) / 1_000_000))
            return APIExecutionResult(
                requestID: request.id,
                requestName: request.name,
                folderPath: folderPath,
                method: request.method,
                resolvedURL: resolvedURLString,
                requestHeaders: headers,
                requestBody: sentBodyPreview,
                durationMs: elapsedMs,
                assertionResults: preScriptAssertions,
                extractedVariables: accumulatedEnvUpdates.merging(accumulatedColUpdates) { envVal, _ in envVal },
                environmentUpdates: accumulatedEnvUpdates,
                environmentUnsets: Array(accumulatedEnvUnsets),
                collectionUpdates: accumulatedColUpdates,
                collectionUnsets: Array(accumulatedColUnsets),
                scriptLogs: preScriptLogs,
                hasNextRequestOverride: hasNextRequestOverride,
                nextRequestOverride: nextRequestOverride,
                errorMessage: error.localizedDescription,
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        }
    }

    /// Runs every request in a collection (or a specific folder), propagating extracted and scripted
    /// (`pm.environment.set` / `pm.collectionVariables.set`) variables and honoring `pm.execution.*`
    /// workflow controls (`setNextRequest`, `skipRequest`, `runRequest`, and `location`).
    public static func runCollection(
        _ collection: APICollection,
        folderID: UUID? = nil,
        environment: APIEnvironment?,
        availableCollections: [APICollection] = [],
        options: APIRunOptions = APIRunOptions(),
        onProgress: (@Sendable (Int, Int, APIExecutionResult) -> Void)? = nil
    ) async -> (summary: APICollectionRunSummary, environmentUpdates: [String: String], collectionUpdates: [String: String]) {
        let startedAt = Date()
        let entries: [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)]
        if let folderID, let folder = collection.folder(withID: folderID) {
            let baseAuth = collection.auth.kind == .inherit ? APIAuthConfig.none : collection.auth
            entries = folder.flattenedRequests(inheritedAuth: baseAuth)
        } else {
            entries = collection.flattenedRequests()
        }

        var colVars: [String: String] = [:]
        for item in collection.variables where item.isEnabled {
            let k = item.key.trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { continue }
            colVars[k] = item.value
        }
        var envVars: [String: String] = [:]
        if let environment {
            for item in environment.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                envVars[k] = item.effectiveValue
            }
        }

        var envUpdates: [String: String] = [:]
        var colUpdates: [String: String] = [:]
        var results: [APIExecutionResult] = []
        let total = entries.count
        let maxSteps = max(entries.count * 20, 200)
        var stepCount = 0
        var currentIndex: Int? = entries.isEmpty ? nil : 0

        while let idx = currentIndex {
            if Task.isCancelled { break }
            let entry = entries[idx]
            stepCount += 1

            let mergedNow = colVars.merging(envVars) { _, envVal in envVal }
            let ancestorScripts = collection.ancestorScriptUnits(forRequestID: entry.request.id)
            let ancestorHeaders = collection.inheritedEffectiveHeaders(forRequestID: entry.request.id)
            var result = await execute(
                request: entry.request,
                effectiveAuth: entry.effectiveAuth,
                variables: mergedNow,
                collectionVariables: colVars,
                environmentVariables: envVars,
                environmentID: environment?.id,
                collectionName: collection.name,
                folderPath: entry.folderPath,
                inheritedHeaders: ancestorHeaders,
                inheritedPreRequestScripts: ancestorScripts.preScripts,
                inheritedPostResponseScripts: ancestorScripts.postScripts,
                currentCollection: collection,
                availableCollections: availableCollections,
                options: options
            )

            // Propagate variable updates & unsets from both scripts (`pm.*`) and declarative extractors
            for (k, v) in result.environmentUpdates {
                envVars[k] = v
                envUpdates[k] = v
            }
            for k in result.environmentUnsets {
                envVars.removeValue(forKey: k)
                envUpdates.removeValue(forKey: k)
            }
            for (k, v) in result.collectionUpdates {
                colVars[k] = v
                colUpdates[k] = v
            }
            for k in result.collectionUnsets {
                colVars.removeValue(forKey: k)
                colUpdates.removeValue(forKey: k)
            }

            // Compute next workflow step (honoring `pm.execution.setNextRequest` / `postman.setNextRequest`)
            var nextIndex: Int?
            if result.hasNextRequestOverride {
                if let target = result.nextRequestOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty {
                    if let matchedIdx = findEntryIndex(target: target, in: entries) {
                        nextIndex = matchedIdx
                    } else {
                        result = result.appendingLog(
                            APIScriptLogEntry(
                                level: .warn,
                                source: "Execution",
                                message: "pm.execution.setNextRequest(\"\(target)\") did not match any request in this run; stopping collection run."
                            )
                        )
                        nextIndex = nil
                    }
                } else {
                    nextIndex = nil
                }
            } else {
                nextIndex = (idx + 1 < entries.count) ? (idx + 1) : nil
            }

            if nextIndex != nil && stepCount >= maxSteps {
                result = result.appendingLog(
                    APIScriptLogEntry(
                        level: .warn,
                        source: "Execution",
                        message: "Stopped collection run after \(maxSteps) steps to guard against an infinite pm.execution.setNextRequest() loop."
                    )
                )
                nextIndex = nil
            }

            results.append(result)
            onProgress?(stepCount, max(total, stepCount), result)

            if options.stopOnError && !result.isSkipped && !result.isSuccess {
                break
            }

            currentIndex = nextIndex
            if options.delayBetweenRequestsMs > 0 && currentIndex != nil {
                try? await Task.sleep(nanoseconds: UInt64(options.delayBetweenRequestsMs) * 1_000_000)
            }
        }

        let summary = APICollectionRunSummary(
            collectionID: collection.id,
            folderID: folderID,
            collectionName: folderID.flatMap { collection.folder(withID: $0)?.name }.map { "\(collection.name) / \($0)" } ?? collection.name,
            environmentName: environment?.name,
            startedAt: startedAt,
            finishedAt: Date(),
            results: results
        )
        return (summary, envUpdates, colUpdates)
    }

    static func findEntryIndex(
        target: String,
        in entries: [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)]
    ) -> Int? {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        // 1. Exact UUID match or Postman `<ownerId>-<uuid>` suffix match
        if let idx = entries.firstIndex(where: { entry in
            let idLower = entry.request.id.uuidString.lowercased()
            return idLower == lower || lower.hasSuffix("-\(idLower)") || lower.hasSuffix("/\(idLower)")
        }) {
            return idx
        }
        // 2. Exact name match
        if let idx = entries.firstIndex(where: { $0.request.name == trimmed }) {
            return idx
        }
        // 3. Case-insensitive trimmed name match
        if let idx = entries.firstIndex(where: { $0.request.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == lower }) {
            return idx
        }
        // 4. Full `Folder / Request` or `Folder/Request` path match
        if let idx = entries.firstIndex(where: { entry in
            guard !entry.folderPath.isEmpty else { return false }
            let spaced = "\(entry.folderPath) / \(entry.request.name)".lowercased()
            let compact = "\(entry.folderPath.replacingOccurrences(of: " / ", with: "/"))/\(entry.request.name)".lowercased()
            return spaced == lower || compact == lower
        }) {
            return idx
        }
        return nil
    }

    static func makeSubRequestHandler(
        currentCollectionID: UUID?,
        searchCollections: [APICollection],
        subRequestDepth: Int,
        options: APIRunOptions
    ) -> @Sendable (APIScriptSubRequestSpec) -> APIScriptSubRequestResult {
        return { spec in
            guard subRequestDepth < maxSubRequestDepth else {
                return APIScriptSubRequestResult(
                    errorMessage: "pm.execution.runRequest() max recursion depth (\(maxSubRequestDepth)) exceeded."
                )
            }
            guard let matched = findRequestEntry(target: spec.target, in: searchCollections) else {
                return APIScriptSubRequestResult(
                    errorMessage: "pm.execution.runRequest(): request \"\(spec.target)\" not found in collection or workspace."
                )
            }
            var builtColVars: [String: String] = [:]
            for item in matched.collection.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                builtColVars[k] = item.value
            }
            if matched.collection.id == currentCollectionID {
                for (k, v) in spec.currentCollectionVariables {
                    builtColVars[k] = v
                }
            }
            let subColVars = builtColVars
            let subEnvVars = spec.currentEnvironmentVariables
            var builtMerged = subColVars
            for (k, v) in subEnvVars { builtMerged[k] = v }
            for (k, v) in spec.variableOverrides { builtMerged[k] = v }
            let subMerged = builtMerged

            let subAncestorScripts = matched.collection.ancestorScriptUnits(forRequestID: matched.entry.request.id)
            let subAncestorHeaders = matched.collection.inheritedEffectiveHeaders(forRequestID: matched.entry.request.id)
            let matchedCollection = matched.collection
            let matchedEntry = matched.entry

            let semaphore = DispatchSemaphore(value: 0)
            let box = SubRequestResultBox()
            Task {
                let res = await APIRequestRunner.execute(
                    request: matchedEntry.request,
                    effectiveAuth: matchedEntry.effectiveAuth,
                    variables: subMerged,
                    collectionVariables: subColVars,
                    environmentVariables: subEnvVars,
                    collectionName: matchedCollection.name,
                    folderPath: matchedEntry.folderPath,
                    inheritedHeaders: subAncestorHeaders,
                    inheritedPreRequestScripts: subAncestorScripts.preScripts,
                    inheritedPostResponseScripts: subAncestorScripts.postScripts,
                    currentCollection: matchedCollection,
                    availableCollections: searchCollections,
                    subRequestDepth: subRequestDepth + 1,
                    options: options
                )
                box.store(res)
                semaphore.signal()
            }
            let waitSeconds = max(options.timeoutSeconds + 5, 20)
            if semaphore.wait(timeout: .now() + waitSeconds) == .timedOut {
                return APIScriptSubRequestResult(errorMessage: "pm.execution.runRequest(\"\(spec.target)\") timed out.")
            }
            guard let subExec = box.load() else {
                return APIScriptSubRequestResult(errorMessage: "pm.execution.runRequest(\"\(spec.target)\") returned no result.")
            }
            if subExec.isSkipped {
                return APIScriptSubRequestResult(
                    errorMessage: "Sub-request \"\(matchedEntry.request.name)\" was skipped via pm.execution.skipRequest().",
                    environmentUpdates: subExec.environmentUpdates,
                    environmentUnsets: subExec.environmentUnsets,
                    collectionUpdates: subExec.collectionUpdates,
                    collectionUnsets: subExec.collectionUnsets,
                    logs: subExec.scriptLogs
                )
            }
            if let err = subExec.errorMessage {
                return APIScriptSubRequestResult(
                    errorMessage: err,
                    environmentUpdates: subExec.environmentUpdates,
                    environmentUnsets: subExec.environmentUnsets,
                    collectionUpdates: subExec.collectionUpdates,
                    collectionUnsets: subExec.collectionUnsets,
                    logs: subExec.scriptLogs
                )
            }
            guard let code = subExec.statusCode else {
                return APIScriptSubRequestResult(
                    errorMessage: "Sub-request \"\(matchedEntry.request.name)\" did not receive an HTTP response.",
                    environmentUpdates: subExec.environmentUpdates,
                    environmentUnsets: subExec.environmentUnsets,
                    collectionUpdates: subExec.collectionUpdates,
                    collectionUnsets: subExec.collectionUnsets,
                    logs: subExec.scriptLogs
                )
            }
            let snap = APIScriptResponseSnapshot(
                statusCode: code,
                statusText: subExec.statusText ?? HTTPURLResponse.localizedString(forStatusCode: code).capitalized,
                headers: subExec.responseHeaders,
                cookies: subExec.cookies,
                body: subExec.responseBody,
                responseTimeMs: subExec.durationMs,
                responseSizeBytes: subExec.responseBodyByteCount
            )
            return APIScriptSubRequestResult(
                response: snap,
                environmentUpdates: subExec.environmentUpdates,
                environmentUnsets: subExec.environmentUnsets,
                collectionUpdates: subExec.collectionUpdates,
                collectionUnsets: subExec.collectionUnsets,
                logs: subExec.scriptLogs
            )
        }
    }

    private static func findRequestEntry(
        target: String,
        in collections: [APICollection]
    ) -> (collection: APICollection, entry: (request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String))? {
        for col in collections {
            let entries = col.flattenedRequests()
            if let idx = findEntryIndex(target: target, in: entries) {
                return (col, entries[idx])
            }
        }
        return nil
    }

    // MARK: - Assertions & Extractors

    public static func evaluateAssertions(
        rules: [APIAssertionRule],
        statusCode: Int,
        durationMs: Int,
        headers: [APIKeyValueItem],
        body: String,
        variables: [String: String]
    ) -> [APIAssertionResult] {
        rules.filter(\.isEnabled).map { rule in
            let expected = APIVariableResolver.resolve(rule.expectedValue, variables: variables)
            let property = APIVariableResolver.resolve(rule.property, variables: variables)
            switch rule.target {
            case .statusCode:
                let actual = String(statusCode)
                let passed = compare(actual: actual, expected: expected, op: rule.op, numericActual: Double(statusCode))
                return APIAssertionResult(
                    title: rule.displayTitle,
                    passed: passed,
                    expected: expected,
                    actual: actual,
                    message: passed ? nil : "Expected status \(rule.op.displayName) \(expected), got \(actual)"
                )

            case .responseTimeMs:
                let actual = "\(durationMs)ms"
                let passed = compare(actual: String(durationMs), expected: expected, op: rule.op, numericActual: Double(durationMs))
                return APIAssertionResult(
                    title: rule.displayTitle,
                    passed: passed,
                    expected: "\(expected)ms",
                    actual: actual,
                    message: passed ? nil : "Expected response time \(rule.op.displayName) \(expected)ms, got \(durationMs)ms"
                )

            case .bodyContains:
                let passed = compare(actual: body, expected: expected, op: rule.op, numericActual: nil)
                return APIAssertionResult(
                    title: rule.displayTitle,
                    passed: passed,
                    expected: expected,
                    actual: body.count > 140 ? String(body.prefix(140)) + "…" : body,
                    message: passed ? nil : "Body did not match condition \(rule.op.displayName) \"\(expected)\""
                )

            case .header:
                let matched = headers.first(where: { $0.key.caseInsensitiveCompare(property) == .orderedSame })?.value
                if rule.op == .exists {
                    let passed = matched != nil
                    return APIAssertionResult(
                        title: rule.displayTitle,
                        passed: passed,
                        expected: "Header \"\(property)\" present",
                        actual: matched ?? "(missing)",
                        message: passed ? nil : "Header \"\(property)\" not found"
                    )
                }
                let actual = matched ?? ""
                let passed = matched != nil && compare(actual: actual, expected: expected, op: rule.op, numericActual: Double(actual))
                return APIAssertionResult(
                    title: rule.displayTitle,
                    passed: passed,
                    expected: expected,
                    actual: matched ?? "(missing)",
                    message: passed ? nil : "Header \"\(property)\" was \"\(matched ?? "missing")\", expected \(rule.op.displayName) \"\(expected)\""
                )

            case .jsonPath:
                let evaluated = APIVariableResolver.evaluateJSONPath(property, inJSONString: body)
                if rule.op == .exists {
                    let passed = evaluated != nil
                    return APIAssertionResult(
                        title: rule.displayTitle,
                        passed: passed,
                        expected: "\(property) exists",
                        actual: evaluated ?? "(not found)",
                        message: passed ? nil : "JSONPath \"\(property)\" did not resolve in response body"
                    )
                }
                guard let evaluated else {
                    return APIAssertionResult(
                        title: rule.displayTitle,
                        passed: false,
                        expected: expected,
                        actual: "(not found)",
                        message: "JSONPath \"\(property)\" did not resolve in response body"
                    )
                }
                let passed = compare(actual: evaluated, expected: expected, op: rule.op, numericActual: Double(evaluated))
                return APIAssertionResult(
                    title: rule.displayTitle,
                    passed: passed,
                    expected: expected,
                    actual: evaluated,
                    message: passed ? nil : "JSONPath \(property) was \"\(evaluated)\", expected \(rule.op.displayName) \"\(expected)\""
                )
            }
        }
    }

    public static func extractVariables(
        extractors: [APIVariableExtractor],
        headers: [APIKeyValueItem],
        body: String
    ) -> [String: String] {
        var extracted: [String: String] = [:]
        for ext in extractors where ext.isEnabled {
            let varName = ext.targetVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !varName.isEmpty else { continue }
            switch ext.source {
            case .jsonPath:
                if let val = APIVariableResolver.evaluateJSONPath(ext.expression, inJSONString: body) {
                    extracted[varName] = val
                }
            case .header:
                if let val = headers.first(where: { $0.key.caseInsensitiveCompare(ext.expression) == .orderedSame })?.value {
                    extracted[varName] = val
                }
            case .regex:
                if let regex = try? NSRegularExpression(pattern: ext.expression) {
                    let ns = body as NSString
                    if let m = regex.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)) {
                        let range = m.numberOfRanges >= 2 ? m.range(at: 1) : m.range(at: 0)
                        if range.location != NSNotFound {
                            extracted[varName] = ns.substring(with: range)
                        }
                    }
                }
            }
        }
        return extracted
    }

    private static func compare(actual: String, expected: String, op: APIAssertionRule.OperatorKind, numericActual: Double?) -> Bool {
        switch op {
        case .equals:
            return actual == expected
        case .notEquals:
            return actual != expected
        case .contains:
            return actual.localizedCaseInsensitiveContains(expected)
        case .lessThan:
            if let a = numericActual ?? Double(actual), let e = Double(expected) { return a < e }
            return false
        case .greaterThan:
            if let a = numericActual ?? Double(actual), let e = Double(expected) { return a > e }
            return false
        case .exists:
            return !actual.isEmpty
        case .matchesRegex:
            return (try? NSRegularExpression(pattern: expected))?.firstMatch(
                in: actual,
                range: NSRange(location: 0, length: (actual as NSString).length)
            ) != nil
        }
    }

    // MARK: - Formatting & URL Helpers

    static func applyScriptQueryString(from mutatedURL: String, onto resolvedBase: String, variables: [String: String]) -> String {
        let baseHashParts = resolvedBase.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let baseWithoutHash = String(baseHashParts.first ?? "")
        let baseFragment = baseHashParts.count > 1 ? "#" + String(baseHashParts[1]) : ""
        let basePathOnly = String(baseWithoutHash.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")

        let mutWithoutHash = String(mutatedURL.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let mutParts = mutWithoutHash.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard mutParts.count > 1, !mutParts[1].isEmpty else {
            return basePathOnly + baseFragment
        }
        if let mutComps = URLComponents(string: mutWithoutHash), let items = mutComps.queryItems {
            let resolvedItems = items.map { item in
                URLQueryItem(
                    name: APIVariableResolver.resolve(item.name, variables: variables),
                    value: item.value.map { APIVariableResolver.resolve($0, variables: variables) }
                )
            }
            if var baseComps = URLComponents(string: basePathOnly + baseFragment) {
                baseComps.queryItems = resolvedItems.isEmpty ? nil : resolvedItems
                if let composed = baseComps.string {
                    return composed
                }
            }
        }
        let resolvedQuery = APIVariableResolver.resolve(String(mutParts[1]), variables: variables)
        return basePathOnly + (resolvedQuery.isEmpty ? "" : "?\(resolvedQuery)") + baseFragment
    }

    static func buildFinalURLString(base: String, queryParams: [APIKeyValueItem]) -> String {
        guard !queryParams.isEmpty else { return base }
        if var comps = URLComponents(string: base) {
            var existing = comps.queryItems ?? []
            for p in queryParams {
                existing.append(URLQueryItem(name: p.key, value: p.value))
            }
            comps.queryItems = existing
            if let composed = comps.string {
                return composed
            }
        }
        return APIFormatCodec.composeRawURL(baseURL: base, queryParams: queryParams)
    }

    static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func parseCookies(from response: HTTPURLResponse, url: URL) -> [APICookieItem] {
        guard let fields = response.allHeaderFields as? [String: String] else { return [] }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        return cookies.map { c in
            var flags: [String] = []
            if c.isSecure { flags.append("Secure") }
            if c.isHTTPOnly { flags.append("HttpOnly") }
            if let sameSite = c.sameSitePolicy?.rawValue { flags.append("SameSite=\(sameSite)") }
            return APICookieItem(
                name: c.name,
                value: c.value,
                domain: c.domain,
                path: c.path,
                attributes: flags.joined(separator: "; ")
            )
        }
    }

    static func isLikelyBinary(contentType: String, data: Data) -> Bool {
        if contentType.hasPrefix("image/") || contentType.hasPrefix("audio/") || contentType.hasPrefix("video/")
            || contentType.contains("pdf") || contentType.contains("zip") || contentType.contains("octet-stream") {
            return true
        }
        let sample = data.prefix(512)
        return sample.contains(0)
    }

    public static func prettyPrintIfJSON(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let str = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return str
    }

    private final class TimingSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let followRedirects: Bool
        private let lock = NSLock()
        private var lastMetrics: URLSessionTaskTransactionMetrics?

        init(followRedirects: Bool) {
            self.followRedirects = followRedirects
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(followRedirects ? request : nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            lock.lock()
            lastMetrics = metrics.transactionMetrics.last
            lock.unlock()
        }

        func buildTimings(fallbackTotalMs: Int) -> TimeTravelNetworkTimings {
            lock.lock()
            let m = lastMetrics
            lock.unlock()
            guard let m else {
                return TimeTravelNetworkTimings(totalMs: fallbackTotalMs)
            }
            func msBetween(_ start: Date?, _ end: Date?) -> Int? {
                guard let start, let end else { return nil }
                let diff = Int((end.timeIntervalSince(start) * 1000.0).rounded())
                return diff >= 0 ? diff : nil
            }
            let dns = msBetween(m.domainLookupStartDate, m.domainLookupEndDate)
            let connect = msBetween(m.connectStartDate, m.secureConnectionStartDate ?? m.connectEndDate)
            let tls = msBetween(m.secureConnectionStartDate, m.secureConnectionEndDate)
            let ttfb = msBetween(m.requestEndDate ?? m.requestStartDate, m.responseStartDate)
            let download = msBetween(m.responseStartDate, m.responseEndDate)
            let total = msBetween(m.fetchStartDate, m.responseEndDate) ?? fallbackTotalMs
            return TimeTravelNetworkTimings(
                dnsMs: dns,
                connectMs: connect,
                tlsMs: tls,
                ttfbMs: ttfb,
                downloadMs: download,
                totalMs: total
            )
        }
    }
}
