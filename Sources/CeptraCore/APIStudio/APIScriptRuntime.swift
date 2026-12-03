import CryptoKit
import Foundation
import JavaScriptCore

public struct APIScriptUnit: Equatable, Hashable, Sendable {
    public let sourceLabel: String
    public let code: String

    public init(sourceLabel: String, code: String) {
        self.sourceLabel = sourceLabel
        self.code = code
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
    public let method: String
    public let url: String
    public let headers: [String: String]
    public let bodyMode: String
    public let rawBody: String
    public let authType: String
    public let environmentVariables: [String: String]
    public let collectionVariables: [String: String]
    public let localVariables: [String: String]
    public let response: APIScriptResponseSnapshot?

    public init(
        phase: Phase,
        requestID: UUID,
        requestName: String,
        method: String,
        url: String,
        headers: [String: String],
        bodyMode: String,
        rawBody: String,
        authType: String,
        environmentVariables: [String: String],
        collectionVariables: [String: String],
        localVariables: [String: String] = [:],
        response: APIScriptResponseSnapshot? = nil
    ) {
        self.phase = phase
        self.requestID = requestID
        self.requestName = requestName
        self.method = method
        self.url = url
        self.headers = headers
        self.bodyMode = bodyMode
        self.rawBody = rawBody
        self.authType = authType
        self.environmentVariables = environmentVariables
        self.collectionVariables = collectionVariables
        self.localVariables = localVariables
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
    public let mutatedHeaders: [String: String]
    public let assertions: [APIAssertionResult]
    public let logs: [APIScriptLogEntry]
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
        mutatedHeaders: [String: String] = [:],
        assertions: [APIAssertionResult] = [],
        logs: [APIScriptLogEntry] = [],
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
        self.mutatedHeaders = mutatedHeaders
        self.assertions = assertions
        self.logs = logs
        self.hasNextRequestOverride = hasNextRequestOverride
        self.nextRequestOverride = nextRequestOverride
    }
}

/// Native macOS JavaScriptCore sandbox runtime for Postman-compatible `pm.*` pre-request
/// and post-response/test scripts (zero external dependencies).
public enum APIScriptRuntime {
    private static let maxSendRequestCallsPerRun = 5
    private static let sendRequestTimeoutSeconds: TimeInterval = 15

    /// Executes an ordered list of scripts (e.g. Collection -> Folder -> Subfolder -> Request)
    /// inside an isolated `JSContext` off the main thread.
    public static func run(
        scripts: [APIScriptUnit],
        context input: APIScriptExecutionContext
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

        return await Task.detached(priority: .userInitiated) {
            executeSynchronously(scripts: nonEmpty, input: input)
        }.value
    }

