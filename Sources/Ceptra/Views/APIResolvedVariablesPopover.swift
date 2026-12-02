import CeptraCore
import SwiftUI

/// Interactive popover for inspecting, previewing, inline-editing, creating, and overriding
/// resolved `{{variables}}` across Pinned Environment, Active Environment, Collection, and Dynamic scopes.
struct APIResolvedVariablesPopover: View {
    @EnvironmentObject var appState: AppState

    let collection: APICollection?
    let request: APIRequestItem?
    let effectiveAuth: APIAuthConfig?
    var initialSearch: String = ""
    let onOpenEnvironmentManager: () -> Void

    enum ScopeFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case used = "Used"
        case unresolved = "Unresolved"
        case env = "Env"
        case collection = "Collection"
        var id: String { rawValue }
    }

    @State private var searchText: String = ""
    @State private var scopeFilter: ScopeFilter = .all
    @State private var revealedKeys: Set<String> = []
    @State private var unresolvedDrafts: [String: String] = [:]
    @State private var newVarKey: String = ""
    @State private var newVarValue: String = ""
    @State private var newVarTargetIsEnv: Bool = true

    private var effectiveEnvContext: (environment: APIEnvironment?, isPinned: Bool) {
        appState.effectiveAPIEnvironment(for: collection)
    }

    private var allInspected: [APIResolvedVariable] {
        let eff = effectiveEnvContext
        return APIVariableResolver.inspectVariables(
            collection: collection,
            environment: eff.environment,
            isPinnedEnvironment: eff.isPinned,
            request: request,
            effectiveAuth: effectiveAuth
        )
    }

    private var filteredVariables: [APIResolvedVariable] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allInspected.filter { item in
            switch scopeFilter {
            case .all: break
            case .used:
                if !item.isReferencedInRequest { return false }
            case .unresolved:
                if item.source != .unresolved { return false }
            case .env:
                if case .environment = item.source { } else { return false }
            case .collection:
                if case .collection = item.source { } else { return false }
            }
            if !q.isEmpty {
                let matchesKey = item.key.lowercased().contains(q)
                let matchesVal = !item.isSecret && item.resolvedValue.lowercased().contains(q)
                let matchesSrc = item.source.displayBadge.lowercased().contains(q)
                return matchesKey || matchesVal || matchesSrc
            }
            return true
        }
    }

    private var unresolvedCount: Int {
        allInspected.filter { $0.source == .unresolved }.count
    }

    private var usedCount: Int {
        allInspected.filter(\.isReferencedInRequest).count
    }

    var body: some View {
        let eff = effectiveEnvContext
        let merged = APIVariableResolver.mergedVariables(collection: collection, environment: eff.environment)

        VStack(spacing: 0) {
            // Header + Scope Summary
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "curlybraces")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CeptraTheme.cyan)
                    Text("Resolved Variables")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)

                    if unresolvedCount > 0 {
                        Text("\(unresolvedCount) unresolved")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CeptraTheme.warning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(CeptraTheme.warning.opacity(0.14), in: Capsule())
                    }

                    Spacer()

                    Button("Manage Envs…") {
                        onOpenEnvironmentManager()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CeptraTheme.accent)
                    .buttonStyle(.plain)
                }

                // Active Scope Chain Pill Row
                HStack(spacing: 6) {
                    if let env = eff.environment {
                        HStack(spacing: 4) {
                            Image(systemName: eff.isPinned ? "pin.fill" : "globe")
                                .font(.system(size: 9.5))
                                .foregroundStyle(eff.isPinned ? CeptraTheme.accentWarm : CeptraTheme.success)
                            Text(eff.isPinned ? "Pinned: \(env.name)" : "Env: \(env.name)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(CeptraTheme.textPrimary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background((eff.isPinned ? CeptraTheme.accentWarm : CeptraTheme.success).opacity(0.12), in: Capsule())
                    } else {
                        Text("No Active Env")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(CeptraTheme.hoverBG, in: Capsule())
                    }

                    if let col = collection {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                        HStack(spacing: 4) {
                            Image(systemName: "shippingbox")
                                .font(.system(size: 9.5))
                                .foregroundStyle(CeptraTheme.cyan)
                            Text(col.name)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(CeptraTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(CeptraTheme.hoverBG, in: Capsule())
                    }
                    Spacer()
                }

                // Resolved URL live preview when viewing a request
                if let req = request, !req.url.trimmingCharacters(in: .whitespaces).isEmpty {
                    let resolvedURL = APIVariableResolver.resolve(
                        APIFormatCodec.composeRawURL(baseURL: req.url, queryParams: req.queryParams),
                        variables: merged
                    )
                    HStack(spacing: 6) {
                        Text("URL")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Text(resolvedURL)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button {
                            appState.copyTextToPasteboard(resolvedURL, label: "resolved URL")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help("Copy Resolved URL")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }

                // Filter bar
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                        TextField("Filter variables…", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))

                    HStack(spacing: 2) {
                        ForEach(ScopeFilter.allCases) { f in
                            if f == .used && request == nil { EmptyView() }
                            else if f == .unresolved && unresolvedCount == 0 { EmptyView() }
                            else {
                                let active = scopeFilter == f
                                Button {
                                    scopeFilter = f
                                } label: {
                                    Text(filterLabel(f))
                                        .font(.system(size: 10, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? CeptraTheme.textPrimary : CeptraTheme.textMuted)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3.5)
                                        .background(active ? CeptraTheme.activeBG : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Variable Rows
            if filteredVariables.isEmpty {
                VStack(spacing: 6) {
                    Text(allInspected.isEmpty ? "No variables defined in scope yet." : "No variables match your filter.")
                        .font(.system(size: 12))
                        .foregroundStyle(CeptraTheme.textMuted)
                    if allInspected.isEmpty {
                        Text("Add a variable below or reference {{varName}} in any request URL, header, auth, or body.")
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredVariables) { item in
                            variableRow(item, effectiveEnv: eff.environment)
                        }
                    }
                    .padding(10)
                }
            }

            // Footer Quick-Add Variable Bar
            if eff.environment != nil || collection != nil {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        TextField("newVar", text: $newVarKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 116)
                        TextField("value", text: $newVarValue)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: .monospaced))
                            .onSubmit { commitQuickAdd(effectiveEnv: eff.environment) }

                        if eff.environment != nil && collection != nil {
                            Picker("", selection: $newVarTargetIsEnv) {
                                Text("Env").tag(true)
                                Text("Col").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 82)
                        }

                        Button("Add") {
                            commitQuickAdd(effectiveEnv: eff.environment)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                        .controlSize(.small)
                        .disabled(newVarKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(CeptraTheme.sidebarBG)
                .overlay(alignment: .top) {
                    Rectangle().fill(CeptraTheme.border).frame(height: 1)
                }
            }
        }
        .frame(width: 520, height: 470)
        .background(CeptraTheme.canvasBG)
        .onAppear {
            if !initialSearch.isEmpty {
                searchText = initialSearch
            }
            newVarTargetIsEnv = effectiveEnvContext.environment != nil
        }
        .onChange(of: initialSearch) { _, newValue in
            searchText = newValue
        }
    }

    private func filterLabel(_ f: ScopeFilter) -> String {
        switch f {
        case .all: return "All (\(allInspected.count))"
        case .used: return "Used (\(usedCount))"
        case .unresolved: return "Missing (\(unresolvedCount))"
        case .env: return "Env"
        case .collection: return "Col"
        }
    }

    private func commitQuickAdd(effectiveEnv: APIEnvironment?) {
        let k = newVarKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        if newVarTargetIsEnv, let env = effectiveEnv {
            appState.upsertAPIVariable(key: k, value: newVarValue, isSecret: false, target: .environment(env.id))
        } else if let col = collection {
            appState.upsertAPIVariable(key: k, value: newVarValue, isSecret: false, target: .collection(col.id))
        } else if let env = effectiveEnv {
            appState.upsertAPIVariable(key: k, value: newVarValue, isSecret: false, target: .environment(env.id))
        }
        newVarKey = ""
        newVarValue = ""
    }

    @ViewBuilder
    private func variableRow(_ item: APIResolvedVariable, effectiveEnv: APIEnvironment?) -> some View {
        let isMasked = item.isSecret && !revealedKeys.contains(item.key)

        VStack(alignment: .leading, spacing: 5) {
            // Top line: {{key}} + source badge + used/shadowed indicators + quick actions
            HStack(spacing: 6) {
                Text("{{\(item.key)}}")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(item.source == .unresolved ? CeptraTheme.warning : CeptraTheme.cyan)
                    .textSelection(.enabled)

                sourceBadge(item.source)

                if item.isReferencedInRequest {
                    Text("Used")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(CeptraTheme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(CeptraTheme.accent.opacity(0.12), in: Capsule())
                }

                if !item.shadowedSources.isEmpty {
                    Text("Overrides Collection")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(CeptraTheme.textMuted)
                }

                Spacer(minLength: 4)

                // Secret toggle for editable vars
                if let target = editTarget(for: item.source) {
                    Button {
                        appState.toggleAPIVariableSecret(key: item.key, target: target)
                    } label: {
                        Image(systemName: item.isSecret ? "lock.fill" : "lock.open")
                            .font(.system(size: 10.5))
                            .foregroundStyle(item.isSecret ? CeptraTheme.accentWarm : CeptraTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help(item.isSecret ? "Secret variable (click to unmark)" : "Mark as secret")
                }

                if item.isSecret {
                    Button {
                        if revealedKeys.contains(item.key) { revealedKeys.remove(item.key) }
                        else { revealedKeys.insert(item.key) }
                    } label: {
                        Image(systemName: isMasked ? "eye" : "eye.slash")
                            .font(.system(size: 10.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help(isMasked ? "Reveal value" : "Hide value")
                }

                if item.source != .unresolved {
                    Button {
                        appState.copyTextToPasteboard(item.resolvedValue, label: "{{\(item.key)}}")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Copy resolved value")
                }

                // Offer quick "Override in Env" on Collection variables when an Environment is active
                if case .collection = item.source, let env = effectiveEnv {
                    Button("Override in Env") {
                        appState.upsertAPIVariable(key: item.key, value: item.value, isSecret: item.isSecret, target: .environment(env.id))
                    }
                    .font(.system(size: 10, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            // Bottom line: inline value editor or unresolved creation controls
            switch item.source {
            case .environment(let envID, _, _):
                inlineValueField(
                    value: item.value,
                    isMasked: isMasked,
                    placeholder: "Environment current value"
                ) { updated in
                    appState.upsertAPIVariable(key: item.key, value: updated, isSecret: nil, target: .environment(envID))
                }
                if item.value != item.resolvedValue && !isMasked {
                    resolvedNestedHint(item.resolvedValue)
                }

            case .collection(let colID, _):
                inlineValueField(
                    value: item.value,
                    isMasked: isMasked,
                    placeholder: "Collection variable value"
                ) { updated in
                    appState.upsertAPIVariable(key: item.key, value: updated, isSecret: nil, target: .collection(colID))
                }
                if item.value != item.resolvedValue && !isMasked {
                    resolvedNestedHint(item.resolvedValue)
                }

            case .dynamicBuiltin:
                HStack(spacing: 6) {
                    Text("Preview:")
                        .font(.system(size: 10.5))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Text(item.resolvedValue)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    Spacer()
                    Text("Generated fresh on each send")
                        .font(.system(size: 10))
                        .foregroundStyle(CeptraTheme.textMuted)
                }

            case .runtimeOverride:
                Text(item.resolvedValue)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textPrimary)
                    .textSelection(.enabled)

            case .unresolved:
                HStack(spacing: 6) {
                    TextField(
                        "Enter value for {{\(item.key)}}…",
                        text: Binding(
                            get: { unresolvedDrafts[item.key] ?? "" },
                            set: { unresolvedDrafts[item.key] = $0 }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))

                    if let env = effectiveEnv {
                        Button("+ Env") {
                            let val = unresolvedDrafts[item.key] ?? ""
                            appState.upsertAPIVariable(key: item.key, value: val, isSecret: false, target: .environment(env.id))
                            unresolvedDrafts.removeValue(forKey: item.key)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                        .controlSize(.small)
                        .help("Save to \(env.name)")
                    }

                    if let col = collection {
                        Button("+ Col") {
                            let val = unresolvedDrafts[item.key] ?? ""
                            appState.upsertAPIVariable(key: item.key, value: val, isSecret: false, target: .collection(col.id))
                            unresolvedDrafts.removeValue(forKey: item.key)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Save to collection \(col.name)")
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            item.source == .unresolved ? CeptraTheme.warning.opacity(0.06) : CeptraTheme.panelBG,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(item.source == .unresolved ? CeptraTheme.warning.opacity(0.4) : CeptraTheme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func inlineValueField(value: String, isMasked: Bool, placeholder: String, onChange: @escaping (String) -> Void) -> some View {
        let binding = Binding(get: { value }, set: { onChange($0) })
        Group {
            if isMasked {
                SecureField(placeholder, text: binding)
            } else {
                TextField(placeholder, text: binding)
            }
        }
        .textFieldStyle(.roundedBorder)
        .font(.system(size: 11.5, design: .monospaced))
    }

    private func resolvedNestedHint(_ resolved: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 9.5))
                .foregroundStyle(CeptraTheme.textMuted)
            Text("Resolves to: \(resolved)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(CeptraTheme.success)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func editTarget(for source: APIVariableSource) -> APIVariableEditTarget? {
        switch source {
        case .environment(let id, _, _): return .environment(id)
        case .collection(let id, _): return .collection(id)
        default: return nil
        }
    }

    private func sourceBadge(_ source: APIVariableSource) -> some View {
        let color: Color
        let icon: String?
        switch source {
        case .environment(_, _, let isPinned):
            color = isPinned ? CeptraTheme.accentWarm : CeptraTheme.success
            icon = isPinned ? "pin.fill" : nil
        case .collection:
            color = CeptraTheme.cyan
            icon = nil
        case .dynamicBuiltin:
            color = CeptraTheme.violet
            icon = "sparkles"
        case .runtimeOverride:
            color = CeptraTheme.accent
            icon = nil
        case .unresolved:
            color = CeptraTheme.warning
            icon = "exclamationmark.triangle.fill"
        }

        return HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 8.5))
            }
            Text(source.shortTag)
                .font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(color.opacity(0.14), in: Capsule())
    }
}
