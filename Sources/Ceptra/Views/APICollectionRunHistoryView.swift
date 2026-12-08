import AppKit
import CeptraCore
import SwiftUI

// MARK: - Full Collection Run History Sheet (All Collections)

struct APICollectionRunHistorySheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var initialCollectionID: UUID? = nil
    var initialRunID: UUID? = nil
    let onOpenRequestResult: (APIExecutionResult) -> Void

    @State private var selectedCollectionFilterID: UUID? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Top Sheet Bar
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CeptraTheme.accent)
                    Text("Collection Run History")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                }

                if !appState.apiCollectionRunHistory.isEmpty {
                    Text("\(appState.apiCollectionRunHistory.count) runs")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(CeptraTheme.hoverBG, in: Capsule())
                }

                Spacer()

                // Collection scope filter
                if !distinctCollectionsInHistory.isEmpty {
                    Picker("Collection", selection: $selectedCollectionFilterID) {
                        Text("All Collections").tag(UUID?.none)
                        Divider()
                        ForEach(distinctCollectionsInHistory, id: \.id) { entry in
                            Text(entry.name).tag(UUID?.some(entry.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220)
                }

                Button("Done") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            APICollectionRunHistoryWorkspace(
                scopedCollectionID: selectedCollectionFilterID,
                initialSelectedRunID: initialRunID,
                onOpenRequestResult: { result in
                    onOpenRequestResult(result)
                    dismiss()
                },
                onRerunTriggered: {
                    dismiss()
                }
            )
            .environmentObject(appState)
        }
        .frame(minWidth: 1020, minHeight: 640)
        .background(CeptraTheme.canvasBG)
        .onAppear {
            selectedCollectionFilterID = initialCollectionID
        }
    }

    private var distinctCollectionsInHistory: [(id: UUID, name: String)] {
        var seen: Set<UUID> = []
        var list: [(id: UUID, name: String)] = []
        for run in appState.apiCollectionRunHistory {
            if seen.insert(run.collectionID).inserted {
                let colName = appState.apiCollections.first(where: { $0.id == run.collectionID })?.name
                    ?? run.collectionName.components(separatedBy: " / ").first
                    ?? run.collectionName
                list.append((run.collectionID, colName))
            }
        }
        return list
    }
}

// MARK: - Reusable Collection Run History Workspace (Sheet & Collection Editor "Runs" Tab)

