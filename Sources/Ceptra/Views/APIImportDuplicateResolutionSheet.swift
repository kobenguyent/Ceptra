import CeptraCore
import SwiftUI

/// Interactive review sheet shown when importing API collections or environments that match
/// existing items (or duplicate each other inside a multi-file batch import).
struct APIImportDuplicateResolutionSheet: View {
    @EnvironmentObject var appState: AppState
    @State private var draftPlan: APIImportPlan

    init(plan: APIImportPlan) {
        _draftPlan = State(initialValue: plan)
    }

    private var actionSummaryText: String {
        let colActions = draftPlan.collectionConflicts.map(\.action)
        let envActions = draftPlan.environmentConflicts.map(\.action)
        let all = colActions + envActions
        let merges = all.filter { $0 == .merge }.count
        let replaces = all.filter { $0 == .replace }.count
        let copies = all.filter { $0 == .keepBoth }.count
        let skips = all.filter { $0 == .skip }.count
        let newCount = draftPlan.totalNewCount

        var parts: [String] = []
        if newCount > 0 { parts.append("\(newCount) new") }
        if merges > 0 { parts.append("\(merges) merge") }
        if replaces > 0 { parts.append("\(replaces) replace") }
        if copies > 0 { parts.append("\(copies) copy") }
        if skips > 0 { parts.append("\(skips) skip") }
        return parts.isEmpty ? "Apply" : "Apply (\(parts.joined(separator: ", ")))"
    }

