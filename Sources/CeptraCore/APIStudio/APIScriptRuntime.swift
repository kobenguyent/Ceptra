import CryptoKit
import Foundation
import JavaScriptCore

public struct APIScriptUnit: Equatable, Hashable, Sendable {
    public let sourceLabel: String
    public let code: String
    /// Logical container or request name exposed as `pm.execution.location.current` while this script runs.
    public let scopeName: String?

    public init(sourceLabel: String, code: String, scopeName: String? = nil) {
        self.sourceLabel = sourceLabel
        self.code = code
        self.scopeName = scopeName
    }
}

public struct APIScriptSubRequestSpec: Sendable {
    public let target: String
    public let variableOverrides: [String: String]
    public let currentEnvironmentVariables: [String: String]
    public let currentCollectionVariables: [String: String]

    public init(
        target: String,
        variableOverrides: [String: String] = [:],
        currentEnvironmentVariables: [String: String] = [:],
        currentCollectionVariables: [String: String] = [:]
    ) {
        self.target = target
        self.variableOverrides = variableOverrides
        self.currentEnvironmentVariables = currentEnvironmentVariables
        self.currentCollectionVariables = currentCollectionVariables
    }
}

public struct APIScriptSubRequestResult: Sendable {
    public let response: APIScriptResponseSnapshot?
    public let errorMessage: String?
    public let environmentUpdates: [String: String]
    public let environmentUnsets: [String]
    public let collectionUpdates: [String: String]
    public let collectionUnsets: [String]
    public let logs: [APIScriptLogEntry]

    public init(
        response: APIScriptResponseSnapshot? = nil,
        errorMessage: String? = nil,
        environmentUpdates: [String: String] = [:],
        environmentUnsets: [String] = [],
        collectionUpdates: [String: String] = [:],
        collectionUnsets: [String] = [],
        logs: [APIScriptLogEntry] = []
    ) {
        self.response = response
        self.errorMessage = errorMessage
        self.environmentUpdates = environmentUpdates
        self.environmentUnsets = environmentUnsets
        self.collectionUpdates = collectionUpdates
        self.collectionUnsets = collectionUnsets
        self.logs = logs
    }
}

public struct APIScriptResponseSnapshot: Sendable {
    public let statusCode: Int
    public let statusText: String
    public let headers: [APIKeyValueItem]
    public let cookies: [APICookieItem]
    public let body: String
    public let responseTimeMs: Int
    public let responseSizeBytes: Int

    public init(
        statusCode: Int,
        statusText: String,
        headers: [APIKeyValueItem],
        cookies: [APICookieItem],
        body: String,
        responseTimeMs: Int,
        responseSizeBytes: Int
    ) {
        self.statusCode = statusCode
        self.statusText = statusText
        self.headers = headers
        self.cookies = cookies
        self.body = body
        self.responseTimeMs = responseTimeMs
        self.responseSizeBytes = responseSizeBytes
    }
}

public struct APIScriptExecutionContext: Sendable {
    public enum Phase: String, Sendable {
        case preRequest = "prerequest"
        case postResponse = "test"
    }

    public let phase: Phase
    public let requestID: UUID
    public let requestName: String
    /// Full hierarchical path from Collection → Folder(s) → Request exposed via `pm.execution.location`.
    public let locationPath: [String]
    public let method: String
    public let url: String
    public let headers: [String: String]
    public let bodyMode: String
    public let rawBody: String
    public let authType: String
    public let environmentVariables: [String: String]
    public let collectionVariables: [String: String]
    public let localVariables: [String: String]
    public let iterationData: [String: String]
    public let response: APIScriptResponseSnapshot?

    public init(
        phase: Phase,
        requestID: UUID,
        requestName: String,
        locationPath: [String] = [],
        method: String,
        url: String,
        headers: [String: String],
        bodyMode: String,
        rawBody: String,
        authType: String,
        environmentVariables: [String: String],
        collectionVariables: [String: String],
        localVariables: [String: String] = [:],
        iterationData: [String: String] = [:],
        response: APIScriptResponseSnapshot? = nil
    ) {
        self.phase = phase
        self.requestID = requestID
        self.requestName = requestName
        self.locationPath = locationPath
        self.method = method
        self.url = url
        self.headers = headers
        self.bodyMode = bodyMode
        self.rawBody = rawBody
        self.authType = authType
        self.environmentVariables = environmentVariables
        self.collectionVariables = collectionVariables
        self.localVariables = localVariables
        self.iterationData = iterationData
        self.response = response
    }
}

public struct APIScriptExecutionOutcome: Sendable {
    public let environmentVariables: [String: String]
    public let environmentUpdates: [String: String]
    public let environmentUnsets: [String]
    public let collectionVariables: [String: String]
    public let collectionUpdates: [String: String]
    public let collectionUnsets: [String]
    public let localVariables: [String: String]
    public let mutatedURL: String?
    public let didReplaceURLBase: Bool
    public let mutatedHeaders: [String: String]
    public let headerUpserts: [String: String]
    public let headerRemovals: [String]
    public let assertions: [APIAssertionResult]
    public let logs: [APIScriptLogEntry]
    public let requestSkipped: Bool
    public let hasNextRequestOverride: Bool
    public let nextRequestOverride: String?

    public init(
        environmentVariables: [String: String] = [:],
        environmentUpdates: [String: String] = [:],
        environmentUnsets: [String] = [],
        collectionVariables: [String: String] = [:],
        collectionUpdates: [String: String] = [:],
        collectionUnsets: [String] = [],
        localVariables: [String: String] = [:],
        mutatedURL: String? = nil,
        didReplaceURLBase: Bool = false,
        mutatedHeaders: [String: String] = [:],
        headerUpserts: [String: String] = [:],
        headerRemovals: [String] = [],
        assertions: [APIAssertionResult] = [],
        logs: [APIScriptLogEntry] = [],
        requestSkipped: Bool = false,
        hasNextRequestOverride: Bool = false,
        nextRequestOverride: String? = nil
    ) {
        self.environmentVariables = environmentVariables
        self.environmentUpdates = environmentUpdates
        self.environmentUnsets = environmentUnsets
        self.collectionVariables = collectionVariables
        self.collectionUpdates = collectionUpdates
        self.collectionUnsets = collectionUnsets
        self.localVariables = localVariables
        self.mutatedURL = mutatedURL
        self.didReplaceURLBase = didReplaceURLBase
        self.mutatedHeaders = mutatedHeaders
        self.headerUpserts = headerUpserts
        self.headerRemovals = headerRemovals
        self.assertions = assertions
        self.logs = logs
        self.requestSkipped = requestSkipped
        self.hasNextRequestOverride = hasNextRequestOverride
        self.nextRequestOverride = nextRequestOverride
    }
}

/// Native macOS JavaScriptCore sandbox runtime for Postman-compatible `pm.*` pre-request
/// and post-response/test scripts (zero external dependencies).
public enum APIScriptRuntime {
    private static let maxSendRequestCallsPerRun = 5
    private static let maxRunRequestCallsPerRun = 10
    private static let sendRequestTimeoutSeconds: TimeInterval = 15

