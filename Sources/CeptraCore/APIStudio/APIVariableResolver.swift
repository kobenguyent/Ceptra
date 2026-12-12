import Foundation

public enum APIVariableSource: Equatable, Hashable, Sendable {
    case runtimeOverride
    case environment(id: UUID, name: String, isPinned: Bool)
    case collection(id: UUID, name: String)
    case dynamicBuiltin
    case unresolved

    public var displayBadge: String {
        switch self {
        case .runtimeOverride: return "Runtime"
        case .environment(_, let name, let isPinned): return isPinned ? "Pinned: \(name)" : "Env: \(name)"
        case .collection(_, let name): return "Collection: \(name)"
        case .dynamicBuiltin: return "Dynamic"
        case .unresolved: return "Unresolved"
        }
    }

    public var shortTag: String {
        switch self {
        case .runtimeOverride: return "Runtime"
        case .environment(_, _, let isPinned): return isPinned ? "Pinned Env" : "Env"
        case .collection: return "Collection"
        case .dynamicBuiltin: return "Dynamic"
        case .unresolved: return "Unresolved"
        }
    }

    public var isEditable: Bool {
        switch self {
        case .environment, .collection: return true
        default: return false
        }
    }
}

public struct APIResolvedVariable: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let value: String
    public let resolvedValue: String
    public let initialValue: String?
    public let source: APIVariableSource
    public let isSecret: Bool
    public let isReferencedInRequest: Bool
    public let shadowedSources: [APIVariableSource]

    public init(
        key: String,
        value: String,
        resolvedValue: String,
        initialValue: String? = nil,
        source: APIVariableSource,
        isSecret: Bool = false,
        isReferencedInRequest: Bool = false,
        shadowedSources: [APIVariableSource] = []
    ) {
        self.key = key
        self.value = value
        self.resolvedValue = resolvedValue
        self.initialValue = initialValue
        self.source = source
        self.isSecret = isSecret
        self.isReferencedInRequest = isReferencedInRequest
        self.shadowedSources = shadowedSources
    }
}

/// Resolves Postman/Insomnia-style `{{variable}}`, `{{ _.variable }}`, and dynamic `{{$guid}}`
/// template placeholders, plus evaluates lightweight JSONPath queries (`$.a.b[0].c`).
public enum APIVariableResolver {
    private static let placeholderRegex = try! NSRegularExpression(
        pattern: #"\{\{\s*(?:_\.)?([a-zA-Z0-9_.\-$]+)\s*\}\}"#
    )