    private func setAllActions(_ action: APIImportResolutionAction) {
        for idx in draftPlan.collectionConflicts.indices {
            draftPlan.collectionConflicts[idx].action = action
        }
        for idx in draftPlan.environmentConflicts.indices {
            draftPlan.environmentConflicts[idx].action = action
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(CeptraTheme.warning)
                    .frame(width: 32, height: 32)
                    .background(CeptraTheme.warning.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Duplicate Items Detected on Import")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(CeptraTheme.textSecondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Batch action bar
            HStack(spacing: 6) {
                Text("Set all duplicates:")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CeptraTheme.textMuted)
                ForEach(APIImportResolutionAction.allCases) { act in
                    Button(act.rawValue + " All") {
                        setAllActions(act)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Spacer()
                Text("Identical items default to Skip · Changed items default to Merge")
                    .font(.system(size: 10))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(CeptraTheme.panelBG.opacity(0.6))
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Scrollable conflict list
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !draftPlan.errors.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CeptraTheme.failure)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Some files could not be parsed:")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.failure)
                                ForEach(draftPlan.errors, id: \.self) { err in
                                    Text(err)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textSecondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(CeptraTheme.failure.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(CeptraTheme.failure.opacity(0.35), lineWidth: 1))
                    }

                    if !draftPlan.collectionConflicts.isEmpty {
                        sectionHeader("COLLECTIONS (\(draftPlan.collectionConflicts.count))", icon: "shippingbox.fill", tint: CeptraTheme.cyan)
                        ForEach(Array(draftPlan.collectionConflicts.enumerated()), id: \.element.id) { idx, conflict in
                            collectionConflictCard(conflict, action: Binding(
                                get: { draftPlan.collectionConflicts[idx].action },
                                set: { draftPlan.collectionConflicts[idx].action = $0 }
                            ))
                        }
                    }

                    if !draftPlan.environmentConflicts.isEmpty {
                        sectionHeader("ENVIRONMENTS (\(draftPlan.environmentConflicts.count))", icon: "globe", tint: CeptraTheme.success)
                        ForEach(Array(draftPlan.environmentConflicts.enumerated()), id: \.element.id) { idx, conflict in
                            environmentConflictCard(conflict, action: Binding(
                                get: { draftPlan.environmentConflicts[idx].action },
                                set: { draftPlan.environmentConflicts[idx].action = $0 }
                            ))
                        }
                    }

                    if draftPlan.totalNewCount > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(CeptraTheme.success)
                            Text(nonConflictingSummary)
                                .font(.system(size: 11.5))
                                .foregroundStyle(CeptraTheme.textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(CeptraTheme.success.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
                .padding(16)
            }

            // Footer
            HStack {
                Text("Replace & Merge preserve pinned environment links.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                Spacer()
                Button("Cancel") {
                    appState.cancelPendingAPIImport()
                }
                .keyboardShortcut(.cancelAction)

                Button(actionSummaryText) {
                    appState.applyAPIImportPlan(draftPlan)
                }
                .buttonStyle(.borderedProminent)
                .tint(CeptraTheme.accent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .top) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }
        }
        .frame(minWidth: 680, idealWidth: 720, minHeight: 420, idealHeight: 500)
        .background(CeptraTheme.canvasBG)
    }

    private var subtitleText: String {
        let n = draftPlan.totalConflictCount
        let newN = draftPlan.totalNewCount
        if newN > 0 {
            return "\(n) duplicate\(n == 1 ? "" : "s") found · \(newN) new item\(newN == 1 ? "" : "s") ready to add"
        }
        return "\(n) duplicate\(n == 1 ? "" : "s") found — choose how to handle each item"
    }

    private var nonConflictingSummary: String {
        var parts: [String] = []
        if !draftPlan.newCollections.isEmpty {
            let names = draftPlan.newCollections.map(\.name).joined(separator: ", ")
            parts.append("\(draftPlan.newCollections.count) new collection\(draftPlan.newCollections.count == 1 ? "" : "s") (\(names))")
        }
        if !draftPlan.newEnvironments.isEmpty {
            let names = draftPlan.newEnvironments.map(\.name).joined(separator: ", ")
            parts.append("\(draftPlan.newEnvironments.count) new environment\(draftPlan.newEnvironments.count == 1 ? "" : "s") (\(names))")
        }
        return "Also importing without conflicts: \(parts.joined(separator: " and "))."
    }

    private func sectionHeader(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(CeptraTheme.textMuted)
        }
    }

    private func collectionConflictCard(
        _ conflict: APICollectionImportConflict,
        action: Binding<APIImportResolutionAction>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(conflict.incoming.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)
                if conflict.existingName.caseInsensitiveCompare(conflict.incoming.name) != .orderedSame {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Text("Matches \"\(conflict.existingName)\"")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CeptraTheme.warning)
                }
                Spacer()
                if let file = conflict.sourceFileName {
                    Text(file)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 5) {
                ForEach(conflict.reasons, id: \.self) { reason in
                    reasonPill(reason)
                }
                diffPill(conflict.diff.headlineText, isIdentical: conflict.diff.isIdentical)
                Spacer()
            }

            HStack(spacing: 10) {
                Picker("", selection: action) {
                    ForEach(APIImportResolutionAction.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)

                Text(actionHint(for: action.wrappedValue, incomingName: conflict.incoming.name, existingNames: appState.apiCollections.map(\.name), isEnv: false))
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(12)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(conflict.diff.isIdentical ? CeptraTheme.border : CeptraTheme.warning.opacity(0.45), lineWidth: 1)
        )
    }

    private func environmentConflictCard(
        _ conflict: APIEnvironmentImportConflict,
        action: Binding<APIImportResolutionAction>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(conflict.incoming.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)
                if conflict.existingName.caseInsensitiveCompare(conflict.incoming.name) != .orderedSame {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Text("Matches \"\(conflict.existingName)\"")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CeptraTheme.warning)
                }
                Spacer()
                if let file = conflict.sourceFileName {
                    Text(file)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 5) {
                ForEach(conflict.reasons, id: \.self) { reason in
                    reasonPill(reason)
                }
                diffPill(conflict.diff.headlineText, isIdentical: conflict.diff.isIdentical)
                Spacer()
            }

            if !conflict.diff.addedKeys.isEmpty || !conflict.diff.changedKeys.isEmpty || !conflict.diff.preservedSecretKeys.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(conflict.diff.addedKeys.prefix(8), id: \.self) { k in
                            keyChip("+\(k)", tint: CeptraTheme.success)
                        }
                        ForEach(conflict.diff.changedKeys.prefix(8), id: \.self) { k in
                            keyChip("~\(k)", tint: CeptraTheme.warning)
                        }
                        ForEach(conflict.diff.preservedSecretKeys.prefix(6), id: \.self) { k in
                            keyChip("lock:\(k)", tint: CeptraTheme.accentWarm, isSecret: true)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Picker("", selection: action) {
                    ForEach(APIImportResolutionAction.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 340)

                Text(actionHint(for: action.wrappedValue, incomingName: conflict.incoming.name, existingNames: appState.apiEnvironments.map(\.name), isEnv: true))
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(12)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(conflict.diff.isIdentical ? CeptraTheme.border : CeptraTheme.warning.opacity(0.45), lineWidth: 1)
        )
    }

    private func reasonPill(_ reason: APIImportMatchReason) -> some View {
        let tint: Color = (reason == .sameID) ? CeptraTheme.accent : CeptraTheme.warning
        return Text(reason.badgeText)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func diffPill(_ text: String, isIdentical: Bool) -> some View {
        let tint: Color = isIdentical ? CeptraTheme.textMuted : CeptraTheme.cyan
        return Text(text)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private func keyChip(_ text: String, tint: Color, isSecret: Bool = false) -> some View {
        HStack(spacing: 3) {
            if isSecret {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8))
            }
            Text(isSecret ? String(text.dropFirst(5)) : text)
                .font(.system(size: 9.5, design: .monospaced))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
    }

    private func actionHint(
        for action: APIImportResolutionAction,
        incomingName: String,
        existingNames: [String],
        isEnv: Bool
    ) -> String {
        switch action {
        case .skip:
            return "Leaves existing \(isEnv ? "environment" : "collection") unchanged"
        case .merge:
            return isEnv ? "Merges keys & preserves local secret values" : "Adds new items & updates matching endpoints"
        case .replace:
            return isEnv ? "Overwrites all variables (keeps pins)" : "Replaces contents (keeps pinned env)"
        case .keepBoth:
            let nextName = APIImportDuplicateDetector.makeUniqueName(base: incomingName, existingNames: existingNames)
            return "Saves copy as \"\(nextName)\""
        }
    }
}