    private static func executeSynchronously(
        scripts: [APIScriptUnit],
        input: APIScriptExecutionContext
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

        jsContext.exceptionHandler = { _, exception in
            guard let exception else { return }
            let line = exception.objectForKeyedSubscript("line")?.toInt32()
            let msg = exception.toString() ?? "Unknown script error"
            let formatted = (line != nil && line! > 0) ? "\(msg) (line \(line!))" : msg
            lastExceptionMessage = formatted
        }

        // Native Swift bridges (sandboxed: no filesystem, no shell, no host env)
        let logFn: @convention(block) (String, String) -> Void = { levelRaw, message in
            let level = APIScriptLogEntry.Level(rawValue: levelRaw.lowercased()) ?? .log
            collectedLogs.append(APIScriptLogEntry(level: level, source: activeSourceLabel, message: message))
        }
        jsContext.setObject(logFn, forKeyedSubscript: "__ceptraLog" as NSString)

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

        // Run each script unit in order (Collection -> Parent Folder -> Subfolder -> Request)
        for unit in scripts {
            activeSourceLabel = unit.sourceLabel
            lastExceptionMessage = nil
            jsContext.evaluateScript(
                "(function() {\n\(unit.code)\n})();",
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
        }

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
        var obj: [String: Any] = [
            "phase": input.phase.rawValue,
            "requestID": input.requestID.uuidString,
            "requestName": input.requestName,
            "method": input.method,
            "url": input.url,
            "headers": input.headers,
            "bodyMode": input.bodyMode,
            "rawBody": input.rawBody,
            "authType": input.authType,
            "env": input.environmentVariables,
            "col": input.collectionVariables,
            "local": input.localVariables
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
        let mutatedHeaders = stringDict("headers", fallback: input.headers)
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
            mutatedHeaders: mutatedHeaders,
            assertions: assertions,
            logs: logs,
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
  const colMap = Object.assign({}, init.col || {});
  const localMap = Object.assign({}, init.local || {});
  const envUpdates = {};
  const envUnsets = new Set();
  const colUpdates = {};
  const colUnsets = new Set();
  const testResults = [];
  let hasNextRequestOverride = false;
  let nextRequestOverride = null;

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
    return Object.assign({}, colMap, envMap, localMap);
  }

  function replaceInTemplate(template) {
    if (template === undefined || template === null) return '';
    return __ceptraResolveTemplate(String(template), JSON.stringify(mergedAllVars()));
  }

  // Variable scopes
  const environmentScope = {
    get: function(key) { return Object.prototype.hasOwnProperty.call(envMap, key) ? envMap[key] : undefined; },
    set: function(key, val) {
      if (!key) return;
      const s = toVarString(val);
      envMap[key] = s;
      envUpdates[key] = s;
      envUnsets.delete(key);
    },
    unset: function(key) {
      delete envMap[key];
      delete envUpdates[key];
      envUnsets.add(key);
    },
    has: function(key) { return Object.prototype.hasOwnProperty.call(envMap, key); },
    clear: function() {
      Object.keys(envMap).forEach(function(k) { environmentScope.unset(k); });
    },
    toObject: function() { return Object.assign({}, envMap); },
    replaceIn: replaceInTemplate
  };

  const collectionScope = {
    get: function(key) { return Object.prototype.hasOwnProperty.call(colMap, key) ? colMap[key] : undefined; },
    set: function(key, val) {
      if (!key) return;
      const s = toVarString(val);
      colMap[key] = s;
      colUpdates[key] = s;
      colUnsets.delete(key);
    },
    unset: function(key) {
      delete colMap[key];
      delete colUpdates[key];
      colUnsets.add(key);
    },
    has: function(key) { return Object.prototype.hasOwnProperty.call(colMap, key); },
    clear: function() {
      Object.keys(colMap).forEach(function(k) { collectionScope.unset(k); });
    },
    toObject: function() { return Object.assign({}, colMap); },
    replaceIn: replaceInTemplate
  };

  const variablesScope = {
    get: function(key) {
      if (Object.prototype.hasOwnProperty.call(localMap, key)) return localMap[key];
      if (Object.prototype.hasOwnProperty.call(envMap, key)) return envMap[key];
      if (Object.prototype.hasOwnProperty.call(colMap, key)) return colMap[key];
      if (typeof key === 'string' && key.startsWith('$')) {
        const dyn = replaceInTemplate('{{' + key + '}}');
        if (dyn !== '{{' + key + '}}') return dyn;
      }
      return undefined;
    },
    set: function(key, val) {
      if (!key) return;
      localMap[key] = toVarString(val);
    },
    unset: function(key) { delete localMap[key]; },
    has: function(key) {
      return Object.prototype.hasOwnProperty.call(localMap, key)
        || Object.prototype.hasOwnProperty.call(envMap, key)
        || Object.prototype.hasOwnProperty.call(colMap, key);
    },
    toObject: mergedAllVars,
    replaceIn: replaceInTemplate
  };

  // Request headers helper (case-insensitive lookups + Postman add/upsert/remove)
  const reqHeaders = Object.assign({}, init.headers || {});
  function findHeaderKey(map, name) {
    const lower = String(name || '').toLowerCase();
    return Object.keys(map).find(function(k) { return k.toLowerCase() === lower; });
  }

  const reqHeadersAPI = {
    get: function(name) {
      const k = findHeaderKey(reqHeaders, name);
      return k !== undefined ? reqHeaders[k] : undefined;
    },
    has: function(name) { return findHeaderKey(reqHeaders, name) !== undefined; },
    add: function(keyOrObj, value) {
      if (typeof keyOrObj === 'object' && keyOrObj !== null) {
        if (keyOrObj.key) reqHeaders[String(keyOrObj.key)] = toVarString(keyOrObj.value);
      } else if (typeof keyOrObj === 'string') {
        if (value === undefined && keyOrObj.indexOf(':') !== -1) {
          const idx = keyOrObj.indexOf(':');
          reqHeaders[keyOrObj.slice(0, idx).trim()] = keyOrObj.slice(idx + 1).trim();
        } else {
          reqHeaders[keyOrObj] = toVarString(value);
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
    },
    remove: function(name) {
      const existing = findHeaderKey(reqHeaders, name);
      if (existing) delete reqHeaders[existing];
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

  function makeURLObject(rawStr) {
    const obj = {
      raw: rawStr,
      toString: function() { return currentRequestURL; },
      valueOf: function() { return currentRequestURL; },
      update: function(nextUrl) {
        currentRequestURL = String(nextUrl || '');
        requestURLChanged = true;
      },
      getHost: function() {
        const m = currentRequestURL.match(/^https?:\/\/([^\/:?#]+)/i);
        return m ? m[1] : '';
      },
      getPath: function() {
        const m = currentRequestURL.match(/^https?:\/\/[^\/?#]+([^?#]*)/i);
        return m ? (m[1] || '/') : currentRequestURL;
      },
      getQueryString: function() {
        const idx = currentRequestURL.indexOf('?');
        return idx === -1 ? '' : currentRequestURL.slice(idx + 1).split('#')[0];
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
      responseTime: Number(snap.responseTime || 0),
      responseSize: Number(snap.responseSize || 0),
      text: function() { return String(snap.body || ''); },
      json: function() { return parseJSONOnce(); },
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

  // `pm.sendRequest(req, callback)`
  function pmSendRequest(reqSpec, callback) {
    let url = '';
    let method = 'GET';
    let headers = {};
    let body = '';

    if (typeof reqSpec === 'string') {
      url = replaceInTemplate(reqSpec);
    } else if (reqSpec && typeof reqSpec === 'object') {
      url = replaceInTemplate(typeof reqSpec.url === 'string' ? reqSpec.url : (reqSpec.url && reqSpec.url.raw ? reqSpec.url.raw : ''));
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
    }
    return { err: err, response: resObj };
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

  global.require = function(moduleName) {
    const name = String(moduleName || '').toLowerCase();
    if (name === 'crypto-js') return CryptoJS;
    if (name === 'uuid') return { v4: function() { return __ceptraUUID(); } };
    if (name === 'chai') return { expect: function(v, m) { return createExpect(v, m); } };
    throw new Error('Module "' + moduleName + '" is not available in the sandbox. Built-in modules: crypto-js, uuid, chai.');
  };

  const pmResponse = buildResponseObject(init.response);

  global.pm = {
    info: {
      eventName: String(init.phase || 'test'),
      requestName: String(init.requestName || ''),
      requestId: String(init.requestID || '')
    },
    environment: environmentScope,
    collectionVariables: collectionScope,
    globals: environmentScope,
    variables: variablesScope,
    request: pmRequest,
    response: pmResponse,
    test: pmTest,
    expect: function(actual, message) { return createExpect(actual, message); },
    sendRequest: pmSendRequest,
    execution: {
      setNextRequest: function(name) {
        hasNextRequestOverride = true;
        nextRequestOverride = (name === null || name === undefined) ? null : String(name);
      }
    }
  };

  // Legacy Postman script globals (`postman.*`, `tests[...]`, `responseBody`, `responseCode`, `environment`)
  global.postman = {
    setEnvironmentVariable: function(k, v) { environmentScope.set(k, v); },
    getEnvironmentVariable: function(k) { return environmentScope.get(k); },
    clearEnvironmentVariable: function(k) { environmentScope.unset(k); },
    setGlobalVariable: function(k, v) { environmentScope.set(k, v); },
    getGlobalVariable: function(k) { return environmentScope.get(k); },
    clearGlobalVariable: function(k) { environmentScope.unset(k); },
    setNextRequest: function(name) { pm.execution.setNextRequest(name); }
  };
  global.environment = envMap;
  global.globals = envMap;
  global.tests = {};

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
      headers: reqHeaders,
      tests: testResults,
      hasNextRequestOverride: hasNextRequestOverride,
      nextRequestOverride: nextRequestOverride
    });
  };
})(this);
"""#
}
