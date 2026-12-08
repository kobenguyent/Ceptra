import AppKit
import CeptraCore
import SwiftUI

private struct APITabWidthPreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Horizontal draggable multi-tab rail for API Studio (requests, folders, and collections),
/// reusing `TabReorderEngine` for oscillation-free drag reordering, disambiguating parent hints,
/// per-tab running/status indicators, inline `+` tab creation, overflow switcher, and batch close actions.
struct APIStudioTabBar: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onRevealInSidebar: (APIStudioTabTarget) -> Void

    @State private var hoveredTabID: UUID?
    @State private var hoveredCloseID: UUID?
    @State private var tabWidths: [UUID: CGFloat] = [:]

    @State private var draggingTabID: UUID?
    @State private var dragOriginIndex: Int?
    @State private var dragTargetIndex: Int?
    @State private var dragTranslationX: CGFloat = 0

    @State private var settlingTabID: UUID?
    @State private var settlingOffsetX: CGFloat = 0
    @State private var settlingToken: UUID?

    private static let railCoordinateSpace = "APIStudioTabRail"
    private static let tabHeight: CGFloat = 34
    private static let tabSpacing: CGFloat = 0
    private static let dragActivationDistance: CGFloat = 5
    private static let fallbackTabWidth: CGFloat = 140

    private var orderedTabWidths: [Double] {
        appState.apiOpenTabs.map { Double(tabWidths[$0.id] ?? Self.fallbackTabWidth) }
    }

    private var indexByID: [UUID: Int] {
        Dictionary(uniqueKeysWithValues: appState.apiOpenTabs.enumerated().map { ($1.id, $0) })
    }

    private var dropSlotIndicatorRect: (minX: CGFloat, width: CGFloat)? {
        guard let draggingID = draggingTabID,
              let originIndex = dragOriginIndex,
              let targetIndex = dragTargetIndex,
              appState.apiOpenTabs.indices.contains(originIndex) else {
            return nil
        }
        let minX = TabReorderEngine.targetSlotMinX(
            originIndex: originIndex,
            targetIndex: targetIndex,
            widths: orderedTabWidths,
            spacing: Double(Self.tabSpacing)
        )
        let width = tabWidths[draggingID] ?? Self.fallbackTabWidth
        return (CGFloat(minX), width)
    }

    var body: some View {
        let tabs = appState.apiOpenTabs
        let currentIndexByID = indexByID
        let infos: [APIStudioTabDisplayInfo] = tabs.map { tab in
            APIStudioTabManager.displayInfo(for: tab.target, in: appState.apiCollections)
                ?? APIStudioTabDisplayInfo(title: "Untitled", relativePath: "Untitled", method: nil)
        }
        let parentHints = TabReorderEngine.disambiguatingParentHints(
            names: infos.map(\.title),
            relativePaths: infos.map(\.relativePath)
        )

        HStack(spacing: 0) {
            ScrollViewReader { scrollProxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .leading) {
                        if let slot = dropSlotIndicatorRect {
                            Rectangle()
                                .fill(CeptraTheme.accent.opacity(0.08))
                                .frame(width: slot.width, height: Self.tabHeight)
                                .offset(x: slot.minX)
                                .allowsHitTesting(false)
                                .zIndex(0)
                        }

                        HStack(spacing: Self.tabSpacing) {
                            ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, tab in
                                let info = infos[idx]
                                let hint = parentHints.indices.contains(idx) ? parentHints[idx] : nil
                                tabCell(
                                    for: tab,
                                    index: currentIndexByID[tab.id] ?? idx,
                                    info: info,
                                    parentHint: hint
                                )
                                .id(tab.id)
                            }

                            Button {
                                appState.openNewAPIRequestTab()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                    .frame(width: 28, height: Self.tabHeight)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("New Request Tab (⌘T)")
                        }
                    }
                    .coordinateSpace(name: Self.railCoordinateSpace)
                }
                .onPreferenceChange(APITabWidthPreferenceKey.self) { widths in
                    if tabWidths != widths {
                        tabWidths = widths
                    }
                }
                .onChange(of: appState.apiActiveTabID) { _, newID in
                    guard let newID, draggingTabID == nil else { return }
                    withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                        scrollProxy.scrollTo(newID, anchor: .center)
                    }
                }
                .onChange(of: dragTargetIndex) { _, newTarget in
                    guard draggingTabID != nil,
                          let newTarget,
                          appState.apiOpenTabs.indices.contains(newTarget) else { return }
                    let anchorID = appState.apiOpenTabs[newTarget].id
                    withAnimation(CeptraMotion.resolve(CeptraMotion.micro, reduceMotion: reduceMotion)) {
                        scrollProxy.scrollTo(anchorID)
                    }
                }
            }
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .contextMenu {
                        emptyAreaContextMenu()
                    }
            )

            if tabs.count > 1 || !appState.apiRecentlyClosedTabs.isEmpty {
                HStack(spacing: 4) {
                    openTabsOverflowMenu(tabs: tabs, infos: infos, parentHints: parentHints)
                }
                .padding(.horizontal, 6)
                .overlay(alignment: .leading) {
                    Rectangle().fill(CeptraTheme.border).frame(width: 1)
                }
            }
        }
        .frame(height: Self.tabHeight)
        .background(CeptraTheme.sidebarBG)
        .overlay(alignment: .bottom) {
            Rectangle().fill(CeptraTheme.border).frame(height: 1)
        }
        .onChange(of: appState.apiOpenTabs.map(\.id)) { _, newIDs in
            if draggingTabID != nil {
                resetDragState()
            }
            if let settling = settlingTabID, !newIDs.contains(settling) {
                settlingTabID = nil
                settlingOffsetX = 0
                settlingToken = nil
            }
        }
    }

    @ViewBuilder
    private func tabCell(
        for tab: APIStudioTab,
        index: Int,
        info: APIStudioTabDisplayInfo,
        parentHint: String?
    ) -> some View {
        let isActive = tab.id == appState.apiActiveTabID
        let isDragged = draggingTabID == tab.id
        let isSettling = settlingTabID == tab.id
        let isAnyDragging = draggingTabID != nil
        let isHovered = !isAnyDragging && hoveredTabID == tab.id
        let isCloseHovered = !isAnyDragging && hoveredCloseID == tab.id

        let requestID = tab.target.requestID
        let isRunning = requestID.map { appState.isAPIRequestRunning($0) } ?? false
        let tabResult = requestID.flatMap { appState.apiResultsByRequestID[$0] }

        let siblingDisplacement: CGFloat = {
            guard let draggingID = draggingTabID,
                  let originIndex = dragOriginIndex,
                  let targetIndex = dragTargetIndex,
                  !isDragged else { return 0 }
            let draggedWidth = Double(tabWidths[draggingID] ?? Self.fallbackTabWidth)
            return CGFloat(TabReorderEngine.displacement(
                forOriginalIndex: index,
                originIndex: originIndex,
                targetIndex: targetIndex,
                draggedWidth: draggedWidth,
                spacing: Double(Self.tabSpacing)
            ))
        }()

        let horizontalOffset: CGFloat = isDragged ? dragTranslationX : (isSettling ? settlingOffsetX : siblingDisplacement)
        let tabZIndex: Double = isDragged ? 100 : (isSettling ? 50 : (isActive ? 10 : 1))

        HStack(spacing: 4) {
            HStack(spacing: 5.5) {
                if let method = info.method {
                    Text(shortMethodLabel(method))
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(methodColor(method))
                } else if case .folder = tab.target {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(CeptraTheme.accentWarm)
                } else {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(CeptraTheme.cyan)
                }

                Text(info.title)
                    .font(.system(size: 11.5, weight: (isActive || isDragged) ? .semibold : .medium))
                    .foregroundStyle(
                        (isActive || isDragged)
                            ? CeptraTheme.textPrimary
                            : (isHovered ? CeptraTheme.textPrimary.opacity(0.9) : CeptraTheme.textSecondary.opacity(0.88))
                    )
                    .lineLimit(1)

                if let parentHint {
                    Text(parentHint)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted.opacity(0.85))
                        .lineLimit(1)
                }

                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.6)
                        .frame(width: 10, height: 10)
                } else if let res = tabResult {
                    Circle()
                        .fill(statusDotColor(for: res))
                        .frame(width: 5.5, height: 5.5)
                        .help(statusDotTooltip(for: res))
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 2)
            .frame(height: Self.tabHeight)
            .contentShape(Rectangle())
            .help(appState.apiOpenTabs.count > 1 ? "\(info.relativePath) — Drag to reorder · Right-click for options" : "\(info.relativePath) — Right-click for options")
            .gesture(tabDragGesture(for: tab, index: index))

            Button {
                withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                    appState.closeAPITab(id: tab.id)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isCloseHovered ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                    .opacity(isActive || isHovered || isCloseHovered ? 1.0 : 0.45)
                    .frame(width: 18, height: 18)
                    .background(isCloseHovered ? CeptraTheme.hoverBG : Color.clear, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 6)
            .help("Close Tab (⌘W)")
            .onHover { hovering in
                hoveredCloseID = hovering ? tab.id : (hoveredCloseID == tab.id ? nil : hoveredCloseID)
            }
        }
        .background(isActive ? CeptraTheme.canvasBG : (isHovered ? CeptraTheme.hoverBG : Color.clear))
        .overlay(alignment: .top) {
            if isActive {
                Rectangle()
                    .fill(CeptraTheme.accent)
                    .frame(height: 2)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(CeptraTheme.border)
                .frame(width: 1)
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: APITabWidthPreferenceKey.self, value: [tab.id: geo.size.width])
            }
        )
        .offset(x: horizontalOffset)
        .scaleEffect(isDragged ? 1.015 : 1.0)
        .shadow(color: isDragged ? Color.black.opacity(0.22) : .clear, radius: isDragged ? 6 : 0, y: isDragged ? 2 : 0)
        .zIndex(tabZIndex)
        .animation(
            isDragged ? nil : CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion),
            value: siblingDisplacement
        )
        .onHover { hovering in
            hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
        }
        .contextMenu {
            tabContextMenu(for: tab, index: index)
        }
    }

    @ViewBuilder
    private func tabContextMenu(for tab: APIStudioTab, index: Int) -> some View {
        let total = appState.apiOpenTabs.count

        if case .request(let cid, let rid) = tab.target {
            Button("Duplicate Request in New Tab") {
                appState.duplicateAPIRequest(id: rid, inCollection: cid)
            }
        }
        Button("Reveal in Sidebar") {
            onRevealInSidebar(tab.target)
        }

        Divider()

        Button("Close Tab") {
            appState.closeAPITab(id: tab.id)
        }
        Button("Close Other Tabs") {
            appState.closeOtherAPITabs(keeping: tab.id)
        }
        .disabled(total < 2)

        Button("Close Tabs to the Right") {
            appState.closeAPITabsToRight(of: tab.id)
        }
        .disabled(index >= total - 1)

        Button("Close Tabs to the Left") {
            appState.closeAPITabsToLeft(of: tab.id)
        }
        .disabled(index <= 0)

        Button("Close All Tabs") {
            appState.closeAllAPITabs()
        }

        if !appState.apiRecentlyClosedTabs.isEmpty {
            Divider()
            Button("Reopen Closed Tab") {
                appState.reopenLastClosedAPITab()
            }
        }
    }

    @ViewBuilder
    private func emptyAreaContextMenu() -> some View {
        Button("New Request Tab") {
            appState.openNewAPIRequestTab()
        }
        if !appState.apiRecentlyClosedTabs.isEmpty {
            Button("Reopen Closed Tab") {
                appState.reopenLastClosedAPITab()
            }
        }
        if !appState.apiOpenTabs.isEmpty {
            Divider()
            Button("Close All Tabs") {
                appState.closeAllAPITabs()
            }
        }
    }

    private func openTabsOverflowMenu(
        tabs: [APIStudioTab],
        infos: [APIStudioTabDisplayInfo],
        parentHints: [String?]
    ) -> some View {
        Menu {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { idx, tab in
                let info = infos[idx]
                let hint = parentHints.indices.contains(idx) ? parentHints[idx] : nil
                let prefix = info.method.map { "\(shortMethodLabel($0))  " } ?? ""
                let suffix = hint.map { "  (\($0))" } ?? ""
                Button {
                    appState.activateAPITab(id: tab.id)
                } label: {
                    if tab.id == appState.apiActiveTabID {
                        Label("\(prefix)\(info.title)\(suffix)", systemImage: "checkmark")
                    } else {
                        Text("\(prefix)\(info.title)\(suffix)")
                    }
                }
            }

            Divider()

            Button("New Request Tab") {
                appState.openNewAPIRequestTab()
            }

            if !appState.apiRecentlyClosedTabs.isEmpty {
                Button("Reopen Closed Tab") {
                    appState.reopenLastClosedAPITab()
                }
            }

            if let activeID = appState.apiActiveTabID, tabs.count > 1 {
                Button("Close Other Tabs") {
                    appState.closeOtherAPITabs(keeping: activeID)
                }
            }

            if !tabs.isEmpty {
                Button("Close All Tabs") {
                    appState.closeAllAPITabs()
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text("\(tabs.count)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(CeptraTheme.textSecondary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textMuted)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(CeptraTheme.hoverBG.opacity(0.65), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch Open API Tabs (\(tabs.count))")
    }

    // MARK: - Drag Reordering

    private func tabDragGesture(for tab: APIStudioTab, index: Int) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.railCoordinateSpace))
            .onChanged { value in
                let dx = value.location.x - value.startLocation.x
                if draggingTabID != tab.id {
                    guard draggingTabID == nil,
                          appState.apiOpenTabs.count > 1,
                          abs(dx) >= Self.dragActivationDistance else { return }
                    settlingToken = nil
                    settlingTabID = nil
                    settlingOffsetX = 0
                    hoveredTabID = nil
                    hoveredCloseID = nil
                    draggingTabID = tab.id
                    dragOriginIndex = index
                    dragTargetIndex = index
                }

                guard let originIndex = dragOriginIndex, let currentTarget = dragTargetIndex else { return }
                let widths = orderedTabWidths
                let clampedX = TabReorderEngine.clampedTranslation(
                    rawTranslation: Double(dx),
                    originIndex: originIndex,
                    widths: widths,
                    spacing: Double(Self.tabSpacing)
                )
                dragTranslationX = CGFloat(clampedX)

                let nextTarget = TabReorderEngine.targetIndex(
                    forOriginIndex: originIndex,
                    currentTargetIndex: currentTarget,
                    translationX: clampedX,
                    widths: widths,
                    spacing: Double(Self.tabSpacing)
                )
                if nextTarget != currentTarget {
                    dragTargetIndex = nextTarget
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                }
            }
            .onEnded { value in
                if draggingTabID == tab.id {
                    commitTabDrag(for: tab)
                } else {
                    let dx = value.location.x - value.startLocation.x
                    let dy = value.location.y - value.startLocation.y
                    if abs(dx) < 16 && abs(dy) < 24 {
                        settlingToken = nil
                        settlingTabID = nil
                        settlingOffsetX = 0
                        withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                            appState.activateAPITab(id: tab.id)
                        }
                    }
                }
            }
    }

    private func commitTabDrag(for tab: APIStudioTab) {
        guard let originIndex = dragOriginIndex,
              let targetIndex = dragTargetIndex,
              appState.apiOpenTabs.indices.contains(originIndex) else {
            resetDragState()
            return
        }

        let widths = orderedTabWidths
        let originalSlots = TabReorderEngine.slotFrames(
            widths: widths,
            spacing: Double(Self.tabSpacing)
        )
        let currentVisualMinX = originalSlots[originIndex].minX + Double(dragTranslationX)
        let restingMinX = TabReorderEngine.targetSlotMinX(
            originIndex: originIndex,
            targetIndex: targetIndex,
            widths: widths,
            spacing: Double(Self.tabSpacing)
        )
        let remainingDelta = CGFloat(currentVisualMinX - restingMinX)

        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if targetIndex != originIndex {
                appState.moveAPITab(fromIndex: originIndex, toIndex: targetIndex)
            }
            draggingTabID = nil
            dragOriginIndex = nil
            dragTargetIndex = nil
            dragTranslationX = 0
            if abs(remainingDelta) > 0.5 {
                settlingTabID = tab.id
                settlingOffsetX = remainingDelta
            } else {
                settlingTabID = nil
                settlingOffsetX = 0
            }
        }

        if abs(remainingDelta) > 0.5 {
            let token = UUID()
            settlingToken = token
            withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                settlingOffsetX = 0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if settlingToken == token {
                    settlingTabID = nil
                    settlingToken = nil
                }
            }
        }
    }

    private func resetDragState() {
        draggingTabID = nil
        dragOriginIndex = nil
        dragTargetIndex = nil
        dragTranslationX = 0
    }

    // MARK: - Method & Status Styling

    private func shortMethodLabel(_ method: APIHTTPMethod) -> String {
        switch method {
        case .delete: return "DEL"
        case .options: return "OPT"
        default: return method.rawValue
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

    private func statusDotColor(for res: APIExecutionResult) -> Color {
        if res.isSkipped { return CeptraTheme.warning }
        if res.errorMessage != nil || !res.allAssertionsPassed { return CeptraTheme.failure }
        guard let code = res.statusCode else { return CeptraTheme.textMuted }
        if code < 300 { return CeptraTheme.success }
        if code < 400 { return CeptraTheme.cyan }
        if code < 500 { return CeptraTheme.warning }
        return CeptraTheme.failure
    }

    private func statusDotTooltip(for res: APIExecutionResult) -> String {
        if res.isSkipped { return "Last run: Skipped" }
        if let code = res.statusCode {
            return "Last run: \(code) \(res.statusText ?? "") (\(res.durationMs)ms)"
        }
        return res.errorMessage ?? "Last run failed"
    }
}
