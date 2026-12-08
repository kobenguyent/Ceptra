import AppKit
import CeptraCore
import Charts
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Full-Size Load Testing Studio Sheet

struct APILoadTestSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var initialTarget: APILoadTestTarget? = nil

    var body: some View {
        VStack(spacing: 0) {
            // Top Sheet Header
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.cyan)
                    Text("API Load Testing Studio")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                }

                if appState.isAPILoadTestRunning, let snap = appState.apiActiveLoadSnapshot {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(CeptraTheme.cyan)
                            .frame(width: 7, height: 7)
                        Text("LIVE · \(String(format: "%.1f", snap.currentRPS)) req/s · \(snap.activeVUs) VUs")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.cyan)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(CeptraTheme.cyan.opacity(0.14), in: Capsule())
                } else if !appState.apiLoadTestHistory.isEmpty {
                    Text("\(appState.apiLoadTestHistory.count) runs")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(CeptraTheme.hoverBG, in: Capsule())
                }

                Spacer()

                Button("Done") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            APILoadTestWorkspace(
                scopedCollectionID: nil,
                initialTarget: initialTarget
            )
            .environmentObject(appState)
        }
        .frame(minWidth: 1140, minHeight: 680)
        .background(CeptraTheme.canvasBG)
    }
}

// MARK: - Reusable Load Testing Workspace (Sheet & Collection Editor "Load Test" Tab)

struct APILoadTestWorkspace: View {
    @EnvironmentObject var appState: AppState

    var scopedCollectionID: UUID? = nil
    var initialTarget: APILoadTestTarget? = nil

    enum LeftRailTab: String, CaseIterable, Identifiable {
        case configure = "Configure"
        case history = "History"
        var id: String { rawValue }
    }

    enum DetailTab: String, CaseIterable, Identifiable {
        case endpoints = "Endpoints"
        case distribution = "Distribution & Status"
        case errors = "Errors"
        case k6Script = "k6 Script"
        var id: String { rawValue }
    }

    enum EndpointSort: String, CaseIterable, Identifiable {
        case executionOrder = "Order"
        case slowestP95 = "Slowest P95"
        case mostErrors = "Most Errors"
        case highestRPS = "Highest RPS"
        var id: String { rawValue }
    }

    struct TargetChoice: Identifiable, Hashable {
        let target: APILoadTestTarget
        let label: String
        let requestCount: Int
        var id: APILoadTestTarget { target }
    }

    @State private var leftTab: LeftRailTab = .configure
    @State private var detailTab: DetailTab = .endpoints
    @State private var endpointSort: EndpointSort = .executionOrder
    @State private var selectedTarget: APILoadTestTarget? = nil
    @State private var config: APILoadTestConfig = APILoadTestConfig()
    @State private var selectedRunID: UUID? = nil
    @State private var customBaselineID: UUID? = nil
    @State private var showAdvancedOptions: Bool = false
    @State private var parsedDataInfo: (rows: Int, columns: [String], format: String)? = nil
    @State private var dataFileError: String? = nil
    @State private var copiedK6Feedback: Bool = false

    private var availableTargets: [TargetChoice] {
        let collections: [APICollection]
        if let cid = scopedCollectionID {
            collections = appState.apiCollections.filter { $0.id == cid }
        } else {
            collections = appState.apiCollections
        }
        var choices: [TargetChoice] = []
        for col in collections {
            choices.append(TargetChoice(
                target: .collection(collectionID: col.id),
                label: "\(col.name) (Collection · \(col.totalRequestCount))",
                requestCount: col.totalRequestCount
            ))
            func appendFolders(_ folders: [APIFolder], prefix: String) {
                for folder in folders {
                    let path = prefix.isEmpty ? folder.name : "\(prefix) / \(folder.name)"
                    let count = folder.flattenedRequests(inheritedAuth: .none).count
                    choices.append(TargetChoice(
                        target: .folder(collectionID: col.id, folderID: folder.id),
                        label: "  Folder: \(path) (\(count))",
                        requestCount: count
                    ))
                    appendFolders(folder.folders, prefix: path)
                }
            }
            appendFolders(col.folders, prefix: "")
            for entry in col.flattenedRequests() {
                let reqLabel = entry.folderPath.isEmpty ? entry.request.name : "\(entry.folderPath) / \(entry.request.name)"
                choices.append(TargetChoice(
                    target: .request(collectionID: col.id, requestID: entry.request.id),
                    label: "  \(entry.request.method.rawValue) \(reqLabel)",
                    requestCount: 1
                ))
            }
        }
        return choices
    }

    private var filteredHistory: [APILoadTestSummary] {
        if let cid = scopedCollectionID {
            return appState.loadTestHistory(forCollectionID: cid)
        }
        return appState.apiLoadTestHistory
    }

    private var activeSummary: APILoadTestSummary? {
        if let id = selectedRunID, let match = filteredHistory.first(where: { $0.id == id }) {
            return match
        }
        if let appSel = appState.apiSelectedLoadTestSummary,
           filteredHistory.contains(where: { $0.id == appSel.id }) {
            return appSel
        }
        return filteredHistory.first
    }

    private var effectiveBaseline: APILoadTestSummary? {
        guard let current = activeSummary else { return nil }
        if let customID = customBaselineID,
           customID != current.id,
           let found = filteredHistory.first(where: { $0.id == customID }) {
            return found
        }
        return appState.previousLoadTestRun(before: current)
    }

    private var effectiveTarget: APILoadTestTarget? {
        if let selectedTarget, availableTargets.contains(where: { $0.target == selectedTarget }) {
            return selectedTarget
        }
        return availableTargets.first?.target
    }

    var body: some View {
        HStack(spacing: 0) {
            leftConfigurationRail
                .frame(width: 326)
                .background(CeptraTheme.sidebarBG.opacity(0.6))
                .overlay(alignment: .trailing) {
                    Rectangle().fill(CeptraTheme.border).frame(width: 1)
                }

            rightTelemetryStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(CeptraTheme.canvasBG)
        }
        .onAppear {
            config = appState.apiLoadTestConfig
            if let initialTarget, availableTargets.contains(where: { $0.target == initialTarget }) {
                selectedTarget = initialTarget
            } else if let cid = scopedCollectionID {
                selectedTarget = .collection(collectionID: cid)
            } else {
                selectedTarget = availableTargets.first?.target
            }
            if let first = filteredHistory.first {
                selectedRunID = first.id
            }
            refreshParsedDataInfo()
        }
        .onChange(of: appState.apiSelectedLoadTestSummary?.id) { _, newID in
            if let newID, filteredHistory.contains(where: { $0.id == newID }) {
                selectedRunID = newID
            }
        }
    }

    // MARK: - Left Configuration & History Rail

