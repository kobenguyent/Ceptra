import AppKit
import CeptraCore
import SwiftUI

// MARK: - Reusable Auth Editor (Collection, Folder, and Request)

struct APIAuthConfigEditorView: View {
    @EnvironmentObject var appState: AppState
    let auth: APIAuthConfig
    let allowInherit: Bool
    var collectionID: UUID? = nil
    var inheritedAuth: APIAuthConfig? = nil
    var inheritedSourceName: String? = nil
    var scopeHint: String? = nil
    let onChange: (APIAuthConfig) -> Void

    private var availableKinds: [APIAuthConfig.Kind] {
        allowInherit ? APIAuthConfig.Kind.allCases : APIAuthConfig.Kind.allCases.filter { $0 != .inherit }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let scopeHint {
                    Text(scopeHint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(CeptraTheme.textMuted)
                }

                HStack(spacing: 10) {
                    Text("Auth Type")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .frame(width: 90, alignment: .leading)
                    Picker("", selection: Binding<APIAuthConfig.Kind>(
                        get: {
                            if !allowInherit && auth.kind == .inherit {
                                return APIAuthConfig.Kind.none
                            }
                            return auth.kind
                        },
                        set: { var copy = auth; copy.kind = $0; onChange(copy) }
                    )) {
                        ForEach(availableKinds) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                switch auth.kind {
                case .inherit where allowInherit:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(CeptraTheme.cyan)
                            if let inheritedAuth, let inheritedSourceName {
                                Text("Inheriting **\(inheritedAuth.kind.displayName)** from \(inheritedSourceName).")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                            } else {
                                Text("Inherits authentication from its parent folder or collection.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            Spacer()
                        }

                        if let inheritedAuth, inheritedAuth.kind == .oauth2 {
                            let bundle = appState.oauth2TokenBundle(for: inheritedAuth.oauth2, collectionID: collectionID)
                            let isExpired = bundle?.isExpired(skewSeconds: 0) ?? false
                            let isRunning = appState.apiOAuth2InProgressConfigID == inheritedAuth.oauth2.configID
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(isRunning ? CeptraTheme.cyan : (bundle == nil ? CeptraTheme.textMuted : (isExpired ? CeptraTheme.failure : CeptraTheme.success)))
                                    .frame(width: 6.5, height: 6.5)
                                Text(isRunning ? "Authenticating…" : (bundle == nil ? "No cached OAuth 2.0 token yet" : (isExpired ? "OAuth 2.0 token expired" : "OAuth 2.0 token active")))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(CeptraTheme.textPrimary)
                                if let user = bundle?.inspectJWT(for: inheritedAuth.oauth2.tokenField)?.displayPrincipal {
                                    Text("(\(user))")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textSecondary)
                                }
                                Spacer()
                                if isRunning {
                                    Button("Cancel") { appState.cancelOAuth2Flow() }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                } else {
                                    if let b = bundle, b.hasRefreshToken {
                                        Button("Refresh") {
                                            appState.refreshOAuth2Token(config: inheritedAuth.oauth2, collectionID: collectionID)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                    Button(bundle == nil ? "Sign In" : "Re-authenticate") {
                                        appState.startOAuth2TokenFlow(config: inheritedAuth.oauth2, collectionID: collectionID)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CeptraTheme.cyan)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))

                case .none, .inherit:
                    Text(allowInherit
                         ? "This item will be sent without authentication headers."
                         : "Child folders and requests set to Inherit will use No Auth unless overridden.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CeptraTheme.textMuted)

                case .bearer:
                    labeledField("Token", placeholder: "{{authToken}} or Bearer token", text: Binding(
                        get: { auth.bearerToken },
                        set: { var copy = auth; copy.bearerToken = $0; onChange(copy) }
                    ))

                case .basic:
                    labeledField("Username", placeholder: "{{username}}", text: Binding(
                        get: { auth.basicUsername },
                        set: { var copy = auth; copy.basicUsername = $0; onChange(copy) }
                    ))
                    labeledField("Password", placeholder: "{{password}}", text: Binding(
                        get: { auth.basicPassword },
                        set: { var copy = auth; copy.basicPassword = $0; onChange(copy) }
                    ))

                case .apiKey:
                    labeledField("Key Name", placeholder: "X-API-Key", text: Binding(
                        get: { auth.apiKeyName },
                        set: { var copy = auth; copy.apiKeyName = $0; onChange(copy) }
                    ))
                    labeledField("Value", placeholder: "{{apiKey}}", text: Binding(
                        get: { auth.apiKeyValue },
                        set: { var copy = auth; copy.apiKeyValue = $0; onChange(copy) }
                    ))
                    HStack(spacing: 10) {
                        Text("Add to")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                            .frame(width: 90, alignment: .leading)
                        Picker("", selection: Binding(
                            get: { auth.apiKeyIn },
                            set: { var copy = auth; copy.apiKeyIn = $0; onChange(copy) }
                        )) {
                            ForEach(APIKeyLocation.allCases) { loc in
                                Text(loc.displayName).tag(loc)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                    }

                case .oauth2:
                    APIOAuth2ConfigEditorView(
                        config: auth.oauth2,
                        collectionID: collectionID
                    ) { updatedOAuth in
                        var copy = auth
                        copy.oauth2 = updatedOAuth
                        onChange(copy)
                    }
                }
            }
            .padding(14)
        }
    }

    private func labeledField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(CeptraTheme.textSecondary)
                .frame(width: 90, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
    }
}

// MARK: - Reusable Pre-Request & Post-Response Syntax-Highlighted Scripts Editor

struct APIScriptsPairEditorView: View {
    @Binding var preRequestScript: String
    @Binding var postResponseScript: String
    var scopeDescription: String? = nil
    var inheritedNotice: String? = nil
    var onExtractRules: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let scopeDescription {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.cyan)
                    Text(scopeDescription)
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
            }

            if let inheritedNotice {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.right.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.accentWarm)
                    Text(inheritedNotice)
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(CeptraTheme.accentWarm.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            HStack(spacing: 10) {
                // Pre-Request Script
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("PRE-REQUEST SCRIPT")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Text("JS")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.accentWarm)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(CeptraTheme.accentWarm.opacity(0.14), in: Capsule())
                        Spacer()
                        Menu {
                            Button("Set Environment Variable") {
                                appendSnippet(&preRequestScript, "pm.environment.set('timestamp', Date.now());")
                            }
                            Button("Add Dynamic Request Header") {
                                appendSnippet(&preRequestScript, "pm.request.headers.upsert({ key: 'X-Request-Time', value: String(Date.now()) });")
                            }
                            Button("HMAC-SHA256 Signature (CryptoJS)") {
                                appendSnippet(&preRequestScript, """
                                const secret = pm.environment.get('apiSecret') || 'secret';
                                const sig = CryptoJS.HmacSHA256(pm.request.body.raw || '', secret).toString(CryptoJS.enc.Hex);
                                pm.request.headers.upsert({ key: 'X-Signature', value: sig });
                                """)
                            }
                            Button("Fetch Token via pm.sendRequest") {
                                appendSnippet(&preRequestScript, """
                                pm.sendRequest({
                                  url: pm.variables.replaceIn('{{baseUrl}}/auth/token'),
                                  method: 'POST',
                                  header: { 'Content-Type': 'application/json' },
                                  body: { mode: 'raw', raw: JSON.stringify({ grant_type: 'client_credentials' }) }
                                }, (err, res) => {
                                  if (!err && res.code === 200) {
                                    pm.environment.set('authToken', res.json().access_token);
                                  }
                                });
                                """)
                            }
                        } label: {
                            Label("Snippets", systemImage: "text.badge.plus")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.mini)
                        .fixedSize()

                        Button {
                            preRequestScript = APICodeFormatter.beautify(preRequestScript, language: .javascript)
                        } label: {
                            Label("Beautify", systemImage: "wand.and.stars")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    APISyntaxCodeEditor(
                        text: $preRequestScript,
                        language: .javascript,
                        placeholder: "// Runs before each request via native JavaScriptCore\n// pm.environment.set('timestamp', Date.now());\n// pm.request.headers.upsert({ key: 'X-Trace', value: pm.variables.replaceIn('{{$guid}}') });",
                        fontSize: 11.5
                    )
                }

                // Post-Response / Test Script
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("POST-RESPONSE / TEST SCRIPT")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Text("JS")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.accentWarm)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(CeptraTheme.accentWarm.opacity(0.14), in: Capsule())
                        Spacer()
                        Menu {
                            Button("Status Code is 200") {
                                appendSnippet(&postResponseScript, """
                                pm.test('Status code is 200', () => {
                                  pm.response.to.have.status(200);
                                });
                                """)
                            }
                            Button("Assert JSON Field (pm.expect)") {
                                appendSnippet(&postResponseScript, """
                                pm.test('Response has valid JSON id', () => {
                                  const json = pm.response.json();
                                  pm.expect(json).to.have.property('id');
                                });
                                """)
                            }
                            Button("Save Field to Environment") {
                                appendSnippet(&postResponseScript, """
                                const data = pm.response.json();
                                if (data && data.id !== undefined) {
                                  pm.environment.set('lastId', data.id);
                                }
                                """)
                            }
                            Button("Response Time < 500ms") {
                                appendSnippet(&postResponseScript, """
                                pm.test('Response time is below 500ms', () => {
                                  pm.expect(pm.response.responseTime).to.be.below(500);
                                });
                                """)
                            }
                            Button("Log Response to Console") {
                                appendSnippet(&postResponseScript, "console.log('Status:', pm.response.code, 'Body:', pm.response.json());")
                            }
                        } label: {
                            Label("Snippets", systemImage: "text.badge.plus")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.mini)
                        .fixedSize()

                        if let onExtractRules, !postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("Extract Rules") {
                                onExtractRules()
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        Button {
                            postResponseScript = APICodeFormatter.beautify(postResponseScript, language: .javascript)
                        } label: {
                            Label("Beautify", systemImage: "wand.and.stars")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    APISyntaxCodeEditor(
                        text: $postResponseScript,
                        language: .javascript,
                        placeholder: "// Runs after response via native JavaScriptCore\n// pm.test('Status is 200', () => pm.response.to.have.status(200));\n// pm.environment.set('token', pm.response.json().token);",
                        fontSize: 11.5
                    )
                }
            }
        }
        .padding(12)
    }

    private func appendSnippet(_ target: inout String, _ snippet: String) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            target = snippet
        } else {
            target = target.hasSuffix("\n") ? (target + "\n" + snippet) : (target + "\n\n" + snippet)
        }
    }
}

// MARK: - Reusable Key-Value Editor with Bulk Edit (Query Params, Form URL-Encoded, Multipart)

struct APIKeyValueEditorView: View {
    let contextID: String
    let items: [APIKeyValueItem]
    let keyPlaceholder: String
    let valuePlaceholder: String
    let addLabel: String
    var delimiter: APIBulkEditDelimiter = .equals
    var allowFilePath: Bool = false
    var allowQueryString: Bool = false
    let onChange: ([APIKeyValueItem]) -> Void