    /// Merges collection variables, active environment variables, and runtime extracted variables
    /// in industry-standard precedence order (runtime > environment > collection).
    public static func mergedVariables(
        collection: APICollection?,
        environment: APIEnvironment?,
        runtimeOverrides: [String: String] = [:]
    ) -> [String: String] {
        var result: [String: String] = [:]
        if let collection {
            for item in collection.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                result[k] = item.value
            }
        }
        if let environment {
            for item in environment.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                result[k] = item.effectiveValue
            }
        }
        for (k, v) in runtimeOverrides {
            let trimmed = k.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            result[trimmed] = v
        }
        return result
    }

    /// Substitutes all `{{key}}` and `{{ _.key }}` occurrences in `template`.
    /// Supports nested variable references up to 3 passes and built-in dynamic `{{$...}}` helpers.
    public static func resolve(_ template: String, variables: [String: String]) -> String {
        guard template.contains("{{") else { return template }
        var current = template
        for _ in 0..<3 {
            let ns = current as NSString
            let matches = placeholderRegex.matches(in: current, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { break }

            var replacedAny = false
            var output = current
            for match in matches.reversed() {
                guard match.numberOfRanges >= 2 else { continue }
                let fullRange = match.range(at: 0)
                let keyRange = match.range(at: 1)
                let key = ns.substring(with: keyRange)

                let replacement: String?
                if let val = variables[key] {
                    replacement = val
                } else if key.hasPrefix("$"), let dyn = resolveDynamicVariable(key) {
                    replacement = dyn
                } else {
                    replacement = nil
                }

                if let replacement, let swiftRange = Range(fullRange, in: output) {
                    output.replaceSubrange(swiftRange, with: replacement)
                    replacedAny = true
                }
            }
            current = output
            if !replacedAny { break }
        }
        return current
    }

    /// Returns any placeholder names inside `template` that are not satisfied by `variables` or built-in `$` generators.
    public static func unresolvedVariableNames(in template: String, variables: [String: String]) -> [String] {
        guard template.contains("{{") else { return [] }
        let ns = template as NSString
        let matches = placeholderRegex.matches(in: template, range: NSRange(location: 0, length: ns.length))
        var missing: [String] = []
        var seen: Set<String> = []
        for match in matches where match.numberOfRanges >= 2 {
            let key = ns.substring(with: match.range(at: 1))
            if variables[key] == nil && resolveDynamicVariable(key) == nil && seen.insert(key).inserted {
                missing.append(key)
            }
        }
        return missing
    }

    /// Extracts all distinct `{{variable}}` names appearing in `template` in order of appearance.
    public static func extractVariableNames(in template: String) -> [String] {
        guard template.contains("{{") else { return [] }
        let ns = template as NSString
        let matches = placeholderRegex.matches(in: template, range: NSRange(location: 0, length: ns.length))
        var names: [String] = []
        var seen: Set<String> = []
        for match in matches where match.numberOfRanges >= 2 {
            let key = ns.substring(with: match.range(at: 1))
            if seen.insert(key).inserted {
                names.append(key)
            }
        }
        return names
    }

    /// Scans URL, enabled query params, effective headers (inherited + request), effective auth fields,
    /// body, and enabled assertions to return all distinct `{{variable}}` names referenced by `request`.
    public static func referencedVariableNames(
        in request: APIRequestItem,
        effectiveAuth: APIAuthConfig,
        inheritedHeaders: [APIKeyValueItem] = []
    ) -> [String] {
        var templates: [String] = [request.url]
        for q in request.queryParams where q.isEnabled {
            templates.append(q.key)
            templates.append(q.value)
        }
        let mergedHeaders = APICollection.mergeHeaderLayers([inheritedHeaders, request.headers])
        for h in mergedHeaders where h.isEnabled {
            templates.append(h.key)
            templates.append(h.value)
        }
        switch effectiveAuth.kind {
        case .bearer:
            templates.append(effectiveAuth.bearerToken)
        case .basic:
            templates.append(effectiveAuth.basicUsername)
            templates.append(effectiveAuth.basicPassword)
        case .apiKey:
            templates.append(effectiveAuth.apiKeyName)
            templates.append(effectiveAuth.apiKeyValue)
        case .oauth2:
            let o = effectiveAuth.oauth2
            templates.append(contentsOf: [
                o.issuerURL, o.authorizationURL, o.tokenURL, o.logoutURL,
                o.clientID, o.clientSecret, o.redirectURI, o.scope,
                o.audience, o.username, o.password, o.headerPrefix, o.queryParamName
            ])
            for extra in o.extraAuthParams where extra.isEnabled {
                templates.append(extra.key)
                templates.append(extra.value)
            }
        case .inherit, .none:
            break
        }
        switch request.body.mode {
        case .none:
            break
        case .json, .raw:
            templates.append(request.body.rawText)
        case .formURLEncoded, .multipartFormData:
            for f in request.body.formItems where f.isEnabled {
                templates.append(f.key)
                templates.append(f.value)
                if let fp = f.filePath { templates.append(fp) }
            }
        case .graphql:
            templates.append(request.body.graphqlQuery)
            templates.append(request.body.graphqlVariables)
        }
        for a in request.assertions where a.isEnabled {
            templates.append(a.property)
            templates.append(a.expectedValue)
        }

        var ordered: [String] = []
        var seen: Set<String> = []
        for t in templates {
            for key in extractVariableNames(in: t) where seen.insert(key).inserted {
                ordered.append(key)
            }
        }
        return ordered
    }

    /// Produces a complete, source-attributed inspection list of all variables in scope
    /// (Collection, Active/Pinned Environment, Runtime overrides) plus every variable referenced
    /// by `request` (including dynamic `$...` previews and `.unresolved` warnings).
    public static func inspectVariables(
        collection: APICollection?,
        environment: APIEnvironment?,
        isPinnedEnvironment: Bool = false,
        request: APIRequestItem? = nil,
        effectiveAuth: APIAuthConfig? = nil,
        runtimeOverrides: [String: String] = [:]
    ) -> [APIResolvedVariable] {
        let merged = mergedVariables(collection: collection, environment: environment, runtimeOverrides: runtimeOverrides)
        let referencedList: [String]
        if let request {
            let inheritedHdrs = collection?.inheritedEffectiveHeaders(forRequestID: request.id) ?? []
            referencedList = referencedVariableNames(
                in: request,
                effectiveAuth: effectiveAuth ?? request.auth,
                inheritedHeaders: inheritedHdrs
            )
        } else {
            referencedList = []
        }
        let referencedSet = Set(referencedList)

        struct Entry {
            var value: String
            var initialValue: String?
            var source: APIVariableSource
            var isSecret: Bool
            var shadowed: [APIVariableSource]
        }

        var map: [String: Entry] = [:]
        var insertionOrder: [String] = []

        func record(key: String, value: String, initialValue: String?, source: APIVariableSource, isSecret: Bool) {
            if var existing = map[key] {
                existing.shadowed.append(existing.source)
                existing.value = value
                existing.initialValue = initialValue
                existing.source = source
                existing.isSecret = existing.isSecret || isSecret
                map[key] = existing
            } else {
                insertionOrder.append(key)
                map[key] = Entry(value: value, initialValue: initialValue, source: source, isSecret: isSecret, shadowed: [])
            }
        }

        if let collection {
            for item in collection.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                record(
                    key: k,
                    value: item.value,
                    initialValue: nil,
                    source: .collection(id: collection.id, name: collection.name),
                    isSecret: item.isSecret
                )
            }
        }
        if let environment {
            for item in environment.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                record(
                    key: k,
                    value: item.effectiveValue,
                    initialValue: item.initialValue,
                    source: .environment(id: environment.id, name: environment.name, isPinned: isPinnedEnvironment),
                    isSecret: item.isSecret
                )
            }
        }
        for key in runtimeOverrides.keys.sorted() {
            let k = key.trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty, let v = runtimeOverrides[key] else { continue }
            record(key: k, value: v, initialValue: nil, source: .runtimeOverride, isSecret: false)
        }

        // Ensure every referenced variable appears (dynamic built-ins or unresolved)
        for key in referencedList where map[key] == nil {
            if key.hasPrefix("$"), let dyn = resolveDynamicVariable(key) {
                insertionOrder.append(key)
                map[key] = Entry(value: dyn, initialValue: nil, source: .dynamicBuiltin, isSecret: false, shadowed: [])
            } else {
                insertionOrder.append(key)
                map[key] = Entry(value: "", initialValue: nil, source: .unresolved, isSecret: false, shadowed: [])
            }
        }

        // Order: referenced unresolved first, then other referenced vars (in order of appearance), then remaining scope vars alphabetically
        var orderedKeys: [String] = []
        var added: Set<String> = []

        for key in referencedList where map[key]?.source == .unresolved && added.insert(key).inserted {
            orderedKeys.append(key)
        }
        for key in referencedList where added.insert(key).inserted {
            orderedKeys.append(key)
        }
        for key in insertionOrder.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) where added.insert(key).inserted {
            orderedKeys.append(key)
        }

        return orderedKeys.compactMap { key -> APIResolvedVariable? in
            guard let entry = map[key] else { return nil }
            let resolved: String
            switch entry.source {
            case .unresolved:
                resolved = ""
            case .dynamicBuiltin:
                resolved = entry.value
            default:
                resolved = resolve(entry.value, variables: merged)
            }
            return APIResolvedVariable(
                key: key,
                value: entry.value,
                resolvedValue: resolved,
                initialValue: entry.initialValue,
                source: entry.source,
                isSecret: entry.isSecret,
                isReferencedInRequest: referencedSet.contains(key),
                shadowedSources: entry.shadowed
            )
        }
    }

    /// Normalizes Insomnia `{{ _.foo }}` syntax into universal `{{foo}}` syntax while preserving other templates.
    public static func normalizeInsomniaTemplates(_ text: String) -> String {
        guard text.contains("{{") else { return text }
        guard let regex = try? NSRegularExpression(pattern: #"\{\{\s*_\.([a-zA-Z0-9_.\-$]+)\s*\}\}"#) else {
            return text
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "{{$1}}")
    }

    private static func resolveDynamicVariable(_ name: String) -> String? {
        switch name.lowercased() {
        case "$guid", "$uuid", "$randomuuid":
            return UUID().uuidString.lowercased()
        case "$timestamp":
            return String(Int(Date().timeIntervalSince1970))
        case "$isotimestamp":
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return fmt.string(from: Date())
        case "$randomint":
            return String(Int.random(in: 0...1000))
        case "$randomboolean":
            return Bool.random() ? "true" : "false"
        case "$randomemail":
            let token = UUID().uuidString.prefix(6).lowercased()
            return "qa.\(token)@example.com"
        default:
            return nil
        }
    }

    // MARK: - Lightweight JSONPath Evaluator

    /// Evaluates dot/bracket JSONPath expressions such as `$.id`, `$.data.users[0].email`,
    /// `$.items.length`, or `token` against raw JSON text.
    public static func evaluateJSONPath(_ expression: String, inJSONString jsonString: String) -> String? {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return evaluateJSONPath(expression, inObject: root)
    }

    public static func evaluateJSONPath(_ expression: String, inObject root: Any) -> String? {
        let tokens = parseJSONPathTokens(expression)
        guard !tokens.isEmpty else {
            return stringifyJSONValue(root)
        }

        var current: Any = root
        for token in tokens {
            switch token {
            case .key(let key):
                if let dict = current as? [String: Any], let next = dict[key] {
                    current = next
                } else if key == "length", let arr = current as? [Any] {
                    current = arr.count
                } else if key == "length", let str = current as? String {
                    current = str.count
                } else {
                    return nil
                }
            case .index(let idx):
                guard let arr = current as? [Any] else { return nil }
                let resolvedIdx = idx < 0 ? (arr.count + idx) : idx
                guard arr.indices.contains(resolvedIdx) else { return nil }
                current = arr[resolvedIdx]
            }
        }
        return stringifyJSONValue(current)
    }

    private enum JSONPathToken {
        case key(String)
        case index(Int)
    }

    private static func parseJSONPathTokens(_ raw: String) -> [JSONPathToken] {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("$.") {
            s.removeFirst(2)
        } else if s.hasPrefix("$") {
            s.removeFirst(1)
        }
        if s.isEmpty { return [] }

        var tokens: [JSONPathToken] = []
        var buf = ""
        let chars = Array(s)
        var i = 0

        func flushBuffer() {
            if !buf.isEmpty {
                tokens.append(.key(buf))
                buf = ""
            }
        }

        while i < chars.count {
            let c = chars[i]
            if c == "." {
                flushBuffer()
                i += 1
            } else if c == "[" {
                flushBuffer()
                i += 1
                var inner = ""
                var quote: Character? = nil
                while i < chars.count {
                    let ch = chars[i]
                    if let q = quote {
                        if ch == q {
                            quote = nil
                        } else {
                            inner.append(ch)
                        }
                    } else if ch == "'" || ch == "\"" {
                        quote = ch
                    } else if ch == "]" {
                        i += 1
                        break
                    } else {
                        inner.append(ch)
                    }
                    i += 1
                }
                let trimmed = inner.trimmingCharacters(in: .whitespaces)
                if let idx = Int(trimmed) {
                    tokens.append(.index(idx))
                } else if !trimmed.isEmpty {
                    tokens.append(.key(trimmed))
                }
            } else {
                buf.append(c)
                i += 1
            }
        }
        flushBuffer()
        return tokens
    }

    public static func stringifyJSONValue(_ value: Any) -> String {
        if value is NSNull {
            return "null"
        }
        if let str = value as? String {
            return str
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }
}
