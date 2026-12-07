import Foundation

public enum APIBulkEditDelimiter: String, Sendable {
    /// HTTP Header / Postman style (`Key: Value`, disabled lines prefixed with `// `).
    case colon
    /// Environment / `.env` / Query style (`KEY=value`, disabled lines prefixed with `# `).
    case equals

    public var separatorString: String {
        switch self {
        case .colon: return ": "
        case .equals: return "="
        }
    }

    public var disabledPrefix: String {
        switch self {
        case .colon: return "// "
        case .equals: return "# "
        }
    }
}

public enum APIEnvBulkEditTarget: String, CaseIterable, Identifiable, Sendable {
    case both = "Initial & Current"
    case currentOnly = "Current Only"
    case initialOnly = "Initial Only"

    public var id: String { rawValue }
}

/// Pure-Swift lossless bulk-edit serializer and parser for API Studio key-value tables:
/// Environments (`.env` / `KEY=value` / Postman `key:value`), Headers (`Key: Value`),
/// Collection Variables, Query Params (including raw `?a=1&b=2` paste), and Form Body fields.
public enum APIKeyValueBulkCodec {

    // MARK: - Generic Key-Value Items (Headers, Collection Vars, Query Params, Form Body)

    public static func serialize(
        _ items: [APIKeyValueItem],
        delimiter: APIBulkEditDelimiter
    ) -> String {
        items.compactMap { item -> String? in
            let k = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let v = item.value
            guard !k.isEmpty || !v.isEmpty else { return nil }
            let prefix = item.isEnabled ? "" : delimiter.disabledPrefix
            return "\(prefix)\(k)\(delimiter.separatorString)\(v)"
        }
        .joined(separator: "\n")
    }

    public static func parseKeyValueItems(
        _ rawText: String,
        existing: [APIKeyValueItem] = [],
        delimiter: APIBulkEditDelimiter,
        caseInsensitiveMatch: Bool = false,
        allowQueryString: Bool = false
    ) -> [APIKeyValueItem] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmedAll = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else { return [] }

        var parsedPairs: [(key: String, value: String, isEnabled: Bool)] = []

        // Convenience: single-line raw URL query string paste (`?foo=1&bar=hello%20world` or `foo=1&bar=2`)
        if allowQueryString,
           !trimmedAll.contains("\n"),
           !trimmedAll.hasPrefix("//"),
           !trimmedAll.hasPrefix("#"),
           (trimmedAll.hasPrefix("?") || (trimmedAll.contains("&") && trimmedAll.contains("="))) {
            let queryBody = trimmedAll.hasPrefix("?") ? String(trimmedAll.dropFirst()) : trimmedAll
            for segment in queryBody.split(separator: "&", omittingEmptySubsequences: true) {
                let s = String(segment)
                if let eq = s.firstIndex(of: "=") {
                    let rawK = String(s[..<eq]).replacingOccurrences(of: "+", with: " ")
                    let rawV = String(s[s.index(after: eq)...]).replacingOccurrences(of: "+", with: " ")
                    let k = rawK.removingPercentEncoding ?? rawK
                    let v = rawV.removingPercentEncoding ?? rawV
                    if !k.trimmingCharacters(in: .whitespaces).isEmpty {
                        parsedPairs.append((k.trimmingCharacters(in: .whitespaces), v, true))
                    }
                } else {
                    let rawK = s.replacingOccurrences(of: "+", with: " ")
                    let k = (rawK.removingPercentEncoding ?? rawK).trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty {
                        parsedPairs.append((k, "", true))
                    }
                }
            }
        } else {
            for line in normalized.components(separatedBy: "\n") {
                if let entry = parseSingleLine(line, preferred: delimiter) {
                    parsedPairs.append(entry)
                }
            }
        }