    private var leftConfigurationRail: some View {
        VStack(spacing: 0) {
            // Segmented Switcher
            HStack(spacing: 4) {
                ForEach(LeftRailTab.allCases) { tab in
                    let isSelected = leftTab == tab
                    Button {
                        leftTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab == .configure ? "slider.horizontal.3" : "clock.arrow.circlepath")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(tab == .history && !filteredHistory.isEmpty ? "\(tab.rawValue) (\(filteredHistory.count))" : tab.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                        .background(
                            isSelected ? CeptraTheme.activeBG : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            if leftTab == .configure {
                configureRailBody
            } else {
                historyRailBody
            }
        }
    }

    private var configureRailBody: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    targetSelectorSection
                    loadProfileSection
                    profileParametersSection
                    slaThresholdsSection
                    advancedEngineSection
                }
                .padding(12)
            }

            // Sticky Run / Stop Footer
            VStack(spacing: 7) {
                HStack(spacing: 8) {
                    if appState.isAPILoadTestRunning {
                        Button {
                            appState.stopAPILoadTest()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 10.5))
                                Text("Stop Load Test")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(CeptraTheme.failure, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            guard let target = effectiveTarget else { return }
                            appState.startAPILoadTest(target: target, config: config)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10.5))
                                Text("Start Load Test")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                LinearGradient(
                                    colors: [CeptraTheme.cyan, CeptraTheme.accent],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(effectiveTarget == nil || (availableTargets.first(where: { $0.target == effectiveTarget })?.requestCount ?? 0) == 0)
                    }

                    Button {
                        if let target = effectiveTarget {
                            appState.exportAPILoadTestK6Script(target: target, config: config)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.doc")
                                .font(.system(size: 11))
                            Text("k6")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(CeptraTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(CeptraTheme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(effectiveTarget == nil)
                    .help("Export this load test configuration as a runnable Grafana k6 script")
                }

                if config.virtualUsers > 250 {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(CeptraTheme.warning)
                        Text("High local VU count may saturate local Mac CPU/sockets. Export to k6 for >500 VUs.")
                            .font(.system(size: 10))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .background(CeptraTheme.panelBG.opacity(0.9))
            .overlay(alignment: .top) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }
        }
    }

    private var targetSelectorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("TARGET SCOPE", icon: "target")
            if availableTargets.isEmpty {
                Text("Create a collection with at least one request to run load tests.")
                    .font(.system(size: 11))
                    .foregroundStyle(CeptraTheme.textMuted)
            } else {
                Picker("Target", selection: Binding(
                    get: { effectiveTarget ?? availableTargets[0].target },
                    set: { selectedTarget = $0 }
                )) {
                    ForEach(availableTargets) { choice in
                        Text(choice.label).tag(choice.target)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }

            if let target = effectiveTarget,
               let col = appState.apiCollections.first(where: { $0.id == target.collectionID }) {
                let envInfo = appState.effectiveAPIEnvironment(for: col)
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.system(size: 9.5))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Text("Env: \(envInfo.environment?.name ?? "None")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    if envInfo.isPinned {
                        Text("Pinned")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(CeptraTheme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(CeptraTheme.accent.opacity(0.14), in: Capsule())
                    }
                    Spacer()
                }
            }
        }
    }

    private var loadProfileSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("LOAD PROFILE", icon: "waveform.path.ecg")

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(APILoadProfileKind.allCases) { profile in
                    let isSelected = config.profile == profile
                    Button {
                        config.profile = profile
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: profile.iconName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isSelected ? CeptraTheme.cyan : CeptraTheme.textMuted)
                            Text(profile.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6.5)
                        .background(
                            isSelected ? CeptraTheme.cyan.opacity(0.14) : CeptraTheme.panelBG,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? CeptraTheme.cyan.opacity(0.6) : CeptraTheme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(config.profile.shortDescription)
                .font(.system(size: 10.5))
                .foregroundStyle(CeptraTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)

            // Live Profile Shape Preview Chart (Swift Charts)
            profilePreviewChart
        }
    }

    private var profilePreviewChart: some View {
        let points = config.previewCurvePoints()
        let isRPS = config.profile == .constantArrivalRate
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(isRPS ? "SCHEDULED RATE (REQ/S)" : "SCHEDULED VIRTUAL USERS")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textMuted)
                Spacer()
                Text("0s → \(config.clamped().durationSeconds)s")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
            Chart(points) { pt in
                AreaMark(
                    x: .value("Second", pt.second),
                    y: .value("Load", pt.value)
                )
                .interpolationMethod(config.profile == .spike ? .stepEnd : .linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [CeptraTheme.cyan.opacity(0.35), CeptraTheme.cyan.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                LineMark(
                    x: .value("Second", pt.second),
                    y: .value("Load", pt.value)
                )
                .interpolationMethod(config.profile == .spike ? .stepEnd : .linear)
                .foregroundStyle(CeptraTheme.cyan)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(CeptraTheme.border.opacity(0.5))
                    AxisValueLabel()
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted)
                }
            }
            .frame(height: 64)
        }
        .padding(8)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(CeptraTheme.border, lineWidth: 1)
        )
    }

    private var profileParametersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("PARAMETERS", icon: "dial.medium")

            if config.profile == .constantArrivalRate {
                numericSliderRow(
                    label: "Target RPS",
                    valueText: "\(Int(config.targetRPS)) req/s",
                    value: $config.targetRPS,
                    range: 1...1000,
                    step: 5
                )
                numericIntRow(
                    label: "Max Virtual Users",
                    value: $config.virtualUsers,
                    range: 1...500,
                    unit: "VUs"
                )
            } else {
                numericIntRow(
                    label: config.profile == .fixed ? "Virtual Users" : "Peak Virtual Users",
                    value: $config.virtualUsers,
                    range: 1...500,
                    unit: "VUs"
                )
            }

            if config.profile == .rampUp || config.profile == .spike || config.profile == .peak {
                numericIntRow(
                    label: config.profile == .spike ? "Baseline VUs" : "Initial VUs",
                    value: Binding(
                        get: { min(config.initialVirtualUsers, config.virtualUsers) },
                        set: { config.initialVirtualUsers = max(1, min(config.virtualUsers, $0)) }
                    ),
                    range: 1...max(1, config.virtualUsers),
                    unit: "VUs"
                )
            }

            // Duration + quick chips
            VStack(alignment: .leading, spacing: 5) {
                numericIntRow(
                    label: "Duration",
                    value: $config.durationSeconds,
                    range: 5...600,
                    unit: "sec"
                )
                HStack(spacing: 5) {
                    ForEach([10, 30, 60, 120, 300], id: \.self) { secs in
                        let label = secs >= 60 ? "\(secs / 60)m" : "\(secs)s"
                        let active = config.durationSeconds == secs
                        Button(label) {
                            config.durationSeconds = secs
                            if config.rampDurationSeconds > secs {
                                config.rampDurationSeconds = max(1, secs / 3)
                            }
                        }
                        .font(.system(size: 10, weight: active ? .semibold : .medium, design: .monospaced))
                        .foregroundStyle(active ? CeptraTheme.cyan : CeptraTheme.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            active ? CeptraTheme.cyan.opacity(0.14) : CeptraTheme.panelBG,
                            in: Capsule()
                        )
                        .overlay(Capsule().strokeBorder(active ? CeptraTheme.cyan.opacity(0.5) : CeptraTheme.border, lineWidth: 1))
                        .buttonStyle(.plain)
                    }
                }
            }

