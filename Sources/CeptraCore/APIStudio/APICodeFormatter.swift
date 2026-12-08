import Foundation

public enum APICodeLanguage: String, CaseIterable, Identifiable, Sendable {
    case json
    case javascript
    case typescript
    case python
    case graphql
    case xml
    case html
    case curl
    case keyvalue
    case plaintext

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .json: return "JSON"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .python: return "Python"
        case .graphql: return "GraphQL"
        case .xml: return "XML"
        case .html: return "HTML"
        case .curl: return "cURL"
        case .keyvalue: return "Key-Value"
        case .plaintext: return "Plain Text"
        }
    }

    public var tokenizerLanguage: String {
        switch self {
        case .json: return "json"
        case .javascript, .typescript: return "typescript"
        case .python: return "python"
        case .graphql: return "graphql"
        case .xml: return "xml"
        case .html: return "html"
        case .curl: return "curl"
        case .keyvalue: return "keyvalue"
        case .plaintext: return "plaintext"
        }
    }

    public static func from(contentType: String, content: String = "") -> APICodeLanguage {
        let ct = contentType.lowercased()
        if ct.contains("json") { return .json }
        if ct.contains("graphql") { return .graphql }
        if ct.contains("html") { return .html }
        if ct.contains("xml") { return .xml }
        if ct.contains("javascript") || ct.contains("ecmascript") { return .javascript }

        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return .json }
        if trimmed.hasPrefix("<!DOCTYPE html") || trimmed.hasPrefix("<html") { return .html }
        if trimmed.hasPrefix("<?xml") || (trimmed.hasPrefix("<") && trimmed.hasSuffix(">")) { return .xml }
        return .plaintext
    }

    public static func from(snippetLanguage: APICodeSnippetLanguage) -> APICodeLanguage {
        switch snippetLanguage {
        case .curl: return .curl
        case .codeceptJS, .playwrightTS: return .typescript
        case .playwrightPython: return .python
        case .k6: return .javascript
        }
    }
}