struct APICollectionRunHistoryWorkspace: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var scopedCollectionID: UUID? = nil
    var initialSelectedRunID: UUID? = nil
    let onOpenRequestResult: (APIExecutionResult) -> Void
    var onRerunTriggered: (() -> Void)? = nil

    enum HistoryStatusFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case passed = "Passed"
        case failed = "Failed"
        var id: String { rawValue }
    }

    @State private var selectedRunID: UUID? = nil
    @State private var historyFilter: HistoryStatusFilter = .all
    @State private var resultFilter: APIRunResultFilter = .all
    @State private var resultSort: APIRunResultSort = .executionOrder
    @State private var searchQuery: String = ""
    @State private var expandedResultIDs: Set<UUID> = []

    private var allScopedRuns: [APICollectionRunSummary] {
        if let scopedCollectionID {
            return appState.apiCollectionRunHistory.filter { $0.collectionID == scopedCollectionID }
        }
        return appState.apiCollectionRunHistory
    }

    private var filteredRuns: [APICollectionRunSummary] {
        allScopedRuns.filter { run in
            switch historyFilter {
            case .all: return true
            case .passed: return run.failedCount == 0 && run.totalCount > 0
            case .failed: return run.failedCount > 0
            }
        }
    }

    private var selectedRun: APICollectionRunSummary? {
        if let id = selectedRunID, let match = filteredRuns.first(where: { $0.id == id }) {
            return match
        }
        if let id = selectedRunID, let match = allScopedRuns.first(where: { $0.id == id }) {
            return match
        }
        return filteredRuns.first ?? allScopedRuns.first
    }

    var body: some View {
        if allScopedRuns.isEmpty {
            emptyHistoryState
        } else {
            HStack(spacing: 0) {
                timelineRail
                    .frame(width: 282)
                    .background(CeptraTheme.sidebarBG)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(CeptraTheme.border).frame(width: 1)
                    }

                if let run = selectedRun {
                    runInspectorStage(for: run)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Text("No runs match the current filter")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .onAppear {
                selectedRunID = initialSelectedRunID ?? appState.apiCollectionRunSummary?.id ?? allScopedRuns.first?.id
            }
            .onChange(of: scopedCollectionID) { _, _ in
                selectedRunID = allScopedRuns.first?.id
                expandedResultIDs.removeAll()
            }
            .onChange(of: selectedRunID) { _, _ in
                expandedResultIDs.removeAll()
                resultFilter = .all
            }
        }
    }

    // MARK: - Empty State

    private var emptyHistoryState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(CeptraTheme.accent.opacity(0.10))
                    .frame(width: 60, height: 60)
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(CeptraTheme.accent)
            }
            Text("No Collection Runs Recorded Yet")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CeptraTheme.textPrimary)
            Text("Run any collection or folder to capture pass rates, latency trends, network timing waterfalls, assertions, and diff comparisons across runs.")
                .font(.system(size: 12))
                .foregroundStyle(CeptraTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)

            if let targetID = scopedCollectionID ?? appState.selectedAPICollection?.id ?? appState.apiCollections.first?.id,
               let col = appState.apiCollections.first(where: { $0.id == targetID }),
               col.totalRequestCount > 0 {
                Button {
                    appState.runAPICollection(collectionID: col.id)
                    onRerunTriggered?()
                } label: {
                    Label("Run \(col.name) (\(col.totalRequestCount))", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(CeptraTheme.success)
                .controlSize(.regular)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CeptraTheme.canvasBG)
    }

    // MARK: - Left Timeline Rail

    private var timelineRail: some View {
        let trend = APICollectionRunAnalytics.trend(for: allScopedRuns)
        let grouped = groupRunsByDay(filteredRuns)

        return VStack(spacing: 0) {
            // Compact rail header + aggregate health
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("RUN TIMELINE")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Spacer()
                    Text("\(trend.passingRuns)/\(trend.totalRuns) green")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(trend.passingRuns == trend.totalRuns ? CeptraTheme.success : CeptraTheme.textSecondary)

                    Menu {
                        Button("Clear \(scopedCollectionID != nil ? "Collection" : "All") Run History", role: .destructive) {
                            appState.clearAPICollectionRunHistory(forCollectionID: scopedCollectionID)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("History Options")
                }

                Picker("", selection: $historyFilter) {
                    ForEach(HistoryStatusFilter.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }
            .padding(10)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(grouped, id: \.label) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.label.uppercased())
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(CeptraTheme.textMuted)
                                .padding(.horizontal, 4)

                            ForEach(group.runs) { run in
                                timelineRunCard(run)
                            }
                        }
                    }
                }
                .padding(10)
            }
        }
    }

    private func timelineRunCard(_ run: APICollectionRunSummary) -> some View {
        let isSelected = selectedRun?.id == run.id
        let accentColor = statusColor(for: run)

        return Button {
            withAnimation(CeptraMotion.resolve(CeptraMotion.micro, reduceMotion: reduceMotion)) {
                selectedRunID = run.id
            }
        } label: {
            HStack(spacing: 0) {
                // Semantic status stripe
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(accentColor)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                    .padding(.leading, 5)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(run.collectionName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(CeptraTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(shortClockTime(run.startedAt))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }

                    HStack(spacing: 6) {
                        if let envName = run.environmentName, !envName.isEmpty {
                            Text(envName)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(CeptraTheme.cyan)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())
                                .lineLimit(1)
                        }
                        Text(relativeTimeString(run.startedAt))
                            .font(.system(size: 10))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(formatDuration(run.totalDurationMs))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textSecondary)
                    }

                    // Mini proportional outcome bar
                    APIRunOutcomeBar(
                        passed: run.passedCount,
                        skipped: run.skippedCount,
                        failed: run.failedCount,
                        height: 4
                    )

                    HStack(spacing: 8) {
                        Text("\(run.passedCount)/\(run.totalCount) passed")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accentColor)
                        if run.failedCount > 0 {
                            Text("\(run.failedCount) failed")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(CeptraTheme.failure)
                        } else if run.skippedCount > 0 {
                            Text("\(run.skippedCount) skipped")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(CeptraTheme.warning)
                        }
                        Spacer()
                        if run.totalAssertionsCount > 0 {
                            Text("\(run.totalAssertionsPassed)/\(run.totalAssertionsCount) tests")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
            }
            .background(
                isSelected ? CeptraTheme.activeBG : CeptraTheme.panelBG.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected ? CeptraTheme.accent.opacity(0.55) : CeptraTheme.border,
                        lineWidth: isSelected ? 1.2 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Re-run") {
                appState.rerunCollectionRun(run)
                onRerunTriggered?()
            }
            Button("Open in Replay") {
                appState.openAPICollectionRunInReplay(run)
                onRerunTriggered?()
            }
            Button("Export Replay HTML…") {
                appState.exportAPICollectionRunReplayHTML(run)
            }
            Divider()
            Button("Delete Run", role: .destructive) {
                appState.deleteAPICollectionRun(id: run.id)
            }
        }
    }

    // MARK: - Right Run Inspector Stage

    private func runInspectorStage(for run: APICollectionRunSummary) -> some View {
        let sameCollectionRuns = appState.apiCollectionRunHistory.filter {
            $0.collectionID == run.collectionID && $0.folderID == run.folderID
        }
        let previousRun = appState.previousCollectionRun(before: run)
        let diff = previousRun.map { APICollectionRunAnalytics.diff(current: run, previous: $0) }
        let displayedResults = APICollectionRunAnalytics.filterAndSort(
            run.results,
            filter: resultFilter,
            sort: resultSort,
            query: searchQuery
        )
        let maxReqDuration = max(1, run.results.map(\.durationMs).max() ?? 1)

        return VStack(spacing: 0) {
            // Top Run Action Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(run.collectionName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                            .lineLimit(1)

                        if let envName = run.environmentName, !envName.isEmpty {
                            HStack(spacing: 4) {
                                Circle().fill(CeptraTheme.cyan).frame(width: 5, height: 5)
                                Text(envName)
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(CeptraTheme.cyan)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())
                        }

                        Text(run.folderID != nil ? "Folder Run" : "Collection Run")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(CeptraTheme.hoverBG, in: Capsule())
                    }

                    Text("\(fullTimestampString(run.startedAt)) · \(relativeTimeString(run.startedAt))")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                }

                Spacer()

                Button {
                    appState.rerunCollectionRun(run)
                    onRerunTriggered?()
                } label: {
                    Label("Re-run", systemImage: "play.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(CeptraTheme.success)
                .controlSize(.small)

                Button {
                    appState.openAPICollectionRunInReplay(run)
                    onRerunTriggered?()
                } label: {
                    Label("Replay", systemImage: "waveform.path.ecg")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.exportAPICollectionRunReplayHTML(run)
                } label: {
                    Label("Export HTML", systemImage: "square.and.arrow.up")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(role: .destructive) {
                    appState.deleteAPICollectionRun(id: run.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CeptraTheme.textMuted)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Delete this run from history")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG.opacity(0.55))
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Hero Telemetry Dashboard: Pass-Rate Ring + 4 Glass KPI Cards
                    heroDashboard(for: run, diff: diff)

                    // Interactive Trend Bar Chart (when >= 2 historical runs exist for this collection/folder)
                    if sameCollectionRuns.count >= 2 {
                        trendChartCard(runs: Array(sameCollectionRuns.prefix(18).reversed()), selectedID: run.id)
                    }

                    // Diff Banner vs Previous Run
                    if let diff {
                        diffBanner(diff)
                    }

                    // Request Filter / Search / Sort Toolbar
                    resultsToolbar(for: run, displayedCount: displayedResults.count)

                    // Expandable Request Waterfall Cards
                    if displayedResults.isEmpty {
                        HStack {
                            Spacer()
                            Text("No requests match this filter.")
                                .font(.system(size: 12))
                                .foregroundStyle(CeptraTheme.textMuted)
                                .padding(.vertical, 24)
                            Spacer()
                        }
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(displayedResults.enumerated()), id: \.element.id) { idx, item in
                                APIRunWaterfallRowCard(
                                    stepNumber: idx + 1,
                                    item: item,
                                    maxRunRequestMs: maxReqDuration,
                                    isExpanded: expandedResultIDs.contains(item.id),
                                    onToggleExpand: {
                                        withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                                            if expandedResultIDs.contains(item.id) {
                                                expandedResultIDs.remove(item.id)
                                            } else {
                                                expandedResultIDs.insert(item.id)
                                            }
                                        }
                                    },
                                    onOpenInTab: {
                                        onOpenRequestResult(item)
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(CeptraTheme.canvasBG)
    }

    // MARK: - Hero Dashboard (Ring Gauge + 4 KPI Cards)

    private func heroDashboard(for run: APICollectionRunSummary, diff: APICollectionRunDiff?) -> some View {
        let ringColor = statusColor(for: run)

        return HStack(spacing: 12) {
            // Pass-Rate Ring Gauge Card
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(ringColor.opacity(0.16), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0.02, min(1.0, run.passRate / 100.0))))
                        .stroke(
                            AngularGradient(
                                colors: [ringColor.opacity(0.75), ringColor],
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(CeptraMotion.resolve(CeptraMotion.smooth, reduceMotion: reduceMotion), value: run.id)

                    VStack(spacing: 0) {
                        Text("\(Int(run.passRate.rounded()))%")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        Text("PASS")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(ringColor)
                    }
                }
                .frame(width: 68, height: 68)

                VStack(alignment: .leading, spacing: 4) {
                    Text(run.allPassed ? "All Requests Passed" : (run.failedCount > 0 ? "\(run.failedCount) Failure\(run.failedCount == 1 ? "" : "s")" : "Completed"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ringColor)
                    Text("\(run.passedCount) of \(run.totalCount) requests")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    APIRunOutcomeBar(
                        passed: run.passedCount,
                        skipped: run.skippedCount,
                        failed: run.failedCount,
                        height: 5
                    )
                    .frame(width: 116)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(CeptraTheme.accentSpecularRim(ringColor), lineWidth: 1)
            )

            // 3 Compact Glass KPI Cards
            kpiCard(
                title: "ASSERTIONS",
                icon: "checkmark.shield.fill",
                tint: run.totalAssertionsFailed > 0 ? CeptraTheme.failure : (run.totalAssertionsCount > 0 ? CeptraTheme.success : CeptraTheme.textMuted),
                primary: run.totalAssertionsCount > 0 ? "\(run.totalAssertionsPassed)/\(run.totalAssertionsCount)" : "—",
                secondary: run.totalAssertionsFailed > 0
                    ? "\(run.totalAssertionsFailed) failed"
                    : (run.totalAssertionsCount > 0 ? "100% passing" : "No script tests")
            )

            kpiCard(
                title: "LATENCY",
                icon: "bolt.fill",
                tint: CeptraTheme.cyan,
                primary: formatDuration(run.totalDurationMs),
                secondary: "Avg \(run.avgDurationMs)ms · P95 \(run.p95DurationMs)ms",
                deltaText: diff.map { deltaDurationLabel($0.durationDeltaMs) },
                deltaColor: diff.map { $0.durationDeltaMs <= 0 ? CeptraTheme.success : CeptraTheme.warning }
            )

            kpiCard(
                title: "TRANSFER",
                icon: "arrow.down.circle.fill",
                tint: CeptraTheme.violet,
                primary: ByteCountFormatter.string(fromByteCount: Int64(run.totalBytesReceived), countStyle: .memory),
                secondary: run.skippedCount > 0
                    ? "\(run.totalCount - run.skippedCount) sent · \(run.skippedCount) skipped"
                    : "\(run.totalCount) HTTP call\(run.totalCount == 1 ? "" : "s")"
            )
        }
    }

    private func kpiCard(
        title: String,
        icon: String,
        tint: Color,
        primary: String,
        secondary: String,
        deltaText: String? = nil,
        deltaColor: Color? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(CeptraTheme.textMuted)
                Spacer()
                if let deltaText, let deltaColor {
                    Text(deltaText)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(deltaColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(deltaColor.opacity(0.12), in: Capsule())
                }
            }
            Text(primary)
                .font(.system(size: 18, weight: .bold, design: .monospaced))
                .foregroundStyle(CeptraTheme.textPrimary)
                .lineLimit(1)
            Text(secondary)
                .font(.system(size: 10.5))
                .foregroundStyle(CeptraTheme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1)
        )
    }

    // MARK: - Interactive Duration & Health Trend Chart

    private func trendChartCard(runs: [APICollectionRunSummary], selectedID: UUID) -> some View {
        let trend = APICollectionRunAnalytics.trend(for: runs)
        let maxDuration = max(1, runs.map(\.totalDurationMs).max() ?? 1)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("RUN TREND", systemImage: "chart.bar.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(CeptraTheme.textMuted)
                Text("Last \(runs.count) runs · Avg \(formatDuration(trend.averageDurationMs)) · \(Int(trend.averagePassRate.rounded()))% pass rate")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textSecondary)
                Spacer()
                Text("Click any bar to inspect")
                    .font(.system(size: 10))
                    .foregroundStyle(CeptraTheme.textMuted)
            }

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(runs) { r in
                    let isSelected = r.id == selectedID
                    let barColor = statusColor(for: r)
                    let ratio = max(0.14, Double(r.totalDurationMs) / Double(maxDuration))

                    Button {
                        withAnimation(CeptraMotion.resolve(CeptraMotion.micro, reduceMotion: reduceMotion)) {
                            selectedRunID = r.id
                        }
                    } label: {
                        VStack(spacing: 4) {
                            if isSelected {
                                Circle()
                                    .fill(CeptraTheme.accent)
                                    .frame(width: 5, height: 5)
                            } else {
                                Color.clear.frame(width: 5, height: 5)
                            }

                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [barColor, barColor.opacity(isSelected ? 0.85 : 0.45)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: CGFloat(ratio * 44.0))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                        .strokeBorder(isSelected ? CeptraTheme.textPrimary.opacity(0.65) : Color.clear, lineWidth: 1.2)
                                )

                            Text(shortClockTime(r.startedAt))
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(isSelected ? CeptraTheme.textPrimary : CeptraTheme.textMuted)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(fullTimestampString(r.startedAt))\n\(r.passedCount)/\(r.totalCount) passed · \(r.failedCount) failed · \(formatDuration(r.totalDurationMs))")
                }
            }
            .frame(height: 70)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(CeptraTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Diff vs Previous Run Banner

    private func diffBanner(_ diff: APICollectionRunDiff) -> some View {
        let hasRegressions = !diff.newlyFailedRequests.isEmpty
        let hasFixes = !diff.newlyFixedRequests.isEmpty

        return HStack(spacing: 8) {
            Image(systemName: hasRegressions ? "exclamationmark.triangle.fill" : (hasFixes ? "sparkles" : "arrow.left.arrow.right"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hasRegressions ? CeptraTheme.failure : (hasFixes ? CeptraTheme.success : CeptraTheme.textMuted))

            Text("vs Previous Run:")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(CeptraTheme.textSecondary)

            if hasFixes {
                let preview = diff.newlyFixedRequests.prefix(2).joined(separator: ", ")
                Text("Fixed \(diff.newlyFixedRequests.count) (\(preview))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.success)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(CeptraTheme.success.opacity(0.12), in: Capsule())
            }

            if hasRegressions {
                let preview = diff.newlyFailedRequests.prefix(2).joined(separator: ", ")
                Text("Regressed \(diff.newlyFailedRequests.count) (\(preview))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.failure)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(CeptraTheme.failure.opacity(0.12), in: Capsule())
            }

            if !hasFixes && !hasRegressions {
                Text("No status regressions")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textSecondary)
            }

            Spacer()

            Text(deltaDurationLabel(diff.durationDeltaMs))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(diff.durationDeltaMs <= 0 ? CeptraTheme.success : CeptraTheme.warning)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            (hasRegressions ? CeptraTheme.failure : (hasFixes ? CeptraTheme.success : CeptraTheme.panelBG)).opacity(hasRegressions || hasFixes ? 0.08 : 1.0),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(hasRegressions ? CeptraTheme.failure.opacity(0.35) : (hasFixes ? CeptraTheme.success.opacity(0.35) : CeptraTheme.border), lineWidth: 1)
        )
    }

    // MARK: - Results Filter & Search Bar

    private func resultsToolbar(for run: APICollectionRunSummary, displayedCount: Int) -> some View {
        HStack(spacing: 8) {
            // Filter pills with live counts
            HStack(spacing: 4) {
                filterPill(.all, count: run.totalCount, tint: CeptraTheme.accent)
                filterPill(.passed, count: run.passedCount, tint: CeptraTheme.success)
                if run.failedCount > 0 {
                    filterPill(.failed, count: run.failedCount, tint: CeptraTheme.failure)
                }
                if run.skippedCount > 0 {
                    filterPill(.skipped, count: run.skippedCount, tint: CeptraTheme.warning)
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                TextField("Filter requests, URL, status…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: 220)
            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))

            Picker("", selection: $resultSort) {
                ForEach(APIRunResultSort.allCases) { s in
                    Text(s.rawValue).tag(s)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 126)

            Button {
                let allIDs = Set(run.results.map(\.id))
                if expandedResultIDs.count == allIDs.count {
                    expandedResultIDs.removeAll()
                } else {
                    expandedResultIDs = allIDs
                }
            } label: {
                Image(systemName: expandedResultIDs.isEmpty ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                    .font(.system(size: 11))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .frame(width: 24, height: 22)
                    .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(expandedResultIDs.isEmpty ? "Expand All Requests" : "Collapse All Requests")
        }
    }

    private func filterPill(_ filter: APIRunResultFilter, count: Int, tint: Color) -> some View {
        let active = resultFilter == filter
        return Button {
            resultFilter = filter
        } label: {
            HStack(spacing: 4) {
                Text(filter.rawValue)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .opacity(0.85)
            }
            .foregroundStyle(active ? tint : CeptraTheme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(active ? tint.opacity(0.14) : CeptraTheme.panelBG, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? tint.opacity(0.45) : CeptraTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Formatting Helpers

    private func statusColor(for run: APICollectionRunSummary) -> Color {
        if run.failedCount > 0 { return CeptraTheme.failure }
        if run.passedCount > 0 { return CeptraTheme.success }
        if run.skippedCount > 0 { return CeptraTheme.warning }
        return CeptraTheme.textMuted
    }

    private func formatDuration(_ ms: Int) -> String {
        if ms >= 1000 {
            return String(format: "%.2fs", Double(ms) / 1000.0)
        }
        return "\(ms) ms"
    }

    private func deltaDurationLabel(_ deltaMs: Int) -> String {
        if deltaMs == 0 { return "±0ms" }
        let arrow = deltaMs < 0 ? "↓" : "↑"
        return "\(arrow) \(abs(deltaMs))ms"
    }

    private func shortClockTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    private func fullTimestampString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f.string(from: date)
    }

    private func relativeTimeString(_ date: Date) -> String {
        let secs = Int(Date().timeIntervalSince(date))
        if secs < 10 { return "just now" }
        if secs < 60 { return "\(secs)s ago" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)m ago" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h ago" }
        let days = hrs / 24
        return "\(days)d ago"
    }

    private func groupRunsByDay(_ runs: [APICollectionRunSummary]) -> [(label: String, runs: [APICollectionRunSummary])] {
        let cal = Calendar.current
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "MMM d, yyyy"

        var order: [String] = []
        var map: [String: [APICollectionRunSummary]] = [:]

        for run in runs {
            let label: String
            if cal.isDateInToday(run.startedAt) {
                label = "Today"
            } else if cal.isDateInYesterday(run.startedAt) {
                label = "Yesterday"
            } else {
                label = dayFmt.string(from: run.startedAt)
            }
            if map[label] == nil { order.append(label) }
            map[label, default: []].append(run)
        }
        return order.map { ($0, map[$0] ?? []) }
    }
}

// MARK: - Compact Bottom Collection Runner Pane (for APIStudioView)

struct APICollectionRunnerCompactPane: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onOpenRequestResult: (APIExecutionResult) -> Void
    let onOpenFullHistory: () -> Void

    @State private var filter: APIRunResultFilter = .all
    @State private var expandedIDs: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            if let prog = appState.apiCollectionRunProgress {
                HStack(spacing: 10) {
                    ProgressView(value: Double(prog.completed), total: Double(max(1, prog.total)))
                        .tint(CeptraTheme.accent)
                        .frame(maxWidth: 220)
                    Text("Running \(prog.completed) / \(prog.total)…")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    Spacer()
                    Button("Stop") {
                        appState.cancelAPIExecution()
                    }
                    .buttonStyle(.bordered)
                    .tint(CeptraTheme.failure)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(CeptraTheme.accent.opacity(0.06))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(CeptraTheme.border).frame(height: 1)
                }
            }

            if let summary = appState.apiCollectionRunSummary {
                let displayed = APICollectionRunAnalytics.filterAndSort(summary.results, filter: filter)
                let maxMs = max(1, summary.results.map(\.durationMs).max() ?? 1)
                let accentColor: Color = summary.failedCount > 0 ? CeptraTheme.failure : (summary.passedCount > 0 ? CeptraTheme.success : CeptraTheme.warning)

                HStack(spacing: 8) {
                    // Quick switcher dropdown across recent runs
                    if appState.apiCollectionRunHistory.count > 1 {
                        Menu {
                            ForEach(appState.apiCollectionRunHistory.prefix(12)) { hist in
                                Button {
                                    appState.selectAPICollectionRun(hist)
                                    filter = .all
                                    expandedIDs.removeAll()
                                } label: {
                                    let icon = hist.failedCount > 0 ? "✗" : "✓"
                                    let label = "\(icon) \(hist.collectionName) · \(hist.passedCount)/\(hist.totalCount) · \(hist.totalDurationMs)ms"
                                    if hist.id == summary.id {
                                        Label(label, systemImage: "checkmark")
                                    } else {
                                        Text(label)
                                    }
                                }
                            }
                            Divider()
                            Button("Open Full Run History…") {
                                onOpenFullHistory()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(accentColor).frame(width: 6.5, height: 6.5)
                                Text(summary.collectionName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textPrimary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(accentColor).frame(width: 6.5, height: 6.5)
                            Text(summary.collectionName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(CeptraTheme.textPrimary)
                                .lineLimit(1)
                        }
                    }

                    Text("\(Int(summary.passRate.rounded()))%")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(0.14), in: Capsule())

                    APIRunOutcomeBar(passed: summary.passedCount, skipped: summary.skippedCount, failed: summary.failedCount, height: 5)
                        .frame(width: 66)

                    // Inline mini filter pills
                    HStack(spacing: 3) {
                        compactFilterChip(.all, label: "\(summary.totalCount)", tint: CeptraTheme.textSecondary)
                        compactFilterChip(.passed, label: "\(summary.passedCount)✓", tint: CeptraTheme.success)
                        if summary.failedCount > 0 {
                            compactFilterChip(.failed, label: "\(summary.failedCount)✗", tint: CeptraTheme.failure)
                        }
                        if summary.skippedCount > 0 {
                            compactFilterChip(.skipped, label: "\(summary.skippedCount)↷", tint: CeptraTheme.warning)
                        }
                    }

                    Text("\(summary.totalDurationMs)ms")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted)

                    Spacer(minLength: 6)

                    Button {
                        onOpenFullHistory()
                    } label: {
                        Label("History (\(appState.apiCollectionRunHistory.count))", systemImage: "clock.arrow.circlepath")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Replay") {
                        appState.openAPICollectionRunInReplay(summary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Export HTML") {
                        appState.exportAPICollectionRunReplayHTML(summary)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.accent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(CeptraTheme.border).frame(height: 1)
                }

                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(displayed.enumerated()), id: \.element.id) { idx, item in
                            APIRunWaterfallRowCard(
                                stepNumber: idx + 1,
                                item: item,
                                maxRunRequestMs: maxMs,
                                isExpanded: expandedIDs.contains(item.id),
                                onToggleExpand: {
                                    withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                                        if expandedIDs.contains(item.id) { expandedIDs.remove(item.id) }
                                        else { expandedIDs.insert(item.id) }
                                    }
                                },
                                onOpenInTab: {
                                    onOpenRequestResult(item)
                                }
                            )
                        }
                    }
                    .padding(10)
                }
            } else if appState.apiCollectionRunProgress == nil {
                VStack(spacing: 8) {
                    Text("Click Run Collection in the toolbar to execute every request sequentially with variable chaining.")
                        .font(.system(size: 12))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .multilineTextAlignment(.center)
                    if !appState.apiCollectionRunHistory.isEmpty {
                        Button("Open Run History (\(appState.apiCollectionRunHistory.count))") {
                            onOpenFullHistory()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func compactFilterChip(_ target: APIRunResultFilter, label: String, tint: Color) -> some View {
        let active = filter == target
        return Button(label) {
            filter = target
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .foregroundStyle(active ? tint : CeptraTheme.textMuted)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(active ? tint.opacity(0.14) : Color.clear, in: Capsule())
        .buttonStyle(.plain)
    }
}

// MARK: - Proportional Segmented Outcome Bar

struct APIRunOutcomeBar: View {
    let passed: Int
    let skipped: Int
    let failed: Int
    var height: CGFloat = 5

    var body: some View {
        let total = max(1, passed + skipped + failed)
        GeometryReader { geo in
            let w = geo.size.width
            HStack(spacing: 1.5) {
                if passed > 0 {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(CeptraTheme.success)
                        .frame(width: max(3, w * CGFloat(passed) / CGFloat(total)))
                }
                if skipped > 0 {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(CeptraTheme.warning)
                        .frame(width: max(3, w * CGFloat(skipped) / CGFloat(total)))
                }
                if failed > 0 {
                    RoundedRectangle(cornerRadius: height / 2, style: .continuous)
                        .fill(CeptraTheme.failure)
                        .frame(width: max(3, w * CGFloat(failed) / CGFloat(total)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CeptraTheme.hoverBG, in: Capsule())
        }
        .frame(height: height)
    }
}

// MARK: - Expandable Waterfall Request Card

struct APIRunWaterfallRowCard: View {
    let stepNumber: Int
    let item: APIExecutionResult
    let maxRunRequestMs: Int
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    let onOpenInTab: () -> Void

    enum DetailTab: String, CaseIterable, Identifiable {
        case assertions = "Assertions"
        case response = "Response"
        case timings = "Timings & Headers"
        case console = "Console"
        var id: String { rawValue }
    }

    @State private var detailTab: DetailTab = .assertions
    @State private var isHovered: Bool = false

    private var statusColor: Color {
        if item.isSkipped { return CeptraTheme.warning }
        return item.isSuccess ? CeptraTheme.success : CeptraTheme.failure
    }

    var body: some View {
        VStack(spacing: 0) {
            // Summary Row
            HStack(spacing: 8) {
                Button(action: onToggleExpand) {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 10)

                        Text("\(stepNumber)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .frame(width: 18, alignment: .trailing)

                        Image(systemName: item.isSkipped ? "forward.end.circle.fill" : (item.isSuccess ? "checkmark.circle.fill" : "xmark.circle.fill"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(statusColor)

                        Text(shortMethod(item.method))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(methodColor(item.method))
                            .frame(width: 34, alignment: .leading)

                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(item.requestName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(CeptraTheme.textPrimary)
                                    .lineLimit(1)
                                if !item.folderPath.isEmpty {
                                    Text(item.folderPath)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(CeptraTheme.hoverBG, in: Capsule())
                                        .lineLimit(1)
                                }
                            }
                            Text(item.resolvedURL)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 8)

                        // Assertions count badge
                        if !item.assertionResults.isEmpty {
                            let pass = item.assertionResults.filter(\.passed).count
                            HStack(spacing: 3) {
                                Image(systemName: item.allAssertionsPassed ? "checkmark" : "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("\(pass)/\(item.assertionResults.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            }
                            .foregroundStyle(item.allAssertionsPassed ? CeptraTheme.success : CeptraTheme.failure)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((item.allAssertionsPassed ? CeptraTheme.success : CeptraTheme.failure).opacity(0.12), in: Capsule())
                        }

                        // Multi-segment timing waterfall bar
                        if !item.isSkipped {
                            waterfallTimingBar
                                .frame(width: 74, height: 7)
                                .help(timingTooltip)
                        }

                        // HTTP Status pill
                        if item.isSkipped {
                            Text("SKIPPED")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(CeptraTheme.warning)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CeptraTheme.warning.opacity(0.14), in: Capsule())
                        } else if let code = item.statusCode {
                            let codeColor: Color = code < 300 ? CeptraTheme.success : (code < 400 ? CeptraTheme.cyan : (code < 500 ? CeptraTheme.warning : CeptraTheme.failure))
                            Text("\(code)")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(codeColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(codeColor.opacity(0.14), in: Capsule())
                        } else {
                            Text("ERR")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(CeptraTheme.failure)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CeptraTheme.failure.opacity(0.14), in: Capsule())
                        }

                        Text("\(item.durationMs)ms")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textSecondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(action: onOpenInTab) {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isHovered ? CeptraTheme.accent : CeptraTheme.textMuted)
                }
                .buttonStyle(.plain)
                .help("Open request & response in API Studio tab")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isHovered ? CeptraTheme.hoverBG.opacity(0.7) : Color.clear)

            // Expanded Inline Detail Drawer
            if isExpanded {
                VStack(spacing: 0) {
                    Rectangle().fill(CeptraTheme.border).frame(height: 1)

                    HStack(spacing: 4) {
                        ForEach(DetailTab.allCases) { tab in
                            let selected = detailTab == tab
                            Button {
                                detailTab = tab
                            } label: {
                                Text(detailTabLabel(tab))
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(selected ? CeptraTheme.activeBG : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        if !item.responseBody.isEmpty {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(item.prettyResponseBody, forType: .string)
                            } label: {
                                Label("Copy Body", systemImage: "doc.on.doc")
                                    .font(.system(size: 10))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(CeptraTheme.sidebarBG.opacity(0.5))

                    detailTabBody
                        .padding(12)
                }
                .onAppear {
                    if !item.assertionResults.isEmpty {
                        detailTab = .assertions
                    } else if item.isSkipped || !item.scriptLogs.isEmpty {
                        detailTab = .console
                    } else {
                        detailTab = .response
                    }
                }
            }
        }
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isExpanded ? statusColor.opacity(0.42) : (item.isSuccess || item.isSkipped ? CeptraTheme.border : CeptraTheme.failure.opacity(0.32)),
                    lineWidth: 1
                )
        )
        .onHover { isHovered = $0 }
    }

    private var waterfallTimingBar: some View {
        let fraction = min(1.0, max(0.06, Double(item.durationMs) / Double(max(1, maxRunRequestMs))))
        return GeometryReader { geo in
            let barW = geo.size.width * CGFloat(fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(CeptraTheme.hoverBG)
                if let t = item.timings {
                    let dns = max(0, t.dnsMs ?? 0)
                    let tcp = max(0, t.connectMs ?? 0)
                    let tls = max(0, t.tlsMs ?? 0)
                    let ttfb = max(0, t.ttfbMs ?? 0)
                    let dl = max(0, t.downloadMs ?? 0)
                    let sum = dns + tcp + tls + ttfb + dl
                    if sum > 0 {
                        HStack(spacing: 0.5) {
                            if dns > 0 { Rectangle().fill(CeptraTheme.cyan).frame(width: barW * CGFloat(dns) / CGFloat(sum)) }
                            if tcp > 0 { Rectangle().fill(CeptraTheme.accent).frame(width: barW * CGFloat(tcp) / CGFloat(sum)) }
                            if tls > 0 { Rectangle().fill(CeptraTheme.violet).frame(width: barW * CGFloat(tls) / CGFloat(sum)) }
                            if ttfb > 0 { Rectangle().fill(CeptraTheme.accentWarm).frame(width: barW * CGFloat(ttfb) / CGFloat(sum)) }
                            if dl > 0 { Rectangle().fill(CeptraTheme.success).frame(width: barW * CGFloat(dl) / CGFloat(sum)) }
                        }
                        .frame(width: barW, alignment: .leading)
                        .clipShape(Capsule())
                    } else {
                        Capsule().fill(statusColor.opacity(0.85)).frame(width: barW)
                    }
                } else {
                    Capsule().fill(statusColor.opacity(0.85)).frame(width: barW)
                }
            }
        }
    }

    private var timingTooltip: String {
        guard let t = item.timings else { return "Total: \(item.durationMs)ms" }
        var parts: [String] = []
        if let v = t.dnsMs { parts.append("DNS \(v)ms") }
        if let v = t.connectMs { parts.append("TCP \(v)ms") }
        if let v = t.tlsMs { parts.append("TLS \(v)ms") }
        if let v = t.ttfbMs { parts.append("TTFB \(v)ms") }
        if let v = t.downloadMs { parts.append("DL \(v)ms") }
        parts.append("Total \(item.durationMs)ms")
        return parts.joined(separator: " · ")
    }

    private func detailTabLabel(_ tab: DetailTab) -> String {
        switch tab {
        case .assertions:
            return item.assertionResults.isEmpty ? "Assertions" : "Assertions (\(item.assertionResults.filter(\.passed).count)/\(item.assertionResults.count))"
        case .response:
            return "Response"
        case .timings:
            return "Timings & Headers (\(item.responseHeaders.count))"
        case .console:
            let count = item.scriptLogs.count
            return count > 0 ? "Console (\(count))" : "Console"
        }
    }

    @ViewBuilder
    private var detailTabBody: some View {
        switch detailTab {
        case .assertions:
            if item.assertionResults.isEmpty {
                Text("No assertions or pm.test() checks were evaluated for this request.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(item.assertionResults) { a in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: a.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(a.passed ? CeptraTheme.success : CeptraTheme.failure)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(CeptraTheme.textPrimary)
                                if let msg = a.message, !msg.isEmpty {
                                    Text(msg)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(a.passed ? CeptraTheme.textSecondary : CeptraTheme.failure)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background((a.passed ? CeptraTheme.success : CeptraTheme.failure).opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }

        case .response:
            if item.isSkipped {
                Text("Request was skipped via pm.execution.skipRequest().")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CeptraTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let err = item.errorMessage {
                Text(err)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(CeptraTheme.failure)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if item.prettyResponseBody.isEmpty {
                Text("Empty response body.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let preview = item.prettyResponseBody.count > 4000
                    ? String(item.prettyResponseBody.prefix(4000)) + "\n… (open in tab to view full response)"
                    : item.prettyResponseBody
                ScrollView {
                    Text(preview)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 180)
                .background(CeptraTheme.canvasBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
            }

        case .timings:
            VStack(alignment: .leading, spacing: 10) {
                if let t = item.timings {
                    HStack(spacing: 10) {
                        if let v = t.dnsMs { timingLegendDot("DNS", ms: v, color: CeptraTheme.cyan) }
                        if let v = t.connectMs { timingLegendDot("TCP", ms: v, color: CeptraTheme.accent) }
                        if let v = t.tlsMs { timingLegendDot("TLS", ms: v, color: CeptraTheme.violet) }
                        if let v = t.ttfbMs { timingLegendDot("TTFB", ms: v, color: CeptraTheme.accentWarm) }
                        if let v = t.downloadMs { timingLegendDot("Download", ms: v, color: CeptraTheme.success) }
                        Spacer()
                        Text("Total \(item.durationMs)ms")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textPrimary)
                    }
                }

                if !item.responseHeaders.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("RESPONSE HEADERS")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(CeptraTheme.textMuted)
                        ForEach(item.responseHeaders.prefix(12)) { h in
                            HStack(alignment: .top, spacing: 8) {
                                Text(h.key)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.cyan)
                                    .frame(width: 160, alignment: .leading)
                                Text(h.value)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                                Spacer()
                            }
                        }
                    }
                }
            }

        case .console:
            let hasVars = !item.environmentUpdates.isEmpty || !item.collectionUpdates.isEmpty
                || !item.environmentUnsets.isEmpty || !item.collectionUnsets.isEmpty
            if item.scriptLogs.isEmpty && !hasVars {
                Text("No console logs or variable mutations recorded.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if hasVars {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(item.environmentUpdates.keys.sorted(), id: \.self) { k in
                                    Text("env.\(k)=\(item.environmentUpdates[k] ?? "")")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.success)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(CeptraTheme.success.opacity(0.12), in: Capsule())
                                }
                                ForEach(item.collectionUpdates.keys.sorted(), id: \.self) { k in
                                    Text("col.\(k)=\(item.collectionUpdates[k] ?? "")")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.cyan)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())
                                }
                                ForEach(item.environmentUnsets.sorted(), id: \.self) { k in
                                    Text("unset env.\(k)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.warning)
                                }
                                ForEach(item.collectionUnsets.sorted(), id: \.self) { k in
                                    Text("unset col.\(k)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.warning)
                                }
                            }
                        }
                    }
                    ForEach(item.scriptLogs) { entry in
                        let col: Color = {
                            switch entry.level {
                            case .error: return CeptraTheme.failure
                            case .warn: return CeptraTheme.warning
                            case .info: return CeptraTheme.cyan
                            case .log: return CeptraTheme.textSecondary
                            }
                        }()
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.level.rawValue.uppercased())
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(col)
                                .frame(width: 36, alignment: .leading)
                            Text(entry.message)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textPrimary)
                                .textSelection(.enabled)
                            Spacer()
                        }
                    }
                }
            }
        }
    }

    private func timingLegendDot(_ label: String, ms: Int, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(label) \(ms)ms")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(CeptraTheme.textSecondary)
        }
    }

    private func shortMethod(_ m: APIHTTPMethod) -> String {
        switch m {
        case .delete: return "DEL"
        case .options: return "OPT"
        default: return m.rawValue
        }
    }

    private func methodColor(_ method: APIHTTPMethod) -> Color {
        switch method {
        case .get: return CeptraTheme.success
        case .post: return CeptraTheme.accent
        case .put: return CeptraTheme.warning
        case .patch: return CeptraTheme.violet
        case .delete: return CeptraTheme.failure
        case .head, .options: return CeptraTheme.cyan
        }
    }
}