            if config.profile == .rampUp || config.profile == .peak {
                numericIntRow(
                    label: config.profile == .peak ? "Ramp Up / Down" : "Ramp Duration",
                    value: Binding(
                        get: { min(config.rampDurationSeconds, config.durationSeconds) },
                        set: { config.rampDurationSeconds = max(1, min(config.durationSeconds, $0)) }
                    ),
                    range: 1...max(1, config.durationSeconds),
                    unit: "sec"
                )
            }

            if config.profile == .spike {
                numericIntRow(
                    label: "Spike Starts At",
                    value: Binding(
                        get: { min(config.spikeStartSeconds, max(1, config.durationSeconds - 2)) },
                        set: { config.spikeStartSeconds = max(1, min(max(1, config.durationSeconds - 2), $0)) }
                    ),
                    range: 1...max(2, config.durationSeconds - 1),
                    unit: "sec"
                )
                numericIntRow(
                    label: "Spike Window",
                    value: Binding(
                        get: { min(config.spikeDurationSeconds, max(1, config.durationSeconds - config.spikeStartSeconds)) },
                        set: { config.spikeDurationSeconds = max(1, min(max(1, config.durationSeconds - config.spikeStartSeconds), $0)) }
                    ),
                    range: 1...max(2, config.durationSeconds - 1),
                    unit: "sec"
                )
            }