/// Pure-Swift, zero-dependency code & payload beautifier supporting template-aware JSON (`{{var}}`),
/// GraphQL, JavaScript/TypeScript, XML/HTML, cURL, and Python snippets.
public enum APICodeFormatter {
    public static func beautify(_ code: String, language: APICodeLanguage) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return code }

        switch language {
        case .json:
            return beautifyJSON(code)
        case .graphql:
            return beautifyGraphQL(code)
        case .javascript, .typescript:
            return beautifyJavaScript(code)
        case .xml, .html:
            return beautifyXML(code)
        case .curl:
            return beautifyCurl(code)
        case .python:
            return beautifyPython(code)
        case .keyvalue, .plaintext:
            return normalizeLineEndings(code)
        }
    }

    // MARK: - Template-Aware JSON Beautifier, Minifier & Validator

    /// Masks unquoted `{{variable}}` placeholders outside string literals so `JSONSerialization`
    /// can validate, pretty-print, and minify Postman/Insomnia-style JSON templates cleanly.
    private static func maskUnquotedTemplates(_ raw: String) -> (masked: String, tokens: [(placeholder: String, original: String)]) {
        let chars = Array(raw)
        var out = ""
        out.reserveCapacity(raw.count + 32)
        var tokens: [(String, String)] = []
        var i = 0
        var inString = false
        var escaped = false

        while i < chars.count {
            let ch = chars[i]
            if inString {
                out.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                i += 1
                continue
            }

            if ch == "\"" {
                inString = true
                out.append(ch)
                i += 1
                continue
            }

            if ch == "{" && i + 1 < chars.count && chars[i + 1] == "{" {
                var j = i + 2
                while j + 1 < chars.count && !(chars[j] == "}" && chars[j + 1] == "}") {
                    j += 1
                }
                if j + 1 < chars.count && chars[j] == "}" && chars[j + 1] == "}" {
                    let original = String(chars[i...(j + 1)])
                    let sentinel = "__CEPTRA_TPL_\(tokens.count)__"
                    tokens.append((sentinel, original))
                    out.append("\"\(sentinel)\"")
                    i = j + 2
                    continue
                }
            }

            out.append(ch)
            i += 1
        }
        return (out, tokens)
    }

    private static func unmaskTemplates(_ text: String, tokens: [(placeholder: String, original: String)]) -> String {
        var result = text
        for (sentinel, original) in tokens {
            result = result.replacingOccurrences(of: "\"\(sentinel)\"", with: original)
        }
        return result
    }

    /// Returns `nil` if `code` is empty or valid JSON (including unquoted `{{var}}` tokens),
    /// or a concise human-readable syntax error message if invalid.
    public static func validateJSON(_ code: String) -> String? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let (masked, _) = maskUnquotedTemplates(trimmed)
        guard let data = masked.data(using: .utf8) else { return "Invalid UTF-8 text" }
        do {
            _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            return nil
        } catch {
            return (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
                ?? error.localizedDescription
        }
    }

    public static func beautifyJSON(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return code }

        let (masked, tokens) = maskUnquotedTemplates(trimmed)
        if let data = masked.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           JSONSerialization.isValidJSONObject(obj),
           let prettyData = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let prettyStr = String(data: prettyData, encoding: .utf8) {
            return unmaskTemplates(prettyStr, tokens: tokens)
        }

        // Graceful fallback indentation for partial/invalid JSON
        return indentBraceBlock(normalizeLineEndings(trimmed), indentUnit: "  ")
    }

    public static func minifyJSON(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return code }
        let (masked, tokens) = maskUnquotedTemplates(trimmed)
        if let data = masked.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
           JSONSerialization.isValidJSONObject(obj),
           let compactData = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]),
           let compactStr = String(data: compactData, encoding: .utf8) {
            return unmaskTemplates(compactStr, tokens: tokens)
        }
        return code
    }

    // MARK: - GraphQL Beautifier

    public static func beautifyGraphQL(_ code: String) -> String {
        let normalized = normalizeLineEndings(code).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return code }

        // Tokenize preserving comments (#...), strings ("..."), punctuation, and words
        let chars = Array(normalized)
        var out = ""
        var indent = 0
        var i = 0
        var parenDepth = 0
        var atLineStart = true

        func appendIndent() {
            if indent > 0 {
                out += String(repeating: "  ", count: indent)
            }
            atLineStart = false
        }

        func appendNewline() {
            while out.last == " " || out.last == "\t" { out.removeLast() }
            if !out.hasSuffix("\n") {
                out.append("\n")
            }
            atLineStart = true
        }

        while i < chars.count {
            let ch = chars[i]

            // Comments (# to end of line)
            if ch == "#" {
                if !atLineStart { out.append(" ") } else { appendIndent() }
                while i < chars.count && chars[i] != "\n" {
                    out.append(chars[i])
                    i += 1
                }
                appendNewline()
                continue
            }

            // String literal (including block string """...""")
            if ch == "\"" {
                if atLineStart { appendIndent() }
                if i + 2 < chars.count && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                    out += "\"\"\""
                    i += 3
                    while i < chars.count {
                        if i + 2 < chars.count && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                            out += "\"\"\""
                            i += 3
                            break
                        }
                        out.append(chars[i])
                        i += 1
                    }
                } else {
                    out.append(ch)
                    i += 1
                    var esc = false
                    while i < chars.count {
                        let c = chars[i]
                        out.append(c)
                        i += 1
                        if esc { esc = false }
                        else if c == "\\" { esc = true }
                        else if c == "\"" { break }
                    }
                }
                continue
            }

            if ch == "{" {
                if atLineStart {
                    appendIndent()
                } else if out.last != " " && out.last != "\n" {
                    out.append(" ")
                }
                out.append("{")
                indent += 1
                appendNewline()
                i += 1
                continue
            }

            if ch == "}" {
                indent = max(0, indent - 1)
                if !atLineStart {
                    appendNewline()
                }
                appendIndent()
                out.append("}")
                appendNewline()
                i += 1
                continue
            }

            if ch == "(" {
                if atLineStart { appendIndent() }
                parenDepth += 1
                out.append("(")
                i += 1
                continue
            }

            if ch == ")" {
                parenDepth = max(0, parenDepth - 1)
                while out.last == " " { out.removeLast() }
                out.append(")")
                i += 1
                continue
            }

            if ch == ":" {
                while out.last == " " { out.removeLast() }
                out += ": "
                i += 1
                while i < chars.count && (chars[i] == " " || chars[i] == "\t") { i += 1 }
                continue
            }

            if ch == "," {
                while out.last == " " { out.removeLast() }
                out += parenDepth > 0 ? ", " : "\n"
                if parenDepth == 0 { atLineStart = true }
                i += 1
                while i < chars.count && (chars[i] == " " || chars[i] == "\t") { i += 1 }
                continue
            }

            if ch == "\n" || ch == "\r" {
                if parenDepth == 0 {
                    if !atLineStart { appendNewline() }
                } else if out.last != " " && out.last != "(" {
                    out.append(" ")
                }
                i += 1
                continue
            }

            if ch == " " || ch == "\t" {
                if !atLineStart && out.last != " " && out.last != "(" {
                    // Check if next non-space token starts a new field inside braces
                    var k = i
                    while k < chars.count && (chars[k] == " " || chars[k] == "\t") { k += 1 }
                    if k < chars.count {
                        let next = chars[k]
                        let prev = out.last ?? " "
                        let isWordBoundary = (prev.isLetter || prev.isNumber || prev == "_") && (next.isLetter || next == "_")
                        if parenDepth == 0 && indent > 0 && isWordBoundary {
                            // Inside a selection set, separate space-delimited field names onto their own lines
                            // unless previous word was a keyword like query/mutation/fragment/on
                            let lastWord = lastIdentifier(in: out)
                            let keywords: Set<String> = ["query", "mutation", "subscription", "fragment", "on", "type", "input", "interface", "enum", "scalar", "union"]
                            if !keywords.contains(lastWord) {
                                appendNewline()
                                i = k
                                continue
                            }
                        }
                        if next != ")" && next != ":" && next != "," && next != "\n" {
                            out.append(" ")
                        }
                    }
                }
                i += 1
                continue
            }

            if atLineStart { appendIndent() }
            out.append(ch)
            i += 1
        }

        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func lastIdentifier(in s: String) -> String {
        var chars: [Character] = []
        for ch in s.reversed() {
            if ch.isLetter || ch.isNumber || ch == "_" {
                chars.append(ch)
            } else {
                break
            }
        }
        return String(chars.reversed())
    }

    // MARK: - JavaScript / TypeScript Beautifier

    public static func beautifyJavaScript(_ code: String) -> String {
        let normalized = normalizeLineEndings(code).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return code }

        // First expand compressed single-line blocks (`{` / `}` / `;`) outside strings, comments, and `for (...)` headers
        let expanded = expandJavaScriptLines(normalized)
        return indentBraceBlock(expanded, indentUnit: "  ")
    }

    private static func expandJavaScriptLines(_ source: String) -> String {
        let chars = Array(source)
        var out = ""
        out.reserveCapacity(source.count + 64)
        var i = 0
        var delimiterStack: [Character] = []
        var inSingle = false
        var inDouble = false
        var inTemplate = false
        var inLineComment = false
        var inBlockComment = false
        var escaped = false

        while i < chars.count {
            let ch = chars[i]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil

            if inLineComment {
                out.append(ch)
                if ch == "\n" { inLineComment = false }
                i += 1
                continue
            }
            if inBlockComment {
                out.append(ch)
                if ch == "*" && next == "/" {
                    out.append("/")
                    inBlockComment = false
                    i += 2
                    continue
                }
                i += 1
                continue
            }
            if inSingle || inDouble || inTemplate {
                out.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if inSingle && ch == "'" {
                    inSingle = false
                } else if inDouble && ch == "\"" {
                    inDouble = false
                } else if inTemplate && ch == "`" {
                    inTemplate = false
                }
                i += 1
                continue
            }

            if ch == "/" && next == "/" {
                inLineComment = true
                out += "//"
                i += 2
                continue
            }
            if ch == "/" && next == "*" {
                inBlockComment = true
                out += "/*"
                i += 2
                continue
            }
            if ch == "'" { inSingle = true; out.append(ch); i += 1; continue }
            if ch == "\"" { inDouble = true; out.append(ch); i += 1; continue }
            if ch == "`" { inTemplate = true; out.append(ch); i += 1; continue }

            if ch == "(" {
                delimiterStack.append("(")
                out.append(ch)
                i += 1
                continue
            }
            if ch == ")" {
                if delimiterStack.last == "(" { delimiterStack.removeLast() }
                out.append(ch)
                i += 1
                continue
            }

            // Expand `{` unless it is a short inline object/destructuring literal (e.g. `{ id: 1 }`, `{ request }`)
            if ch == "{" {
                if let closing = findMatchingBrace(in: chars, from: i), closing - i <= 48 {
                    let snippet = String(chars[i...closing])
                    if !snippet.contains("\n") && !snippet.contains(";") {
                        out += snippet
                        i = closing + 1
                        continue
                    }
                }
                delimiterStack.append("{")
                out.append("{")
                var k = i + 1
                while k < chars.count && (chars[k] == " " || chars[k] == "\t") { k += 1 }
                if k < chars.count && chars[k] != "\n" && chars[k] != "}" {
                    out.append("\n")
                    i = k
                    continue
                }
                i += 1
                continue
            }

            if ch == "}" {
                if delimiterStack.last == "{" { delimiterStack.removeLast() }
                let trimmedTail = out.reversed().prefix { $0 == " " || $0 == "\t" }
                let beforeSpacesIdx = out.index(out.endIndex, offsetBy: -trimmedTail.count)
                let prevChar = beforeSpacesIdx > out.startIndex ? out[out.index(before: beforeSpacesIdx)] : "\n"
                if prevChar != "\n" && prevChar != "{" {
                    out.removeLast(trimmedTail.count)
                    out.append("\n")
                }
                out.append("}")
                i += 1
                continue
            }

            // Split statements on `;` when at top-level or inside a `{ ... }` block (skipping `for (a; b; c)`)
            if ch == ";" && delimiterStack.last != "(" {
                out.append(";")
                var k = i + 1
                while k < chars.count && (chars[k] == " " || chars[k] == "\t") { k += 1 }
                if k < chars.count && chars[k] != "\n" && !(chars[k] == "/" && k + 1 < chars.count && chars[k + 1] == "/") {
                    out.append("\n")
                    i = k
                    continue
                }
                i += 1
                continue
            }

            out.append(ch)
            i += 1
        }
        return out
    }

    private static func findMatchingBrace(in chars: [Character], from openIndex: Int) -> Int? {
        var depth = 0
        var inStr: Character? = nil
        var escaped = false
        for j in openIndex..<chars.count {
            let c = chars[j]
            if let s = inStr {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == s { inStr = nil }
                continue
            }
            if c == "'" || c == "\"" || c == "`" { inStr = c; continue }
            if c == "{" { depth += 1 }
            else if c == "}" {
                depth -= 1
                if depth == 0 { return j }
            }
        }
        return nil
    }

    private static func indentBraceBlock(_ source: String, indentUnit: String) -> String {
        let lines = source.components(separatedBy: "\n")
        var result: [String] = []
        var stack: [(opener: Character, addedIndent: Bool)] = []
        var indent = 0
        var blankStreak = 0

        func matchingOpener(for closer: Character) -> Character {
            switch closer {
            case "}": return "{"
            case "]": return "["
            default: return "("
            }
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                blankStreak += 1
                if blankStreak <= 1 && !result.isEmpty {
                    result.append("")
                }
                continue
            }
            blankStreak = 0

            // Pop any leading closing delimiters before emitting the line
            var leadCount = 0
            for ch in trimmed {
                if ch == "}" || ch == "]" || ch == ")" {
                    leadCount += 1
                    let expected = matchingOpener(for: ch)
                    if let idx = stack.lastIndex(where: { $0.opener == expected }) {
                        let popped = stack.remove(at: idx)
                        if popped.addedIndent { indent = max(0, indent - 1) }
                    } else {
                        indent = max(0, indent - 1)
                    }
                } else {
                    break
                }
            }

            result.append(String(repeating: indentUnit, count: max(0, indent)) + trimmed)

            // Scan remaining delimiters on this line (ignoring strings & line comments)
            let chars = Array(trimmed)
            var i = leadCount
            var inStr: Character? = nil
            var escaped = false
            var lineUnmatchedOpeners: [Character] = []

            while i < chars.count {
                let c = chars[i]
                if let s = inStr {
                    if escaped { escaped = false }
                    else if c == "\\" { escaped = true }
                    else if c == s { inStr = nil }
                    i += 1
                    continue
                }
                if c == "/" && i + 1 < chars.count && chars[i + 1] == "/" { break }
                if c == "'" || c == "\"" || c == "`" { inStr = c; i += 1; continue }

                if c == "{" || c == "[" || c == "(" {
                    lineUnmatchedOpeners.append(c)
                } else if c == "}" || c == "]" || c == ")" {
                    let expected = matchingOpener(for: c)
                    if let localIdx = lineUnmatchedOpeners.lastIndex(of: expected) {
                        lineUnmatchedOpeners.remove(at: localIdx)
                    } else if let stackIdx = stack.lastIndex(where: { $0.opener == expected }) {
                        let popped = stack.remove(at: stackIdx)
                        if popped.addedIndent { indent = max(0, indent - 1) }
                    }
                }
                i += 1
            }

            // At most +1 visual indent level per line, attached to the innermost unclosed opener on this line
            if !lineUnmatchedOpeners.isEmpty {
                for (offset, opener) in lineUnmatchedOpeners.enumerated() {
                    let isLast = (offset == lineUnmatchedOpeners.count - 1)
                    stack.append((opener, isLast))
                    if isLast { indent += 1 }
                }
            }
        }

        while result.last == "" { result.removeLast() }
        return result.joined(separator: "\n")
    }

    // MARK: - XML / HTML Beautifier

    public static func beautifyXML(_ code: String) -> String {
        let normalized = normalizeLineEndings(code).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return code }

        // Put newlines between adjacent tags `><`
        let splitTags = normalized.replacingOccurrences(of: #">\s*<"#, with: ">\n<", options: .regularExpression)
        let lines = splitTags.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        var out: [String] = []
        var indent = 0
        let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]

        for line in lines {
            let isClosing = line.hasPrefix("</")
            if isClosing {
                indent = max(0, indent - 1)
            }
            out.append(String(repeating: "  ", count: indent) + line)

            let isCommentOrDecl = line.hasPrefix("<!--") || line.hasPrefix("<?") || line.hasPrefix("<!")
            let isSelfClosing = line.hasSuffix("/>")
            let hasInlineClose = !isClosing && line.contains("</")
            if !isClosing && !isCommentOrDecl && !isSelfClosing && !hasInlineClose && line.hasPrefix("<") {
                let tagName = extractTagName(line).lowercased()
                if !voidTags.contains(tagName) {
                    indent += 1
                }
            }
        }
        return out.joined(separator: "\n")
    }

    private static func extractTagName(_ tag: String) -> String {
        let stripped = tag.dropFirst()
        return String(stripped.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == ":" })
    }

    // MARK: - cURL Beautifier

    public static func beautifyCurl(_ code: String) -> String {
        let normalized = normalizeLineEndings(code).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return code }

        // Join existing backslash continuations so we can re-break cleanly
        let joined = normalized
            .replacingOccurrences(of: #"\\\n\s*"#, with: " ", options: .regularExpression)
        let tokens = tokenizeShell(joined)
        guard !tokens.isEmpty else { return code }

        var lines: [String] = []
        var i = 0
        var headerLine = ""
        if tokens[0].lowercased() == "curl" {
            headerLine = "curl"
            i = 1
        }

        // Pull -X METHOD into the first line when present
        var bodyParts: [String] = []
        var urlToken: String? = nil
        let twoArgFlags: Set<String> = ["-X", "--request", "-H", "--header", "-d", "--data", "--data-raw", "--data-binary", "--data-urlencode", "-F", "--form", "-u", "--user", "-A", "--user-agent", "-b", "--cookie", "-e", "--referer"]

        while i < tokens.count {
            let tok = tokens[i]
            if (tok == "-X" || tok == "--request") && i + 1 < tokens.count {
                headerLine += (headerLine.isEmpty ? "" : " ") + "-X \(tokens[i + 1])"
                i += 2
            } else if twoArgFlags.contains(tok) && i + 1 < tokens.count {
                var arg = tokens[i + 1]
                // Pretty-print single-quoted compact JSON payloads cleanly? Keep valid shell quoting intact!
                if !arg.hasPrefix("'") && !arg.hasPrefix("\"") && arg.contains(" ") {
                    arg = "'\(arg)'"
                }
                bodyParts.append("\(tok) \(arg)")
                i += 2
            } else if !tok.hasPrefix("-") && urlToken == nil {
                urlToken = tok
                i += 1
            } else {
                bodyParts.append(tok)
                i += 1
            }
        }

        if let urlToken {
            headerLine += (headerLine.isEmpty ? "" : " ") + urlToken
        }
        if !headerLine.isEmpty {
            lines.append(headerLine)
        }
        lines.append(contentsOf: bodyParts)

        guard lines.count > 1 else { return lines.first ?? code }
        var formatted: [String] = []
        for (idx, part) in lines.enumerated() {
            let prefix = idx == 0 ? "" : "  "
            let suffix = idx + 1 < lines.count ? " \\" : ""
            formatted.append("\(prefix)\(part)\(suffix)")
        }
        return formatted.joined(separator: "\n")
    }

    private static func tokenizeShell(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaped = false

        for ch in input {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && !inSingle {
                current.append(ch)
                escaped = true
                continue
            }
            if ch == "'" && !inDouble {
                inSingle.toggle()
                current.append(ch)
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                current.append(ch)
                continue
            }
            if (ch == " " || ch == "\t" || ch == "\n") && !inSingle && !inDouble {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
                continue
            }
            current.append(ch)
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    // MARK: - Python Tidy Formatter

    public static func beautifyPython(_ code: String) -> String {
        let lines = normalizeLineEndings(code).components(separatedBy: "\n")
        var out: [String] = []
        var blankStreak = 0

        for line in lines {
            let expanded = line.replacingOccurrences(of: "\t", with: "    ")
            let trimmedRight = expanded.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
            if trimmedRight.isEmpty {
                blankStreak += 1
                if blankStreak <= 2 && !out.isEmpty {
                    out.append("")
                }
            } else {
                blankStreak = 0
                out.append(trimmedRight)
            }
        }
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n")
    }

    private static func normalizeLineEndings(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}