    /// Executes an ordered list of scripts (e.g. Collection -> Folder -> Subfolder -> Request)
    /// inside an isolated `JSContext` off the main thread.
    public static func run(
        scripts: [APIScriptUnit],
        context input: APIScriptExecutionContext,
        runRequestHandler: (@Sendable (APIScriptSubRequestSpec) -> APIScriptSubRequestResult)? = nil
    ) async -> APIScriptExecutionOutcome {
        let nonEmpty = scripts.filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !nonEmpty.isEmpty else {
            return APIScriptExecutionOutcome(
                environmentVariables: input.environmentVariables,
                collectionVariables: input.collectionVariables,
                localVariables: input.localVariables,
                mutatedHeaders: input.headers
            )
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = executeSynchronously(
                    scripts: nonEmpty,
                    input: input,
                    runRequestHandler: runRequestHandler
                )
                continuation.resume(returning: outcome)
            }
        }
    }

    private static func executeSynchronously(
        scripts: [APIScriptUnit],
        input: APIScriptExecutionContext,
        runRequestHandler: (@Sendable (APIScriptSubRequestSpec) -> APIScriptSubRequestResult)? = nil
    ) -> APIScriptExecutionOutcome {
        guard let jsContext = JSContext() else {
            return APIScriptExecutionOutcome(
                environmentVariables: input.environmentVariables,
                collectionVariables: input.collectionVariables,
                localVariables: input.localVariables,
                mutatedHeaders: input.headers,
                logs: [APIScriptLogEntry(level: .error, source: "Runtime", message: "Failed to initialize JavaScriptCore context.")]
            )
        }

        var collectedLogs: [APIScriptLogEntry] = []
        var activeSourceLabel = scripts.first?.sourceLabel ?? "Script"
        var lastExceptionMessage: String? = nil
        var sendRequestCount = 0
        var runRequestCount = 0

        var scriptLineOffset: Int32 = 0
        jsContext.exceptionHandler = { _, exception in
            guard let exception else { return }
            let rawLine = exception.objectForKeyedSubscript("line")?.toInt32()
            let adjustedLine = rawLine.map { max(1, $0 - scriptLineOffset) }
            let msg = exception.toString() ?? "Unknown script error"
            let formatted = (rawLine != nil && rawLine! > 0) ? "\(msg) (line \(adjustedLine!))" : msg
            lastExceptionMessage = formatted
        }

        // Native Swift bridges (sandboxed: no filesystem, no shell, no host env)
        let logFn: @convention(block) (String, String) -> Void = { levelRaw, message in
            let level = APIScriptLogEntry.Level(rawValue: levelRaw.lowercased()) ?? .log
            collectedLogs.append(APIScriptLogEntry(level: level, source: activeSourceLabel, message: message))
        }
        jsContext.setObject(logFn, forKeyedSubscript: "__ceptraLog" as NSString)

        let reportErrorFn: @convention(block) (JSValue) -> Void = { errVal in
            let rawLine = errVal.objectForKeyedSubscript("line")?.toInt32()
            let hasLine = errVal.hasProperty("line") && rawLine != nil && rawLine! > 0
            let adjustedLine = rawLine.map { max(1, $0 - scriptLineOffset) }
            let msg = errVal.toString() ?? "Unknown script error"
            lastExceptionMessage = hasLine ? "\(msg) (line \(adjustedLine!))" : msg
        }
        jsContext.setObject(reportErrorFn, forKeyedSubscript: "__ceptraReportError" as NSString)

        let btoaFn: @convention(block) (String) -> String = { raw in
            Data(raw.utf8).base64EncodedString()
        }
        jsContext.setObject(btoaFn, forKeyedSubscript: "btoa" as NSString)

        let atobFn: @convention(block) (String) -> String = { b64 in
            let cleaned = b64.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = Data(base64Encoded: cleaned, options: [.ignoreUnknownCharacters]),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
            return ""
        }
        jsContext.setObject(atobFn, forKeyedSubscript: "atob" as NSString)

        let uuidFn: @convention(block) () -> String = {
            UUID().uuidString.lowercased()
        }
        jsContext.setObject(uuidFn, forKeyedSubscript: "__ceptraUUID" as NSString)

        let resolveTemplateFn: @convention(block) (String, String) -> String = { template, varsJSON in
            var dict: [String: String] = [:]
            if let data = varsJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for (k, v) in obj { dict[k] = String(describing: v) }
            }
            return APIVariableResolver.resolve(template, variables: dict)
        }
        jsContext.setObject(resolveTemplateFn, forKeyedSubscript: "__ceptraResolveTemplate" as NSString)

        let cryptoHashFn: @convention(block) (String, String, String, String) -> String = { algo, message, secret, encoding in
            let digestBytes = computeDigest(algorithm: algo, message: message, secret: secret)
            if encoding.lowercased() == "base64" {
                return digestBytes.base64EncodedString()
            }
            return digestBytes.map { String(format: "%02x", $0) }.joined()
        }
        jsContext.setObject(cryptoHashFn, forKeyedSubscript: "__ceptraCryptoHash" as NSString)

        let sendRequestFn: @convention(block) (String) -> String = { specJSON in
            sendRequestCount += 1
            guard sendRequestCount <= maxSendRequestCallsPerRun else {
                return encodeJSON(["error": "pm.sendRequest limit (\(maxSendRequestCallsPerRun) calls per script run) exceeded."])
            }
            return performBridgeSendRequest(specJSON: specJSON)
        }
        jsContext.setObject(sendRequestFn, forKeyedSubscript: "__ceptraSendRequestSync" as NSString)

        let runRequestFn: @convention(block) (String) -> String = { specJSON in
            runRequestCount += 1
            guard runRequestCount <= maxRunRequestCallsPerRun else {
                return encodeJSON(["error": "pm.execution.runRequest limit (\(maxRunRequestCallsPerRun) calls per script run) exceeded."])
            }
            guard let runRequestHandler else {
                return encodeJSON(["error": "pm.execution.runRequest() requires a collection context to resolve saved requests."])
            }
            guard let data = specJSON.data(using: .utf8),
                  let specObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let target = (specObj["target"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !target.isEmpty else {
                return encodeJSON(["error": "pm.execution.runRequest() requires a request ID or name."])
            }
            func toStringDict(_ raw: Any?) -> [String: String] {
                guard let d = raw as? [String: Any] else { return [:] }
                var out: [String: String] = [:]
                for (k, v) in d { out[k] = v as? String ?? String(describing: v) }
                return out
            }
            let spec = APIScriptSubRequestSpec(
                target: target,
                variableOverrides: toStringDict(specObj["variables"]),
                currentEnvironmentVariables: toStringDict(specObj["env"]),
                currentCollectionVariables: toStringDict(specObj["col"])
            )
            let subResult = runRequestHandler(spec)
            for entry in subResult.logs {
                collectedLogs.append(
                    APIScriptLogEntry(
                        level: entry.level,
                        source: "runRequest(\(target)) · \(entry.source)",
                        message: entry.message,
                        timestamp: entry.timestamp
                    )
                )
            }
            var out: [String: Any] = [
                "envUpdates": subResult.environmentUpdates,
                "envUnsets": subResult.environmentUnsets,
                "colUpdates": subResult.collectionUpdates,
                "colUnsets": subResult.collectionUnsets
            ]
            if let err = subResult.errorMessage {
                out["error"] = err
            } else if let resp = subResult.response {
                out["response"] = [
                    "code": resp.statusCode,
                    "status": resp.statusText,
                    "headers": resp.headers.map { ["key": $0.key, "value": $0.value] },
                    "cookies": resp.cookies.map { ["name": $0.name, "value": $0.value, "domain": $0.domain, "path": $0.path] },
                    "body": resp.body,
                    "responseTime": resp.responseTimeMs,
                    "responseSize": resp.responseSizeBytes
                ] as [String: Any]
            } else {
                out["error"] = "Sub-request \"\(target)\" did not produce an HTTP response."
            }
            return encodeJSON(out)
        }
        jsContext.setObject(runRequestFn, forKeyedSubscript: "__ceptraRunRequestSync" as NSString)

        // Inject initial execution snapshot JSON
        let payloadJSON = buildBootstrapPayloadJSON(input)
        jsContext.setObject(payloadJSON, forKeyedSubscript: "__ceptraInitJSON" as NSString)

        // Evaluate Postman-compatible `pm.*` runtime bootstrap
        jsContext.evaluateScript(bootstrapScript, withSourceURL: URL(string: "ceptra://pm-runtime.js"))
        if let err = lastExceptionMessage {
            collectedLogs.append(APIScriptLogEntry(level: .error, source: "Runtime", message: "Bootstrap failed: \(err)"))
            return APIScriptExecutionOutcome(
                environmentVariables: input.environmentVariables,
                collectionVariables: input.collectionVariables,
                localVariables: input.localVariables,
                mutatedHeaders: input.headers,
                logs: collectedLogs
            )
        }

        var scriptErrorAssertions: [APIAssertionResult] = []

        // Run each script unit in order (Collection -> Parent Folder -> Subfolder -> Request).
        // Wrapped in an async IIFE so both synchronous scripts and modern Postman top-level `await`
        // (`await pm.sendRequest(...)`, `await pm.execution.runRequest(...)`, `await pm.vault.get(...)`)
        // work seamlessly; JSC drains already-resolved microtasks before returning from `evaluateScript`.
        scriptLineOffset = 1
        for unit in scripts {
            activeSourceLabel = unit.sourceLabel
            lastExceptionMessage = nil
            let scopeName = unit.scopeName ?? input.requestName
            if let setScopeFn = jsContext.objectForKeyedSubscript("__ceptraSetCurrentScope") {
                _ = setScopeFn.call(withArguments: [scopeName])
            }
            jsContext.evaluateScript(
                "(async function() { try {\n\(unit.code)\n} catch (__ceptraErr) { __ceptraReportError(__ceptraErr); } })();",
                withSourceURL: URL(string: "ceptra://script/\(unit.sourceLabel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "script").js")
            )
            if let err = lastExceptionMessage {
                collectedLogs.append(APIScriptLogEntry(level: .error, source: unit.sourceLabel, message: err))
                scriptErrorAssertions.append(
                    APIAssertionResult(
                        title: "Script Error (\(unit.sourceLabel))",
                        passed: false,
                        message: err
                    )
                )
            }
            // If a Collection/Folder pre-request script called `pm.execution.skipRequest()`, do not run downstream pre-request scripts
            if input.phase == .preRequest,
               jsContext.evaluateScript("__ceptraIsSkipped()")?.toBool() == true {
                break
            }
        }
        scriptLineOffset = 0

        // Collect final state back from JS
        let exportJSON = jsContext.evaluateScript("__ceptraExportState()")?.toString() ?? "{}"
        return parseExportedOutcome(
            exportJSON: exportJSON,
            input: input,
            logs: collectedLogs,
            scriptErrorAssertions: scriptErrorAssertions
        )
    }

    // MARK: - CryptoKit Helper

    private static func computeDigest(algorithm: String, message: String, secret: String) -> Data {
        let msgData = Data(message.utf8)
        let keyData = Data(secret.utf8)
        switch algorithm.lowercased() {
        case "sha256":
            return Data(SHA256.hash(data: msgData))
        case "sha512":
            return Data(SHA512.hash(data: msgData))
        case "sha1":
            return Data(Insecure.SHA1.hash(data: msgData))
        case "md5":
            return Data(Insecure.MD5.hash(data: msgData))
        case "hmac-sha256":
            let key = SymmetricKey(data: keyData)
            return Data(HMAC<SHA256>.authenticationCode(for: msgData, using: key))
        case "hmac-sha512":
            let key = SymmetricKey(data: keyData)
            return Data(HMAC<SHA512>.authenticationCode(for: msgData, using: key))
        case "hmac-sha1":
            let key = SymmetricKey(data: keyData)
            return Data(HMAC<Insecure.SHA1>.authenticationCode(for: msgData, using: key))
        default:
            return Data(SHA256.hash(data: msgData))
        }
    }

    // MARK: - Bridge for `pm.sendRequest(...)`

    private static func performBridgeSendRequest(specJSON: String) -> String {
        guard let data = specJSON.data(using: .utf8),
              let spec = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let urlStr = spec["url"] as? String,
              let url = URL(string: urlStr),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return encodeJSON(["error": "Invalid HTTP/HTTPS URL passed to pm.sendRequest."])
        }

        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: sendRequestTimeoutSeconds)
        urlRequest.httpMethod = ((spec["method"] as? String) ?? "GET").uppercased()

        if let headerDict = spec["headers"] as? [String: Any] {
            for (k, v) in headerDict {
                urlRequest.setValue(String(describing: v), forHTTPHeaderField: k)
            }
        }
        if let bodyStr = spec["body"] as? String, !bodyStr.isEmpty {
            urlRequest.httpBody = Data(bodyStr.utf8)
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = sendRequestTimeoutSeconds
        config.timeoutIntervalForResource = sendRequestTimeoutSeconds
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let semaphore = DispatchSemaphore(value: 0)
        var outPayload: [String: Any] = ["error": "Request timed out"]
        let startMono = DispatchTime.now().uptimeNanoseconds

        let task = session.dataTask(with: urlRequest) { respData, response, error in
            let elapsedMs = max(0, Int((DispatchTime.now().uptimeNanoseconds - startMono) / 1_000_000))
            if let error {
                outPayload = ["error": error.localizedDescription, "responseTime": elapsedMs]
            } else if let http = response as? HTTPURLResponse {
                var headersArr: [[String: String]] = []
                for (k, v) in http.allHeaderFields {
                    if let ks = k as? String {
                        headersArr.append(["key": ks, "value": String(describing: v)])
                    }
                }
                let bodyText = respData.flatMap { String(data: $0, encoding: .utf8) ?? String(decoding: $0, as: UTF8.self) } ?? ""
                outPayload = [
                    "code": http.statusCode,
                    "status": HTTPURLResponse.localizedString(forStatusCode: http.statusCode).capitalized,
                    "headers": headersArr,
                    "body": bodyText,
                    "responseTime": elapsedMs,
                    "responseSize": respData?.count ?? 0
                ]
            } else {
                outPayload = ["error": "Non-HTTP response", "responseTime": elapsedMs]
            }
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + sendRequestTimeoutSeconds + 1) == .timedOut {
            task.cancel()
        }
        return encodeJSON(outPayload)
    }

    // MARK: - Payload Serialization & State Extraction

    private static func buildBootstrapPayloadJSON(_ input: APIScriptExecutionContext) -> String {
        let effectiveLocation = input.locationPath.isEmpty
            ? (input.requestName.isEmpty ? [] : [input.requestName])
            : input.locationPath
        var obj: [String: Any] = [
            "phase": input.phase.rawValue,
            "requestID": input.requestID.uuidString,
            "requestName": input.requestName,
            "locationPath": effectiveLocation,
            "method": input.method,
            "url": input.url,
            "headers": input.headers,
            "bodyMode": input.bodyMode,
            "rawBody": input.rawBody,
            "authType": input.authType,
            "env": input.environmentVariables,
            "col": input.collectionVariables,
            "local": input.localVariables,
            "iterationData": input.iterationData
        ]
        if let resp = input.response {
            obj["response"] = [
                "code": resp.statusCode,
                "status": resp.statusText,
                "headers": resp.headers.map { ["key": $0.key, "value": $0.value] },
                "cookies": resp.cookies.map { ["name": $0.name, "value": $0.value, "domain": $0.domain, "path": $0.path] },
                "body": resp.body,
                "responseTime": resp.responseTimeMs,
                "responseSize": resp.responseSizeBytes
            ] as [String: Any]
        }
        return encodeJSON(obj)
    }

    private static func encodeJSON(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    private static func parseExportedOutcome(
        exportJSON: String,
        input: APIScriptExecutionContext,
        logs: [APIScriptLogEntry],
        scriptErrorAssertions: [APIAssertionResult]
    ) -> APIScriptExecutionOutcome {
        guard let data = exportJSON.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return APIScriptExecutionOutcome(
                environmentVariables: input.environmentVariables,
                collectionVariables: input.collectionVariables,
                localVariables: input.localVariables,
                mutatedHeaders: input.headers,
                assertions: scriptErrorAssertions,
                logs: logs
            )
        }

        func stringDict(_ key: String, fallback: [String: String] = [:]) -> [String: String] {
            guard let raw = dict[key] as? [String: Any] else { return fallback }
            var out: [String: String] = [:]
            for (k, v) in raw {
                out[k] = v as? String ?? String(describing: v)
            }
            return out
        }

        func stringArray(_ key: String) -> [String] {
            (dict[key] as? [String]) ?? []
        }

        var assertions: [APIAssertionResult] = []
        if let rawTests = dict["tests"] as? [[String: Any]] {
            for t in rawTests {
                let title = (t["title"] as? String) ?? "Unnamed Test"
                let passed = (t["passed"] as? Bool) ?? false
                let expected = t["expected"] as? String
                let actual = t["actual"] as? String
                let message = t["message"] as? String
                assertions.append(
                    APIAssertionResult(
                        title: title,
                        passed: passed,
                        expected: expected,
                        actual: actual,
                        message: message
                    )
                )
            }
        }
        assertions.append(contentsOf: scriptErrorAssertions)

        let mutatedURL: String? = (dict["urlChanged"] as? Bool == true) ? (dict["url"] as? String) : nil
        let didReplaceURLBase = (dict["urlBaseReplaced"] as? Bool) ?? false
        let mutatedHeaders = stringDict("headers", fallback: input.headers)
        let headerUpserts = stringDict("headerUpserts")
        let headerRemovals = stringArray("headerRemovals")
        let requestSkipped = (dict["requestSkipped"] as? Bool) ?? false
        let hasNextOverride = (dict["hasNextRequestOverride"] as? Bool) ?? false
        let nextRequest = dict["nextRequestOverride"] as? String

        return APIScriptExecutionOutcome(
            environmentVariables: stringDict("env", fallback: input.environmentVariables),
            environmentUpdates: stringDict("envUpdates"),
            environmentUnsets: stringArray("envUnsets"),
            collectionVariables: stringDict("col", fallback: input.collectionVariables),
            collectionUpdates: stringDict("colUpdates"),
            collectionUnsets: stringArray("colUnsets"),
            localVariables: stringDict("local", fallback: input.localVariables),
            mutatedURL: mutatedURL,
            didReplaceURLBase: didReplaceURLBase,
            mutatedHeaders: mutatedHeaders,
            headerUpserts: headerUpserts,
            headerRemovals: headerRemovals,
            assertions: assertions,
            logs: logs,
            requestSkipped: requestSkipped,
            hasNextRequestOverride: hasNextOverride,
            nextRequestOverride: nextRequest
        )
    }

    // MARK: - Postman-Compatible `pm.*` + Chai `expect` + `CryptoJS` Bootstrap

    private static let bootstrapScript: String = #"""