    @State private var isBulkMode: Bool = false
    @State private var bulkText: String = ""
    @State private var bulkIsDirty: Bool = false

    private var parsedPreview: [APIKeyValueItem] {
        APIKeyValueBulkCodec.parseKeyValueItems(
            bulkText,
            existing: items,
            delimiter: delimiter,
            allowQueryString: allowQueryString
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Compact toolbar: batch actions + Key-Value / Bulk Edit toggle
            HStack(spacing: 6) {
                if isBulkMode {
                    let preview = parsedPreview
                    let enabledCount = preview.filter(\.isEnabled).count
                    let disabledCount = preview.count - enabledCount
                    Text("\(enabledCount) active\(disabledCount > 0 ? " · \(disabledCount) disabled" : "")")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(CeptraTheme.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())

                    Text(allowQueryString
                         ? "key=value per line · # or // to disable · paste ?a=1&b=2"
                         : (allowFilePath ? "key=value per line · # or // to disable · file attachments preserved by key" : "key=value per line · # or // to disable"))
                        .font(.system(size: 10))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if !items.isEmpty {
                    batchActionsMenu
                }

                Spacer(minLength: 6)

                if isBulkMode {
                    if bulkIsDirty {
                        Button("Reset") {
                            bulkText = APIKeyValueBulkCodec.serialize(items, delimiter: delimiter)
                            bulkIsDirty = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Button("Apply") {
                        commitBulkEdit()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.accent)
                    .controlSize(.mini)
                    .disabled(!bulkIsDirty)
                }

                Picker("", selection: Binding<Bool>(
                    get: { isBulkMode },
                    set: { enteringBulk in
                        if enteringBulk {
                            bulkText = APIKeyValueBulkCodec.serialize(items, delimiter: delimiter)
                            bulkIsDirty = false
                            isBulkMode = true
                        } else {
                            if bulkIsDirty { commitBulkEdit() }
                            isBulkMode = false
                        }
                    }
                )) {
                    Text("Key-Value").tag(false)
                    Text("Bulk Edit").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if isBulkMode {
                APISyntaxCodeEditor(
                    text: Binding(
                        get: { bulkText },
                        set: { bulkText = $0; bulkIsDirty = true }
                    ),
                    language: .keyvalue,
                    placeholder: allowQueryString
                        ? "page=1\nlimit=25\n# debug=true\n(or paste ?page=1&limit=25)"
                        : "field=value\nother={{variable}}\n# disabledField=old",
                    fontSize: 12
                )
                .padding([.horizontal, .bottom], 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 6) {
                                Toggle("", isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { var copy = items; copy[idx].isEnabled = $0; onChange(copy) }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()

                                TextField(keyPlaceholder, text: Binding(
                                    get: { item.key },
                                    set: { var copy = items; copy[idx].key = $0; onChange(copy) }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))

                                TextField(valuePlaceholder, text: Binding(
                                    get: { item.value },
                                    set: { var copy = items; copy[idx].value = $0; onChange(copy) }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))

                                if allowFilePath {
                                    Button {
                                        let panel = NSOpenPanel()
                                        panel.canChooseFiles = true
                                        panel.canChooseDirectories = false
                                        if panel.runModal() == .OK, let url = panel.url {
                                            var copy = items
                                            copy[idx].filePath = url.path
                                            copy[idx].value = url.lastPathComponent
                                            onChange(copy)
                                        }
                                    } label: {
                                        Image(systemName: item.filePath != nil ? "doc.fill" : "paperclip")
                                            .font(.system(size: 11))
                                            .foregroundStyle(item.filePath != nil ? CeptraTheme.accent : CeptraTheme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(item.filePath ?? "Attach File")
                                }

                                Button {
                                    var copy = items
                                    copy.remove(at: idx)
                                    onChange(copy)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            var copy = items
                            copy.append(APIKeyValueItem())
                            onChange(copy)
                        } label: {
                            Label(addLabel, systemImage: "plus")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(CeptraTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    .padding([.horizontal, .bottom], 12)
                    .padding(.top, 4)
                }
            }
        }
        .onChange(of: contextID) { _, _ in
            if isBulkMode {
                bulkText = APIKeyValueBulkCodec.serialize(items, delimiter: delimiter)
                bulkIsDirty = false
            }
        }
    }

    private var batchActionsMenu: some View {
        Menu {
            Button("Enable All") {
                onChange(items.map { var c = $0; c.isEnabled = true; return c })
            }
            Button("Disable All") {
                onChange(items.map { var c = $0; c.isEnabled = false; return c })
            }
            Button("Remove Disabled") {
                onChange(items.filter(\.isEnabled))
            }
            .disabled(items.allSatisfy(\.isEnabled))
            Divider()
            Button("Copy All as Text") {
                let txt = APIKeyValueBulkCodec.serialize(items, delimiter: delimiter)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(txt, forType: .string)
            }
        } label: {
            Label("Batch", systemImage: "checklist")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(CeptraTheme.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(CeptraTheme.hoverBG, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func commitBulkEdit() {
        let parsed = parsedPreview
        onChange(parsed)
        bulkText = APIKeyValueBulkCodec.serialize(parsed, delimiter: delimiter)
        bulkIsDirty = false
    }
}

// MARK: - Reusable Hierarchical Headers Editor (Collection, Folder, Subfolder, and Request)

struct APIHeadersEditorView: View {
    var contextID: String = ""
    let headers: [APIKeyValueItem]
    var inheritedHeaders: [APIInheritedHeader] = []
    var scopeHint: String? = nil
    var addLabel: String = "Add Header"
    let onChange: ([APIKeyValueItem]) -> Void

    @State private var showInherited: Bool = true
    @State private var isBulkMode: Bool = false
    @State private var bulkText: String = ""
    @State private var bulkIsDirty: Bool = false

    private var activeInheritedCount: Int {
        inheritedHeaders.filter { !$0.isOverridden }.count
    }

    private var parsedBulkPreview: [APIKeyValueItem] {
        APIKeyValueBulkCodec.parseKeyValueItems(
            bulkText,
            existing: headers,
            delimiter: .colon,
            caseInsensitiveMatch: true
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let scopeHint {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.right.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.cyan)
                        Text(scopeHint)
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.textSecondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
                }

                // Quick-add chips + Batch menu + Key-Value / Bulk Edit toggle
                HStack(spacing: 6) {
                    if isBulkMode {
                        let preview = parsedBulkPreview
                        let enabledCount = preview.filter(\.isEnabled).count
                        let disabledCount = preview.count - enabledCount
                        Text("\(enabledCount) active\(disabledCount > 0 ? " · \(disabledCount) disabled" : "")")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(CeptraTheme.cyan)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())

                        Text("Header: value per line · prefix // or # to disable")
                            .font(.system(size: 10))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .lineLimit(1)
                    } else {
                        Text("Quick Add:")
                            .font(.system(size: 10.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                        quickHeaderChip("Accept: JSON", key: "Accept", value: "application/json")
                        quickHeaderChip("Content-Type: JSON", key: "Content-Type", value: "application/json")
                        quickHeaderChip("X-Request-Id", key: "X-Request-Id", value: "{{$guid}}")

                        if !headers.isEmpty {
                            Menu {
                                Button("Enable All") {
                                    onChange(headers.map { var c = $0; c.isEnabled = true; return c })
                                }
                                Button("Disable All") {
                                    onChange(headers.map { var c = $0; c.isEnabled = false; return c })
                                }
                                Button("Remove Disabled") {
                                    onChange(headers.filter(\.isEnabled))
                                }
                                .disabled(headers.allSatisfy(\.isEnabled))
                                Divider()
                                Button("Copy Headers as Text") {
                                    let txt = APIKeyValueBulkCodec.serialize(headers, delimiter: .colon)
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(txt, forType: .string)
                                }
                            } label: {
                                Label("Batch", systemImage: "checklist")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(CeptraTheme.hoverBG, in: Capsule())
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                    }

                    Spacer(minLength: 6)

                    if isBulkMode {
                        if bulkIsDirty {
                            Button("Reset") {
                                bulkText = APIKeyValueBulkCodec.serialize(headers, delimiter: .colon)
                                bulkIsDirty = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        Button("Apply") {
                            commitBulkEdit()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                        .controlSize(.mini)
                        .disabled(!bulkIsDirty)
                    }

                    Picker("", selection: Binding<Bool>(
                        get: { isBulkMode },
                        set: { enteringBulk in
                            if enteringBulk {
                                bulkText = APIKeyValueBulkCodec.serialize(headers, delimiter: .colon)
                                bulkIsDirty = false
                                isBulkMode = true
                            } else {
                                if bulkIsDirty { commitBulkEdit() }
                                isBulkMode = false
                            }
                        }
                    )) {
                        Text("Key-Value").tag(false)
                        Text("Bulk Edit").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 156)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            if isBulkMode {
                APISyntaxCodeEditor(
                    text: Binding(
                        get: { bulkText },
                        set: { bulkText = $0; bulkIsDirty = true }
                    ),
                    language: .keyvalue,
                    placeholder: "Accept: application/json\nX-Api-Key: {{apiKey}}\n// X-Debug: 1",
                    fontSize: 12
                )
                .padding([.horizontal, .bottom], 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        // Own editable headers
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(headers.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 6) {
                                    Toggle("", isOn: Binding(
                                        get: { item.isEnabled },
                                        set: { var copy = headers; copy[idx].isEnabled = $0; onChange(copy) }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()

                                    TextField("Header", text: Binding(
                                        get: { item.key },
                                        set: { var copy = headers; copy[idx].key = $0; onChange(copy) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))

                                    TextField("Value or {{variable}}", text: Binding(
                                        get: { item.value },
                                        set: { var copy = headers; copy[idx].value = $0; onChange(copy) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))

                                    Button {
                                        var copy = headers
                                        copy.remove(at: idx)
                                        onChange(copy)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundStyle(CeptraTheme.textMuted)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Button {
                                var copy = headers
                                copy.append(APIKeyValueItem())
                                onChange(copy)
                            } label: {
                                Label(addLabel, systemImage: "plus")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(CeptraTheme.accent)
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }

                        // Collapsible Inherited Headers Section (`Root → Folder → Subfolder → Request`)
                        if !inheritedHeaders.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    showInherited.toggle()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: showInherited ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(CeptraTheme.textMuted)
                                            .frame(width: 10)
                                        Text("INHERITED HEADERS")
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.5)
                                            .foregroundStyle(CeptraTheme.textMuted)
                                        Text("\(activeInheritedCount) active\(inheritedHeaders.count > activeInheritedCount ? " · \(inheritedHeaders.count - activeInheritedCount) overridden" : "")")
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(CeptraTheme.cyan)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if showInherited {
                                    VStack(spacing: 4) {
                                        ForEach(inheritedHeaders) { inherited in
                                            HStack(spacing: 8) {
                                                Text(inherited.item.key)
                                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(inherited.isOverridden ? CeptraTheme.textMuted : CeptraTheme.textPrimary)
                                                    .strikethrough(inherited.isOverridden)
                                                    .frame(minWidth: 140, alignment: .leading)
                                                    .lineLimit(1)

                                                Text(inherited.item.value)
                                                    .font(.system(size: 11.5, design: .monospaced))
                                                    .foregroundStyle(inherited.isOverridden ? CeptraTheme.textMuted : CeptraTheme.textSecondary)
                                                    .strikethrough(inherited.isOverridden)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                                    .textSelection(.enabled)

                                                Spacer(minLength: 6)

                                                Text(inherited.sourceName)
                                                    .font(.system(size: 9.5, weight: .medium))
                                                    .foregroundStyle(CeptraTheme.textMuted)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1.5)
                                                    .background(CeptraTheme.hoverBG, in: Capsule())
                                                    .lineLimit(1)

                                                if let winner = inherited.overriddenBy {
                                                    Text("Overridden by \(winner)")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundStyle(CeptraTheme.accentWarm)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 1.5)
                                                        .background(CeptraTheme.accentWarm.opacity(0.14), in: Capsule())
                                                        .lineLimit(1)
                                                } else {
                                                    Button("Override") {
                                                        upsertHeader(key: inherited.item.key, value: inherited.item.value)
                                                    }
                                                    .font(.system(size: 10, weight: .medium))
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.mini)
                                                    .help("Copy into this level to override the inherited value")
                                                }
                                            }
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(
                                                CeptraTheme.panelBG.opacity(inherited.isOverridden ? 0.55 : 0.95),
                                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .strokeBorder(CeptraTheme.border.opacity(inherited.isOverridden ? 0.55 : 1), lineWidth: 1)
                                            )
                                        }
                                    }
                                }
                            }
                            .padding(.top, 6)
                        }
                    }
                    .padding([.horizontal, .bottom], 12)
                    .padding(.top, 4)
                }
            }
        }
        .onChange(of: contextID) { _, _ in
            if isBulkMode {
                bulkText = APIKeyValueBulkCodec.serialize(headers, delimiter: .colon)
                bulkIsDirty = false
            }
        }
    }

    private func commitBulkEdit() {
        let parsed = parsedBulkPreview
        onChange(parsed)
        bulkText = APIKeyValueBulkCodec.serialize(parsed, delimiter: .colon)
        bulkIsDirty = false
    }

    private func quickHeaderChip(_ title: String, key: String, value: String) -> some View {
        Button(title) {
            upsertHeader(key: key, value: value)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(CeptraTheme.textSecondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(CeptraTheme.hoverBG, in: Capsule())
        .buttonStyle(.plain)
    }

    private func upsertHeader(key: String, value: String) {
        var copy = headers
        if let idx = copy.firstIndex(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
            copy[idx].value = value
            copy[idx].isEnabled = true
        } else {
            copy.append(APIKeyValueItem(key: key, value: value))
        }
        onChange(copy)
    }
}

// MARK: - Root Collection Editor (Overview, Pinned Env, Auth, Headers, Variables, Scripts)

struct APICollectionEditorView: View {
    @EnvironmentObject var appState: AppState
    let collection: APICollection
    let onRunCollection: () -> Void
    let onAddRequest: () -> Void
    let onAddFolder: () -> Void
    let onOpenEnvironmentManager: () -> Void
    var onOpenRequestResult: ((APIExecutionResult) -> Void)? = nil

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case auth = "Auth"
        case headers = "Headers"
        case variables = "Variables"
        case scripts = "Scripts"
        case runs = "Runs"
        case loadTest = "Load Test"
        var id: String { rawValue }
    }

    @State private var activeTab: Tab = .overview
    @State private var revealedSecretIDs: Set<UUID> = []
    @State private var isVariablesBulkMode: Bool = false
    @State private var variablesBulkText: String = ""
    @State private var variablesBulkDirty: Bool = false

    private var effectiveEnv: (environment: APIEnvironment?, isPinned: Bool) {
        appState.effectiveAPIEnvironment(for: collection)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Collection Header Bar
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(CeptraTheme.cyan)
                        .frame(width: 26, height: 26)
                        .background(CeptraTheme.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                    TextField(
                        "Collection Name",
                        text: Binding(
                            get: { collection.name },
                            set: { var c = collection; c.name = $0; c.updatedAt = Date(); appState.updateAPICollection(c) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)

                    Spacer(minLength: 8)

                    if let pinnedEnv = effectiveEnv.environment, effectiveEnv.isPinned {
                        HStack(spacing: 4) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5))
                            Text(pinnedEnv.name)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(CeptraTheme.accentWarm)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(CeptraTheme.accentWarm.opacity(0.14), in: Capsule())
                    }

                    Text(collection.sourceFormat.displayName)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(CeptraTheme.hoverBG, in: Capsule())
                }

                // Quick Actions Row
                HStack(spacing: 6) {
                    Button {
                        onAddRequest()
                    } label: {
                        Label("New Request", systemImage: "plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onAddFolder()
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Menu {
                        ForEach(APIExportCollectionFormat.allCases) { fmt in
                            Button(fmt.rawValue) {
                                appState.exportAPICollection(collection, format: fmt)
                            }
                        }
                        Divider()
                        Button("Generate \(appState.activeFramework.displayName) Test Suite…") {
                            appState.generateAutomatedTestSuiteFile(from: collection)
                        }
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .fixedSize()

                    Spacer()

                    Button {
                        onRunCollection()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5))
                            Text("Run Collection (\(collection.totalRequestCount))")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(CeptraTheme.success, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(collection.totalRequestCount == 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG.opacity(0.65))
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Tab Strip
            HStack(spacing: 2) {
                ForEach(Tab.allCases) { tab in
                    let selected = activeTab == tab
                    let badge = tabBadge(tab)
                    Button {
                        activeTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            if let badge {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(selected ? CeptraTheme.accent : CeptraTheme.textMuted)
                            }
                        }
                        .foregroundStyle(selected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selected ? CeptraTheme.hoverBG : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Tab Body
            switch activeTab {
            case .overview:
                overviewTab
            case .auth:
                APIAuthConfigEditorView(
                    auth: collection.auth,
                    allowInherit: false,
                    collectionID: collection.id,
                    scopeHint: "Default authentication for \"\(collection.name)\". Every folder and request set to Inherit from Parent automatically uses this auth."
                ) { updatedAuth in
                    var copy = collection
                    copy.auth = updatedAuth
                    copy.updatedAt = Date()
                    appState.updateAPICollection(copy)
                }
            case .headers:
                APIHeadersEditorView(
                    contextID: collection.id.uuidString,
                    headers: collection.headers,
                    scopeHint: "Default headers inherited by every folder, subfolder, and request in \"\(collection.name)\". Precedence: Root → Folder → Subfolder → Request (innermost wins, case-insensitive).",
                    addLabel: "Add Collection Header"
                ) { updatedHeaders in
                    var copy = collection
                    copy.headers = updatedHeaders
                    copy.updatedAt = Date()
                    appState.updateAPICollection(copy)
                }
            case .variables:
                variablesTab
            case .scripts:
                APIScriptsPairEditorView(
                    preRequestScript: Binding(
                        get: { collection.preRequestScript },
                        set: { var copy = collection; copy.preRequestScript = $0; copy.updatedAt = Date(); appState.updateAPICollection(copy) }
                    ),
                    postResponseScript: Binding(
                        get: { collection.postResponseScript },
                        set: { var copy = collection; copy.postResponseScript = $0; copy.updatedAt = Date(); appState.updateAPICollection(copy) }
                    ),
                    scopeDescription: "Collection scripts execute in Ceptra's native JavaScriptCore pm.* sandbox before/after every request in \"\(collection.name)\" (pm.environment, pm.collectionVariables, pm.request, pm.response, pm.test, pm.expect, pm.sendRequest, CryptoJS, console.log) and round-trip on Postman v2.1 export."
                )
            case .runs:
                APICollectionRunHistoryWorkspace(
                    scopedCollectionID: collection.id,
                    onOpenRequestResult: { result in
                        if let onOpenRequestResult {
                            onOpenRequestResult(result)
                        } else {
                            appState.apiResultsByRequestID[result.requestID] = result
                            appState.openAPITab(for: .request(collectionID: collection.id, requestID: result.requestID))
                            appState.apiLastResult = result
                        }
                    }
                )
                .environmentObject(appState)
            case .loadTest:
                APILoadTestWorkspace(
                    scopedCollectionID: collection.id,
                    initialTarget: .collection(collectionID: collection.id)
                )
                .environmentObject(appState)
            }
        }
        .background(CeptraTheme.canvasBG)
    }

    private func tabBadge(_ tab: Tab) -> String? {
        switch tab {
        case .overview: return nil
        case .auth: return (collection.auth.kind == .none || collection.auth.kind == .inherit) ? nil : "•"
        case .headers:
            let n = collection.enabledHeaderCount
            return n > 0 ? "\(n)" : nil
        case .variables:
            let n = collection.variables.filter(\.isEnabled).count
            return n > 0 ? "\(n)" : nil
        case .scripts:
            return collection.hasScripts ? "•" : nil
        case .runs:
            let n = appState.collectionRunHistory(forCollectionID: collection.id).count
            return n > 0 ? "\(n)" : nil
        case .loadTest:
            let n = appState.loadTestHistory(forCollectionID: collection.id).count
            return n > 0 ? "\(n)" : nil
        }
    }

    private var overviewTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Stats row
                HStack(spacing: 10) {
                    metricCard(title: "Requests", value: "\(collection.totalRequestCount)", icon: "paperplane", tint: CeptraTheme.accent)
                    metricCard(title: "Folders", value: "\(collection.allFolderIDs().count)", icon: "folder", tint: CeptraTheme.accentWarm)
                    metricCard(title: "Headers", value: "\(collection.enabledHeaderCount)", icon: "list.bullet.rectangle", tint: CeptraTheme.violet)
                    metricCard(title: "Variables", value: "\(collection.variables.filter(\.isEnabled).count)", icon: "curlybraces", tint: CeptraTheme.cyan)
                    metricCard(
                        title: "Default Auth",
                        value: collection.auth.kind == .inherit ? "No Auth" : collection.auth.kind.displayName,
                        icon: "lock.shield",
                        tint: (collection.auth.kind == .none || collection.auth.kind == .inherit) ? CeptraTheme.textMuted : CeptraTheme.success
                    )
                }

                // Pinned Environment Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CeptraTheme.accentWarm)
                        Text("Pinned Environment")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        Spacer()
                        if collection.pinnedEnvironmentID != nil {
                            Button("Unpin") {
                                appState.pinEnvironment(nil, forCollection: collection.id)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button("Manage Envs…") {
                            onOpenEnvironmentManager()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CeptraTheme.accent)
                        .buttonStyle(.plain)
                    }

                    Text("Pin an environment to automatically activate it whenever you view, send, export, or run requests inside \"\(collection.name)\".")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)

                    HStack(spacing: 8) {
                        Picker(
                            "",
                            selection: Binding<UUID?>(
                                get: { collection.pinnedEnvironmentID },
                                set: { appState.pinEnvironment($0, forCollection: collection.id) }
                            )
                        ) {
                            Text("Use Global Active Environment (Unpinned)").tag(UUID?.none)
                            if !appState.apiEnvironments.isEmpty {
                                Divider()
                                ForEach(appState.apiEnvironments) { env in
                                    Text("\(env.name) (\(env.variables.count) vars)").tag(UUID?.some(env.id))
                                }
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 320)

                        if let eff = effectiveEnv.environment {
                            Text(effectiveEnv.isPinned ? "Active via Pin" : "Using Global: \(eff.name)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(effectiveEnv.isPinned ? CeptraTheme.accentWarm : CeptraTheme.success)
                        }
                        Spacer()
                    }
                }
                .padding(12)
                .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))

                // Collection Description
                VStack(alignment: .leading, spacing: 6) {
                    Text("DESCRIPTION")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textMuted)
                    APISyntaxCodeEditor(
                        text: Binding(
                            get: { collection.description },
                            set: { var c = collection; c.description = $0; c.updatedAt = Date(); appState.updateAPICollection(c) }
                        ),
                        language: .plaintext,
                        placeholder: "Document base URLs, auth requirements, or test notes for this collection…",
                        fontSize: 12,
                        highlightTemplates: true
                    )
                    .frame(height: 150)
                }
            }
            .padding(14)
        }
    }

    private var variablesTab: some View {
        let envVarKeys: Set<String> = Set(
            effectiveEnv.environment?.variables.filter(\.isEnabled).map(\.key) ?? []
        )
        let parsedPreview = isVariablesBulkMode
            ? APIKeyValueBulkCodec.parseKeyValueItems(variablesBulkText, existing: collection.variables, delimiter: .equals)
            : []

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                if isVariablesBulkMode {
                    let enabled = parsedPreview.filter(\.isEnabled).count
                    let disabled = parsedPreview.count - enabled
                    Text("\(enabled) active\(disabled > 0 ? " · \(disabled) disabled" : "")")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(CeptraTheme.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())

                    Text(collection.variables.contains(where: \.isSecret)
                         ? "KEY=value per line · # or // to disable · secret flags preserved (values visible here)"
                         : "KEY=value per line · # or // to disable")
                        .font(.system(size: 10))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .lineLimit(1)
                } else {
                    Text("Available to all requests in \"\(collection.name)\". Pinned/active Env variables take precedence.")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .lineLimit(1)

                    if !collection.variables.isEmpty {
                        Menu {
                            Button("Enable All") {
                                var c = collection
                                c.variables = c.variables.map { var v = $0; v.isEnabled = true; return v }
                                c.updatedAt = Date()
                                appState.updateAPICollection(c)
                            }
                            Button("Disable All") {
                                var c = collection
                                c.variables = c.variables.map { var v = $0; v.isEnabled = false; return v }
                                c.updatedAt = Date()
                                appState.updateAPICollection(c)
                            }
                            Button("Remove Disabled") {
                                var c = collection
                                c.variables.removeAll { !$0.isEnabled }
                                c.updatedAt = Date()
                                appState.updateAPICollection(c)
                            }
                            .disabled(collection.variables.allSatisfy(\.isEnabled))
                            Divider()
                            Button("Copy Variables as Text") {
                                let txt = APIKeyValueBulkCodec.serialize(collection.variables, delimiter: .equals)
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(txt, forType: .string)
                            }
                        } label: {
                            Label("Batch", systemImage: "checklist")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(CeptraTheme.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(CeptraTheme.hoverBG, in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }

                Spacer(minLength: 6)

                if isVariablesBulkMode {
                    if variablesBulkDirty {
                        Button("Reset") {
                            variablesBulkText = APIKeyValueBulkCodec.serialize(collection.variables, delimiter: .equals)
                            variablesBulkDirty = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Button("Apply") {
                        commitVariablesBulkEdit()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.accent)
                    .controlSize(.mini)
                    .disabled(!variablesBulkDirty)
                }

                Picker("", selection: Binding<Bool>(
                    get: { isVariablesBulkMode },
                    set: { enteringBulk in
                        if enteringBulk {
                            variablesBulkText = APIKeyValueBulkCodec.serialize(collection.variables, delimiter: .equals)
                            variablesBulkDirty = false
                            isVariablesBulkMode = true
                        } else {
                            if variablesBulkDirty { commitVariablesBulkEdit() }
                            isVariablesBulkMode = false
                        }
                    }
                )) {
                    Text("Key-Value").tag(false)
                    Text("Bulk Edit").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)

            if isVariablesBulkMode {
                APISyntaxCodeEditor(
                    text: Binding(
                        get: { variablesBulkText },
                        set: { variablesBulkText = $0; variablesBulkDirty = true }
                    ),
                    language: .keyvalue,
                    placeholder: "baseUrl=https://api.example.com\ntenant=acme\n# oldVar=disabled",
                    fontSize: 12
                )
                .padding([.horizontal, .bottom], 14)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(collection.variables.enumerated()), id: \.element.id) { idx, item in
                            let isMasked = item.isSecret && !revealedSecretIDs.contains(item.id)
                            let isShadowed = !item.key.isEmpty && envVarKeys.contains(item.key)

                    HStack(spacing: 6) {
                        Toggle("", isOn: Binding(
                            get: { item.isEnabled },
                            set: { var c = collection; c.variables[idx].isEnabled = $0; c.updatedAt = Date(); appState.updateAPICollection(c) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        TextField("variableName", text: Binding(
                            get: { item.key },
                            set: { var c = collection; c.variables[idx].key = $0; c.updatedAt = Date(); appState.updateAPICollection(c) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(maxWidth: 210)

                        Group {
                            if isMasked {
                                SecureField("value", text: Binding(
                                    get: { item.value },
                                    set: { var c = collection; c.variables[idx].value = $0; c.updatedAt = Date(); appState.updateAPICollection(c) }
                                ))
                            } else {
                                TextField("value", text: Binding(
                                    get: { item.value },
                                    set: { var c = collection; c.variables[idx].value = $0; c.updatedAt = Date(); appState.updateAPICollection(c) }
                                ))
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                        if isShadowed {
                            Text("Env Override")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(CeptraTheme.accentWarm)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CeptraTheme.accentWarm.opacity(0.14), in: Capsule())
                                .help("Overridden by \(effectiveEnv.environment?.name ?? "Active Environment")")
                        }

                        Button {
                            var c = collection
                            c.variables[idx].isSecret.toggle()
                            c.updatedAt = Date()
                            appState.updateAPICollection(c)
                        } label: {
                            Image(systemName: item.isSecret ? "lock.fill" : "lock.open")
                                .font(.system(size: 11))
                                .foregroundStyle(item.isSecret ? CeptraTheme.accentWarm : CeptraTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help(item.isSecret ? "Secret variable (redacted on export)" : "Mark as secret")

                        if item.isSecret {
                            Button {
                                if revealedSecretIDs.contains(item.id) { revealedSecretIDs.remove(item.id) }
                                else { revealedSecretIDs.insert(item.id) }
                            } label: {
                                Image(systemName: isMasked ? "eye" : "eye.slash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            var c = collection
                            c.variables.remove(at: idx)
                            c.updatedAt = Date()
                            appState.updateAPICollection(c)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    var c = collection
                    c.variables.append(APIKeyValueItem())
                    c.updatedAt = Date()
                    appState.updateAPICollection(c)
                } label: {
                    Label("Add Collection Variable", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CeptraTheme.accent)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                    }
                    .padding([.horizontal, .bottom], 14)
                    .padding(.top, 4)
                }
            }
        }
        .onChange(of: collection.id) { _, _ in
            if isVariablesBulkMode {
                variablesBulkText = APIKeyValueBulkCodec.serialize(collection.variables, delimiter: .equals)
                variablesBulkDirty = false
            }
        }
        .onChange(of: collection.variables) { _, newVars in
            if isVariablesBulkMode && !variablesBulkDirty {
                variablesBulkText = APIKeyValueBulkCodec.serialize(newVars, delimiter: .equals)
            }
        }
        .onDisappear {
            if isVariablesBulkMode && variablesBulkDirty {
                commitVariablesBulkEdit()
            }
        }
    }

    private func commitVariablesBulkEdit() {
        var c = appState.apiCollections.first(where: { $0.id == collection.id }) ?? collection
        let parsed = APIKeyValueBulkCodec.parseKeyValueItems(variablesBulkText, existing: c.variables, delimiter: .equals)
        c.variables = parsed
        c.updatedAt = Date()
        appState.updateAPICollection(c)
        variablesBulkText = APIKeyValueBulkCodec.serialize(parsed, delimiter: .equals)
        variablesBulkDirty = false
    }

    private func metricCard(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(CeptraTheme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
    }
}

// MARK: - Folder / Subfolder Editor (Overview, Inherited/Override Auth, Scripts)

struct APIFolderEditorView: View {
    @EnvironmentObject var appState: AppState
    let collection: APICollection
    let folder: APIFolder
    let breadcrumb: [String]
    let inheritedAuth: APIAuthConfig
    let inheritedAuthSource: String
    let inheritedHeaders: [APIInheritedHeader]
    let onSelectCollection: () -> Void
    let onRunFolder: () -> Void
    var onLoadTestFolder: (() -> Void)? = nil
    let onAddRequest: () -> Void
    let onAddSubfolder: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case overview = "Overview"
        case auth = "Auth"
        case headers = "Headers"
        case scripts = "Scripts"
        var id: String { rawValue }
    }

    @State private var activeTab: Tab = .overview

    var body: some View {
        VStack(spacing: 0) {
            // Folder Header Bar
            VStack(alignment: .leading, spacing: 8) {
                // Breadcrumb
                HStack(spacing: 5) {
                    Button {
                        onSelectCollection()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "shippingbox")
                                .font(.system(size: 10))
                            Text(collection.name)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(CeptraTheme.cyan)
                    }
                    .buttonStyle(.plain)

                    ForEach(Array(breadcrumb.dropFirst().enumerated()), id: \.offset) { _, segment in
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Text(segment)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(CeptraTheme.accentWarm)
                        .frame(width: 26, height: 26)
                        .background(CeptraTheme.accentWarm.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                    TextField(
                        "Folder Name",
                        text: Binding(
                            get: { folder.name },
                            set: { var copy = folder; copy.name = $0; appState.updateAPIFolder(copy, inCollection: collection.id) }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)

                    Spacer(minLength: 8)

                    Button {
                        onAddRequest()
                    } label: {
                        Label("New Request", systemImage: "plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onAddSubfolder()
                    } label: {
                        Label("New Subfolder", systemImage: "folder.badge.plus")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if let onLoadTestFolder {
                        Button {
                            onLoadTestFolder()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "gauge.with.dots.needle.67percent")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("Load Test")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(CeptraTheme.cyan)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(CeptraTheme.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(CeptraTheme.cyan.opacity(0.35), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(folder.totalRequestCount == 0)
                        .help("Run a performance load test on this folder")
                    }

                    Button {
                        onRunFolder()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5))
                            Text("Run Folder (\(folder.totalRequestCount))")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(CeptraTheme.success, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(folder.totalRequestCount == 0)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG.opacity(0.65))
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Tab Strip
            HStack(spacing: 2) {
                ForEach(Tab.allCases) { tab in
                    let selected = activeTab == tab
                    let badge = tabBadge(tab)
                    Button {
                        activeTab = tab
                    } label: {
                        HStack(spacing: 4) {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            if let badge {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(selected ? CeptraTheme.accent : CeptraTheme.textMuted)
                            }
                        }
                        .foregroundStyle(selected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selected ? CeptraTheme.hoverBG : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            switch activeTab {
            case .overview:
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 10) {
                            folderMetric("Direct Requests", "\(folder.requests.count)", "paperplane", CeptraTheme.accent)
                            folderMetric("Subfolders", "\(folder.folders.count)", "folder", CeptraTheme.accentWarm)
                            folderMetric("Total Requests", "\(folder.totalRequestCount)", "list.bullet", CeptraTheme.cyan)
                            folderMetric(
                                "Effective Auth",
                                folder.auth.kind == .inherit ? "Inherit (\(inheritedAuth.kind.displayName))" : folder.auth.kind.displayName,
                                "lock.shield",
                                CeptraTheme.success
                            )
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("DESCRIPTION")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(CeptraTheme.textMuted)
                            APISyntaxCodeEditor(
                                text: Binding(
                                    get: { folder.description },
                                    set: { var copy = folder; copy.description = $0; appState.updateAPIFolder(copy, inCollection: collection.id) }
                                ),
                                language: .plaintext,
                                placeholder: "Describe the endpoints, shared auth, or workflow grouped inside this folder…",
                                fontSize: 12,
                                highlightTemplates: true
                            )
                            .frame(height: 150)
                        }
                    }
                    .padding(14)
                }

            case .auth:
                APIAuthConfigEditorView(
                    auth: folder.auth,
                    allowInherit: true,
                    collectionID: collection.id,
                    inheritedAuth: inheritedAuth,
                    inheritedSourceName: inheritedAuthSource,
                    scopeHint: "Configure auth for \"\(folder.name)\". Child subfolders and requests set to Inherit will use this setting."
                ) { updatedAuth in
                    var copy = folder
                    copy.auth = updatedAuth
                    appState.updateAPIFolder(copy, inCollection: collection.id)
                }

            case .headers:
                APIHeadersEditorView(
                    contextID: folder.id.uuidString,
                    headers: folder.headers,
                    inheritedHeaders: inheritedHeaders,
                    scopeHint: "Headers defined here apply to all subfolders and requests inside \"\(folder.name)\", overriding matching headers from parent folders or the root collection.",
                    addLabel: "Add Folder Header"
                ) { updatedHeaders in
                    var copy = folder
                    copy.headers = updatedHeaders
                    appState.updateAPIFolder(copy, inCollection: collection.id)
                }

            case .scripts:
                APIScriptsPairEditorView(
                    preRequestScript: Binding(
                        get: { folder.preRequestScript },
                        set: { var copy = folder; copy.preRequestScript = $0; appState.updateAPIFolder(copy, inCollection: collection.id) }
                    ),
                    postResponseScript: Binding(
                        get: { folder.postResponseScript },
                        set: { var copy = folder; copy.postResponseScript = $0; appState.updateAPIFolder(copy, inCollection: collection.id) }
                    ),
                    scopeDescription: "Folder scripts run for all requests and nested subfolders inside \"\(folder.name)\" (after collection scripts) and preserve on Postman v2.1 export.",
                    inheritedNotice: collection.hasScripts ? "Collection \"\(collection.name)\" also defines root scripts that cascade to this folder." : nil
                )
            }
        }
        .background(CeptraTheme.canvasBG)
    }

    private func tabBadge(_ tab: Tab) -> String? {
        switch tab {
        case .overview: return nil
        case .auth: return (folder.auth.kind == .inherit || folder.auth.kind == .none) ? nil : "•"
        case .headers:
            let total = folder.enabledHeaderCount + inheritedHeaders.filter { !$0.isOverridden }.count
            return total > 0 ? "\(total)" : nil
        case .scripts: return folder.hasScripts ? "•" : nil
        }
    }

    private func folderMetric(_ title: String, _ value: String, _ icon: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(CeptraTheme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
    }
}