            if config.profile != .constantArrivalRate {
                HStack(spacing: 8) {
                    compactNumberField(label: "Think (ms)", value: $config.thinkTimeMs, range: 0...30_000)
                    compactNumberField(label: "Jitter (±ms)", value: $config.thinkTimeJitterMs, range: 0...15_000)
                }
            }
        }
    }

    private var slaThresholdsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                sectionLabel("SLA THRESHOLDS", icon: "checkmark.shield")
                Spacer()
                Menu {
                    Button("P95 Latency < 500 ms") {
                        config.thresholds.append(APILoadThreshold(metric: .p95Ms, op: .lessThan, targetValue: 500))
                    }
                    Button("P99 Latency < 1000 ms") {
                        config.thresholds.append(APILoadThreshold(metric: .p99Ms, op: .lessThan, targetValue: 1000))
                    }
                    Button("Avg Latency < 250 ms") {
                        config.thresholds.append(APILoadThreshold(metric: .avgMs, op: .lessThan, targetValue: 250))
                    }
                    Button("Error Rate < 1%") {
                        config.thresholds.append(APILoadThreshold(metric: .errorRatePercent, op: .lessThan, targetValue: 1))
                    }
                    Button("Throughput >= 50 req/s") {
                        config.thresholds.append(APILoadThreshold(metric: .minRPS, op: .greaterThanOrEqual, targetValue: 50))
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Rule")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(CeptraTheme.accent)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if config.thresholds.isEmpty {
                Text("No SLA gates configured. Add rules to fail runs automatically on regressions.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
            } else {
                VStack(spacing: 5) {
                    ForEach($config.thresholds) { $rule in
                        HStack(spacing: 5) {
                            Toggle("", isOn: $rule.isEnabled)
                                .toggleStyle(.checkbox)
                                .labelsHidden()

                            Picker("", selection: $rule.metric) {
                                ForEach(APILoadThresholdMetric.allCases) { m in
                                    Text(m.displayName).tag(m)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 98)

                            Picker("", selection: $rule.op) {
                                ForEach(APILoadThresholdOperator.allCases) { op in
                                    Text(op.rawValue).tag(op)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 44)

                            TextField("", value: $rule.targetValue, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(width: 54)

                            Text(rule.metric.unit)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)

                            Spacer(minLength: 0)

                            Button {
                                config.thresholds.removeAll { $0.id == rule.id }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(CeptraTheme.border, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private var advancedEngineSection: some View {
        DisclosureGroup(isExpanded: $showAdvancedOptions) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Connection Pooling")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    Picker("", selection: $config.connectionMode) {
                        ForEach(APILoadConnectionMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    Text(config.connectionMode.hint)
                        .font(.system(size: 10))
                        .foregroundStyle(CeptraTheme.textMuted)
                }

                Toggle("Execute pm.* Pre/Post Scripts", isOn: $config.runScripts)
                    .font(.system(size: 11))
                Toggle("Evaluate Request Assertions", isOn: $config.runAssertions)
                    .font(.system(size: 11))
                Toggle("Follow HTTP Redirects", isOn: $config.followRedirects)
                    .font(.system(size: 11))

                HStack {
                    Text("Request Timeout (s)")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    Spacer()
                    TextField("", value: $config.timeoutSeconds, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 60)
                }

                Divider()

                // CSV / JSON Iteration Data File
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Data File (pm.iterationData)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                        Spacer()
                        if config.dataFilePath != nil {
                            Button("Clear") {
                                config.dataFilePath = nil
                                parsedDataInfo = nil
                                dataFileError = nil
                            }
                            .font(.system(size: 10))
                            .buttonStyle(.plain)
                            .foregroundStyle(CeptraTheme.failure)
                        }
                    }

                    Button {
                        chooseIterationDataFile()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "tablecells")
                                .font(.system(size: 10.5))
                            Text(config.dataFilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Select CSV or JSON data file…")
                                .font(.system(size: 11))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                        }
                        .foregroundStyle(CeptraTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if let info = parsedDataInfo {
                        Text("\(info.format) · \(info.rows) rows · cols: \(info.columns.prefix(4).joined(separator: ", "))\(info.columns.count > 4 ? "…" : "")")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(CeptraTheme.success)

                        Picker("Distribution", selection: $config.dataDistribution) {
                            ForEach(APILoadDataDistribution.allCases) { d in
                                Text(d.displayName).tag(d)
                            }
                        }
                        .font(.system(size: 11))
                    } else if let err = dataFileError {
                        Text(err)
                            .font(.system(size: 10))
                            .foregroundStyle(CeptraTheme.failure)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            sectionLabel("ENGINE & DATA FILE", icon: "cpu")
        }
    }

    // MARK: - Left Rail: History Tab

    private var historyRailBody: some View {
        VStack(spacing: 0) {
            if filteredHistory.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "clock.badge.questionmark")
                        .font(.system(size: 28))
                        .foregroundStyle(CeptraTheme.textMuted.opacity(0.6))
                    Text("No Load Runs Yet")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    Text("Configure a load profile and run your first test to track RPS & P95 trends over time.")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    Spacer()
                }
            } else {
                HStack {
                    Text("\(filteredHistory.count) SAVED RUNS")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Spacer()
                    Button("Clear All") {
                        appState.clearAPILoadTestHistory(forCollectionID: scopedCollectionID)
                        selectedRunID = nil
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filteredHistory) { run in
                            historyRowCard(run)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func historyRowCard(_ run: APILoadTestSummary) -> some View {
        let isSelected = activeSummary?.id == run.id && !appState.isAPILoadTestRunning
        let isBaseline = customBaselineID == run.id
        let stripeColor: Color = run.wasAborted ? CeptraTheme.warning : (run.allThresholdsPassed ? CeptraTheme.success : CeptraTheme.failure)

        return Button {
            selectedRunID = run.id
            appState.apiSelectedLoadTestSummary = run
        } label: {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(stripeColor)
                    .frame(width: 3)
                    .padding(.vertical, 5)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(run.targetName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(run.config.profile.displayName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.cyan)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())
                    }

                    HStack(spacing: 8) {
                        Text("\(String(format: "%.1f", run.averageRPS)) rps")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        Text("P95 \(String(format: "%.0f", run.p95Ms))ms")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textSecondary)
                        Text("\(String(format: "%.1f%%", run.errorRatePercent)) err")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(run.errorCount > 0 ? CeptraTheme.failure : CeptraTheme.success)
                        Spacer()
                    }

                    HStack(spacing: 6) {
                        Text(run.startedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 9.5))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Text("· \(run.peakActiveVUs) VUs · \(String(format: "%.0fs", run.durationSeconds))")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Spacer()
                        if isBaseline {
                            Text("BASELINE")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(CeptraTheme.violet)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(CeptraTheme.violet.opacity(0.15), in: Capsule())
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
            }
            .background(
                isSelected ? CeptraTheme.activeBG : CeptraTheme.panelBG,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? CeptraTheme.accent.opacity(0.65) : CeptraTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Compare as Baseline") {
                customBaselineID = run.id
            }
            Button("Load Configuration into Editor") {
                config = run.config
                selectedTarget = run.target
                leftTab = .configure
            }
            Button("Re-run with Same Config") {
                config = run.config
                selectedTarget = run.target
                appState.startAPILoadTest(target: run.target, config: run.config)
            }
            Divider()
            Button("Delete Run", role: .destructive) {
                if customBaselineID == run.id { customBaselineID = nil }
                appState.deleteAPILoadTestSummary(id: run.id)
            }
        }
    }

    // MARK: - Right Telemetry & Report Stage

    @ViewBuilder
    private var rightTelemetryStage: some View {
        if appState.isAPILoadTestRunning {
            if let snap = appState.apiActiveLoadSnapshot {
                liveTelemetryStage(snap)
            } else {
                startingPlaceholderView
            }
        } else if let summary = activeSummary {
            completedReportStage(summary)
        } else {
            emptyReadyStage
        }
    }

    private var startingPlaceholderView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text("Spinning up Virtual Users & Connection Pool…")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(CeptraTheme.textPrimary)
            Text("\(config.profile.displayName) · \(config.virtualUsers) VUs · \(config.durationSeconds)s")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(CeptraTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyReadyStage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(CeptraTheme.cyan.opacity(0.14))
                            .frame(width: 44, height: 44)
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(CeptraTheme.cyan)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ready to Stress-Test Your API")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        Text("Zero-dependency native Swift engine with real-time Swift Charts, pooled URLSessions, SLA gates, pm.* scripts, CSV/JSON iterationData, and Grafana k6 export.")
                            .font(.system(size: 12))
                            .foregroundStyle(CeptraTheme.textSecondary)
                    }
                }

                // Quick-Start Presets
                VStack(alignment: .leading, spacing: 8) {
                    Text("QUICK PRESETS")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(CeptraTheme.textMuted)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        presetCard(
                            title: "Smoke Check",
                            subtitle: "5 VUs · 10s · Fixed",
                            detail: "Fast sanity check for concurrency regressions & auth isolation.",
                            icon: "flame",
                            tint: CeptraTheme.success
                        ) {
                            config.profile = .fixed
                            config.virtualUsers = 5
                            config.durationSeconds = 10
                        }
                        presetCard(
                            title: "Standard Load",
                            subtitle: "25 VUs · 30s · Ramp-Up",
                            detail: "Gradually builds realistic traffic and validates P95 < 500ms.",
                            icon: "chart.line.uptrend.xyaxis",
                            tint: CeptraTheme.cyan
                        ) {
                            config.profile = .rampUp
                            config.initialVirtualUsers = 3
                            config.virtualUsers = 25
                            config.durationSeconds = 30
                            config.rampDurationSeconds = 10
                        }
                        presetCard(
                            title: "Spike Resilience",
                            subtitle: "5 → 100 VUs · 30s · Spike",
                            detail: "Tests sudden flash-crowd bursts and recovery latency.",
                            icon: "bolt.fill",
                            tint: CeptraTheme.accentWarm
                        ) {
                            config.profile = .spike
                            config.initialVirtualUsers = 5
                            config.virtualUsers = 100
                            config.durationSeconds = 30
                            config.spikeStartSeconds = 8
                            config.spikeDurationSeconds = 10
                        }
                        presetCard(
                            title: "Target Throughput",
                            subtitle: "100 req/s · 30s · Open Model",
                            detail: "Fires at fixed arrival rate to catch saturation without coordinated omission.",
                            icon: "speedometer",
                            tint: CeptraTheme.violet
                        ) {
                            config.profile = .constantArrivalRate
                            config.targetRPS = 100
                            config.virtualUsers = 80
                            config.durationSeconds = 30
                        }
                    }
                }

                // Live k6 Script Preview even before first run
                if let target = effectiveTarget,
                   let col = appState.apiCollections.first(where: { $0.id == target.collectionID }) {
                    let generated = APICodeGenerator.generateK6LoadTestScript(
                        for: col,
                        target: target,
                        environment: appState.effectiveAPIEnvironment(for: col).environment,
                        config: config
                    )
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("GENERATED K6 CI/CD EQUIVALENT (\(generated.suggestedFileName))")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(CeptraTheme.textMuted)
                            Spacer()
                            Button("Copy k6") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(generated.content, forType: .string)
                                copiedK6Feedback = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedK6Feedback = false }
                            }
                            .font(.system(size: 11, weight: .medium))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        APISyntaxCodeEditor(
                            text: .constant(generated.content),
                            language: .javascript,
                            isEditable: false,
                            fontSize: 11.5,
                            highlightTemplates: false
                        )
                        .frame(height: 210)
                    }
                }
            }
            .padding(22)
        }
    }

    private func presetCard(
        title: String,
        subtitle: String,
        detail: String,
        icon: String,
        tint: Color,
        apply: @escaping () -> Void
    ) -> some View {
        Button {
            apply()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    Spacer()
                }
                Text(subtitle)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Running Stage

    private func liveTelemetryStage(_ snap: APILoadTestSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Live Header + Progress Bar
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(CeptraTheme.cyan)
                                .frame(width: 8, height: 8)
                            Text("RUNNING")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(CeptraTheme.cyan)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(CeptraTheme.cyan.opacity(0.14), in: Capsule())

                        Text(snap.targetName)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                            .lineLimit(1)

                        Spacer()

                        Text("\(String(format: "%.1fs", snap.elapsedSeconds)) / \(snap.config.durationSeconds)s")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textSecondary)

                        Button {
                            appState.stopAPILoadTest()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.failure)
                        .controlSize(.small)
                    }

                    ProgressView(value: snap.progress)
                        .tint(CeptraTheme.cyan)
                }

                if let warning = snap.fdLimitWarning {
                    warningBanner(warning)
                }

                kpiStrip(
                    avgRPS: snap.averageRPS,
                    secondaryRPSLabel: "Now \(String(format: "%.1f", snap.currentRPS)) req/s",
                    p95Ms: snap.p95Ms,
                    avgMs: snap.avgMs,
                    p99Ms: snap.p99Ms,
                    errorRate: snap.errorRatePercent,
                    errorCount: snap.errorCount,
                    totalRequests: snap.totalRequests,
                    vusLabel: "\(snap.activeVUs) active VUs",
                    bytes: snap.totalBytesReceived,
                    bytesPerSec: Double(snap.totalBytesReceived) / max(0.1, snap.elapsedSeconds)
                )

                if !snap.thresholdEvaluations.isEmpty {
                    thresholdPillsRow(snap.thresholdEvaluations)
                }

                dualChartsSection(
                    buckets: snap.timeBuckets,
                    p95ThresholdMs: snap.config.thresholds.first(where: { $0.isEnabled && $0.metric == .p95Ms })?.targetValue
                )

                detailTabsSection(
                    endpoints: snap.endpointMetrics,
                    distribution: snap.distributionBuckets,
                    statusCounts: snap.statusCodeCounts,
                    failures: snap.failureSamples,
                    k6Target: effectiveTarget,
                    k6Config: snap.config
                )
            }
            .padding(16)
        }
    }

    // MARK: - Completed Load Run Stage

    private func completedReportStage(_ summary: APILoadTestSummary) -> some View {
        let diff = effectiveBaseline.map { APILoadTestAnalytics.diff(current: summary, baseline: $0) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header Bar
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            slaBadge(summary: summary)
                            Text(summary.targetName)
                                .font(.system(size: 15.5, weight: .bold))
                                .foregroundStyle(CeptraTheme.textPrimary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            metaPill(summary.config.profile.displayName, color: CeptraTheme.cyan)
                            metaPill("\(summary.peakActiveVUs) peak VUs", color: CeptraTheme.violet)
                            metaPill(String(format: "%.1fs", summary.durationSeconds), color: CeptraTheme.textSecondary)
                            if let env = summary.environmentName {
                                metaPill(env, color: CeptraTheme.accent)
                            }
                            Text(summary.startedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 10.5))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            config = summary.config
                            selectedTarget = summary.target
                            appState.startAPILoadTest(target: summary.target, config: summary.config)
                        } label: {
                            Label("Re-run", systemImage: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                        .controlSize(.small)

                        Menu {
                            Button {
                                appState.exportAPILoadTestHTML(summary, baseline: effectiveBaseline)
                            } label: {
                                Label("Export HTML Report", systemImage: "doc.richtext")
                            }
                            Button {
                                appState.exportAPILoadTestCSV(summary)
                            } label: {
                                Label("Export CSV Data", systemImage: "tablecells")
                            }
                            Button {
                                appState.exportAPILoadTestK6Script(target: summary.target, config: summary.config)
                            } label: {
                                Label("Export Grafana k6 Script (.js)", systemImage: "terminal")
                            }
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)

                        Button {
                            appState.deleteAPILoadTestSummary(id: summary.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Delete this load test run")
                    }
                }

                if let warning = summary.fdLimitWarning {
                    warningBanner(warning)
                }

                if let diff {
                    baselineDiffBanner(diff: diff)
                }

                kpiStrip(
                    avgRPS: summary.averageRPS,
                    secondaryRPSLabel: "Peak \(String(format: "%.1f", summary.peakRPS)) req/s",
                    p95Ms: summary.p95Ms,
                    avgMs: summary.avgMs,
                    p99Ms: summary.p99Ms,
                    errorRate: summary.errorRatePercent,
                    errorCount: summary.errorCount,
                    totalRequests: summary.totalRequests,
                    vusLabel: "\(summary.successCount) passed · \(summary.peakActiveVUs) VUs",
                    bytes: summary.totalBytesReceived,
                    bytesPerSec: summary.bytesPerSecond
                )

                if !summary.thresholdEvaluations.isEmpty {
                    thresholdPillsRow(summary.thresholdEvaluations)
                }

                dualChartsSection(
                    buckets: summary.timeBuckets,
                    p95ThresholdMs: summary.config.thresholds.first(where: { $0.isEnabled && $0.metric == .p95Ms })?.targetValue
                )

                detailTabsSection(
                    endpoints: summary.endpointMetrics,
                    distribution: summary.distributionBuckets,
                    statusCounts: summary.statusCodeCounts,
                    failures: summary.failureSamples,
                    k6Target: summary.target,
                    k6Config: summary.config
                )
            }
            .padding(16)
        }
    }

    // MARK: - KPI Strip, SLA Pills & Baseline Diff

    private func kpiStrip(
        avgRPS: Double,
        secondaryRPSLabel: String,
        p95Ms: Double,
        avgMs: Double,
        p99Ms: Double,
        errorRate: Double,
        errorCount: Int,
        totalRequests: Int,
        vusLabel: String,
        bytes: Int64,
        bytesPerSec: Double
    ) -> some View {
        HStack(spacing: 10) {
            kpiCard(
                title: "THROUGHPUT",
                value: String(format: "%.1f", avgRPS),
                unit: "req/s",
                subtitle: secondaryRPSLabel,
                tint: CeptraTheme.cyan
            )
            kpiCard(
                title: "P95 LATENCY",
                value: String(format: "%.0f", p95Ms),
                unit: "ms",
                subtitle: "Avg \(String(format: "%.0f", avgMs))ms · P99 \(String(format: "%.0f", p99Ms))ms",
                tint: CeptraTheme.accent
            )
            kpiCard(
                title: "ERROR RATE",
                value: String(format: "%.2f", errorRate),
                unit: "%",
                subtitle: "\(errorCount) errors / \(totalRequests)",
                tint: errorCount > 0 ? CeptraTheme.failure : CeptraTheme.success
            )
            kpiCard(
                title: "REQUESTS",
                value: formatCompactInt(totalRequests),
                unit: "",
                subtitle: vusLabel,
                tint: CeptraTheme.violet
            )
            kpiCard(
                title: "TRANSFER",
                value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary),
                unit: "",
                subtitle: "\(ByteCountFormatter.string(fromByteCount: Int64(bytesPerSec), countStyle: .binary))/s",
                tint: CeptraTheme.accentWarm
            )
        }
    }

    private func kpiCard(title: String, value: String, unit: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(CeptraTheme.textMuted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textSecondary)
                }
            }
            Text(subtitle)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(CeptraTheme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1)
        )
    }

    private func thresholdPillsRow(_ evaluations: [APILoadThresholdEvaluation]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(evaluations) { ev in
                    let tint = ev.passed ? CeptraTheme.success : CeptraTheme.failure
                    HStack(spacing: 6) {
                        Image(systemName: ev.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(tint)
                        Text(ev.threshold.displayExpression)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        Text("actual \(ev.formattedActual)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(tint)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(tint.opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
                }
            }
        }
    }

    private func baselineDiffBanner(diff: APILoadTestDiff) -> some View {
        let p95Color: Color = diff.p95DeltaMs > 5 ? CeptraTheme.failure : (diff.p95DeltaMs < -5 ? CeptraTheme.success : CeptraTheme.textSecondary)
        let rpsColor: Color = diff.rpsDeltaPercent > 5 ? CeptraTheme.success : (diff.rpsDeltaPercent < -5 ? CeptraTheme.failure : CeptraTheme.textSecondary)
        let errColor: Color = diff.errorRateDeltaPercent > 0.2 ? CeptraTheme.failure : (diff.errorRateDeltaPercent < -0.2 ? CeptraTheme.success : CeptraTheme.textSecondary)

        return HStack(spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(CeptraTheme.violet)
                Text("vs. Baseline (\(diff.baselineStartedAt.formatted(date: .abbreviated, time: .shortened)))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)
            }

            diffChip(label: "RPS", value: String(format: "%+.1f%%", diff.rpsDeltaPercent), color: rpsColor)
            diffChip(label: "P95", value: String(format: "%+.0fms (%+.1f%%)", diff.p95DeltaMs, diff.p95DeltaPercent), color: p95Color)
            diffChip(label: "Err", value: String(format: "%+.2f%%", diff.errorRateDeltaPercent), color: errColor)

            Spacer()

            if customBaselineID != nil {
                Button("Auto Baseline") { customBaselineID = nil }
                    .font(.system(size: 10.5))
                    .buttonStyle(.plain)
                    .foregroundStyle(CeptraTheme.textMuted)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(CeptraTheme.violet.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(CeptraTheme.violet.opacity(0.28), lineWidth: 1)
        )
    }

    private func diffChip(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(CeptraTheme.textMuted)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
    }

    private func warningBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CeptraTheme.warning)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(CeptraTheme.textPrimary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(CeptraTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CeptraTheme.warning.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Dual Swift Charts (Throughput & Latency Percentiles)

    private func dualChartsSection(buckets: [APILoadTimeBucket], p95ThresholdMs: Double?) -> some View {
        HStack(spacing: 12) {
            // Chart 1: RPS, Active VUs & Errors
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("Throughput & Concurrency")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    Spacer()
                    legendDot("RPS", color: CeptraTheme.cyan)
                    legendDot("VUs", color: CeptraTheme.violet)
                    legendDot("Errors", color: CeptraTheme.failure)
                }

                if buckets.isEmpty {
                    chartEmptyPlaceholder
                } else {
                    Chart {
                        ForEach(buckets) { b in
                            AreaMark(
                                x: .value("Sec", b.secondOffset),
                                y: .value("RPS", b.rps),
                                series: .value("Series", "RPS")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [CeptraTheme.cyan.opacity(0.30), CeptraTheme.cyan.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                            LineMark(
                                x: .value("Sec", b.secondOffset),
                                y: .value("RPS", b.rps),
                                series: .value("Series", "RPS")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(CeptraTheme.cyan)
                            .lineStyle(StrokeStyle(lineWidth: 2))

                            LineMark(
                                x: .value("Sec", b.secondOffset),
                                y: .value("VUs", Double(b.activeVUs)),
                                series: .value("Series", "VUs")
                            )
                            .interpolationMethod(.stepEnd)
                            .foregroundStyle(CeptraTheme.violet)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))

                            if b.errorCount > 0 {
                                BarMark(
                                    x: .value("Sec", b.secondOffset),
                                    y: .value("Errors", Double(b.errorCount))
                                )
                                .foregroundStyle(CeptraTheme.failure.opacity(0.8))
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { val in
                            AxisGridLine().foregroundStyle(CeptraTheme.border.opacity(0.4))
                            AxisValueLabel {
                                if let s = val.as(Int.self) {
                                    Text("\(s)s")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine().foregroundStyle(CeptraTheme.border.opacity(0.4))
                            AxisValueLabel()
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                    }
                    .frame(height: 185)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1))

            // Chart 2: Response Time Percentiles
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text("Latency Percentiles (ms)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    Spacer()
                    legendDot("P50", color: CeptraTheme.success)
                    legendDot("P95", color: CeptraTheme.accent)
                    legendDot("P99", color: CeptraTheme.accentWarm)
                }

                if buckets.isEmpty {
                    chartEmptyPlaceholder
                } else {
                    Chart {
                        ForEach(buckets) { b in
                            LineMark(
                                x: .value("Sec", b.secondOffset),
                                y: .value("P50", b.p50LatencyMs),
                                series: .value("Metric", "P50")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(CeptraTheme.success)
                            .lineStyle(StrokeStyle(lineWidth: 1.6))

                            LineMark(
                                x: .value("Sec", b.secondOffset),
                                y: .value("P95", b.p95LatencyMs),
                                series: .value("Metric", "P95")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(CeptraTheme.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2.2))

                            LineMark(
                                x: .value("Sec", b.secondOffset),
                                y: .value("P99", b.p99LatencyMs),
                                series: .value("Metric", "P99")
                            )
                            .interpolationMethod(.monotone)
                            .foregroundStyle(CeptraTheme.accentWarm.opacity(0.9))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                        }

                        if let threshold = p95ThresholdMs {
                            RuleMark(y: .value("SLA P95", threshold))
                                .foregroundStyle(CeptraTheme.failure.opacity(0.75))
                                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                                .annotation(position: .top, alignment: .trailing) {
                                    Text("SLA \(Int(threshold))ms")
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.failure)
                                }
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { val in
                            AxisGridLine().foregroundStyle(CeptraTheme.border.opacity(0.4))
                            AxisValueLabel {
                                if let s = val.as(Int.self) {
                                    Text("\(s)s")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine().foregroundStyle(CeptraTheme.border.opacity(0.4))
                            AxisValueLabel()
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                    }
                    .frame(height: 185)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1))
        }
    }

    private var chartEmptyPlaceholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 20))
                .foregroundStyle(CeptraTheme.textMuted.opacity(0.5))
            Text("Collecting samples…")
                .font(.system(size: 11))
                .foregroundStyle(CeptraTheme.textMuted)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 185)
    }

    // MARK: - Detail Tabs (Endpoints / Distribution & Status / Errors / k6 Script)

    private func detailTabsSection(
        endpoints: [APILoadEndpointMetrics],
        distribution: [APILoadHistogramBucket],
        statusCounts: [Int: Int],
        failures: [APILoadFailureSample],
        k6Target: APILoadTestTarget?,
        k6Config: APILoadTestConfig
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Tab Bar
            HStack(spacing: 4) {
                ForEach(DetailTab.allCases) { tab in
                    let isSelected = detailTab == tab
                    let badge: String? = {
                        switch tab {
                        case .endpoints: return "\(endpoints.count)"
                        case .errors: return failures.isEmpty ? nil : "\(failures.count)"
                        default: return nil
                        }
                    }()
                    Button {
                        detailTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            if let badge {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(tab == .errors ? CeptraTheme.failure : (isSelected ? CeptraTheme.cyan : CeptraTheme.textMuted))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        (tab == .errors ? CeptraTheme.failure : CeptraTheme.hoverBG).opacity(tab == .errors ? 0.14 : 1),
                                        in: Capsule()
                                    )
                            }
                        }
                        .foregroundStyle(isSelected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isSelected ? CeptraTheme.hoverBG : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if detailTab == .endpoints && endpoints.count > 1 {
                    Picker("Sort", selection: $endpointSort) {
                        ForEach(EndpointSort.allCases) { s in
                            Text(s.rawValue).tag(s)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            // Tab Body
            Group {
                switch detailTab {
                case .endpoints:
                    endpointsTable(endpoints)
                case .distribution:
                    distributionAndStatusView(distribution: distribution, statusCounts: statusCounts)
                case .errors:
                    errorsListView(failures)
                case .k6Script:
                    k6ScriptPreviewTab(target: k6Target, config: k6Config)
                }
            }
            .padding(12)
        }
        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(CeptraTheme.specularRimGradient, lineWidth: 1))
    }

    private func endpointsTable(_ endpoints: [APILoadEndpointMetrics]) -> some View {
        let sorted: [APILoadEndpointMetrics] = {
            switch endpointSort {
            case .executionOrder: return endpoints
            case .slowestP95: return endpoints.sorted { $0.p95Ms > $1.p95Ms }
            case .mostErrors: return endpoints.sorted { $0.errorCount > $1.errorCount }
            case .highestRPS: return endpoints.sorted { $0.rps > $1.rps }
            }
        }()
        let maxGlobalLatency = max(1.0, Double(sorted.map(\.maxMs).max() ?? 1))

        return VStack(spacing: 0) {
            // Header Row
            HStack(spacing: 8) {
                Text("ENDPOINT")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("REQS").frame(width: 54, alignment: .trailing)
                Text("RPS").frame(width: 54, alignment: .trailing)
                Text("ERR %").frame(width: 54, alignment: .trailing)
                Text("AVG").frame(width: 56, alignment: .trailing)
                Text("P50").frame(width: 56, alignment: .trailing)
                Text("P95").frame(width: 58, alignment: .trailing)
                Text("P99").frame(width: 58, alignment: .trailing)
                Text("MAX").frame(width: 56, alignment: .trailing)
                Text("SPREAD").frame(width: 84, alignment: .leading)
            }
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(CeptraTheme.textMuted)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            if sorted.isEmpty {
                Text("No endpoint metrics recorded yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .padding(.vertical, 24)
            } else {
                ForEach(sorted) { ep in
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Text(ep.method.rawValue)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(methodColor(ep.method))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(methodColor(ep.method).opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(ep.requestName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textPrimary)
                                    .lineLimit(1)
                                if !ep.folderPath.isEmpty {
                                    Text(ep.folderPath)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text("\(ep.totalRequests)")
                            .frame(width: 54, alignment: .trailing)
                        Text(String(format: "%.1f", ep.rps))
                            .frame(width: 54, alignment: .trailing)
                        Text(String(format: "%.1f%%", ep.errorRatePercent))
                            .foregroundStyle(ep.errorCount > 0 ? CeptraTheme.failure : CeptraTheme.success)
                            .frame(width: 54, alignment: .trailing)
                        Text("\(Int(ep.avgMs.rounded()))ms")
                            .frame(width: 56, alignment: .trailing)
                        Text("\(Int(ep.p50Ms.rounded()))ms")
                            .frame(width: 56, alignment: .trailing)
                        Text("\(Int(ep.p95Ms.rounded()))ms")
                            .fontWeight(.semibold)
                            .foregroundStyle(CeptraTheme.accent)
                            .frame(width: 58, alignment: .trailing)
                        Text("\(Int(ep.p99Ms.rounded()))ms")
                            .foregroundStyle(CeptraTheme.accentWarm)
                            .frame(width: 58, alignment: .trailing)
                        Text("\(ep.maxMs)ms")
                            .foregroundStyle(CeptraTheme.textMuted)
                            .frame(width: 56, alignment: .trailing)

                        // Proportional P50/P95/Max inline bar
                        GeometryReader { geo in
                            let w = geo.size.width
                            let maxFrac = min(1.0, Double(ep.maxMs) / maxGlobalLatency)
                            let p95Frac = min(maxFrac, ep.p95Ms / maxGlobalLatency)
                            let p50Frac = min(p95Frac, ep.p50Ms / maxGlobalLatency)
                            ZStack(alignment: .leading) {
                                Capsule().fill(CeptraTheme.hoverBG).frame(height: 6)
                                Capsule().fill(CeptraTheme.accentWarm.opacity(0.45)).frame(width: max(2, w * maxFrac), height: 6)
                                Capsule().fill(CeptraTheme.accent.opacity(0.85)).frame(width: max(2, w * p95Frac), height: 6)
                                Capsule().fill(CeptraTheme.success).frame(width: max(2, w * p50Frac), height: 6)
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .frame(width: 84, height: 14)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(CeptraTheme.border.opacity(0.5)).frame(height: 1)
                    }
                }
            }
        }
    }

    private func distributionAndStatusView(
        distribution: [APILoadHistogramBucket],
        statusCounts: [Int: Int]
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // Latency Histogram Bar Chart
            VStack(alignment: .leading, spacing: 8) {
                Text("Latency Distribution Histogram")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)

                if distribution.isEmpty {
                    Text("No completed samples.")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    Chart(distribution) { bucket in
                        BarMark(
                            x: .value("Range", bucket.label),
                            y: .value("Count", bucket.count)
                        )
                        .foregroundStyle(
                            bucket.lowerMs >= 1000
                                ? CeptraTheme.accentWarm
                                : (bucket.lowerMs >= 500 ? CeptraTheme.accent : CeptraTheme.cyan)
                        )
                        .cornerRadius(4)
                    }
                    .chartXAxis {
                        AxisMarks { _ in
                            AxisValueLabel()
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine().foregroundStyle(CeptraTheme.border.opacity(0.4))
                            AxisValueLabel()
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                    }
                    .frame(height: 165)
                }
            }
            .frame(maxWidth: .infinity)

            // Status Code Breakdown
            VStack(alignment: .leading, spacing: 8) {
                Text("HTTP Status & Network Breakdown")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)

                let total = max(1, statusCounts.values.reduce(0, +))
                let sortedCodes = statusCounts.keys.sorted()

                if sortedCodes.isEmpty {
                    Text("No responses yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                } else {
                    VStack(spacing: 6) {
                        ForEach(sortedCodes, id: \.self) { code in
                            let count = statusCounts[code] ?? 0
                            let pct = (Double(count) / Double(total)) * 100.0
                            let color = statusColor(code)
                            let label = code == 0 ? "NET / TIMEOUT" : "HTTP \(code)"
                            HStack(spacing: 8) {
                                Text(label)
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(color)
                                    .frame(width: 96, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(CeptraTheme.hoverBG).frame(height: 7)
                                        Capsule().fill(color).frame(width: max(3, geo.size.width * (pct / 100.0)), height: 7)
                                    }
                                    .frame(maxHeight: .infinity)
                                }
                                .frame(height: 14)
                                Text("\(count) (\(String(format: "%.1f%%", pct)))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                    .frame(width: 98, alignment: .trailing)
                            }
                        }
                    }
                }
            }
            .frame(width: 310)
        }
    }

    private func errorsListView(_ failures: [APILoadFailureSample]) -> some View {
        Group {
            if failures.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(CeptraTheme.success)
                    Text("Zero errors recorded in this load test.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CeptraTheme.textPrimary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Showing latest \(failures.count) captured failure samples (bounded for low memory overhead).")
                        .font(.system(size: 10.5))
                        .foregroundStyle(CeptraTheme.textMuted)

                    ForEach(failures.reversed()) { sample in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text(sample.method.rawValue)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(methodColor(sample.method))
                                Text(sample.requestName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textPrimary)
                                if let code = sample.statusCode {
                                    Text("HTTP \(code)")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.failure)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(CeptraTheme.failure.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                                Text("\(sample.durationMs) ms · \(sample.timestamp.formatted(date: .omitted, time: .standard))")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            Text(sample.errorMessage)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(CeptraTheme.failure)
                            Text(sample.resolvedURL)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let snippet = sample.responseSnippet, !snippet.isEmpty {
                                Text(snippet)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                    .lineLimit(3)
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(CeptraTheme.canvasBG, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                        }
                        .padding(9)
                        .background(CeptraTheme.failure.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(CeptraTheme.failure.opacity(0.22), lineWidth: 1))
                    }
                }
            }
        }
    }

    private func k6ScriptPreviewTab(target: APILoadTestTarget?, config k6Config: APILoadTestConfig) -> some View {
        Group {
            if let target, let col = appState.apiCollections.first(where: { $0.id == target.collectionID }) {
                let generated = APICodeGenerator.generateK6LoadTestScript(
                    for: col,
                    target: target,
                    environment: appState.effectiveAPIEnvironment(for: col).environment,
                    config: k6Config
                )
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(generated.suggestedFileName)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        Text("Run via: k6 run \(generated.suggestedFileName)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Spacer()
                        Button(copiedK6Feedback ? "Copied!" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(generated.content, forType: .string)
                            copiedK6Feedback = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedK6Feedback = false }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Save .js") {
                            appState.exportAPILoadTestK6Script(target: target, config: k6Config)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                        .controlSize(.small)
                    }

                    APISyntaxCodeEditor(
                        text: .constant(generated.content),
                        language: .javascript,
                        isEditable: false,
                        fontSize: 11.5,
                        highlightTemplates: false
                    )
                    .frame(height: 240)
                }
            } else {
                Text("Select a target collection or request to generate a k6 load test script.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
        }
    }

    // MARK: - Small Reusable Form & Badge Helpers

    private func sectionLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(CeptraTheme.cyan)
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(CeptraTheme.textMuted)
        }
    }

    private func numericIntRow(label: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CeptraTheme.textSecondary)
                Spacer()
                TextField("", value: value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 58)
                Text(unit)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .frame(width: 28, alignment: .leading)
            }
            Slider(
                value: Binding(
                    get: { Double(min(range.upperBound, max(range.lowerBound, value.wrappedValue))) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .tint(CeptraTheme.cyan)
        }
    }

    private func numericSliderRow(label: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CeptraTheme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(CeptraTheme.cyan)
            }
            Slider(value: value, in: range, step: step)
                .tint(CeptraTheme.cyan)
        }
    }

    private func compactNumberField(label: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(CeptraTheme.textMuted)
            TextField("", value: Binding(
                get: { value.wrappedValue },
                set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }
            ), format: .number)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))
        }
        .frame(maxWidth: .infinity)
    }

    private func slaBadge(summary: APILoadTestSummary) -> some View {
        let color: Color = summary.wasAborted ? CeptraTheme.warning : (summary.allThresholdsPassed ? CeptraTheme.success : CeptraTheme.failure)
        let text: String = summary.wasAborted ? "STOPPED" : (summary.allThresholdsPassed ? "SLA PASSED" : "SLA FAILED")
        return Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.4), lineWidth: 1))
    }

    private func metaPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func legendDot(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(CeptraTheme.textSecondary)
        }
    }

    private func methodColor(_ method: APIHTTPMethod) -> Color {
        switch method {
        case .get: return CeptraTheme.success
        case .post: return CeptraTheme.accent
        case .put, .patch: return CeptraTheme.accentWarm
        case .delete: return CeptraTheme.failure
        case .head, .options: return CeptraTheme.violet
        }
    }

    private func statusColor(_ code: Int) -> Color {
        if code == 0 { return CeptraTheme.failure }
        if (200...299).contains(code) { return CeptraTheme.success }
        if (300...399).contains(code) { return CeptraTheme.cyan }
        if (400...499).contains(code) { return CeptraTheme.warning }
        return CeptraTheme.failure
    }

    private func formatCompactInt(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000.0) }
        if n >= 10_000 { return String(format: "%.1fK", Double(n) / 1_000.0) }
        return "\(n)"
    }

    private func chooseIterationDataFile() {
        let panel = NSOpenPanel()
        panel.title = "Select CSV or JSON Data File for pm.iterationData"
        panel.allowedContentTypes = [.commaSeparatedText, .json, .plainText]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let root = appState.workspace?.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK, let url = panel.url {
            config.dataFilePath = url.path
            refreshParsedDataInfo()
        }
    }

    private func refreshParsedDataInfo() {
        guard let path = config.dataFilePath, !path.isEmpty else {
            parsedDataInfo = nil
            dataFileError = nil
            return
        }
        do {
            let parsed = try APILoadDataParser.parseFile(atPath: path)
            parsedDataInfo = (parsed.rows.count, parsed.columns, parsed.format)
            dataFileError = nil
        } catch {
            parsedDataInfo = nil
            dataFileError = error.localizedDescription
        }
    }
}