(function(global) {
  'use strict';
  const init = JSON.parse(__ceptraInitJSON || '{}');

  const envMap = Object.assign({}, init.env || {});
  const envRaw = Object.assign({}, init.env || {});
  const colMap = Object.assign({}, init.col || {});
  const colRaw = Object.assign({}, init.col || {});
  const localMap = Object.assign({}, init.local || {});
  const localRaw = Object.assign({}, init.local || {});
  const iterDataMap = Object.assign({}, init.iterationData || {});
  const iterDataRaw = Object.assign({}, init.iterationData || {});
  const envUpdates = {};
  const envUnsets = new Set();
  const colUpdates = {};
  const colUnsets = new Set();
  const testResults = [];
  let requestSkipped = false;
  let hasNextRequestOverride = false;
  let nextRequestOverride = null;
  const executionLocationPath = Array.isArray(init.locationPath) && init.locationPath.length > 0
    ? init.locationPath.map(String)
    : (init.requestName ? [String(init.requestName)] : []);
  let currentScopeName = executionLocationPath.length > 0
    ? executionLocationPath[executionLocationPath.length - 1]
    : String(init.requestName || '');

  global.__ceptraSetCurrentScope = function(name) {
    if (name !== undefined && name !== null && String(name).length > 0) {
      currentScopeName = String(name);
    }
  };
  global.__ceptraIsSkipped = function() {
    return requestSkipped;
  };

  function hasOwn(obj, key) {
    return Object.prototype.hasOwnProperty.call(obj, key);
  }

  function toVarString(val) {
    if (val === undefined || val === null) return '';
    if (typeof val === 'string') return val;
    if (typeof val === 'object') {
      try { return JSON.stringify(val); } catch (_) { return String(val); }
    }
    return String(val);
  }

  function formatLogArg(arg) {
    if (arg === undefined) return 'undefined';
    if (arg === null) return 'null';
    if (typeof arg === 'string') return arg;
    if (arg instanceof Error) return arg.message || String(arg);
    if (typeof arg === 'object') {
      try { return JSON.stringify(arg, null, 2); } catch (_) { return String(arg); }
    }
    return String(arg);
  }

  global.console = {
    log: function() { __ceptraLog('log', Array.prototype.slice.call(arguments).map(formatLogArg).join(' ')); },
    info: function() { __ceptraLog('info', Array.prototype.slice.call(arguments).map(formatLogArg).join(' ')); },
    warn: function() { __ceptraLog('warn', Array.prototype.slice.call(arguments).map(formatLogArg).join(' ')); },
    error: function() { __ceptraLog('error', Array.prototype.slice.call(arguments).map(formatLogArg).join(' ')); },
    debug: function() { __ceptraLog('log', Array.prototype.slice.call(arguments).map(formatLogArg).join(' ')); }
  };

  function mergedAllVars() {
    return Object.assign({}, colMap, envMap, iterDataMap, localMap);
  }

  function mergedAllRawVars() {
    return Object.assign({}, colRaw, envRaw, iterDataRaw, localRaw);
  }

  function resolveTemplateWithVars(template, varsObj) {
    if (template === undefined || template === null) return '';
    return __ceptraResolveTemplate(String(template), JSON.stringify(varsObj));
  }

  function replaceInTemplate(template) {
    return resolveTemplateWithVars(template, mergedAllVars());
  }

  function inferVarType(val) {
    if (val === null || val === undefined) return 'any';
    if (typeof val === 'string' || typeof val === 'number' || typeof val === 'boolean') return typeof val;
    return 'json';
  }

  function makeEntry(k, rawVal, strVal) {
    return {
      id: k,
      key: k,
      value: rawVal,
      enabled: true,
      disabled: false,
      type: inferVarType(rawVal),
      toString: function() { return strVal; },
      valueOf: function() { return rawVal; }
    };
  }

  function attachListMethods(arr, ops) {
    const defs = {
      all: function() { return arr.slice(); },
      each: function(fn, ctx) { if (typeof fn === 'function') arr.forEach(function(item, i) { fn.call(ctx, item, i); }); },
      get: function(key) { return ops.get(key); },
      has: function(key, val) {
        if (arguments.length >= 2) return ops.has(key) && deepEqual(ops.get(key), val);
        return ops.has(key);
      },
      one: function(key) {
        if (key === undefined || key === null) return undefined;
        const k = String(key);
        return arr.find(function(item) { return item.key === k || item.id === k; });
      },
      count: function() { return arr.length; },
      idx: function(i) { return arr[i]; },
      add: function(item) { ops.addItem(item); },
      append: function(item) { ops.addItem(item); },
      prepend: function(item) { ops.addItem(item); },
      insert: function(item) { ops.addItem(item); },
      upsert: function(item) { ops.addItem(item); },
      remove: function(predicateOrKey, ctx) { ops.removeItem(predicateOrKey, ctx); },
      clear: function() { ops.clear(); },
      populate: function(items) { ops.assimilate(items, false); },
      repopulate: function(items) { ops.clear(); ops.assimilate(items, false); },
      assimilate: function(items, prune) { ops.assimilate(items, Boolean(prune)); },
      toObject: function(excludeDisabled, caseSensitive) { return ops.toObject(excludeDisabled, caseSensitive); },
      toJSON: function() {
        return arr.map(function(item) {
          return { id: item.id, key: item.key, value: item.value, enabled: true, type: item.type };
        });
      }
    };
    Object.keys(defs).forEach(function(name) {
      Object.defineProperty(arr, name, { value: defs[name], enumerable: false, configurable: true, writable: true });
    });
    return arr;
  }

  function createVariableScope(scopeName, rawMap, strMap, updatesMap, unsetsSet) {
    const mutationEntries = [];

    function getVal(key) {
      if (key === undefined || key === null) return undefined;
      const k = String(key);
      return hasOwn(rawMap, k) ? rawMap[k] : undefined;
    }

    function setVal(key, val) {
      let targetKey = key;
      let targetVal = val;
      if (key && typeof key === 'object' && !Array.isArray(key)) {
        if (key.disabled === true || key.enabled === false) {
          const skipKey = key.key !== undefined ? key.key : key.id;
          if (skipKey !== undefined && skipKey !== null && skipKey !== '') unsetVal(skipKey);
          return;
        }
        targetKey = key.key !== undefined ? key.key : key.id;
        targetVal = key.value;
      }
      if (targetKey === undefined || targetKey === null || targetKey === '') return;
      const k = String(targetKey);
      const s = toVarString(targetVal);
      rawMap[k] = targetVal;
      strMap[k] = s;
      if (updatesMap) updatesMap[k] = s;
      if (unsetsSet) unsetsSet.delete(k);
      mutationEntries.push(['set', k, targetVal]);
    }

    function unsetVal(key) {
      if (key === undefined || key === null || key === '') return;
      const k = String(key);
      delete rawMap[k];
      delete strMap[k];
      if (updatesMap) delete updatesMap[k];
      if (unsetsSet) unsetsSet.add(k);
      mutationEntries.push(['unset', k]);
    }

    function hasVal(key) {
      if (key === undefined || key === null) return false;
      return hasOwn(rawMap, String(key));
    }

    function clearAll() {
      Object.keys(rawMap).forEach(function(k) { unsetVal(k); });
    }

    function toObj(_excludeDisabled, caseSensitive) {
      const out = {};
      Object.keys(rawMap).forEach(function(k) {
        out[caseSensitive === false ? k.toLowerCase() : k] = rawMap[k];
      });
      return out;
    }

    function assimilateItems(items, prune) {
      if (!items || typeof items !== 'object') return;
      const kept = new Set();
      if (Array.isArray(items)) {
        items.forEach(function(entry) {
          if (!entry || typeof entry !== 'object') return;
          const k = entry.key !== undefined ? entry.key : entry.id;
          if (k === undefined || k === null || k === '') return;
          const ks = String(k);
          if (entry.disabled === true || entry.enabled === false) {
            unsetVal(ks);
            return;
          }
          kept.add(ks);
          setVal(ks, entry.value);
        });
      } else {
        Object.keys(items).forEach(function(k) {
          kept.add(k);
          setVal(k, items[k]);
        });
      }
      if (prune) {
        Object.keys(rawMap).forEach(function(k) {
          if (!kept.has(k)) unsetVal(k);
        });
      }
    }

    function removeItem(predicateOrKey, ctx) {
      if (typeof predicateOrKey === 'function') {
        Object.keys(rawMap).forEach(function(k) {
          if (predicateOrKey.call(ctx, makeEntry(k, rawMap[k], strMap[k]))) unsetVal(k);
        });
      } else if (predicateOrKey && typeof predicateOrKey === 'object') {
        const k = predicateOrKey.key !== undefined ? predicateOrKey.key : predicateOrKey.id;
        unsetVal(k);
      } else {
        unsetVal(predicateOrKey);
      }
    }

    function buildList() {
      const arr = Object.keys(rawMap).map(function(k) { return makeEntry(k, rawMap[k], strMap[k]); });
      return attachListMethods(arr, {
        get: getVal,
        has: hasVal,
        addItem: setVal,
        removeItem: removeItem,
        clear: clearAll,
        assimilate: assimilateItems,
        toObject: toObj
      });
    }

    const mutationsAPI = {
      count: function() { return mutationEntries.length; },
      all: function() { return mutationEntries.slice(); },
      toObject: function() { return toObj(true, true); }
    };

    return {
      id: scopeName + '-scope',
      name: scopeName,
      disabled: false,
      isVariableScope: true,
      mutations: mutationsAPI,
      get: getVal,
      set: setVal,
      unset: unsetVal,
      has: hasVal,
      clear: clearAll,
      toObject: toObj,
      toJSON: function() { return toObj(true, true); },
      replaceIn: function(template) {
        return resolveTemplateWithVars(template, Object.assign({}, mergedAllVars(), strMap));
      },
      syncVariablesFrom: function(obj, _track, prune) {
        assimilateItems(obj, Boolean(prune));
        return mutationsAPI;
      },
      syncVariablesTo: function(obj) {
        const target = (obj && typeof obj === 'object') ? obj : {};
        Object.keys(rawMap).forEach(function(k) { target[k] = rawMap[k]; });
        return target;
      },
      repopulate: function(items) {
        clearAll();
        assimilateItems(items, false);
      },
      assimilate: function(items, prune) { assimilateItems(items, Boolean(prune)); },
      add: setVal,
      upsert: setVal,
      remove: removeItem,
      all: function() { return buildList().all(); },
      each: function(fn, ctx) { buildList().each(fn, ctx); },
      keys: function() { return Object.keys(rawMap); },
      count: function() { return Object.keys(rawMap).length; },
      one: function(key) { return buildList().one(key); },
      idx: function(i) { return buildList().idx(i); },
      find: function(fn, ctx) { return buildList().find(fn, ctx); },
      filter: function(fn, ctx) { return buildList().filter(fn, ctx); },
      map: function(fn, ctx) { return buildList().map(fn, ctx); },
      get values() { return buildList(); }
    };
  }

  // Variable scopes (full Postman VariableScope + VariableList compatibility)
  const environmentScope = createVariableScope('environment', envRaw, envMap, envUpdates, envUnsets);
  const collectionScope = createVariableScope('collectionVariables', colRaw, colMap, colUpdates, colUnsets);
  const iterationDataScope = createVariableScope('iterationData', iterDataRaw, iterDataMap, null, null);
  const localScope = createVariableScope('local', localRaw, localMap, null, null);

  function buildMergedVariableList() {
    const mergedRaw = mergedAllRawVars();
    const mergedStr = mergedAllVars();
    const arr = Object.keys(mergedRaw).map(function(k) { return makeEntry(k, mergedRaw[k], mergedStr[k]); });
    return attachListMethods(arr, {
      get: function(key) { return variablesScope.get(key); },
      has: function(key) { return variablesScope.has(key); },
      addItem: function(item) { localScope.set(item); },
      removeItem: function(p, ctx) { localScope.remove(p, ctx); },
      clear: function() { localScope.clear(); },
      assimilate: function(items, prune) { localScope.assimilate(items, prune); },
      toObject: function(excludeDisabled, caseSensitive) { return variablesScope.toObject(excludeDisabled, caseSensitive); }
    });
  }

  const variablesScope = {
    id: 'variables-scope',
    name: 'variables',
    disabled: false,
    isVariableScope: true,
    get: function(key) {
      if (key === undefined || key === null) return undefined;
      const k = String(key);
      if (hasOwn(localRaw, k)) return localRaw[k];
      if (hasOwn(iterDataRaw, k)) return iterDataRaw[k];
      if (hasOwn(envRaw, k)) return envRaw[k];
      if (hasOwn(colRaw, k)) return colRaw[k];
      if (k.startsWith('$')) {
        const dyn = replaceInTemplate('{{' + k + '}}');
        if (dyn !== '{{' + k + '}}') return dyn;
      }
      return undefined;
    },
    set: function(key, val) { localScope.set(key, val); },
    unset: function(key) { localScope.unset(key); },
    clear: function() { localScope.clear(); },
    has: function(key) {
      if (key === undefined || key === null) return false;
      const k = String(key);
      return hasOwn(localRaw, k) || hasOwn(iterDataRaw, k) || hasOwn(envRaw, k) || hasOwn(colRaw, k);
    },
    toObject: function(_excludeDisabled, caseSensitive) {
      const merged = mergedAllRawVars();
      if (caseSensitive !== false) return merged;
      const out = {};
      Object.keys(merged).forEach(function(k) { out[k.toLowerCase()] = merged[k]; });
      return out;
    },
    toJSON: mergedAllRawVars,
    syncVariablesFrom: function(obj, track, prune) { return localScope.syncVariablesFrom(obj, track, prune); },
    syncVariablesTo: function(obj) {
      const target = (obj && typeof obj === 'object') ? obj : {};
      const merged = mergedAllRawVars();
      Object.keys(merged).forEach(function(k) { target[k] = merged[k]; });
      return target;
    },
    repopulate: function(items) { localScope.repopulate(items); },
    all: function() { return buildMergedVariableList().all(); },
    each: function(fn, ctx) { buildMergedVariableList().each(fn, ctx); },
    keys: function() { return Object.keys(mergedAllRawVars()); },
    count: function() { return Object.keys(mergedAllRawVars()).length; },
    get values() { return buildMergedVariableList(); },
    replaceIn: replaceInTemplate
  };

  // Request headers helper (case-insensitive lookups + Postman add/upsert/remove + delta tracking)
  const reqHeaders = Object.assign({}, init.headers || {});
  const headerUpserts = {};
  const headerRemovals = new Set();
  function findHeaderKey(map, name) {
    const lower = String(name || '').toLowerCase();
    return Object.keys(map).find(function(k) { return k.toLowerCase() === lower; });
  }
  function recordHeaderUpsert(k, v) {
    const existingUpsert = findHeaderKey(headerUpserts, k);
    if (existingUpsert && existingUpsert !== k) delete headerUpserts[existingUpsert];
    headerUpserts[k] = v;
    headerRemovals.delete(k.toLowerCase());
  }

  const reqHeadersAPI = {
    get: function(name) {
      const k = findHeaderKey(reqHeaders, name);
      return k !== undefined ? reqHeaders[k] : undefined;
    },
    has: function(name) { return findHeaderKey(reqHeaders, name) !== undefined; },
    add: function(keyOrObj, value) {
      if (typeof keyOrObj === 'object' && keyOrObj !== null) {
        if (keyOrObj.key) {
          const k = String(keyOrObj.key);
          const v = toVarString(keyOrObj.value);
          reqHeaders[k] = v;
          recordHeaderUpsert(k, v);
        }
      } else if (typeof keyOrObj === 'string') {
        if (value === undefined && keyOrObj.indexOf(':') !== -1) {
          const idx = keyOrObj.indexOf(':');
          const k = keyOrObj.slice(0, idx).trim();
          const v = keyOrObj.slice(idx + 1).trim();
          reqHeaders[k] = v;
          recordHeaderUpsert(k, v);
        } else {
          const v = toVarString(value);
          reqHeaders[keyOrObj] = v;
          recordHeaderUpsert(keyOrObj, v);
        }
      }
    },
    upsert: function(keyOrObj, value) {
      let k, v;
      if (typeof keyOrObj === 'object' && keyOrObj !== null) {
        k = String(keyOrObj.key || '');
        v = toVarString(keyOrObj.value);
      } else {
        k = String(keyOrObj || '');
        v = toVarString(value);
      }
      if (!k) return;
      const existing = findHeaderKey(reqHeaders, k);
      if (existing && existing !== k) delete reqHeaders[existing];
      reqHeaders[k] = v;
      recordHeaderUpsert(k, v);
    },
    remove: function(name) {
      const existing = findHeaderKey(reqHeaders, name);
      if (existing) delete reqHeaders[existing];
      const existingUpsert = findHeaderKey(headerUpserts, name);
      if (existingUpsert) delete headerUpserts[existingUpsert];
      const lower = String(name || '').toLowerCase();
      if (lower) headerRemovals.add(lower);
    },
    all: function() {
      return Object.keys(reqHeaders).map(function(k) { return { key: k, value: reqHeaders[k] }; });
    },
    each: function(fn) {
      if (typeof fn === 'function') reqHeadersAPI.all().forEach(fn);
    },
    toObject: function() { return Object.assign({}, reqHeaders); }
  };

  let currentRequestURL = String(init.url || '');
  let requestURLChanged = false;
  let requestURLBaseReplaced = false;

  function parseQueryPairs(urlStr) {
    const idx = urlStr.indexOf('?');
    if (idx === -1) return [];
    const qs = urlStr.slice(idx + 1).split('#')[0];
    if (!qs) return [];
    return qs.split('&').filter(Boolean).map(function(pair) {
      const eq = pair.indexOf('=');
      if (eq === -1) return { key: decodeURIComponent(pair), value: '' };
      return {
        key: decodeURIComponent(pair.slice(0, eq).replace(/\+/g, ' ')),
        value: decodeURIComponent(pair.slice(eq + 1).replace(/\+/g, ' '))
      };
    });
  }

  function writeQueryPairs(pairs) {
    const hashParts = currentRequestURL.split('#');
    const base = hashParts[0].split('?')[0];
    const hash = hashParts.length > 1 ? '#' + hashParts.slice(1).join('#') : '';
    const qs = pairs
      .filter(function(p) { return p && p.key; })
      .map(function(p) { return encodeURIComponent(p.key) + '=' + encodeURIComponent(p.value || ''); })
      .join('&');
    currentRequestURL = base + (qs ? '?' + qs : '') + hash;
    requestURLChanged = true;
  }

  function makeURLObject(rawStr) {
    const protoMatch = currentRequestURL.match(/^([a-zA-Z][a-zA-Z0-9+.-]*):\/\//);
    const hostPortMatch = currentRequestURL.match(/^https?:\/\/([^\/?#]+)/i);
    const hostPort = hostPortMatch ? hostPortMatch[1] : '';
    const hostParts = hostPort.split(':');
    const hostName = hostParts[0] || '';
    const portStr = hostParts.length > 1 ? hostParts[1] : undefined;
    const pathMatch = currentRequestURL.match(/^https?:\/\/[^\/?#]+([^?#]*)/i);
    const pathStr = pathMatch ? (pathMatch[1] || '/') : currentRequestURL.split('?')[0];

    const queryAPI = {
      all: function() { return parseQueryPairs(currentRequestURL); },
      get: function(key) {
        const found = parseQueryPairs(currentRequestURL).find(function(p) { return p.key === key; });
        return found ? found.value : undefined;
      },
      has: function(key) {
        return parseQueryPairs(currentRequestURL).some(function(p) { return p.key === key; });
      },
      add: function(keyOrObj, value) {
        const pairs = parseQueryPairs(currentRequestURL);
        if (typeof keyOrObj === 'object' && keyOrObj !== null) {
          if (keyOrObj.key) pairs.push({ key: String(keyOrObj.key), value: toVarString(keyOrObj.value) });
        } else if (typeof keyOrObj === 'string') {
          pairs.push({ key: keyOrObj, value: toVarString(value) });
        }
        writeQueryPairs(pairs);
      },
      upsert: function(keyOrObj, value) {
        const k = (typeof keyOrObj === 'object' && keyOrObj !== null) ? String(keyOrObj.key || '') : String(keyOrObj || '');
        const v = (typeof keyOrObj === 'object' && keyOrObj !== null) ? toVarString(keyOrObj.value) : toVarString(value);
        if (!k) return;
        const pairs = parseQueryPairs(currentRequestURL);
        const idx = pairs.findIndex(function(p) { return p.key === k; });
        if (idx >= 0) pairs[idx].value = v;
        else pairs.push({ key: k, value: v });
        writeQueryPairs(pairs);
      },
      remove: function(key) {
        const pairs = parseQueryPairs(currentRequestURL).filter(function(p) { return p.key !== key; });
        writeQueryPairs(pairs);
      },
      each: function(fn) { if (typeof fn === 'function') parseQueryPairs(currentRequestURL).forEach(fn); },
      toObject: function() {
        const o = {};
        parseQueryPairs(currentRequestURL).forEach(function(p) { o[p.key] = p.value; });
        return o;
      }
    };

    const obj = {
      raw: rawStr,
      protocol: protoMatch ? protoMatch[1] : undefined,
      host: hostName ? hostName.split('.') : [],
      port: portStr,
      path: pathStr.split('/').filter(Boolean),
      query: queryAPI,
      variables: { get: function() { return undefined; }, has: function() { return false; }, all: function() { return []; }, toObject: function() { return {}; } },
      toString: function() { return currentRequestURL; },
      valueOf: function() { return currentRequestURL; },
      update: function(nextUrl) {
        currentRequestURL = String(nextUrl || '');
        requestURLChanged = true;
        requestURLBaseReplaced = true;
      },
      getHost: function() { return hostName; },
      getPath: function() { return pathStr; },
      getPathWithQuery: function() {
        const qs = obj.getQueryString();
        return qs ? (pathStr + '?' + qs) : pathStr;
      },
      getRemote: function(forcePort) {
        return portStr ? (hostName + ':' + portStr) : (forcePort ? hostName + (obj.protocol === 'https' ? ':443' : ':80') : hostName);
      },
      getQueryString: function() {
        const idx = currentRequestURL.indexOf('?');
        return idx === -1 ? '' : currentRequestURL.slice(idx + 1).split('#')[0];
      },
      addQueryParams: function(params) {
        if (typeof params === 'string') {
          params.split('&').filter(Boolean).forEach(function(pair) {
            const eq = pair.indexOf('=');
            queryAPI.add(eq === -1 ? pair : pair.slice(0, eq), eq === -1 ? '' : pair.slice(eq + 1));
          });
        } else if (Array.isArray(params)) {
          params.forEach(function(p) { queryAPI.add(p); });
        } else if (params && typeof params === 'object') {
          if (params.key !== undefined) queryAPI.add(params);
          else Object.keys(params).forEach(function(k) { queryAPI.add(k, params[k]); });
        }
      },
      removeQueryParams: function(params) {
        const list = Array.isArray(params) ? params : [params];
        list.forEach(function(k) { queryAPI.remove(String(k)); });
      }
    };
    return obj;
  }

  const pmRequest = {
    method: String(init.method || 'GET'),
    headers: reqHeadersAPI,
    body: {
      mode: String(init.bodyMode || 'none'),
      raw: String(init.rawBody || ''),
      toString: function() { return String(init.rawBody || ''); }
    },
    auth: { type: String(init.authType || 'none') }
  };
  Object.defineProperty(pmRequest, 'url', {
    get: function() { return makeURLObject(currentRequestURL); },
    set: function(v) {
      currentRequestURL = (v && typeof v === 'object' && v.raw !== undefined) ? String(v.raw) : String(v || '');
      requestURLChanged = true;
      requestURLBaseReplaced = true;
    },
    enumerable: true
  });

  // Deep equality & Chai-compatible `pm.expect`
  function deepEqual(a, b) {
    if (a === b) return true;
    if (a === null || b === null || a === undefined || b === undefined) return false;
    if (Number.isNaN(a) && Number.isNaN(b)) return true;
    if (typeof a !== typeof b) return false;
    if (Array.isArray(a) || Array.isArray(b)) {
      if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
      for (let i = 0; i < a.length; i++) {
        if (!deepEqual(a[i], b[i])) return false;
      }
      return true;
    }
    if (typeof a === 'object') {
      const ka = Object.keys(a);
      const kb = Object.keys(b);
      if (ka.length !== kb.length) return false;
      for (let i = 0; i < ka.length; i++) {
        const k = ka[i];
        if (!Object.prototype.hasOwnProperty.call(b, k) || !deepEqual(a[k], b[k])) return false;
      }
      return true;
    }
    return false;
  }

  function describeVal(v) {
    if (v === undefined) return 'undefined';
    if (v === null) return 'null';
    if (typeof v === 'string') return JSON.stringify(v);
    if (typeof v === 'object') {
      try {
        const s = JSON.stringify(v);
        return s.length > 160 ? s.slice(0, 160) + '…' : s;
      } catch (_) { return String(v); }
    }
    return String(v);
  }

  function typeOfValue(v) {
    if (v === null) return 'null';
    if (v === undefined) return 'undefined';
    if (Array.isArray(v)) return 'array';
    if (v instanceof RegExp) return 'regexp';
    if (v instanceof Date) return 'date';
    return typeof v;
  }

  function getNestedProperty(obj, path) {
    if (obj === null || obj === undefined) return { exists: false, value: undefined };
    const parts = String(path).replace(/\[(\d+)\]/g, '.$1').split('.').filter(Boolean);
    let cur = obj;
    for (let i = 0; i < parts.length; i++) {
      if (cur === null || cur === undefined || !(parts[i] in Object(cur))) {
        return { exists: false, value: undefined };
      }
      cur = cur[parts[i]];
    }
    return { exists: true, value: cur };
  }

  function buildResponseObject(snap) {
    if (!snap) return undefined;
    const rawHeaders = snap.headers || [];
    const headerObj = {};
    rawHeaders.forEach(function(h) { headerObj[h.key] = h.value; });
    const rawCookies = snap.cookies || [];
    const cookieObj = {};
    rawCookies.forEach(function(c) { cookieObj[c.name] = c.value; });

    let cachedJSON = null;
    let didParseJSON = false;
    let jsonParseError = null;

    function parseJSONOnce() {
      if (!didParseJSON) {
        didParseJSON = true;
        try {
          cachedJSON = JSON.parse(snap.body || '');
        } catch (e) {
          jsonParseError = e;
        }
      }
      if (jsonParseError) throw jsonParseError;
      return cachedJSON;
    }

    const respObj = {
      __isCeptraResponse: true,
      code: Number(snap.code || 0),
      status: String(snap.status || ''),
      reason: function() { return String(snap.status || ''); },
      responseTime: Number(snap.responseTime || 0),
      responseSize: Number(snap.responseSize || 0),
      size: function() {
        const bodyBytes = Number(snap.responseSize || 0);
        const headerBytes = rawHeaders.reduce(function(acc, h) { return acc + String(h.key || '').length + String(h.value || '').length + 4; }, 0);
        return { body: bodyBytes, header: headerBytes, total: bodyBytes + headerBytes };
      },
      text: function() { return String(snap.body || ''); },
      json: function() { return parseJSONOnce(); },
      jsonp: function() {
        const txt = String(snap.body || '').trim();
        const m = txt.match(/^[a-zA-Z0-9_$.]+\(([\s\S]*)\);?$/);
        return JSON.parse(m ? m[1] : txt);
      },
      headers: {
        get: function(name) {
          const lower = String(name || '').toLowerCase();
          const found = rawHeaders.find(function(h) { return String(h.key || '').toLowerCase() === lower; });
          return found ? found.value : undefined;
        },
        has: function(name) {
          const lower = String(name || '').toLowerCase();
          return rawHeaders.some(function(h) { return String(h.key || '').toLowerCase() === lower; });
        },
        all: function() { return rawHeaders.slice(); },
        each: function(fn) { if (typeof fn === 'function') rawHeaders.forEach(fn); },
        toObject: function() { return Object.assign({}, headerObj); }
      },
      cookies: {
        get: function(name) {
          const found = rawCookies.find(function(c) { return c.name === name; });
          return found ? found.value : undefined;
        },
        has: function(name) { return rawCookies.some(function(c) { return c.name === name; }); },
        all: function() { return rawCookies.slice(); },
        toObject: function() { return Object.assign({}, cookieObj); }
      }
    };

    function createResponseAssertion(negate) {
      function check(cond, msg, negMsg) {
        const ok = negate ? !cond : !!cond;
        if (!ok) {
          const err = new Error(negate ? (negMsg || ('Not ' + msg)) : msg);
          err.__assertion = true;
          throw err;
        }
        return chain;
      }

      const chain = {
        get to() { return chain; },
        get be() { return chain; },
        get been() { return chain; },
        get is() { return chain; },
        get have() { return chain; },
        get has() { return chain; },
        get with() { return chain; },
        get and() { return chain; },
        get not() { return createResponseAssertion(!negate); },
        get ok() { return check(respObj.code === 200, 'Expected response status 200 OK, got ' + respObj.code); },
        get success() { return check(respObj.code >= 200 && respObj.code < 300, 'Expected 2xx status, got ' + respObj.code); },
        get info() { return check(respObj.code >= 100 && respObj.code < 200, 'Expected 1xx status, got ' + respObj.code); },
        get redirection() { return check(respObj.code >= 300 && respObj.code < 400, 'Expected 3xx status, got ' + respObj.code); },
        get clientError() { return check(respObj.code >= 400 && respObj.code < 500, 'Expected 4xx status, got ' + respObj.code); },
        get serverError() { return check(respObj.code >= 500 && respObj.code < 600, 'Expected 5xx status, got ' + respObj.code); },
        get error() { return check(respObj.code >= 400, 'Expected 4xx/5xx error status, got ' + respObj.code); },
        get accepted() { return check(respObj.code === 202, 'Expected status 202, got ' + respObj.code); },
        get badRequest() { return check(respObj.code === 400, 'Expected status 400, got ' + respObj.code); },
        get unauthorized() { return check(respObj.code === 401, 'Expected status 401, got ' + respObj.code); },
        get forbidden() { return check(respObj.code === 403, 'Expected status 403, got ' + respObj.code); },
        get notFound() { return check(respObj.code === 404, 'Expected status 404, got ' + respObj.code); },
        get withBody() { return check((snap.body || '').length > 0, 'Expected response to have a non-empty body'); },
        get json() {
          let valid = false;
          try { parseJSONOnce(); valid = true; } catch (_) { valid = false; }
          return check(valid, 'Expected response body to be valid JSON');
        },
        status: function(expected) {
          if (typeof expected === 'number') {
            return check(respObj.code === expected, 'Expected status ' + expected + ', got ' + respObj.code);
          }
          const match = respObj.status.toLowerCase() === String(expected).toLowerCase() || String(respObj.code) === String(expected);
          return check(match, 'Expected status "' + expected + '", got ' + respObj.code + ' ' + respObj.status);
        },
        header: function(key, expectedValue) {
          const val = respObj.headers.get(key);
          if (expectedValue === undefined) {
            return check(val !== undefined, 'Expected response header "' + key + '" to exist');
          }
          const match = val !== undefined && (val === expectedValue || String(val).toLowerCase().indexOf(String(expectedValue).toLowerCase()) !== -1);
          return check(match, 'Expected header "' + key + '" to match "' + expectedValue + '", got ' + describeVal(val));
        },
        body: function(expected) {
          const body = respObj.text();
          if (expected === undefined) {
            return check(body.length > 0, 'Expected non-empty response body');
          }
          if (expected instanceof RegExp) {
            return check(expected.test(body), 'Expected response body to match ' + expected);
          }
          return check(body === expected, 'Expected response body to equal ' + describeVal(expected));
        },
        jsonBody: function(path, expectedValue) {
          let parsed;
          try { parsed = parseJSONOnce(); } catch (e) {
            return check(false, 'Response is not valid JSON: ' + e.message);
          }
          if (path === undefined) return check(true, '');
          if (typeof path === 'object' && path !== null) {
            return check(deepEqual(parsed, path), 'Expected JSON body to equal ' + describeVal(path));
          }
          const lookup = getNestedProperty(parsed, path);
          if (expectedValue === undefined) {
            return check(lookup.exists, 'Expected JSON body to have path "' + path + '"');
          }
          return check(lookup.exists && deepEqual(lookup.value, expectedValue), 'Expected JSON path "' + path + '" to equal ' + describeVal(expectedValue) + ', got ' + describeVal(lookup.value));
        },
        jsonSchema: function() { return chain; }
      };
      return chain;
    }

    Object.defineProperty(respObj, 'to', {
      get: function() { return createResponseAssertion(false); },
      enumerable: true
    });
    return respObj;
  }

  function createExpect(actual, customMessage, flags) {
    const f = Object.assign({ negate: false, deep: false, nested: false, include: false, any: false, all: false, lengthTarget: false }, flags || {});

    function fail(defaultMsg, negMsg, expected, act) {
      const prefix = customMessage ? (customMessage + ': ') : '';
      const err = new Error(prefix + (f.negate ? (negMsg || ('Not ' + defaultMsg)) : defaultMsg));
      err.__assertion = true;
      if (expected !== undefined) err.expected = describeVal(expected);
      if (act !== undefined) err.actual = describeVal(act);
      throw err;
    }

    function assertCond(cond, defaultMsg, negMsg, expected, act) {
      const ok = f.negate ? !cond : !!cond;
      if (!ok) fail(defaultMsg, negMsg, expected, act !== undefined ? act : actual);
      return api;
    }

    function targetLength() {
      if (actual === null || actual === undefined) return undefined;
      if (typeof actual.length === 'number') return actual.length;
      if (typeof actual.size === 'number') return actual.size;
      return undefined;
    }

    function valueForNumericCompare() {
      return f.lengthTarget ? targetLength() : actual;
    }

    function next(patch) {
      return createExpect(actual, customMessage, Object.assign({}, f, patch));
    }

    const api = {
      get to() { return api; },
      get be() { return api; },
      get been() { return api; },
      get is() { return api; },
      get that() { return api; },
      get which() { return api; },
      get and() { return api; },
      get has() { return api; },
      get have() { return api; },
      get with() { return api; },
      get at() { return api; },
      get of() { return api; },
      get same() { return api; },
      get but() { return api; },
      get does() { return api; },
      get still() { return api; },
      get also() { return api; },
      get own() { return api; },

      get not() { return next({ negate: !f.negate }); },
      get deep() { return next({ deep: true }); },
      get nested() { return next({ nested: true }); },
      get any() { return next({ any: true, all: false }); },
      get all() { return next({ all: true, any: false }); },

      get ok() { return assertCond(Boolean(actual), 'Expected ' + describeVal(actual) + ' to be truthy', 'Expected ' + describeVal(actual) + ' to be falsy'); },
      get true() { return assertCond(actual === true, 'Expected ' + describeVal(actual) + ' to be true', 'Expected value not to be true', true, actual); },
      get false() { return assertCond(actual === false, 'Expected ' + describeVal(actual) + ' to be false', 'Expected value not to be false', false, actual); },
      get null() { return assertCond(actual === null, 'Expected ' + describeVal(actual) + ' to be null', 'Expected value not to be null', null, actual); },
      get undefined() { return assertCond(actual === undefined, 'Expected ' + describeVal(actual) + ' to be undefined', 'Expected value not to be undefined', undefined, actual); },
      get NaN() { return assertCond(Number.isNaN(actual), 'Expected ' + describeVal(actual) + ' to be NaN', 'Expected value not to be NaN'); },
      get exist() { return assertCond(actual !== null && actual !== undefined, 'Expected value to exist, got ' + describeVal(actual), 'Expected ' + describeVal(actual) + ' not to exist'); },
      get empty() {
        let isEmpty = false;
        if (typeof actual === 'string' || Array.isArray(actual)) isEmpty = actual.length === 0;
        else if (actual && typeof actual === 'object') isEmpty = Object.keys(actual).length === 0;
        return assertCond(isEmpty, 'Expected ' + describeVal(actual) + ' to be empty', 'Expected ' + describeVal(actual) + ' not to be empty');
      },
      get json() {
        if (actual && actual.__isCeptraResponse) {
          actual.to.json;
          return api;
        }
        let valid = false;
        try { JSON.parse(String(actual)); valid = true; } catch (_) {}
        return assertCond(valid, 'Expected value to be valid JSON');
      },

      equal: function(expected) {
        const eq = f.deep ? deepEqual(actual, expected) : (actual === expected);
        return assertCond(eq, 'Expected ' + describeVal(actual) + ' to equal ' + describeVal(expected), 'Expected ' + describeVal(actual) + ' not to equal ' + describeVal(expected), expected, actual);
      },
      equals: function(expected) { return api.equal(expected); },
      eq: function(expected) { return api.equal(expected); },
      eql: function(expected) {
        return assertCond(deepEqual(actual, expected), 'Expected ' + describeVal(actual) + ' to deeply equal ' + describeVal(expected), 'Expected ' + describeVal(actual) + ' not to deeply equal ' + describeVal(expected), expected, actual);
      },

      a: function(typeName) {
        const expected = String(typeName || '').toLowerCase();
        const got = typeOfValue(actual);
        return assertCond(got === expected, 'Expected ' + describeVal(actual) + ' to be a ' + expected + ', got ' + got, 'Expected ' + describeVal(actual) + ' not to be a ' + expected, expected, got);
      },
      an: function(typeName) { return api.a(typeName); },

      string: function(substr) {
        const ok = typeof actual === 'string' && actual.indexOf(String(substr)) !== -1;
        return assertCond(ok, 'Expected ' + describeVal(actual) + ' to contain string ' + describeVal(substr), 'Expected ' + describeVal(actual) + ' not to contain string ' + describeVal(substr), substr, actual);
      },

      members: function(expectedList) {
        const exp = Array.isArray(expectedList) ? expectedList : [];
        if (!Array.isArray(actual)) {
          return assertCond(false, 'Expected ' + describeVal(actual) + ' to be an array');
        }
        const eqFn = f.deep ? deepEqual : function(a, b) { return a === b; };
        const hasAll = exp.every(function(item) { return actual.some(function(el) { return eqFn(el, item); }); });
        const ok = f.include ? hasAll : (hasAll && actual.length === exp.length);
        return assertCond(ok, 'Expected ' + describeVal(actual) + ' to have members ' + describeVal(exp), 'Expected ' + describeVal(actual) + ' not to have members ' + describeVal(exp), exp, actual);
      },

      above: function(n) {
        const v = valueForNumericCompare();
        return assertCond(typeof v === 'number' && v > n, 'Expected ' + v + ' to be above ' + n, 'Expected ' + v + ' not to be above ' + n, '> ' + n, v);
      },
      gt: function(n) { return api.above(n); },
      greaterThan: function(n) { return api.above(n); },
      least: function(n) {
        const v = valueForNumericCompare();
        return assertCond(typeof v === 'number' && v >= n, 'Expected ' + v + ' to be at least ' + n, 'Expected ' + v + ' to be below ' + n, '>= ' + n, v);
      },
      gte: function(n) { return api.least(n); },
      below: function(n) {
        const v = valueForNumericCompare();
        return assertCond(typeof v === 'number' && v < n, 'Expected ' + v + ' to be below ' + n, 'Expected ' + v + ' not to be below ' + n, '< ' + n, v);
      },
      lt: function(n) { return api.below(n); },
      lessThan: function(n) { return api.below(n); },
      most: function(n) {
        const v = valueForNumericCompare();
        return assertCond(typeof v === 'number' && v <= n, 'Expected ' + v + ' to be at most ' + n, 'Expected ' + v + ' to be above ' + n, '<= ' + n, v);
      },
      lte: function(n) { return api.most(n); },
      within: function(lo, hi) {
        const v = valueForNumericCompare();
        return assertCond(typeof v === 'number' && v >= lo && v <= hi, 'Expected ' + v + ' to be within ' + lo + '..' + hi, 'Expected ' + v + ' not to be within ' + lo + '..' + hi, lo + '..' + hi, v);
      },

      property: function(name, expectedVal) {
        const lookup = f.nested ? getNestedProperty(actual, name) : {
          exists: actual !== null && actual !== undefined && (name in Object(actual)),
          value: (actual !== null && actual !== undefined) ? actual[name] : undefined
        };
        if (arguments.length === 1) {
          assertCond(lookup.exists, 'Expected object to have property "' + name + '"', 'Expected object not to have property "' + name + '"');
          return createExpect(lookup.value, customMessage, Object.assign({}, f, { negate: false }));
        }
        const match = lookup.exists && (f.deep ? deepEqual(lookup.value, expectedVal) : lookup.value === expectedVal);
        return assertCond(match, 'Expected property "' + name + '" to equal ' + describeVal(expectedVal) + ', got ' + describeVal(lookup.value), 'Expected property "' + name + '" not to equal ' + describeVal(expectedVal), expectedVal, lookup.value);
      },

      keys: function() {
        let expectedKeys = [];
        for (let i = 0; i < arguments.length; i++) {
          const a = arguments[i];
          if (Array.isArray(a)) expectedKeys = expectedKeys.concat(a.map(String));
          else if (a && typeof a === 'object') expectedKeys = expectedKeys.concat(Object.keys(a));
          else expectedKeys.push(String(a));
        }
        const actualKeys = (actual && typeof actual === 'object') ? Object.keys(actual) : [];
        let ok = false;
        if (f.any) {
          ok = expectedKeys.some(function(k) { return actualKeys.indexOf(k) !== -1; });
        } else if (f.include) {
          ok = expectedKeys.every(function(k) { return actualKeys.indexOf(k) !== -1; });
        } else {
          ok = expectedKeys.length === actualKeys.length && expectedKeys.every(function(k) { return actualKeys.indexOf(k) !== -1; });
        }
        return assertCond(ok, 'Expected keys ' + describeVal(expectedKeys) + ', got ' + describeVal(actualKeys), 'Expected not to have keys ' + describeVal(expectedKeys), expectedKeys, actualKeys);
      },
      key: function() { return api.keys.apply(api, arguments); },

      match: function(re) {
        const regex = re instanceof RegExp ? re : new RegExp(String(re));
        const ok = typeof actual === 'string' && regex.test(actual);
        return assertCond(ok, 'Expected ' + describeVal(actual) + ' to match ' + regex, 'Expected ' + describeVal(actual) + ' not to match ' + regex);
      },

      oneOf: function(list) {
        const arr = Array.isArray(list) ? list : [];
        const ok = arr.some(function(item) { return deepEqual(item, actual); });
        return assertCond(ok, 'Expected ' + describeVal(actual) + ' to be one of ' + describeVal(arr), 'Expected ' + describeVal(actual) + ' not to be one of ' + describeVal(arr), arr, actual);
      },

      satisfy: function(fn) {
        const ok = typeof fn === 'function' && Boolean(fn(actual));
        return assertCond(ok, 'Expected ' + describeVal(actual) + ' to satisfy predicate', 'Expected ' + describeVal(actual) + ' not to satisfy predicate');
      },

      throw: function(expectedErr) {
        let threw = false;
        let caught = null;
        try {
          if (typeof actual === 'function') actual();
        } catch (e) {
          threw = true;
          caught = e;
        }
        if (threw && expectedErr !== undefined) {
          const msg = caught && caught.message ? caught.message : String(caught);
          if (expectedErr instanceof RegExp) threw = expectedErr.test(msg);
          else if (typeof expectedErr === 'string') threw = msg.indexOf(expectedErr) !== -1;
        }
        return assertCond(threw, 'Expected function to throw an error', 'Expected function not to throw, but threw: ' + (caught ? caught.message : ''));
      },

      status: function(codeOrText) {
        if (actual && actual.__isCeptraResponse) {
          const runner = f.negate ? actual.to.not : actual.to;
          runner.status(codeOrText);
          return api;
        }
        return api.equal(codeOrText);
      },

      header: function(name, expectedValue) {
        if (actual && actual.__isCeptraResponse) {
          const runner = f.negate ? actual.to.not : actual.to;
          runner.header(name, expectedValue);
          return api;
        }
        return assertCond(false, 'Target is not a pm.response object');
      }
    };

    // Chainable `include` / `includes` / `contain` / `contains` (works as `.include('x')` AND `.include.keys('a')` / `.include.members([1])`)
    function makeIncludeFn() {
      const fn = function(val) {
        if (arguments.length === 0) return next({ include: true });
        let ok = false;
        if (typeof actual === 'string') {
          ok = actual.indexOf(String(val)) !== -1;
        } else if (Array.isArray(actual)) {
          ok = f.deep ? actual.some(function(el) { return deepEqual(el, val); }) : actual.indexOf(val) !== -1;
        } else if (actual && typeof actual === 'object' && val && typeof val === 'object') {
          ok = Object.keys(val).every(function(k) {
            return Object.prototype.hasOwnProperty.call(actual, k) && (f.deep ? deepEqual(actual[k], val[k]) : actual[k] === val[k]);
          });
        }
        return assertCond(ok, 'Expected ' + describeVal(actual) + ' to include ' + describeVal(val), 'Expected ' + describeVal(actual) + ' not to include ' + describeVal(val), val, actual);
      };
      ['keys', 'key', 'members', 'all', 'any', 'deep', 'nested', 'own', 'not', 'a', 'an'].forEach(function(prop) {
        Object.defineProperty(fn, prop, {
          get: function() { return next({ include: true })[prop]; }
        });
      });
      return fn;
    }
    const incFn = makeIncludeFn();
    api.include = incFn;
    api.includes = incFn;
    api.contain = incFn;
    api.contains = incFn;

    // Chainable `lengthOf` / `length` (works both as `.lengthOf(3)` AND `.lengthOf.above(0)`)
    function makeLengthFn() {
      const fn = function(n) {
        const len = targetLength();
        return assertCond(len === n, 'Expected length ' + n + ', got ' + len, 'Expected length not to equal ' + n, n, len);
      };
      ['above', 'gt', 'greaterThan', 'below', 'lt', 'lessThan', 'least', 'gte', 'most', 'lte', 'within', 'at', 'be', 'is', 'to'].forEach(function(prop) {
        Object.defineProperty(fn, prop, {
          get: function() { return next({ lengthTarget: true })[prop]; }
        });
      });
      return fn;
    }
    const lenFn = makeLengthFn();
    api.lengthOf = lenFn;
    api.length = lenFn;

    return api;
  }

  // `pm.test`
  function pmTest(name, fn) {
    const title = String(name || 'Unnamed Test');
    if (typeof fn !== 'function') {
      testResults.push({ title: title, passed: false, message: 'Test callback must be a function.' });
      return;
    }
    try {
      fn();
      testResults.push({ title: title, passed: true });
    } catch (e) {
      testResults.push({
        title: title,
        passed: false,
        expected: e && e.expected !== undefined ? String(e.expected) : undefined,
        actual: e && e.actual !== undefined ? String(e.actual) : undefined,
        message: (e && e.message) ? String(e.message) : String(e)
      });
    }
  }
  pmTest.skip = function(name) {
    __ceptraLog('info', 'Skipped test: ' + String(name || 'Unnamed Test'));
  };

  function stringifyPostmanURLSpec(u) {
    if (typeof u === 'string') return u;
    if (!u || typeof u !== 'object') return '';
    if (u.raw) return String(u.raw);
    const proto = u.protocol ? (String(u.protocol).replace(/:$/, '') + '://') : 'https://';
    const host = Array.isArray(u.host) ? u.host.join('.') : String(u.host || '');
    const port = u.port ? (':' + String(u.port)) : '';
    const path = Array.isArray(u.path) ? ('/' + u.path.join('/')) : (u.path ? (String(u.path).startsWith('/') ? String(u.path) : '/' + String(u.path)) : '');
    let qs = '';
    if (Array.isArray(u.query)) {
      qs = u.query
        .filter(function(q) { return q && q.key && !q.disabled; })
        .map(function(q) { return encodeURIComponent(replaceInTemplate(q.key)) + '=' + encodeURIComponent(replaceInTemplate(toVarString(q.value))); })
        .join('&');
    }
    return proto + host + port + path + (qs ? '?' + qs : '');
  }

  // `pm.sendRequest(req, callback)` — supports both callback style and modern Postman `await pm.sendRequest(req)`
  function pmSendRequest(reqSpec, callback) {
    let url = '';
    let method = 'GET';
    let headers = {};
    let body = '';

    if (typeof reqSpec === 'string') {
      url = replaceInTemplate(reqSpec);
    } else if (reqSpec && typeof reqSpec === 'object') {
      url = replaceInTemplate(stringifyPostmanURLSpec(reqSpec.url));
      method = String(reqSpec.method || 'GET').toUpperCase();
      const rawH = reqSpec.header || reqSpec.headers;
      if (Array.isArray(rawH)) {
        rawH.forEach(function(h) {
          if (h && h.key && !h.disabled) headers[String(h.key)] = replaceInTemplate(toVarString(h.value));
        });
      } else if (rawH && typeof rawH === 'object') {
        Object.keys(rawH).forEach(function(k) { headers[k] = replaceInTemplate(toVarString(rawH[k])); });
      }
      if (typeof reqSpec.body === 'string') {
        body = replaceInTemplate(reqSpec.body);
      } else if (reqSpec.body && typeof reqSpec.body === 'object') {
        if (reqSpec.body.mode === 'raw' && reqSpec.body.raw !== undefined) {
          body = replaceInTemplate(String(reqSpec.body.raw));
        } else if (reqSpec.body.mode === 'urlencoded' && Array.isArray(reqSpec.body.urlencoded)) {
          body = reqSpec.body.urlencoded
            .filter(function(p) { return p && p.key && !p.disabled; })
            .map(function(p) { return encodeURIComponent(replaceInTemplate(p.key)) + '=' + encodeURIComponent(replaceInTemplate(toVarString(p.value))); })
            .join('&');
          if (!findHeaderKey(headers, 'Content-Type')) headers['Content-Type'] = 'application/x-www-form-urlencoded';
        } else if (reqSpec.body.raw !== undefined) {
          body = replaceInTemplate(String(reqSpec.body.raw));
        } else {
          body = JSON.stringify(reqSpec.body);
          if (!findHeaderKey(headers, 'Content-Type')) headers['Content-Type'] = 'application/json';
        }
      }
    }

    const rawResult = __ceptraSendRequestSync(JSON.stringify({ url: url, method: method, headers: headers, body: body }));
    const parsed = JSON.parse(rawResult || '{}');
    const err = parsed.error ? new Error(parsed.error) : null;
    const resObj = err ? null : buildResponseObject(parsed);

    if (typeof callback === 'function') {
      callback(err, resObj);
      return Promise.resolve(resObj);
    }
    return err ? Promise.reject(err) : Promise.resolve(resObj);
  }

  // Lightweight CryptoJS shim backed by Apple CryptoKit
  function makeDigestWordArray(algo, msg, secret) {
    return {
      toString: function(enc) {
        const mode = (enc && enc.__name) ? enc.__name : 'hex';
        return __ceptraCryptoHash(algo, String(msg || ''), String(secret || ''), mode);
      }
    };
  }

  const CryptoJS = {
    enc: {
      Hex: { __name: 'hex', stringify: function(w) { return w && w.toString ? w.toString({ __name: 'hex' }) : ''; } },
      Base64: {
        __name: 'base64',
        stringify: function(w) {
          if (w && w.__utf8 !== undefined) return btoa(w.__utf8);
          return w && w.toString ? w.toString({ __name: 'base64' }) : '';
        },
        parse: function(b64) { return { __utf8: atob(String(b64 || '')), toString: function() { return atob(String(b64 || '')); } }; }
      },
      Utf8: {
        __name: 'utf8',
        parse: function(str) { return { __utf8: String(str || ''), toString: function() { return String(str || ''); } }; },
        stringify: function(w) { return (w && w.__utf8 !== undefined) ? w.__utf8 : String(w || ''); }
      }
    },
    SHA256: function(msg) { return makeDigestWordArray('sha256', msg, ''); },
    SHA512: function(msg) { return makeDigestWordArray('sha512', msg, ''); },
    SHA1: function(msg) { return makeDigestWordArray('sha1', msg, ''); },
    MD5: function(msg) { return makeDigestWordArray('md5', msg, ''); },
    HmacSHA256: function(msg, secret) { return makeDigestWordArray('hmac-sha256', msg, secret); },
    HmacSHA512: function(msg, secret) { return makeDigestWordArray('hmac-sha512', msg, secret); },
    HmacSHA1: function(msg, secret) { return makeDigestWordArray('hmac-sha1', msg, secret); }
  };
  global.CryptoJS = CryptoJS;

  // Lightweight Node `Buffer` shim (UTF-8 / Base64 / Hex)
  function CeptraBuffer(str) {
    this._str = String(str || '');
    this.length = this._str.length;
  }
  CeptraBuffer.prototype.toString = function(enc) {
    const e = String(enc || 'utf8').toLowerCase();
    if (e === 'base64' || e === 'base64url') {
      const b64 = btoa(this._str);
      return e === 'base64url' ? b64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '') : b64;
    }
    if (e === 'hex') {
      let out = '';
      for (let i = 0; i < this._str.length; i++) {
        out += this._str.charCodeAt(i).toString(16).padStart(2, '0');
      }
      return out;
    }
    return this._str;
  };
  const BufferShim = {
    from: function(input, enc) {
      const e = String(enc || 'utf8').toLowerCase();
      if (e === 'base64' || e === 'base64url') {
        const norm = String(input || '').replace(/-/g, '+').replace(/_/g, '/');
        return new CeptraBuffer(atob(norm));
      }
      if (e === 'hex') {
        const hex = String(input || '').replace(/\s+/g, '');
        let out = '';
        for (let i = 0; i < hex.length; i += 2) {
          out += String.fromCharCode(parseInt(hex.slice(i, i + 2), 16));
        }
        return new CeptraBuffer(out);
      }
      return new CeptraBuffer(input);
    },
    isBuffer: function(v) { return v instanceof CeptraBuffer; }
  };
  global.Buffer = BufferShim;

  // Lightweight Lodash (`_`) utility shim for real-world Postman scripts
  const lodashShim = {
    isEmpty: function(v) {
      if (v === null || v === undefined) return true;
      if (typeof v === 'string' || Array.isArray(v)) return v.length === 0;
      if (typeof v === 'object') return Object.keys(v).length === 0;
      return true;
    },
    isNil: function(v) { return v === null || v === undefined; },
    isNull: function(v) { return v === null; },
    isUndefined: function(v) { return v === undefined; },
    isArray: Array.isArray,
    isString: function(v) { return typeof v === 'string'; },
    isNumber: function(v) { return typeof v === 'number' && !Number.isNaN(v); },
    isBoolean: function(v) { return typeof v === 'boolean'; },
    isObject: function(v) { return v !== null && (typeof v === 'object' || typeof v === 'function'); },
    isFunction: function(v) { return typeof v === 'function'; },
    isEqual: deepEqual,
    get: function(obj, path, defaultVal) {
      const res = getNestedProperty(obj, Array.isArray(path) ? path.join('.') : path);
      return res.exists && res.value !== undefined ? res.value : defaultVal;
    },
    has: function(obj, path) { return getNestedProperty(obj, Array.isArray(path) ? path.join('.') : path).exists; },
    set: function(obj, path, val) {
      if (!obj || typeof obj !== 'object') return obj;
      const parts = (Array.isArray(path) ? path : String(path).replace(/\[(\d+)\]/g, '.$1').split('.')).filter(Boolean);
      let cur = obj;
      for (let i = 0; i < parts.length - 1; i++) {
        if (!cur[parts[i]] || typeof cur[parts[i]] !== 'object') cur[parts[i]] = {};
        cur = cur[parts[i]];
      }
      if (parts.length > 0) cur[parts[parts.length - 1]] = val;
      return obj;
    },
    keys: function(o) { return o ? Object.keys(o) : []; },
    values: function(o) { return o ? Object.values(o) : []; },
    cloneDeep: function(v) { try { return JSON.parse(JSON.stringify(v)); } catch (_) { return v; } },
    merge: function(target) {
      const out = target || {};
      for (let i = 1; i < arguments.length; i++) {
        const src = arguments[i];
        if (src && typeof src === 'object') Object.assign(out, src);
      }
      return out;
    },
    pick: function(obj, keys) {
      const list = Array.isArray(keys) ? keys : Array.prototype.slice.call(arguments, 1);
      const out = {};
      if (obj) list.forEach(function(k) { if (Object.prototype.hasOwnProperty.call(obj, k)) out[k] = obj[k]; });
      return out;
    },
    omit: function(obj, keys) {
      const list = Array.isArray(keys) ? keys : Array.prototype.slice.call(arguments, 1);
      const out = Object.assign({}, obj || {});
      list.forEach(function(k) { delete out[k]; });
      return out;
    },
    uniq: function(arr) { return Array.isArray(arr) ? Array.from(new Set(arr)) : []; },
    flatten: function(arr) { return Array.isArray(arr) ? arr.reduce(function(a, b) { return a.concat(b); }, []) : []; },
    map: function(col, fn) {
      const iter = typeof fn === 'string' ? function(x) { return x && x[fn]; } : fn;
      return Array.isArray(col) ? col.map(iter) : Object.values(col || {}).map(iter);
    },
    filter: function(col, fn) {
      const iter = typeof fn === 'function' ? fn : function(x) { return deepEqual(lodashShim.pick(x, Object.keys(fn || {})), fn); };
      return Array.isArray(col) ? col.filter(iter) : Object.values(col || {}).filter(iter);
    },
    find: function(col, fn) {
      const iter = typeof fn === 'function' ? fn : function(x) { return deepEqual(lodashShim.pick(x, Object.keys(fn || {})), fn); };
      return Array.isArray(col) ? col.find(iter) : Object.values(col || {}).find(iter);
    },
    forEach: function(col, fn) {
      if (Array.isArray(col)) col.forEach(fn);
      else if (col && typeof col === 'object') Object.keys(col).forEach(function(k) { fn(col[k], k, col); });
    },
    each: function(col, fn) { return lodashShim.forEach(col, fn); },
    includes: function(col, val) {
      if (typeof col === 'string') return col.indexOf(String(val)) !== -1;
      if (Array.isArray(col)) return col.indexOf(val) !== -1;
      return col ? Object.values(col).indexOf(val) !== -1 : false;
    },
    random: function(lo, hi) {
      const min = hi === undefined ? 0 : lo;
      const max = hi === undefined ? (lo === undefined ? 1 : lo) : hi;
      return Math.floor(Math.random() * (max - min + 1)) + min;
    },
    sample: function(arr) { return (Array.isArray(arr) && arr.length) ? arr[Math.floor(Math.random() * arr.length)] : undefined; },
    trim: function(s) { return String(s || '').trim(); },
    startsWith: function(s, p) { return String(s || '').startsWith(String(p || '')); },
    endsWith: function(s, p) { return String(s || '').endsWith(String(p || '')); }
  };
  global._ = lodashShim;

  // Lightweight `moment` shim for Postman timestamp/date scripts
  function makeMoment(input, isUTC) {
    const d = input instanceof Date ? new Date(input.getTime())
      : (typeof input === 'number' || typeof input === 'string') ? new Date(input) : new Date();
    function pad(n, len) { return String(n).padStart(len || 2, '0'); }
    const api = {
      utc: function() { return makeMoment(d, true); },
      valueOf: function() { return d.getTime(); },
      unix: function() { return Math.floor(d.getTime() / 1000); },
      toISOString: function() { return d.toISOString(); },
      toDate: function() { return new Date(d.getTime()); },
      add: function(amount, unit) {
        const u = String(unit || 'ms').toLowerCase();
        const msMap = { ms: 1, millisecond: 1, milliseconds: 1, s: 1000, second: 1000, seconds: 1000, m: 60000, minute: 60000, minutes: 60000, h: 3600000, hour: 3600000, hours: 3600000, d: 86400000, day: 86400000, days: 86400000, w: 604800000, week: 604800000, weeks: 604800000 };
        if (msMap[u]) d.setTime(d.getTime() + Number(amount) * msMap[u]);
        else if (u === 'month' || u === 'months' || u === 'M') d.setMonth(d.getMonth() + Number(amount));
        else if (u === 'year' || u === 'years' || u === 'y') d.setFullYear(d.getFullYear() + Number(amount));
        return api;
      },
      subtract: function(amount, unit) { return api.add(-Number(amount), unit); },
      format: function(fmt) {
        if (!fmt) return d.toISOString();
        const Y = isUTC ? d.getUTCFullYear() : d.getFullYear();
        const M = (isUTC ? d.getUTCMonth() : d.getMonth()) + 1;
        const D = isUTC ? d.getUTCDate() : d.getDate();
        const H = isUTC ? d.getUTCHours() : d.getHours();
        const m = isUTC ? d.getUTCMinutes() : d.getMinutes();
        const s = isUTC ? d.getUTCSeconds() : d.getSeconds();
        const ms = isUTC ? d.getUTCMilliseconds() : d.getMilliseconds();
        return String(fmt)
          .replace(/YYYY/g, pad(Y, 4)).replace(/YY/g, pad(Y % 100, 2))
          .replace(/MM/g, pad(M, 2)).replace(/DD/g, pad(D, 2))
          .replace(/HH/g, pad(H, 2)).replace(/mm/g, pad(m, 2))
          .replace(/ss/g, pad(s, 2)).replace(/SSS/g, pad(ms, 3));
      }
    };
    return api;
  }
  const momentFn = function(input) { return makeMoment(input, false); };
  momentFn.utc = function(input) { return makeMoment(input, true); };

  const querystringShim = {
    parse: function(str) {
      const out = {};
      String(str || '').replace(/^\?/, '').split('&').filter(Boolean).forEach(function(pair) {
        const eq = pair.indexOf('=');
        const k = decodeURIComponent(eq === -1 ? pair : pair.slice(0, eq));
        const v = decodeURIComponent(eq === -1 ? '' : pair.slice(eq + 1));
        out[k] = v;
      });
      return out;
    },
    stringify: function(obj) {
      if (!obj || typeof obj !== 'object') return '';
      return Object.keys(obj).map(function(k) { return encodeURIComponent(k) + '=' + encodeURIComponent(toVarString(obj[k])); }).join('&');
    }
  };

  global.require = function(moduleName) {
    const name = String(moduleName || '').toLowerCase();
    if (name === 'crypto-js') return CryptoJS;
    if (name === 'uuid') return { v4: function() { return __ceptraUUID(); } };
    if (name === 'chai') return { expect: function(v, m) { return createExpect(v, m); } };
    if (name === 'lodash' || name === '_') return lodashShim;
    if (name === 'moment') return momentFn;
    if (name === 'buffer') return { Buffer: BufferShim };
    if (name === 'querystring') return querystringShim;
    if (name === 'url') return { parse: function(u) { return makeURLObject(String(u || '')); } };
    throw new Error('Module "' + moduleName + '" is not available in the sandbox. Built-in modules: crypto-js, lodash, moment, uuid, chai, buffer, querystring, url.');
  };

  const pmResponse = buildResponseObject(init.response);

  // `pm.cookies` (response cookies + lightweight jar shim)
  const jarStore = {};
  const pmCookies = {
    has: function(name) { return pmResponse ? pmResponse.cookies.has(name) : Object.prototype.hasOwnProperty.call(jarStore, name); },
    get: function(name) { return pmResponse && pmResponse.cookies.has(name) ? pmResponse.cookies.get(name) : jarStore[name]; },
    getAll: function(name) {
      if (!pmResponse) return [];
      return pmResponse.cookies.all().filter(function(c) { return !name || c.name === name; });
    },
    toObject: function() { return pmResponse ? pmResponse.cookies.toObject() : Object.assign({}, jarStore); },
    jar: function() {
      return {
        get: function(url, name, cb) { const v = pmCookies.get(name); if (typeof cb === 'function') cb(null, v); return v; },
        getAll: function(url, cb) { const all = pmCookies.getAll(); if (typeof cb === 'function') cb(null, all); return all; },
        set: function(url, name, value, cb) { jarStore[name] = toVarString(value); if (typeof cb === 'function') cb(null, jarStore[name]); },
        unset: function(url, name, cb) { delete jarStore[name]; if (typeof cb === 'function') cb(null); },
        clear: function(url, cb) { Object.keys(jarStore).forEach(function(k) { delete jarStore[k]; }); if (typeof cb === 'function') cb(null); }
      };
    }
  };

  function makeExecutionLocation() {
    const arr = executionLocationPath.slice();
    Object.defineProperty(arr, 'current', {
      get: function() { return currentScopeName; },
      enumerable: false,
      configurable: true
    });
    return arr;
  }

  function pmRunRequest(requestIdOrName, optionsOrCallback, maybeCallback) {
    let options = {};
    let callback = null;
    if (typeof optionsOrCallback === 'function') {
      callback = optionsOrCallback;
    } else {
      if (optionsOrCallback && typeof optionsOrCallback === 'object') {
        options = optionsOrCallback;
      }
      if (typeof maybeCallback === 'function') {
        callback = maybeCallback;
      }
    }

    const target = (requestIdOrName && typeof requestIdOrName === 'object')
      ? String(requestIdOrName.id || requestIdOrName.name || '')
      : String(requestIdOrName || '');

    const varOverrides = {};
    const rawVars = options.variables;
    if (Array.isArray(rawVars)) {
      rawVars.forEach(function(entry) {
        if (!entry || typeof entry !== 'object') return;
        const k = entry.key !== undefined ? entry.key : entry.id;
        if (k !== undefined && k !== null && String(k).length > 0 && entry.disabled !== true && entry.enabled !== false) {
          varOverrides[String(k)] = toVarString(entry.value);
        }
      });
    } else if (rawVars && typeof rawVars === 'object') {
      Object.keys(rawVars).forEach(function(k) {
        varOverrides[k] = toVarString(rawVars[k]);
      });
    }

    const rawResult = __ceptraRunRequestSync(JSON.stringify({
      target: target,
      variables: varOverrides,
      env: envMap,
      col: colMap
    }));
    const parsed = JSON.parse(rawResult || '{}');

    // Propagate variable mutations made by the sub-request back into the calling script's live scopes
    if (parsed.envUpdates && typeof parsed.envUpdates === 'object') {
      Object.keys(parsed.envUpdates).forEach(function(k) { environmentScope.set(k, parsed.envUpdates[k]); });
    }
    if (Array.isArray(parsed.envUnsets)) {
      parsed.envUnsets.forEach(function(k) { environmentScope.unset(k); });
    }
    if (parsed.colUpdates && typeof parsed.colUpdates === 'object') {
      Object.keys(parsed.colUpdates).forEach(function(k) { collectionScope.set(k, parsed.colUpdates[k]); });
    }
    if (Array.isArray(parsed.colUnsets)) {
      parsed.colUnsets.forEach(function(k) { collectionScope.unset(k); });
    }

    const err = parsed.error ? new Error(parsed.error) : null;
    const resObj = (!err && parsed.response) ? buildResponseObject(parsed.response) : null;

    if (typeof callback === 'function') {
      callback(err, resObj);
      return Promise.resolve(resObj);
    }
    return err ? Promise.reject(err) : Promise.resolve(resObj);
  }

  const pmExecution = {
    get location() { return makeExecutionLocation(); },
    setNextRequest: function(name) {
      hasNextRequestOverride = true;
      nextRequestOverride = (name === null || name === undefined) ? null : String(name);
      if (nextRequestOverride === null) {
        __ceptraLog('info', 'pm.execution.setNextRequest(null) — will stop collection run after this request.');
      } else {
        __ceptraLog('info', 'pm.execution.setNextRequest("' + nextRequestOverride + '")');
      }
    },
    skipRequest: function() {
      if (String(init.phase || '') === 'prerequest') {
        requestSkipped = true;
        __ceptraLog('info', 'Request skipped via pm.execution.skipRequest().');
      } else {
        __ceptraLog('warn', 'pm.execution.skipRequest() is only supported in Pre-request scripts.');
      }
    },
    runRequest: pmRunRequest
  };

  global.pm = {
    info: {
      eventName: String(init.phase || 'test'),
      iteration: 0,
      iterationCount: 1,
      requestName: String(init.requestName || ''),
      requestId: String(init.requestID || '')
    },
    environment: environmentScope,
    collectionVariables: collectionScope,
    globals: environmentScope,
    iterationData: iterationDataScope,
    variables: variablesScope,
    cookies: pmCookies,
    vault: {
      get: function(key) { return Promise.resolve(environmentScope.get(key)); },
      set: function(key, val) { environmentScope.set(key, val); return Promise.resolve(); },
      unset: function(key) { environmentScope.unset(key); return Promise.resolve(); }
    },
    visualizer: {
      set: function() { __ceptraLog('info', 'pm.visualizer.set() captured (visual templates are not rendered inline).'); },
      clear: function() {}
    },
    request: pmRequest,
    response: pmResponse,
    test: pmTest,
    expect: function(actual, message) { return createExpect(actual, message); },
    sendRequest: pmSendRequest,
    execution: pmExecution
  };

  // Legacy Postman script globals (`postman.*`, `tests[...]`, `data`, `iteration`, `responseBody`, `responseCode`, `environment`)
  global.postman = {
    setEnvironmentVariable: function(k, v) { environmentScope.set(k, v); },
    getEnvironmentVariable: function(k) { return environmentScope.get(k); },
    clearEnvironmentVariable: function(k) { environmentScope.unset(k); },
    setCollectionVariable: function(k, v) { collectionScope.set(k, v); },
    getCollectionVariable: function(k) { return collectionScope.get(k); },
    clearCollectionVariable: function(k) { collectionScope.unset(k); },
    setGlobalVariable: function(k, v) { environmentScope.set(k, v); },
    getGlobalVariable: function(k) { return environmentScope.get(k); },
    clearGlobalVariable: function(k) { environmentScope.unset(k); },
    setNextRequest: function(name) { pm.execution.setNextRequest(name); }
  };
  global.environment = envMap;
  global.globals = envMap;
  global.data = iterDataMap;
  global.iteration = 0;
  global.tests = {};
  global.setTimeout = function(fn) { if (typeof fn === 'function') { try { fn(); } catch (_) {} } return 0; };
  global.clearTimeout = function() {};

  if (pmResponse) {
    global.responseBody = pmResponse.text();
    global.responseTime = pmResponse.responseTime;
    global.responseHeaders = pmResponse.headers.toObject();
    global.responseCode = { code: pmResponse.code, name: pmResponse.status, detail: pmResponse.status };
  }

  global.__ceptraExportState = function() {
    // Capture legacy `tests["Status is 200"] = true/false` assignments
    Object.keys(global.tests || {}).forEach(function(k) {
      const passed = Boolean(global.tests[k]);
      testResults.push({
        title: String(k),
        passed: passed,
        message: passed ? undefined : 'Legacy tests["' + k + '"] evaluated to false'
      });
    });

    return JSON.stringify({
      env: envMap,
      envUpdates: envUpdates,
      envUnsets: Array.from(envUnsets),
      col: colMap,
      colUpdates: colUpdates,
      colUnsets: Array.from(colUnsets),
      local: localMap,
      url: currentRequestURL,
      urlChanged: requestURLChanged,
      urlBaseReplaced: requestURLBaseReplaced,
      headers: reqHeaders,
      headerUpserts: headerUpserts,
      headerRemovals: Array.from(headerRemovals),
      tests: testResults,
      requestSkipped: requestSkipped,
      hasNextRequestOverride: hasNextRequestOverride,
      nextRequestOverride: nextRequestOverride
    });
  };
})(this);
"""#
}