        // Preserve ID, description, isSecret, and filePath from matched existing items
        var consumedIndices: Set<Int> = []
        return parsedPairs.map { pair in
            let matchIdx = existing.indices.first { idx in
                guard !consumedIndices.contains(idx) else { return false }
                let existingKey = existing[idx].key.trimmingCharacters(in: .whitespaces)
                if caseInsensitiveMatch {
                    return existingKey.caseInsensitiveCompare(pair.key) == .orderedSame
                }
                return existingKey == pair.key
            }

            if let matchIdx {
                consumedIndices.insert(matchIdx)
                let old = existing[matchIdx]
                return APIKeyValueItem(
                    id: old.id,
                    key: pair.key,
                    value: pair.value,
                    description: old.description,
                    isEnabled: pair.isEnabled,
                    isSecret: old.isSecret,
                    filePath: old.filePath
                )
            }
            return APIKeyValueItem(
                key: pair.key,
                value: pair.value,
                isEnabled: pair.isEnabled
            )
        }
    }

    // MARK: - Environment Variables (`.env` / `KEY=value` / Postman `key:value`)

    public static func serialize(
        _ variables: [APIEnvironmentVariable],
        target: APIEnvBulkEditTarget = .both
    ) -> String {
        variables.compactMap { v -> String? in
            let k = v.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty || !v.effectiveValue.isEmpty else { return nil }
            let val: String
            switch target {
            case .both, .currentOnly:
                val = v.effectiveValue
            case .initialOnly:
                val = v.initialValue
            }
            let prefix = v.isEnabled ? "" : "# "
            return "\(prefix)\(k)=\(val)"
        }
        .joined(separator: "\n")
    }

    public static func parseEnvironmentVariables(
        _ rawText: String,
        existing: [APIEnvironmentVariable] = [],
        target: APIEnvBulkEditTarget = .both
    ) -> [APIEnvironmentVariable] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var parsedPairs: [(key: String, value: String, isEnabled: Bool)] = []
        for line in normalized.components(separatedBy: "\n") {
            if let entry = parseSingleLine(line, preferred: .equals, stripExportAndQuotes: true) {
                parsedPairs.append(entry)
            }
        }

        var consumedIndices: Set<Int> = []
        return parsedPairs.map { pair in
            let matchIdx = existing.indices.first { idx in
                !consumedIndices.contains(idx)
                    && existing[idx].key.trimmingCharacters(in: .whitespaces) == pair.key
            }

            if let matchIdx {
                consumedIndices.insert(matchIdx)
                var updated = existing[matchIdx]
                updated.key = pair.key
                updated.isEnabled = pair.isEnabled
                switch target {
                case .both:
                    updated.currentValue = pair.value
                    if !updated.isSecret {
                        updated.initialValue = pair.value
                    }
                case .currentOnly:
                    updated.currentValue = pair.value
                case .initialOnly:
                    updated.initialValue = pair.value
                }
                return updated
            }

            let autoSecret = looksLikeSecretKey(pair.key)
            switch target {
            case .both:
                return APIEnvironmentVariable(
                    key: pair.key,
                    initialValue: autoSecret ? "" : pair.value,
                    currentValue: pair.value,
                    isEnabled: pair.isEnabled,
                    isSecret: autoSecret
                )
            case .currentOnly:
                return APIEnvironmentVariable(
                    key: pair.key,
                    initialValue: "",
                    currentValue: pair.value,
                    isEnabled: pair.isEnabled,
                    isSecret: autoSecret
                )
            case .initialOnly:
                return APIEnvironmentVariable(
                    key: pair.key,
                    initialValue: pair.value,
                    currentValue: pair.value,
                    isEnabled: pair.isEnabled,
                    isSecret: autoSecret
                )
            }
        }
    }

    // MARK: - Single-Line Parser

    private static func parseSingleLine(
        _ rawLine: String,
        preferred: APIBulkEditDelimiter,
        stripExportAndQuotes: Bool = false
    ) -> (key: String, value: String, isEnabled: Bool)? {
        var line = rawLine.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }

        var isEnabled = true
        if line.hasPrefix("//") {
            isEnabled = false
            line = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        } else if line.hasPrefix("#") {
            isEnabled = false
            line = String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)
        }
        guard !line.isEmpty else { return nil }

        if stripExportAndQuotes, line.hasPrefix("export ") {
            line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }

        guard let sepIdx = findDelimiterIndex(in: line, preferred: preferred) else {
            // For commented lines without any delimiter (`# Production config`), treat as pure prose comment & skip
            if !isEnabled { return nil }
            // Active bare key with empty value (ignore if it looks like a sentence with spaces)
            if !line.contains(" ") {
                return (line, "", true)
            }
            return nil
        }

        let key = String(line[..<sepIdx]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }

        // If the line was commented (`# Note: remember to rotate token`), only treat it as a disabled
        // key-value row when the key looks like an identifier/header token (no spaces!).
        if !isEnabled && key.rangeOfCharacter(from: .whitespaces) != nil {
            return nil
        }

        var value = String(line[line.index(after: sepIdx)...]).trimmingCharacters(in: .whitespaces)
        if stripExportAndQuotes, value.count >= 2 {
            if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
        }

        return (key, value, isEnabled)
    }

    private static func findDelimiterIndex(in line: String, preferred: APIBulkEditDelimiter) -> String.Index? {
        let eqIdx = line.firstIndex(of: "=")
        let colonIdx = firstNonSchemeColon(in: line)

        switch preferred {
        case .colon:
            if let colonIdx { return colonIdx }
            return eqIdx
        case .equals:
            if let eqIdx {
                // If a Postman-style `key: value` appears strictly before an `=` inside a URL query, prefer `:`
                if let colonIdx, colonIdx < eqIdx {
                    let prefix = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                    if !prefix.isEmpty && prefix.rangeOfCharacter(from: .whitespaces) == nil {
                        return colonIdx
                    }
                }
                return eqIdx
            }
            return colonIdx
        }
    }

    private static func firstNonSchemeColon(in line: String) -> String.Index? {
        var idx = line.startIndex
        while idx < line.endIndex {
            if line[idx] == ":" {
                let rest = line[idx...]
                if rest.hasPrefix("://") {
                    idx = line.index(idx, offsetBy: 3, limitedBy: line.endIndex) ?? line.endIndex
                    continue
                }
                return idx
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func looksLikeSecretKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        let markers = ["secret", "password", "passwd", "token", "api_key", "apikey", "private_key", "auth_key", "client_secret"]
        return markers.contains(where: { lower.contains($0) })
    }
}
