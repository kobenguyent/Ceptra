import AppKit
import CeptraCore
import SwiftUI

struct APIStudioView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText: String = ""
    @State private var expandedCollectionIDs: Set<UUID> = []
    @State private var expandedFolderIDs: Set<UUID> = []

    @State private var activeRequestTab: RequestEditorTab = .params
    @State private var activeResponseTab: ResponseViewerTab = .body
    @State private var showCollectionRunnerPane: Bool = false
    @State private var prettyPrintResponse: Bool = true
    @State private var responseSearchQuery: String = ""
    @State private var selectedSnippetLang: APICodeSnippetLanguage = .curl

    @State private var showingEnvironmentSheet: Bool = false
    @State private var showingImportCurlSheet: Bool = false
    @State private var showingRunHistorySheet: Bool = false
    @State private var showingLoadTestSheet: Bool = false
    @State private var loadTestSheetInitialTarget: APILoadTestTarget? = nil
    @State private var showingVariablesPopover: Bool = false
    @State private var variablesPopoverInitialSearch: String = ""
    @State private var snippetDraftText: String = ""
    @State private var snippetDraftContextKey: String = ""
    @State private var snippetHasManualEdits: Bool = false
    @State private var renameTarget: RenameTarget? = nil
    @State private var renameDraft: String = ""

    @State private var sidebarWidth: CGFloat = 248
    @State private var sidebarDragStart: CGFloat = 248
    @State private var responseHeight: CGFloat = 260
    @State private var responseDragStart: CGFloat = 260

    enum RequestEditorTab: String, CaseIterable, Identifiable {
        case params = "Params"
        case auth = "Auth"
        case headers = "Headers"
        case body = "Body"
        case assertions = "Assertions"
        case extractors = "Extract Vars"
        case scripts = "Scripts"
        var id: String { rawValue }
    }

    enum ResponseViewerTab: String, CaseIterable, Identifiable {
        case body = "Body"
        case headers = "Headers"
        case cookies = "Cookies"
        case assertions = "Assertions"
        case console = "Console"
        case code = "Code"
        case history = "History"
        var id: String { rawValue }
    }

    enum RenameTarget: Identifiable {
        case collection(UUID, String)
        case folder(UUID, UUID, String)
        case request(UUID, String)

        var id: String {
            switch self {
            case .collection(let id, _): return "col-\(id)"
            case .folder(_, let id, _): return "fld-\(id)"
            case .request(let id, _): return "req-\(id)"
            }
        }

        var currentName: String {
            switch self {
            case .collection(_, let n), .folder(_, _, let n), .request(_, let n): return n
            }
        }
    }

    var body: some View {
        studioWithLifecycle
            .sheet(isPresented: $showingEnvironmentSheet) {
                APIEnvironmentManagerSheet()
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showingImportCurlSheet) {
                APIImportCurlSheet()
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showingRunHistorySheet) {
                APICollectionRunHistorySheet(
                    initialCollectionID: nil,
                    initialRunID: appState.apiCollectionRunSummary?.id,
                    onOpenRequestResult: { item in
                        openRequestResultInTab(item)
                    }
                )
                .environmentObject(appState)
            }
            .sheet(isPresented: $showingLoadTestSheet) {
                APILoadTestSheet(initialTarget: loadTestSheetInitialTarget)
                    .environmentObject(appState)
            }
            .sheet(item: $appState.apiOAuth2BrowserSession) { session in
                APIOAuth2BrowserSheet(session: session)
                    .environmentObject(appState)
            }
            .sheet(item: $appState.pendingAPIImportPlan) { plan in
                APIImportDuplicateResolutionSheet(plan: plan)
                    .environmentObject(appState)
            }
            .sheet(item: $renameTarget) { target in
                renameSheetView(target)
            }
    }

    private var studioRootContent: some View {
        VStack(spacing: 0) {
            apiTopToolbar

            GeometryReader { geo in
                let minSide: CGFloat = 200
                let maxSide = max(minSide, min(360, geo.size.width * 0.36))
                let effSide = min(max(sidebarWidth, minSide), maxSide)

                HStack(spacing: 0) {
                    collectionsSidebar
                        .frame(width: effSide)

                    CeptraSplitResizeHandle(
                        axis: .horizontal,
                        cursorDirection: .both,
                        onDragStart: { sidebarDragStart = effSide },
                        onDragChanged: { delta in
                            sidebarWidth = min(max(sidebarDragStart + delta, minSide), maxSide)
                        },
                        onDragEnd: {},
                        onDoubleClick: { sidebarWidth = 248 }
                    )

                    VStack(spacing: 0) {
                        if !appState.apiCollections.isEmpty {
                            APIStudioTabBar(onRevealInSidebar: revealTargetInSidebar)
                        }

                        mainStageView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(CeptraTheme.canvasBG)
        .apiStudioFileDropTarget(
            title: "Drop Files or Folders to Import into API Studio",
            multiItemTitleFormat: { "Drop \($0) Items to Import into API Studio" },
            subtitle: "Auto-detects Postman, Insomnia, OpenAPI / Swagger, HAR, .http / .rest, .env, cURL, & Ceptra bundles.",
            onDropURLs: { urls in
                appState.importAPIFiles(urls: urls)
            },
            onDropUnreadable: {
                appState.showBanner("Could not read dropped file(s).", isError: true)
            }
        )
    }

    private var studioWithLifecycle: some View {
        studioRootContent
            .onAppear {
                appState.ensureAPIStudioLoaded()
                syncDefaultExpansion()
                syncSubTabsFromActiveAPITab()
                selectedSnippetLang = defaultSnippetLanguageForFramework()
            }
            .onChange(of: appState.apiCollections.map(\.id)) { _, _ in
                syncDefaultExpansion()
            }
            .onChange(of: appState.apiActiveTabID) { _, _ in
                syncSubTabsFromActiveAPITab()
            }
            .onChange(of: activeRequestTab) { _, newTab in
                appState.updateActiveAPITabSubTabs(requestTab: newTab.rawValue)
            }
            .onChange(of: activeResponseTab) { _, newTab in
                appState.updateActiveAPITabSubTabs(responseTab: newTab.rawValue)
            }
            .onChange(of: appState.apiCollectionRunProgress != nil) { _, isRunning in
                if isRunning {
                    showCollectionRunnerPane = true
                }
            }
            .onChange(of: appState.apiCollectionRunSummary?.id) { _, newID in
                if newID != nil {
                    showCollectionRunnerPane = true
                }
            }
            .onChange(of: appState.pendingAPIImportPlan?.id) { _, newID in
                if newID != nil && showingEnvironmentSheet {
                    showingEnvironmentSheet = false
                }
            }
    }

    private func renameSheetView(_ target: RenameTarget) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(CeptraTheme.textPrimary)
            TextField("Name", text: $renameDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { commitRename(target) }
            HStack {
                Spacer()
                Button("Cancel") { renameTarget = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Rename") { commitRename(target) }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 340)
        .background(CeptraTheme.panelBG)
    }

    @ViewBuilder
    private var mainStageView: some View {
        switch appState.apiSelectionTarget {
        case .collection(let cid):
            if let col = appState.apiCollections.first(where: { $0.id == cid }) {
                containerStageWithOptionalRunner {
                    APICollectionEditorView(
                        collection: col,
                        onRunCollection: {
                            showCollectionRunnerPane = true
                            appState.runAPICollection(collectionID: col.id)
                        },
                        onAddRequest: {
                            expandedCollectionIDs.insert(col.id)
                            _ = appState.addAPIRequest(inCollection: col.id)
                        },
                        onAddFolder: {
                            expandedCollectionIDs.insert(col.id)
                            if let f = appState.addAPIFolder(inCollection: col.id) {
                                expandedFolderIDs.insert(f.id)
                            }
                        },
                        onOpenEnvironmentManager: {
                            showingEnvironmentSheet = true
                        },
                        onOpenRequestResult: { item in
                            openRequestResultInTab(item)
                        }
                    )
                }
            } else {
                emptyWorkspaceStage
            }

        case .folder:
            if let fctx = appState.selectedAPIFolderContext {
                containerStageWithOptionalRunner {
                    APIFolderEditorView(
                        collection: fctx.collection,
                        folder: fctx.folder,
                        breadcrumb: fctx.breadcrumb,
                        inheritedAuth: fctx.inheritedAuth,
                        inheritedAuthSource: fctx.inheritedAuthSource,
                        inheritedHeaders: fctx.inheritedHeaders,
                        onSelectCollection: {
                            appState.selectAPICollection(id: fctx.collection.id)
                        },
                        onRunFolder: {
                            showCollectionRunnerPane = true
                            appState.runAPICollection(collectionID: fctx.collection.id, folderID: fctx.folder.id)
                        },
                        onLoadTestFolder: {
                            loadTestSheetInitialTarget = .folder(collectionID: fctx.collection.id, folderID: fctx.folder.id)
                            showingLoadTestSheet = true
                        },
                        onAddRequest: {
                            expandedCollectionIDs.insert(fctx.collection.id)
                            expandedFolderIDs.insert(fctx.folder.id)
                            _ = appState.addAPIRequest(inCollection: fctx.collection.id, folderID: fctx.folder.id)
                        },
                        onAddSubfolder: {
                            expandedCollectionIDs.insert(fctx.collection.id)
                            expandedFolderIDs.insert(fctx.folder.id)
                            if let sub = appState.addAPIFolder(inCollection: fctx.collection.id, parentFolderID: fctx.folder.id) {
                                expandedFolderIDs.insert(sub.id)
                            }
                        }
                    )
                }
            } else {
                emptyWorkspaceStage
            }

        case .request:
            if let ctx = appState.selectedAPIRequestContext {
                requestAndResponseStage(collection: ctx.collection, request: ctx.request, effectiveAuth: ctx.effectiveAuth)
            } else if appState.apiCollections.isEmpty {
                emptyWorkspaceStage
            } else {
                noOpenTabsStage
            }

        case .none:
            if appState.apiCollections.isEmpty {
                emptyWorkspaceStage
            } else {
                noOpenTabsStage
            }
        }
    }

    private var noOpenTabsStage: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.on.square.dashed")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(CeptraTheme.textMuted)
            Text("No Open Tabs")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(CeptraTheme.textPrimary)
            Text("Select any collection, folder, or request from the sidebar, or open a new tab.")
                .font(.system(size: 12))
                .foregroundStyle(CeptraTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            HStack(spacing: 8) {
                Button {
                    appState.openNewAPIRequestTab()
                } label: {
                    Label("New Request Tab (⌘T)", systemImage: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .tint(CeptraTheme.accent)
                .controlSize(.regular)

                if !appState.apiRecentlyClosedTabs.isEmpty {
                    Button {
                        appState.reopenLastClosedAPITab()
                    } label: {
                        Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
            .padding(.top, 4)

            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 10.5))
                Text("Tip: Drag & drop files or folders anywhere to import collections & environments.")
                    .font(.system(size: 11))
            }
            .foregroundStyle(CeptraTheme.textMuted)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CeptraTheme.canvasBG)
    }

    private func syncSubTabsFromActiveAPITab() {
        guard let tab = appState.activeAPITab else { return }
        if let reqTab = RequestEditorTab(rawValue: tab.requestSubTabRaw), activeRequestTab != reqTab {
            activeRequestTab = reqTab
        }
        if let respTab = ResponseViewerTab(rawValue: tab.responseSubTabRaw), activeResponseTab != respTab {
            activeResponseTab = respTab
        }
    }

    private func revealTargetInSidebar(_ target: APIStudioTabTarget) {
        expandedCollectionIDs.insert(target.collectionID)
        if let col = appState.apiCollections.first(where: { $0.id == target.collectionID }) {
            switch target {
            case .collection:
                break
            case .folder(_, let fid):
                for id in col.allFolderIDs() {
                    if let folder = col.folder(withID: id),
                       id == fid || folder.folder(withID: fid) != nil {
                        expandedFolderIDs.insert(id)
                    }
                }
            case .request(_, let rid):
                for id in col.allFolderIDs() {
                    if let folder = col.folder(withID: id),
                       folder.request(withID: rid, inheritedAuth: .none) != nil {
                        expandedFolderIDs.insert(id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func containerStageWithOptionalRunner<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let builtContent = content()
        let hasRunner = showCollectionRunnerPane && (appState.apiCollectionRunSummary != nil || appState.apiCollectionRunProgress != nil)
        if hasRunner {
            GeometryReader { geo in
                let minResp: CGFloat = 170
                let maxResp = max(minResp, geo.size.height - 220)
                let effResp = min(max(responseHeight, minResp), maxResp)

                VStack(spacing: 0) {
                    builtContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    CeptraSplitResizeHandle(
                        axis: .vertical,
                        cursorDirection: .both,
                        onDragStart: { responseDragStart = effResp },
                        onDragChanged: { delta in
                            responseHeight = min(max(responseDragStart - delta, minResp), maxResp)
                        },
                        onDragEnd: {},
                        onDoubleClick: { responseHeight = 260 }
                    )

                    VStack(spacing: 0) {
                        HStack {
                            Label("Collection Runner", systemImage: "play.circle.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(CeptraTheme.textPrimary)
                            Spacer()
                            Button {
                                showCollectionRunnerPane = false
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(CeptraTheme.sidebarBG)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(CeptraTheme.border).frame(height: 1)
                        }

                        collectionRunnerView
                    }
                    .frame(height: effResp)
                    .background(CeptraTheme.canvasBG)
                }
            }
        } else {
            builtContent
        }
    }

    private func currentLoadTestTarget() -> APILoadTestTarget? {
        switch appState.apiSelectionTarget {
        case .collection(let cid):
            return .collection(collectionID: cid)
        case .folder(let cid, let fid):
            return .folder(collectionID: cid, folderID: fid)
        case .request(let cid, let rid):
            return .request(collectionID: cid, requestID: rid)
        case .none:
            return appState.apiCollections.first.map { .collection(collectionID: $0.id) }
        }
    }

    private func defaultSnippetLanguageForFramework() -> APICodeSnippetLanguage {
        switch appState.activeFramework {
        case .codeceptJS: return .codeceptJS
        case .playwright: return .playwrightTS
        case .playwrightPython: return .playwrightPython
        }
    }

    private func syncDefaultExpansion() {
        for col in appState.apiCollections {
            expandedCollectionIDs.insert(col.id)
            for fid in col.allFolderIDs() {
                expandedFolderIDs.insert(fid)
            }
        }
    }

    private func expandAllCollections() {
        for col in appState.apiCollections {
            expandedCollectionIDs.insert(col.id)
            for fid in col.allFolderIDs() {
                expandedFolderIDs.insert(fid)
            }
        }
    }

    private func collapseAllCollections() {
        expandedCollectionIDs.removeAll()
        expandedFolderIDs.removeAll()
    }

    private func expandCollectionSubtree(_ col: APICollection) {
        expandedCollectionIDs.insert(col.id)
        for fid in col.allFolderIDs() {
            expandedFolderIDs.insert(fid)
        }
    }

    private func collapseCollectionSubtree(_ col: APICollection) {
        expandedCollectionIDs.remove(col.id)
        for fid in col.allFolderIDs() {
            expandedFolderIDs.remove(fid)
        }
    }

    private func commitRename(_ target: RenameTarget) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch target {
        case .collection(let id, _):
            appState.renameAPICollection(id: id, newName: trimmed)
        case .folder(let cid, let fid, _):
            appState.renameAPIFolder(collectionID: cid, folderID: fid, newName: trimmed)
        case .request(let rid, _):
            if let ctx = appState.selectedAPIRequestContext, ctx.request.id == rid {
                var copy = ctx.request
                copy.name = trimmed
                appState.updateAPIRequest(copy)
            } else {
                for col in appState.apiCollections {
                    if let found = col.request(withID: rid) {
                        var copy = found.request
                        copy.name = trimmed
                        appState.updateAPIRequest(copy)
                        break
                    }
                }
            }
        }
        renameTarget = nil
    }

    // MARK: - Top 38pt API Studio Toolbar

    private var apiTopToolbar: some View {
        HStack(spacing: 8) {
            // Back to Code Editor pill
            Button {
                withAnimation(CeptraMotion.resolve(CeptraMotion.snappy, reduceMotion: reduceMotion)) {
                    appState.isAPIStudioVisible = false
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Code Editor")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(CeptraTheme.textSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(CeptraTheme.hoverBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Return to Code Editor (⌘⌥I)")

            Rectangle().fill(CeptraTheme.border).frame(width: 1, height: 16)

            HStack(spacing: 6) {
                Image(systemName: "network")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CeptraTheme.cyan)
                Text("API Client Studio")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)
            }

            // Import & Examples Menu
            Menu {
                Button("Import File (Postman / Insomnia / OpenAPI / HAR / .http / .env)…") {
                    appState.presentImportAPIFilePanel()
                }
                Button("Import cURL Command…") {
                    showingImportCurlSheet = true
                }
                Divider()
                Button("New Blank Collection") {
                    _ = appState.createAPICollection()
                }
                Menu("Load Example Collection") {
                    ForEach(APIStudioStore.ExampleTemplate.allCases) { tpl in
                        Button(tpl.title) {
                            appState.loadAPIExample(tpl)
                        }
                    }
                    Divider()
                    Button("Load All 3 Examples (REST + Auth + GraphQL)") {
                        appState.loadAllAPIExamples()
                    }
                }
                Button("Generate Sample Import Files (Postman / Insomnia / OpenAPI / .http)…") {
                    appState.generateSampleAPIImportFilesPanel()
                }
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(CeptraTheme.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(CeptraTheme.elevatedBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Export Menu
            Menu {
                if let col = appState.selectedAPICollection {
                    Section("Export Collection \"\(col.name)\"") {
                        ForEach(APIExportCollectionFormat.allCases) { fmt in
                            Button(fmt.rawValue) {
                                appState.exportAPICollection(col, format: fmt)
                            }
                        }
                    }
                    Divider()
                    Button("Generate \(appState.activeFramework.displayName) Test Suite File…") {
                        appState.generateAutomatedTestSuiteFile(from: col)
                    }
                } else {
                    Text("Select a collection to export")
                }
                if let env = appState.activeAPIEffectiveEnvironment.environment {
                    Divider()
                    Section("Export Environment \"\(env.name)\" (Secrets Redacted)") {
                        ForEach(APIExportEnvironmentFormat.allCases) { fmt in
                            Button(fmt.rawValue) {
                                appState.exportAPIEnvironment(env, format: fmt, redactSecrets: true)
                            }
                        }
                    }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(CeptraTheme.hoverBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(appState.apiCollections.isEmpty && appState.apiEnvironments.isEmpty)

            Spacer(minLength: 8)

            // Active / Pinned Environment Picker + Resolved Variables Inspector + Manager
            let effectiveEnvCtx = appState.activeAPIEffectiveEnvironment
            let selectedCol = appState.selectedAPICollection
            let currentReqCtx = appState.selectedAPIRequestContext
            let inspectedVars = APIVariableResolver.inspectVariables(
                collection: selectedCol,
                environment: effectiveEnvCtx.environment,
                isPinnedEnvironment: effectiveEnvCtx.isPinned,
                request: currentReqCtx?.request,
                effectiveAuth: currentReqCtx?.effectiveAuth
            )
            let unresolvedVarCount = inspectedVars.filter { $0.source == .unresolved }.count

            HStack(spacing: 4) {
                Menu {
                    if let col = selectedCol {
                        if effectiveEnvCtx.isPinned, let pinnedEnv = effectiveEnvCtx.environment {
                            Section("Pinned to \"\(col.name)\"") {
                                Button {
                                    appState.pinEnvironment(nil, forCollection: col.id)
                                } label: {
                                    Label("Unpin \"\(pinnedEnv.name)\" (Use Global)", systemImage: "pin.slash")
                                }
                                Menu("Pin Different Environment") {
                                    ForEach(appState.apiEnvironments) { env in
                                        Button {
                                            appState.pinEnvironment(env.id, forCollection: col.id)
                                        } label: {
                                            if col.pinnedEnvironmentID == env.id {
                                                Label(env.name, systemImage: "checkmark")
                                            } else {
                                                Text(env.name)
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                        } else if !appState.apiEnvironments.isEmpty {
                            Section("Pin Environment to \"\(col.name)\"") {
                                if let activeEnv = appState.activeAPIEnvironment {
                                    Button {
                                        appState.pinEnvironment(activeEnv.id, forCollection: col.id)
                                    } label: {
                                        Label("Pin \"\(activeEnv.name)\" to \"\(col.name)\"", systemImage: "pin")
                                    }
                                }
                                Menu("Pin Environment…") {
                                    ForEach(appState.apiEnvironments) { env in
                                        Button(env.name) {
                                            appState.pinEnvironment(env.id, forCollection: col.id)
                                        }
                                    }
                                }
                            }
                            Divider()
                        }
                    }

                    Section("Global Active Environment") {
                        Button {
                            appState.apiActiveEnvironmentID = nil
                            appState.saveAPIStudio()
                        } label: {
                            if appState.apiActiveEnvironmentID == nil {
                                Label("No Environment", systemImage: "checkmark")
                            } else {
                                Text("No Environment")
                            }
                        }
                        ForEach(appState.apiEnvironments) { env in
                            Button {
                                appState.apiActiveEnvironmentID = env.id
                                appState.saveAPIStudio()
                            } label: {
                                if appState.apiActiveEnvironmentID == env.id {
                                    Label("\(env.name) (\(env.variables.count))", systemImage: "checkmark")
                                } else {
                                    Text("\(env.name) (\(env.variables.count))")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Manage Environments…") {
                        showingEnvironmentSheet = true
                    }
                    Button("Import Environment JSON / .env…") {
                        appState.presentImportAPIFilePanel()
                    }
                } label: {
                    HStack(spacing: 5) {
                        if effectiveEnvCtx.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(CeptraTheme.accentWarm)
                        } else {
                            Circle()
                                .fill(effectiveEnvCtx.environment != nil ? CeptraTheme.success : CeptraTheme.textMuted)
                                .frame(width: 6, height: 6)
                        }
                        Text(effectiveEnvCtx.environment?.name ?? "No Environment")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        effectiveEnvCtx.isPinned ? CeptraTheme.accentWarm.opacity(0.10) : CeptraTheme.canvasBG,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(effectiveEnvCtx.isPinned ? CeptraTheme.accentWarm.opacity(0.45) : CeptraTheme.border, lineWidth: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(effectiveEnvCtx.isPinned
                      ? "Pinned environment for \"\(selectedCol?.name ?? "")\" — click to unpin or switch"
                      : "Active environment — click to switch or pin to current collection")

                // Resolved Variables Inspector & Inline Editor Popover Button
                Button {
                    variablesPopoverInitialSearch = ""
                    showingVariablesPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "curlybraces")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(unresolvedVarCount > 0 ? CeptraTheme.warning : CeptraTheme.cyan)
                        Text("\(inspectedVars.count)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(unresolvedVarCount > 0 ? CeptraTheme.warning : CeptraTheme.textSecondary)
                        if unresolvedVarCount > 0 {
                            Circle()
                                .fill(CeptraTheme.warning)
                                .frame(width: 5, height: 5)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(
                        unresolvedVarCount > 0 ? CeptraTheme.warning.opacity(0.12) : CeptraTheme.hoverBG,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(unresolvedVarCount > 0 ? CeptraTheme.warning.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Preview & Inline-Edit Resolved Variables (\(inspectedVars.count) in scope\(unresolvedVarCount > 0 ? ", \(unresolvedVarCount) unresolved" : ""))")
                .popover(isPresented: $showingVariablesPopover, arrowEdge: .bottom) {
                    APIResolvedVariablesPopover(
                        collection: selectedCol,
                        request: currentReqCtx?.request,
                        effectiveAuth: currentReqCtx?.effectiveAuth,
                        initialSearch: variablesPopoverInitialSearch,
                        onOpenEnvironmentManager: {
                            showingVariablesPopover = false
                            showingEnvironmentSheet = true
                        }
                    )
                    .environmentObject(appState)
                }

                Button {
                    showingEnvironmentSheet = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(CeptraTheme.hoverBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Manage Environments & Variables")
            }

            // Collection Run History button (with live run count & latest status dot)
            Button {
                showingRunHistorySheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(appState.apiCollectionRunHistory.isEmpty ? CeptraTheme.textSecondary : CeptraTheme.accent)
                    Text("Run History")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CeptraTheme.textPrimary)
                    if let latest = appState.apiCollectionRunHistory.first {
                        Circle()
                            .fill(latest.failedCount > 0 ? CeptraTheme.failure : (latest.passedCount > 0 ? CeptraTheme.success : CeptraTheme.warning))
                            .frame(width: 5.5, height: 5.5)
                        Text("\(appState.apiCollectionRunHistory.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textSecondary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(CeptraTheme.hoverBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(CeptraTheme.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help("Open Collection Run History (\(appState.apiCollectionRunHistory.count) recorded runs)")

            // Load Testing Studio button (shows live RPS when running, or saved load runs count)
            Button {
                loadTestSheetInitialTarget = currentLoadTestTarget()
                showingLoadTestSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.cyan)
                    if appState.isAPILoadTestRunning, let snap = appState.apiActiveLoadSnapshot {
                        Circle()
                            .fill(CeptraTheme.cyan)
                            .frame(width: 5.5, height: 5.5)
                        Text("\(String(format: "%.0f", snap.currentRPS)) rps")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(CeptraTheme.cyan)
                    } else {
                        Text("Load Test")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(CeptraTheme.textPrimary)
                        if !appState.apiLoadTestHistory.isEmpty {
                            Text("\(appState.apiLoadTestHistory.count)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(CeptraTheme.textSecondary)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    appState.isAPILoadTestRunning ? CeptraTheme.cyan.opacity(0.14) : CeptraTheme.hoverBG,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(appState.isAPILoadTestRunning ? CeptraTheme.cyan.opacity(0.55) : CeptraTheme.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(appState.apiCollections.isEmpty)
            .help("Open API Load Testing Studio (Virtual Users, Ramp-Up/Spike/Peak/Target RPS, SLA Gates & k6 Export)")

            if let col = appState.selectedAPICollection {
                Button {
                    if appState.isAPICollectionRunning {
                        appState.cancelAPIExecution()
                    } else {
                        showCollectionRunnerPane = true
                        appState.runAPICollection(collectionID: col.id)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: appState.isAPICollectionRunning ? "stop.fill" : "play.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(appState.isAPICollectionRunning ? "Stop" : "Run Collection")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(appState.isAPICollectionRunning ? CeptraTheme.failure : CeptraTheme.success, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Run all \(col.totalRequestCount) requests in \(col.name)")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(CeptraTheme.sidebarBG)
        .overlay(alignment: .bottom) {
            Rectangle().fill(CeptraTheme.border).frame(height: 1)
        }
    }

    // MARK: - Left Collections Sidebar

    private var collectionsSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                    TextField("Filter requests…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(CeptraTheme.canvasBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))

                Menu {
                    Button("New Blank Collection") {
                        _ = appState.createAPICollection()
                    }
                    Divider()
                    Section("Runnable Examples") {
                        ForEach(APIStudioStore.ExampleTemplate.allCases) { tpl in
                            Button(tpl.shortTitle) {
                                appState.loadAPIExample(tpl)
                            }
                        }
                        Button("Load All Examples") {
                            appState.loadAllAPIExamples()
                        }
                    }
                    Divider()
                    Button("Generate Sample Import Files (Postman / Insomnia / OpenAPI)…") {
                        appState.generateSampleAPIImportFilesPanel()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(CeptraTheme.hoverBG, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 26, height: 26)
                .help("New Collection or Load Runnable Examples")
            }
            .padding(8)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            if appState.apiCollections.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(CeptraTheme.textMuted)
                    Text("No Collections Yet")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textSecondary)
                    Text("Drop Postman, Insomnia, OpenAPI, HAR, .http, .env, or cURL files here — or import below.")
                        .font(.system(size: 11))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                    VStack(spacing: 6) {
                        Button("Import File…") {
                            appState.presentImportAPIFilePanel()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                        .controlSize(.small)

                        Button("Load All Examples") {
                            appState.loadAllAPIExamples()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Generate Sample Files…") {
                            appState.generateSampleAPIImportFilesPanel()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CeptraTheme.accent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Collections Section Sub-Header with Expand All / Collapse All
                HStack(spacing: 4) {
                    Text("COLLECTIONS (\(appState.apiCollections.count))")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(CeptraTheme.textMuted)
                    Spacer()
                    Button {
                        expandAllCollections()
                    } label: {
                        Image(systemName: "rectangle.expand.vertical")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                            .frame(width: 22, height: 20)
                            .background(CeptraTheme.hoverBG.opacity(0.75), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Expand All Collections & Folders")

                    Button {
                        collapseAllCollections()
                    } label: {
                        Image(systemName: "rectangle.compress.vertical")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                            .frame(width: 22, height: 20)
                            .background(CeptraTheme.hoverBG.opacity(0.75), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Collapse All Collections & Folders")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(CeptraTheme.border.opacity(0.6)).frame(height: 1)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(appState.apiCollections) { col in
                            collectionTreeSection(col)
                        }
                    }
                    .padding(6)
                }
            }
        }
        .background(CeptraTheme.sidebarBG)
    }

    @ViewBuilder
    private func collectionTreeSection(_ col: APICollection) -> some View {
        let isExpanded = expandedCollectionIDs.contains(col.id) || !searchText.isEmpty
        let isCollectionActive = appState.apiSelectionTarget == .collection(col.id)
        let isOwningCollection = appState.apiSelectedCollectionID == col.id
        let pinnedEnv = col.pinnedEnvironmentID.flatMap { pid in appState.apiEnvironments.first(where: { $0.id == pid }) }
        let hasCustomAuth = col.auth.kind != .none && col.auth.kind != .inherit

        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    if expandedCollectionIDs.contains(col.id) {
                        expandedCollectionIDs.remove(col.id)
                    } else {
                        expandedCollectionIDs.insert(col.id)
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textMuted)
                        .frame(width: 16, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "Collapse collection" : "Expand collection")

                HStack(spacing: 5) {
                    Image(systemName: isCollectionActive ? "shippingbox.fill" : "shippingbox")
                        .font(.system(size: 11.5))
                        .foregroundStyle((isCollectionActive || isOwningCollection) ? CeptraTheme.cyan : CeptraTheme.textSecondary)
                    Text(col.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)

                    if let pinnedEnv {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(CeptraTheme.accentWarm)
                            .help("Pinned Environment: \(pinnedEnv.name)")
                    }
                    if hasCustomAuth {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(CeptraTheme.success)
                            .help("Collection Auth: \(col.auth.kind.displayName)")
                    }
                    if col.enabledHeaderCount > 0 {
                        Image(systemName: "list.bullet.rectangle")
                            .font(.system(size: 8.5))
                            .foregroundStyle(CeptraTheme.cyan)
                            .help("\(col.enabledHeaderCount) shared collection header(s)")
                    }
                    if col.hasScripts {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(CeptraTheme.violet)
                            .help("Collection scripts configured")
                    }
                    Text("\(col.totalRequestCount)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(CeptraTheme.textMuted)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    appState.selectAPICollection(id: col.id)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
            .background(
                isCollectionActive ? CeptraTheme.activeBG : (isOwningCollection ? CeptraTheme.hoverBG.opacity(0.45) : Color.clear),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contextMenu {
                Button("Configure Collection (Auth, Headers, Vars, Scripts)") {
                    appState.selectAPICollection(id: col.id)
                }
                Menu("Pin Environment") {
                    Button {
                        appState.pinEnvironment(nil, forCollection: col.id)
                    } label: {
                        if col.pinnedEnvironmentID == nil {
                            Label("Use Global Active Environment", systemImage: "checkmark")
                        } else {
                            Text("Use Global Active Environment")
                        }
                    }
                    if !appState.apiEnvironments.isEmpty {
                        Divider()
                        ForEach(appState.apiEnvironments) { env in
                            Button {
                                appState.pinEnvironment(env.id, forCollection: col.id)
                            } label: {
                                if col.pinnedEnvironmentID == env.id {
                                    Label(env.name, systemImage: "checkmark")
                                } else {
                                    Text(env.name)
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Manage Environments…") {
                        showingEnvironmentSheet = true
                    }
                }
                Divider()
                Button("New Request") {
                    expandedCollectionIDs.insert(col.id)
                    _ = appState.addAPIRequest(inCollection: col.id)
                }
                Button("New Folder") {
                    expandedCollectionIDs.insert(col.id)
                    if let created = appState.addAPIFolder(inCollection: col.id) {
                        expandedFolderIDs.insert(created.id)
                    }
                }
                Divider()
                Button("Expand All in Collection") {
                    expandCollectionSubtree(col)
                }
                Button("Collapse Collection") {
                    collapseCollectionSubtree(col)
                }
                Divider()
                Button("Run Collection") {
                    showCollectionRunnerPane = true
                    appState.runAPICollection(collectionID: col.id)
                }
                Button("Generate \(appState.activeFramework.displayName) Test Suite…") {
                    appState.generateAutomatedTestSuiteFile(from: col)
                }
                Menu("Export Collection") {
                    ForEach(APIExportCollectionFormat.allCases) { fmt in
                        Button(fmt.rawValue) {
                            appState.exportAPICollection(col, format: fmt)
                        }
                    }
                }
                Divider()
                Button("Rename…") {
                    renameDraft = col.name
                    renameTarget = .collection(col.id, col.name)
                }
                Button("Duplicate") {
                    appState.duplicateAPICollection(id: col.id)
                }
                Button("Delete Collection", role: .destructive) {
                    appState.deleteAPICollection(id: col.id)
                }
            }

            if isExpanded {
                ForEach(col.folders) { folder in
                    folderTreeNode(folder, inCollection: col, depth: 1)
                }
                ForEach(filteredRequests(col.requests)) { req in
                    requestTreeRow(req, inCollection: col, depth: 1)
                }
            }
        }
    }

    private func folderTreeNode(_ folder: APIFolder, inCollection col: APICollection, depth: Int) -> AnyView {
        let isExpanded = expandedFolderIDs.contains(folder.id) || !searchText.isEmpty
        let isSelectedFolder = appState.apiSelectionTarget == .folder(collectionID: col.id, folderID: folder.id)
        let hasOverrideAuth = folder.auth.kind != .inherit && folder.auth.kind != .none

        return AnyView(
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Color.clear.frame(width: CGFloat(depth * 12), height: 1)
                    Button {
                        if expandedFolderIDs.contains(folder.id) {
                            expandedFolderIDs.remove(folder.id)
                        } else {
                            expandedFolderIDs.insert(folder.id)
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .frame(width: 14, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 5) {
                        Image(systemName: isSelectedFolder ? "folder.fill" : "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(CeptraTheme.accentWarm)
                        Text(folder.name)
                            .font(.system(size: 11.5, weight: isSelectedFolder ? .semibold : .medium))
                            .foregroundStyle(isSelectedFolder ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if hasOverrideAuth {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(CeptraTheme.success)
                                .help("Folder Auth: \(folder.auth.kind.displayName)")
                        }
                        if folder.enabledHeaderCount > 0 {
                            Image(systemName: "list.bullet.rectangle")
                                .font(.system(size: 8.5))
                                .foregroundStyle(CeptraTheme.cyan)
                                .help("\(folder.enabledHeaderCount) shared folder header(s)")
                        }
                        if folder.hasScripts {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(CeptraTheme.violet)
                                .help("Folder scripts configured")
                        }
                        Text("\(folder.totalRequestCount)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        appState.selectAPIFolder(id: folder.id, inCollection: col.id)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .background(isSelectedFolder ? CeptraTheme.activeBG : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contextMenu {
                    Button("Configure Folder (Auth, Headers & Scripts)") {
                        appState.selectAPIFolder(id: folder.id, inCollection: col.id)
                    }
                    Divider()
                    Button("New Request in Folder") {
                        expandedFolderIDs.insert(folder.id)
                        _ = appState.addAPIRequest(inCollection: col.id, folderID: folder.id)
                    }
                    Button("New Subfolder") {
                        expandedFolderIDs.insert(folder.id)
                        if let sub = appState.addAPIFolder(inCollection: col.id, parentFolderID: folder.id) {
                            expandedFolderIDs.insert(sub.id)
                        }
                    }
                    Divider()
                    Button("Run Folder") {
                        showCollectionRunnerPane = true
                        appState.runAPICollection(collectionID: col.id, folderID: folder.id)
                    }
                    Divider()
                    Button("Rename…") {
                        renameDraft = folder.name
                        renameTarget = .folder(col.id, folder.id, folder.name)
                    }
                    Button("Delete Folder", role: .destructive) {
                        appState.deleteAPIFolder(collectionID: col.id, folderID: folder.id)
                    }
                }

                if isExpanded {
                    ForEach(folder.folders) { sub in
                        folderTreeNode(sub, inCollection: col, depth: depth + 1)
                    }
                    ForEach(filteredRequests(folder.requests)) { req in
                        requestTreeRow(req, inCollection: col, depth: depth + 1)
                    }
                }
            }
        )
    }

    private func requestTreeRow(_ req: APIRequestItem, inCollection col: APICollection, depth: Int) -> some View {
        let isSelected = appState.apiSelectionTarget == .request(collectionID: col.id, requestID: req.id)
            || (appState.apiSelectionTarget == nil && appState.apiSelectedRequestID == req.id)
        return HStack(spacing: 6) {
            Color.clear.frame(width: CGFloat(depth * 12 + 4), height: 1)
            Text(shortMethodLabel(req.method))
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(methodColor(req.method))
                .frame(width: 30, alignment: .leading)
            Text(req.name)
                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(isSelected ? CeptraTheme.activeBG : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            showCollectionRunnerPane = false
            appState.selectAPIRequest(id: req.id, inCollection: col.id)
        }
        .contextMenu {
            Button("Send Request") {
                appState.selectAPIRequest(id: req.id, inCollection: col.id)
                showCollectionRunnerPane = false
                appState.sendSelectedAPIRequest()
            }
            Button("Copy as cURL") {
                let auth = col.request(withID: req.id)?.effectiveAuth ?? req.auth
                let effEnv = appState.effectiveAPIEnvironment(for: col).environment
                let vars = APIVariableResolver.mergedVariables(collection: col, environment: effEnv)
                let inherited = col.inheritedEffectiveHeaders(forRequestID: req.id)
                let curl = APICodeGenerator.snippet(for: req, effectiveAuth: auth, variables: vars, inheritedHeaders: inherited, language: .curl)
                appState.copyTextToPasteboard(curl, label: "cURL command")
            }
            Divider()
            Button("Rename…") {
                renameDraft = req.name
                renameTarget = .request(req.id, req.name)
            }
            Button("Duplicate") {
                appState.duplicateAPIRequest(id: req.id, inCollection: col.id)
            }
            Button("Delete Request", role: .destructive) {
                appState.deleteAPIRequest(id: req.id, inCollection: col.id)
            }
        }
    }

    private func filteredRequests(_ requests: [APIRequestItem]) -> [APIRequestItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return requests }
        return requests.filter {
            $0.name.lowercased().contains(q)
                || $0.url.lowercased().contains(q)
                || $0.method.rawValue.lowercased().contains(q)
        }
    }

    // MARK: - Main Request & Response Split Workspace

    private func requestAndResponseStage(
        collection: APICollection,
        request: APIRequestItem,
        effectiveAuth: APIAuthConfig
    ) -> some View {
        let effEnvCtx = appState.effectiveAPIEnvironment(for: collection)
        let mergedVars = APIVariableResolver.mergedVariables(collection: collection, environment: effEnvCtx.environment)
        let resolvedURL = APIVariableResolver.resolve(
            APIFormatCodec.composeRawURL(baseURL: request.url, queryParams: request.queryParams),
            variables: mergedVars
        )
        let inspectedVars = APIVariableResolver.inspectVariables(
            collection: collection,
            environment: effEnvCtx.environment,
            isPinnedEnvironment: effEnvCtx.isPinned,
            request: request,
            effectiveAuth: effectiveAuth
        )
        let referencedVars = inspectedVars.filter(\.isReferencedInRequest)
        let missingVars = referencedVars.filter { $0.source == .unresolved }.map(\.key)

        return GeometryReader { geo in
            let minResp: CGFloat = 170
            let maxResp = max(minResp, geo.size.height - 190)
            let effResp = min(max(responseHeight, minResp), maxResp)

            VStack(spacing: 0) {
                // Request Title + URL Bar + Send
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField(
                            "Request Name",
                            text: Binding(
                                get: { request.name },
                                set: { var r = request; r.name = $0; appState.updateAPIRequest(r) }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CeptraTheme.textPrimary)

                        Spacer(minLength: 8)

                        if let env = effEnvCtx.environment, effEnvCtx.isPinned {
                            Button {
                                appState.selectAPICollection(id: collection.id)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 8.5))
                                    Text(env.name)
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(CeptraTheme.accentWarm)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CeptraTheme.accentWarm.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Pinned environment for \"\(collection.name)\"")
                        }

                        Text(collection.sourceFormat.displayName)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(CeptraTheme.textMuted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(CeptraTheme.hoverBG, in: Capsule())
                    }

                    HStack(spacing: 6) {
                        Picker(
                            "",
                            selection: Binding(
                                get: { request.method },
                                set: { var r = request; r.method = $0; appState.updateAPIRequest(r) }
                            )
                        ) {
                            ForEach(APIHTTPMethod.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 96)

                        TextField(
                            "https://api.example.com/v1/resource or {{baseUrl}}/endpoint",
                            text: Binding(
                                get: { request.url },
                                set: { var r = request; r.url = $0; appState.updateAPIRequest(r) }
                            )
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(missingVars.isEmpty ? CeptraTheme.borderStrong : CeptraTheme.warning.opacity(0.7), lineWidth: 1)
                        )
                        .onSubmit {
                            showCollectionRunnerPane = false
                            appState.sendSelectedAPIRequest()
                        }

                        let isThisRequestRunning = appState.isAPIRequestRunning(request.id)
                        Button {
                            if isThisRequestRunning {
                                appState.cancelAPIRequest(id: request.id)
                            } else {
                                showCollectionRunnerPane = false
                                appState.sendSelectedAPIRequest()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if isThisRequestRunning {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.75)
                                    Text("Cancel")
                                } else {
                                    Image(systemName: "paperplane.fill")
                                        .font(.system(size: 10.5))
                                    Text("Send")
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(isThisRequestRunning ? CeptraTheme.failure : CeptraTheme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Send Request (⌘↩)")

                        Button {
                            loadTestSheetInitialTarget = .request(collectionID: collection.id, requestID: request.id)
                            showingLoadTestSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "gauge.with.dots.needle.67percent")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Load")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(CeptraTheme.cyan)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(CeptraTheme.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(CeptraTheme.cyan.opacity(0.35), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Run a Load Test against this request")
                    }

                    if request.url.contains("{{") || !request.queryParams.filter(\.isEnabled).isEmpty || !referencedVars.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            if request.url.contains("{{") || !request.queryParams.filter(\.isEnabled).isEmpty {
                                HStack(spacing: 6) {
                                    Text("Resolved:")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                    Text(resolvedURL)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                    Spacer(minLength: 4)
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
                            }

                            if !referencedVars.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(referencedVars) { v in
                                            let isMissing = v.source == .unresolved
                                            let previewText: String = {
                                                if isMissing { return "unresolved" }
                                                if v.isSecret { return "••••••" }
                                                return v.resolvedValue.count > 26
                                                    ? String(v.resolvedValue.prefix(26)) + "…"
                                                    : v.resolvedValue
                                            }()
                                            Button {
                                                variablesPopoverInitialSearch = v.key
                                                showingVariablesPopover = true
                                            } label: {
                                                HStack(spacing: 4) {
                                                    if isMissing {
                                                        Image(systemName: "exclamationmark.triangle.fill")
                                                            .font(.system(size: 8.5))
                                                    } else if v.isSecret {
                                                        Image(systemName: "lock.fill")
                                                            .font(.system(size: 8))
                                                    }
                                                    Text("{{\(v.key)}}")
                                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    Text("=")
                                                        .font(.system(size: 9.5))
                                                        .opacity(0.6)
                                                    Text(previewText)
                                                        .font(.system(size: 10, design: .monospaced))
                                                        .lineLimit(1)
                                                }
                                                .foregroundStyle(isMissing ? CeptraTheme.warning : CeptraTheme.cyan)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2.5)
                                                .background(
                                                    (isMissing ? CeptraTheme.warning : CeptraTheme.cyan).opacity(0.11),
                                                    in: Capsule()
                                                )
                                                .overlay(
                                                    Capsule().strokeBorder(
                                                        (isMissing ? CeptraTheme.warning : CeptraTheme.cyan).opacity(0.30),
                                                        lineWidth: 0.75
                                                    )
                                                )
                                            }
                                            .buttonStyle(.plain)
                                            .help("Click to inspect or inline-edit {{\(v.key)}} (\(v.source.displayBadge))")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(CeptraTheme.sidebarBG.opacity(0.65))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(CeptraTheme.border).frame(height: 1)
                }

                // Request Editor Tab Strip
                HStack(spacing: 2) {
                    ForEach(RequestEditorTab.allCases) { tab in
                        let selected = activeRequestTab == tab
                        let badge = requestTabCountBadge(tab, request: request, in: collection)
                        Button {
                            activeRequestTab = tab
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
                            .padding(.horizontal, 9)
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

                // Request Editor Body
                requestEditorContent(for: request, in: collection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Resizable Divider between Request & Response
                CeptraSplitResizeHandle(
                    axis: .vertical,
                    cursorDirection: .both,
                    onDragStart: { responseDragStart = effResp },
                    onDragChanged: { delta in
                        responseHeight = min(max(responseDragStart - delta, minResp), maxResp)
                    },
                    onDragEnd: {},
                    onDoubleClick: { responseHeight = 260 }
                )

                // Response / Collection Runner Pane
                responseAndRunnerPane(collection: collection, request: request, effectiveAuth: effectiveAuth, mergedVars: mergedVars)
                    .frame(height: effResp)
            }
        }
    }

    private func requestTabCountBadge(_ tab: RequestEditorTab, request: APIRequestItem, in collection: APICollection) -> String? {
        switch tab {
        case .params:
            let n = request.queryParams.filter(\.isEnabled).count
            return n > 0 ? "\(n)" : nil
        case .headers:
            let n = collection.effectiveHeaders(forRequestID: request.id).count
            return n > 0 ? "\(n)" : nil
        case .auth:
            return request.auth.kind == .none || request.auth.kind == .inherit ? nil : "•"
        case .body:
            return request.body.mode == .none ? nil : request.body.mode.displayName
        case .assertions:
            let n = request.assertions.filter(\.isEnabled).count
            return n > 0 ? "\(n)" : nil
        case .extractors:
            let n = request.extractors.filter(\.isEnabled).count
            return n > 0 ? "\(n)" : nil
        case .scripts:
            return (!request.preRequestScript.isEmpty || !request.postResponseScript.isEmpty) ? "•" : nil
        }
    }

    @ViewBuilder
    private func requestEditorContent(for request: APIRequestItem, in collection: APICollection) -> some View {
        switch activeRequestTab {
        case .params:
            APIKeyValueEditorView(
                contextID: "\(request.id.uuidString)-params",
                items: request.queryParams,
                keyPlaceholder: "Parameter",
                valuePlaceholder: "Value or {{variable}}",
                addLabel: "Add Query Param",
                delimiter: .equals,
                allowQueryString: true
            ) { updated in
                var r = request; r.queryParams = updated; appState.updateAPIRequest(r)
            }

        case .headers:
            APIHeadersEditorView(
                contextID: request.id.uuidString,
                headers: request.headers,
                inheritedHeaders: collection.inheritedHeaders(forRequestID: request.id),
                addLabel: "Add Header"
            ) { updated in
                var r = request; r.headers = updated; appState.updateAPIRequest(r)
            }

        case .auth:
            let inherited = collection.inheritedAuthContext(forRequestID: request.id)
            APIAuthConfigEditorView(
                auth: request.auth,
                allowInherit: true,
                collectionID: collection.id,
                inheritedAuth: inherited?.auth,
                inheritedSourceName: inherited?.sourceName
            ) { updatedAuth in
                var r = request
                r.auth = updatedAuth
                appState.updateAPIRequest(r)
            }

        case .body:
            bodyEditor(for: request)

        case .assertions:
            assertionsEditor(for: request)

        case .extractors:
            extractorsEditor(for: request)

        case .scripts:
            scriptsEditor(for: request, in: collection)
        }
    }

    private func bodyEditor(for request: APIRequestItem) -> some View {
        let rawLang = APICodeLanguage.from(contentType: request.body.rawContentType, content: request.body.rawText)
        let jsonValidationError = request.body.mode == .json ? APICodeFormatter.validateJSON(request.body.rawText) : nil

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: Binding(
                    get: { request.body.mode },
                    set: { var r = request; r.body.mode = $0; appState.updateAPIRequest(r) }
                )) {
                    ForEach(APIBodyConfig.Mode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 170)

                if request.body.mode == .json {
                    Button {
                        var r = request
                        r.body.rawText = APICodeFormatter.beautify(r.body.rawText, language: .json)
                        appState.updateAPIRequest(r)
                    } label: {
                        Label("Beautify", systemImage: "wand.and.stars")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Minify") {
                        var r = request
                        r.body.rawText = APICodeFormatter.minifyJSON(r.body.rawText)
                        appState.updateAPIRequest(r)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if !request.body.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if let err = jsonValidationError {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9.5))
                                Text("Invalid JSON")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(CeptraTheme.warning)
                            .help(err)
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 9.5))
                                Text("Valid JSON")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(CeptraTheme.success)
                        }
                    }
                } else if request.body.mode == .raw {
                    TextField("Content-Type", text: Binding(
                        get: { request.body.rawContentType },
                        set: { var r = request; r.body.rawContentType = $0; appState.updateAPIRequest(r) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 180)

                    Button {
                        var r = request
                        r.body.rawText = APICodeFormatter.beautify(r.body.rawText, language: rawLang)
                        appState.updateAPIRequest(r)
                    } label: {
                        Label("Beautify \(rawLang.displayName)", systemImage: "wand.and.stars")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(request.body.rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            switch request.body.mode {
            case .none:
                Text("No body will be sent with this request.")
                    .font(.system(size: 12))
                    .foregroundStyle(CeptraTheme.textMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .json:
                APISyntaxCodeEditor(
                    text: Binding(
                        get: { request.body.rawText },
                        set: { var r = request; r.body.rawText = $0; appState.updateAPIRequest(r) }
                    ),
                    language: .json,
                    placeholder: "{\n  \"key\": \"{{variable}}\"\n}",
                    fontSize: 12
                )
                .padding([.horizontal, .bottom], 12)

            case .raw:
                APISyntaxCodeEditor(
                    text: Binding(
                        get: { request.body.rawText },
                        set: { var r = request; r.body.rawText = $0; appState.updateAPIRequest(r) }
                    ),
                    language: rawLang,
                    placeholder: "Enter raw payload…",
                    fontSize: 12
                )
                .padding([.horizontal, .bottom], 12)

            case .formURLEncoded:
                APIKeyValueEditorView(
                    contextID: "\(request.id.uuidString)-form",
                    items: request.body.formItems,
                    keyPlaceholder: "Field",
                    valuePlaceholder: "Value",
                    addLabel: "Add Form Field",
                    delimiter: .equals,
                    allowQueryString: true
                ) { updated in
                    var r = request; r.body.formItems = updated; appState.updateAPIRequest(r)
                }

            case .multipartFormData:
                APIKeyValueEditorView(
                    contextID: "\(request.id.uuidString)-multipart",
                    items: request.body.formItems,
                    keyPlaceholder: "Field",
                    valuePlaceholder: "Value or attach file",
                    addLabel: "Add Multipart Field",
                    delimiter: .equals,
                    allowFilePath: true
                ) { updated in
                    var r = request; r.body.formItems = updated; appState.updateAPIRequest(r)
                }

            case .graphql:
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("QUERY")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(CeptraTheme.textMuted)
                            Spacer()
                            Button {
                                var r = request
                                r.body.graphqlQuery = APICodeFormatter.beautify(r.body.graphqlQuery, language: .graphql)
                                appState.updateAPIRequest(r)
                            } label: {
                                Label("Beautify", systemImage: "wand.and.stars")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        APISyntaxCodeEditor(
                            text: Binding(
                                get: { request.body.graphqlQuery },
                                set: { var r = request; r.body.graphqlQuery = $0; appState.updateAPIRequest(r) }
                            ),
                            language: .graphql,
                            placeholder: "query Example($id: ID!) {\n  item(id: $id) {\n    id\n    name\n  }\n}",
                            fontSize: 12
                        )
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("VARIABLES (JSON)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(CeptraTheme.textMuted)
                            Spacer()
                            Button {
                                var r = request
                                r.body.graphqlVariables = APICodeFormatter.beautify(r.body.graphqlVariables, language: .json)
                                appState.updateAPIRequest(r)
                            } label: {
                                Label("Beautify", systemImage: "wand.and.stars")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        APISyntaxCodeEditor(
                            text: Binding(
                                get: { request.body.graphqlVariables },
                                set: { var r = request; r.body.graphqlVariables = $0; appState.updateAPIRequest(r) }
                            ),
                            language: .json,
                            placeholder: "{\n  \"id\": \"{{itemId}}\"\n}",
                            fontSize: 12
                        )
                    }
                }
                .padding([.horizontal, .bottom], 12)
            }
        }
    }

    private func assertionsEditor(for request: APIRequestItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Button("+ Status 200") {
                        var r = request
                        r.assertions.append(APIAssertionRule(name: "Status is 200", target: .statusCode, op: .equals, expectedValue: "200"))
                        appState.updateAPIRequest(r)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("+ Latency < 1000ms") {
                        var r = request
                        r.assertions.append(APIAssertionRule(name: "Fast response", target: .responseTimeMs, op: .lessThan, expectedValue: "1000"))
                        appState.updateAPIRequest(r)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("+ JSONPath Rule") {
                        var r = request
                        r.assertions.append(APIAssertionRule(name: "JSON field check", target: .jsonPath, property: "$.id", op: .exists, expectedValue: ""))
                        appState.updateAPIRequest(r)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }

                ForEach(Array(request.assertions.enumerated()), id: \.element.id) { idx, rule in
                    HStack(spacing: 6) {
                        Toggle("", isOn: Binding(
                            get: { rule.isEnabled },
                            set: { var r = request; r.assertions[idx].isEnabled = $0; appState.updateAPIRequest(r) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Picker("", selection: Binding(
                            get: { rule.target },
                            set: { var r = request; r.assertions[idx].target = $0; appState.updateAPIRequest(r) }
                        )) {
                            ForEach(APIAssertionRule.Target.allCases) { t in
                                Text(t.displayName).tag(t)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 132)

                        if rule.target == .jsonPath || rule.target == .header {
                            TextField(rule.target == .jsonPath ? "$.data.id" : "Content-Type", text: Binding(
                                get: { rule.property },
                                set: { var r = request; r.assertions[idx].property = $0; appState.updateAPIRequest(r) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 140)
                        }

                        Picker("", selection: Binding(
                            get: { rule.op },
                            set: { var r = request; r.assertions[idx].op = $0; appState.updateAPIRequest(r) }
                        )) {
                            ForEach(APIAssertionRule.OperatorKind.allCases) { op in
                                Text(op.displayName).tag(op)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 108)

                        if rule.op != .exists {
                            TextField("Expected", text: Binding(
                                get: { rule.expectedValue },
                                set: { var r = request; r.assertions[idx].expectedValue = $0; appState.updateAPIRequest(r) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        }

                        Button {
                            var r = request
                            r.assertions.remove(at: idx)
                            appState.updateAPIRequest(r)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
        }
    }

    private func extractorsEditor(for request: APIRequestItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Extract values from this response into {{variables}} for chaining subsequent requests (e.g. login token → authorized endpoints).")
                    .font(.system(size: 11))
                    .foregroundStyle(CeptraTheme.textMuted)

                ForEach(Array(request.extractors.enumerated()), id: \.element.id) { idx, ext in
                    HStack(spacing: 6) {
                        Toggle("", isOn: Binding(
                            get: { ext.isEnabled },
                            set: { var r = request; r.extractors[idx].isEnabled = $0; appState.updateAPIRequest(r) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Picker("", selection: Binding(
                            get: { ext.source },
                            set: { var r = request; r.extractors[idx].source = $0; appState.updateAPIRequest(r) }
                        )) {
                            ForEach(APIVariableExtractor.Source.allCases) { s in
                                Text(s.displayName).tag(s)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 120)

                        TextField("$.access_token", text: Binding(
                            get: { ext.expression },
                            set: { var r = request; r.extractors[idx].expression = $0; appState.updateAPIRequest(r) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))

                        Image(systemName: "arrow.right")
                            .font(.system(size: 10))
                            .foregroundStyle(CeptraTheme.textMuted)

                        TextField("varName", text: Binding(
                            get: { ext.targetVariableName },
                            set: { var r = request; r.extractors[idx].targetVariableName = $0; appState.updateAPIRequest(r) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 120)

                        Picker("", selection: Binding(
                            get: { ext.scope },
                            set: { var r = request; r.extractors[idx].scope = $0; appState.updateAPIRequest(r) }
                        )) {
                            ForEach(APIVariableExtractor.Scope.allCases) { sc in
                                Text(sc.displayName).tag(sc)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 136)

                        Button {
                            var r = request
                            r.extractors.remove(at: idx)
                            appState.updateAPIRequest(r)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(CeptraTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    var r = request
                    r.extractors.append(APIVariableExtractor(source: .jsonPath, expression: "$.token", targetVariableName: "authToken", scope: .environment))
                    appState.updateAPIRequest(r)
                } label: {
                    Label("Add Variable Extractor", systemImage: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CeptraTheme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
        }
    }

    private func scriptsEditor(for request: APIRequestItem, in collection: APICollection) -> some View {
        let ancestor = collection.ancestorScripts(forRequestID: request.id)
        let inheritedCount = ancestor.preScripts.count + ancestor.postScripts.count
        let notice: String? = inheritedCount > 0
            ? "Inheriting \(inheritedCount) parent script(s) from Collection / Folder (applied automatically on send & collection runs)."
            : nil

        return APIScriptsPairEditorView(
            preRequestScript: Binding(
                get: { request.preRequestScript },
                set: { var r = request; r.preRequestScript = $0; appState.updateAPIRequest(r) }
            ),
            postResponseScript: Binding(
                get: { request.postResponseScript },
                set: { var r = request; r.postResponseScript = $0; appState.updateAPIRequest(r) }
            ),
            inheritedNotice: notice,
            onExtractRules: {
                let (rules, exts) = APIFormatCodec.parsePostmanTestScriptHints(request.postResponseScript)
                var r = request
                r.assertions.append(contentsOf: rules)
                r.extractors.append(contentsOf: exts)
                appState.updateAPIRequest(r)
                appState.showBanner("Extracted \(rules.count) assertion(s) & \(exts.count) variable extractor(s)")
            }
        )
    }

    // MARK: - Response & Collection Runner Bottom Pane

    private func responseAndRunnerPane(
        collection: APICollection,
        request: APIRequestItem,
        effectiveAuth: APIAuthConfig,
        mergedVars: [String: String]
    ) -> some View {
        VStack(spacing: 0) {
            // Header Strip
            HStack(spacing: 8) {
                if appState.apiCollectionRunSummary != nil || appState.apiCollectionRunProgress != nil {
                    Picker("", selection: $showCollectionRunnerPane) {
                        Text("Response").tag(false)
                        Text("Collection Run").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 196)
                }

                if !showCollectionRunnerPane {
                    ForEach(ResponseViewerTab.allCases) { tab in
                        let selected = activeResponseTab == tab
                        Button {
                            activeResponseTab = tab
                        } label: {
                            Text(responseTabTitle(tab))
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? CeptraTheme.textPrimary : CeptraTheme.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(selected ? CeptraTheme.hoverBG : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 8)

                if let res = appState.apiLastResult, !showCollectionRunnerPane {
                    statusMetricsBadges(res)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            if showCollectionRunnerPane {
                collectionRunnerView
            } else {
                singleResponseView(collection: collection, request: request, effectiveAuth: effectiveAuth, mergedVars: mergedVars)
            }
        }
        .background(CeptraTheme.canvasBG)
    }

    private func responseTabTitle(_ tab: ResponseViewerTab) -> String {
        guard let res = appState.apiLastResult else {
            return tab == .history && !appState.apiExecutionHistory.isEmpty ? "History (\(appState.apiExecutionHistory.count))" : tab.rawValue
        }
        switch tab {
        case .headers: return "Headers (\(res.responseHeaders.count))"
        case .cookies: return "Cookies (\(res.cookies.count))"
        case .assertions:
            let pass = res.assertionResults.filter(\.passed).count
            return res.assertionResults.isEmpty ? "Assertions" : "Assertions (\(pass)/\(res.assertionResults.count))"
        case .console:
            return res.scriptLogs.isEmpty ? "Console" : "Console (\(res.scriptLogs.count))"
        case .history:
            return "History (\(appState.apiExecutionHistory.count))"
        default:
            return tab.rawValue
        }
    }

    @ViewBuilder
    private func statusMetricsBadges(_ res: APIExecutionResult) -> some View {
        HStack(spacing: 8) {
            if res.isSkipped {
                Text("SKIPPED")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(CeptraTheme.warning)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(CeptraTheme.warning.opacity(0.14), in: Capsule())
            } else if let code = res.statusCode {
                let color: Color = code < 300 ? CeptraTheme.success : (code < 400 ? CeptraTheme.cyan : (code < 500 ? CeptraTheme.warning : CeptraTheme.failure))
                Text("\(code) \(res.statusText ?? "")")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(color.opacity(0.14), in: Capsule())
            } else if res.errorMessage != nil {
                Text("ERROR")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(CeptraTheme.failure)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(CeptraTheme.failure.opacity(0.14), in: Capsule())
            }
            Text("\(res.durationMs) ms")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(CeptraTheme.textSecondary)
            Text(ByteCountFormatter.string(fromByteCount: Int64(res.responseBodyByteCount), countStyle: .memory))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(CeptraTheme.textMuted)
        }
    }

    @ViewBuilder
    private func singleResponseView(
        collection: APICollection,
        request: APIRequestItem,
        effectiveAuth: APIAuthConfig,
        mergedVars: [String: String]
    ) -> some View {
        switch activeResponseTab {
        case .code:
            let generated = APICodeGenerator.snippet(
                for: request,
                effectiveAuth: effectiveAuth,
                variables: mergedVars,
                inheritedHeaders: collection.inheritedEffectiveHeaders(forRequestID: request.id),
                language: selectedSnippetLang
            )
            let codeLang = APICodeLanguage.from(snippetLanguage: selectedSnippetLang)
            let contextKey = "\(request.id.uuidString)::\(selectedSnippetLang.rawValue)::\(generated.hashValue)"
            let displayedText = (snippetDraftContextKey == contextKey && snippetHasManualEdits)
                ? snippetDraftText
                : generated

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Picker("", selection: $selectedSnippetLang) {
                        ForEach(APICodeSnippetLanguage.allCases) { lang in
                            Text(lang.rawValue).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 420)

                    Text(codeLang.displayName)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(CeptraTheme.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())

                    if snippetHasManualEdits && snippetDraftContextKey == contextKey {
                        Button("Reset") {
                            snippetDraftText = generated
                            snippetHasManualEdits = false
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Revert edits back to auto-generated snippet")
                    }

                    Spacer()

                    Button {
                        let formatted = APICodeFormatter.beautify(displayedText, language: codeLang)
                        snippetDraftContextKey = contextKey
                        snippetDraftText = formatted
                        snippetHasManualEdits = (formatted != generated)
                    } label: {
                        Label("Beautify", systemImage: "wand.and.stars")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Format & beautify the \(codeLang.displayName) snippet")

                    Button("Copy Snippet") {
                        appState.copyTextToPasteboard(displayedText, label: "\(selectedSnippetLang.rawValue) snippet")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Generate Full Suite File…") {
                        appState.generateAutomatedTestSuiteFile(from: collection)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.accent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)

                APISyntaxCodeEditor(
                    text: Binding(
                        get: { displayedText },
                        set: { newVal in
                            snippetDraftContextKey = contextKey
                            snippetDraftText = newVal
                            snippetHasManualEdits = (newVal != generated)
                        }
                    ),
                    language: codeLang,
                    isEditable: true,
                    fontSize: 12,
                    highlightTemplates: true
                )
                .padding([.horizontal, .bottom], 10)
            }

        case .history:
            if appState.apiExecutionHistory.isEmpty {
                emptyResponseHint("Send requests to build your live execution history.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(appState.apiExecutionHistory) { item in
                            Button {
                                appState.apiResultsByRequestID[item.requestID] = item
                                if let ownerCol = appState.apiCollections.first(where: { $0.request(withID: item.requestID) != nil }) {
                                    appState.openAPITab(for: .request(collectionID: ownerCol.id, requestID: item.requestID))
                                }
                                appState.apiLastResult = item
                                activeResponseTab = item.isSkipped ? .console : .body
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.method.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(methodColor(item.method))
                                        .frame(width: 44, alignment: .leading)
                                    Text(item.requestName)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(CeptraTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(item.resolvedURL)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    if item.isSkipped {
                                        Text("SKIP")
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(CeptraTheme.warning)
                                    } else if let code = item.statusCode {
                                        Text("\(code)")
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(code < 400 ? CeptraTheme.success : CeptraTheme.failure)
                                    }
                                    Text("\(item.durationMs)ms")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(appState.apiLastResult?.id == item.id ? CeptraTheme.activeBG : CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                }
            }

        default:
            if let res = appState.apiLastResult {
                switch activeResponseTab {
                case .body:
                    VStack(spacing: 0) {
                        if res.isSkipped {
                            HStack(spacing: 8) {
                                Image(systemName: "forward.end.circle.fill")
                                    .foregroundStyle(CeptraTheme.warning)
                                Text("Request skipped via pm.execution.skipRequest() in Pre-request script. Check Console for script logs.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                Spacer()
                            }
                            .padding(12)
                            .background(CeptraTheme.warning.opacity(0.1))
                            Spacer()
                        } else if let err = res.errorMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(CeptraTheme.failure)
                                Text(err)
                                    .font(.system(size: 12))
                                    .foregroundStyle(CeptraTheme.failure)
                                    .textSelection(.enabled)
                                Spacer()
                            }
                            .padding(12)
                            .background(CeptraTheme.failure.opacity(0.1))
                        } else {
                            let respContentType = res.responseHeaders.first(where: { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame })?.value ?? ""
                            let respLang = APICodeLanguage.from(contentType: respContentType, content: res.responseBody)
                            let formattedRespBody: String = {
                                guard prettyPrintResponse else { return res.responseBody }
                                if respLang == .json { return res.prettyResponseBody }
                                if respLang == .xml || respLang == .html {
                                    return APICodeFormatter.beautify(res.responseBody, language: respLang)
                                }
                                return res.prettyResponseBody
                            }()

                            HStack(spacing: 8) {
                                Picker("", selection: $prettyPrintResponse) {
                                    Text("Pretty").tag(true)
                                    Text("Raw").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 130)

                                Text(respLang.displayName)
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())

                                if let t = res.timings {
                                    timingSummaryRow(t)
                                }

                                Spacer()

                                Button("Copy Body") {
                                    appState.copyTextToPasteboard(formattedRespBody, label: "response body")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)

                            if !res.extractedVariables.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(CeptraTheme.accent)
                                    Text("Extracted:")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(CeptraTheme.textSecondary)
                                    ForEach(res.extractedVariables.keys.sorted(), id: \.self) { k in
                                        Text("{{\(k)}} = \(res.extractedVariables[k] ?? "")")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(CeptraTheme.cyan)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.bottom, 6)
                            }

                            APISyntaxCodeEditor(
                                text: .constant(formattedRespBody),
                                language: respLang,
                                isEditable: false,
                                fontSize: 12,
                                highlightTemplates: false
                            )
                            .padding([.horizontal, .bottom], 10)
                        }
                    }

                case .headers:
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(res.responseHeaders) { h in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(h.key)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.cyan)
                                        .frame(width: 210, alignment: .leading)
                                        .textSelection(.enabled)
                                    Text(h.value)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.textPrimary)
                                        .textSelection(.enabled)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 3)
                            }
                        }
                        .padding(.vertical, 8)
                    }

                case .cookies:
                    if res.cookies.isEmpty {
                        emptyResponseHint("No Set-Cookie headers returned by this endpoint.")
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(res.cookies) { c in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(c.name)=\(c.value)")
                                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                            .textSelection(.enabled)
                                        Text("\(c.domain)\(c.path) \(c.attributes)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(CeptraTheme.textMuted)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                    }

                case .assertions:
                    if res.assertionResults.isEmpty {
                        emptyResponseHint("Add rules in the Assertions tab or write pm.test(...) / pm.expect(...) in Scripts to validate status, latency, headers, or JSON fields.")
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(res.assertionResults) { a in
                                    HStack(spacing: 8) {
                                        Image(systemName: a.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                            .foregroundStyle(a.passed ? CeptraTheme.success : CeptraTheme.failure)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(a.title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundStyle(CeptraTheme.textPrimary)
                                            if let msg = a.message {
                                                Text(msg)
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(CeptraTheme.failure)
                                                    .textSelection(.enabled)
                                            } else if let actual = a.actual {
                                                Text("Actual: \(actual)")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(CeptraTheme.textMuted)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background((a.passed ? CeptraTheme.success : CeptraTheme.failure).opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                }
                            }
                            .padding(10)
                        }
                    }

                case .console:
                    let hasVarChanges = !res.environmentUpdates.isEmpty || !res.environmentUnsets.isEmpty
                        || !res.collectionUpdates.isEmpty || !res.collectionUnsets.isEmpty
                    if res.scriptLogs.isEmpty && !hasVarChanges {
                        emptyResponseHint("Use console.log(...), pm.environment.set(...), pm.collectionVariables.set(...), or pm.test(...) in Pre-request / Post-response scripts to inspect live script output here.")
                    } else {
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                Text("Script Console")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textSecondary)
                                if res.scriptLogs.contains(where: { $0.level == .error }) {
                                    Text("Has Errors")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(CeptraTheme.failure)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(CeptraTheme.failure.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                                if !res.scriptLogs.isEmpty {
                                    Button("Copy Logs") {
                                        let joined = res.scriptLogs.map { "[\($0.level.rawValue.uppercased())] [\($0.source)] \($0.message)" }.joined(separator: "\n")
                                        appState.copyTextToPasteboard(joined, label: "script console logs")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .overlay(alignment: .bottom) {
                                Rectangle().fill(CeptraTheme.border).frame(height: 1)
                            }

                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 5) {
                                    if hasVarChanges {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 8) {
                                                Image(systemName: "bolt.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(CeptraTheme.accent)
                                                Text("Variables:")
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(CeptraTheme.textSecondary)
                                                ForEach(res.environmentUpdates.keys.sorted(), id: \.self) { k in
                                                    Text("env.\(k)=\(res.environmentUpdates[k] ?? "")")
                                                        .font(.system(size: 10.5, design: .monospaced))
                                                        .foregroundStyle(CeptraTheme.success)
                                                        .lineLimit(1)
                                                }
                                                ForEach(res.environmentUnsets.sorted(), id: \.self) { k in
                                                    Text("unset env.\(k)")
                                                        .font(.system(size: 10.5, design: .monospaced))
                                                        .foregroundStyle(CeptraTheme.warning)
                                                        .lineLimit(1)
                                                }
                                                ForEach(res.collectionUpdates.keys.sorted(), id: \.self) { k in
                                                    Text("col.\(k)=\(res.collectionUpdates[k] ?? "")")
                                                        .font(.system(size: 10.5, design: .monospaced))
                                                        .foregroundStyle(CeptraTheme.cyan)
                                                        .lineLimit(1)
                                                }
                                                ForEach(res.collectionUnsets.sorted(), id: \.self) { k in
                                                    Text("unset col.\(k)")
                                                        .font(.system(size: 10.5, design: .monospaced))
                                                        .foregroundStyle(CeptraTheme.warning)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                        }
                                        .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 6))
                                    }

                                    ForEach(res.scriptLogs) { entry in
                                        let levelColor: Color = {
                                            switch entry.level {
                                            case .error: return CeptraTheme.failure
                                            case .warn: return CeptraTheme.warning
                                            case .info: return CeptraTheme.cyan
                                            case .log: return CeptraTheme.textSecondary
                                            }
                                        }()
                                        HStack(alignment: .top, spacing: 8) {
                                            Text(entry.level.rawValue.uppercased())
                                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(levelColor)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(levelColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                                                .frame(width: 46, alignment: .center)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(entry.source)
                                                    .font(.system(size: 10, weight: .medium))
                                                    .foregroundStyle(CeptraTheme.textMuted)
                                                Text(entry.message)
                                                    .font(.system(size: 11.5, design: .monospaced))
                                                    .foregroundStyle(entry.level == .error ? CeptraTheme.failure : CeptraTheme.textPrimary)
                                                    .textSelection(.enabled)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            entry.level == .error ? CeptraTheme.failure.opacity(0.08) : CeptraTheme.panelBG,
                                            in: RoundedRectangle(cornerRadius: 6)
                                        )
                                    }
                                }
                                .padding(10)
                            }
                        }
                    }

                default:
                    EmptyView()
                }
            } else {
                emptyResponseHint("Press Send (⌘↩) to execute this request and inspect Body, Headers, Cookies, Timings, and Assertions.")
            }
        }
    }

    private func timingSummaryRow(_ t: TimeTravelNetworkTimings) -> some View {
        HStack(spacing: 8) {
            if let dns = t.dnsMs { timingChip("DNS", ms: dns) }
            if let tcp = t.connectMs { timingChip("TCP", ms: tcp) }
            if let tls = t.tlsMs { timingChip("TLS", ms: tls) }
            if let ttfb = t.ttfbMs { timingChip("TTFB", ms: ttfb) }
            if let dl = t.downloadMs { timingChip("DL", ms: dl) }
        }
    }

    private func timingChip(_ label: String, ms: Int) -> some View {
        Text("\(label) \(ms)ms")
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(CeptraTheme.textMuted)
    }

    private func openRequestResultInTab(_ item: APIExecutionResult) {
        appState.apiResultsByRequestID[item.requestID] = item
        if let ownerCol = appState.apiCollections.first(where: { $0.request(withID: item.requestID) != nil }) {
            appState.openAPITab(for: .request(collectionID: ownerCol.id, requestID: item.requestID))
        }
        appState.apiLastResult = item
        showCollectionRunnerPane = false
        activeResponseTab = item.isSkipped ? .console : (item.assertionResults.isEmpty ? .body : .assertions)
    }

    private var collectionRunnerView: some View {
        APICollectionRunnerCompactPane(
            onOpenRequestResult: { item in
                openRequestResultInTab(item)
            },
            onOpenFullHistory: {
                showingRunHistorySheet = true
            }
        )
        .environmentObject(appState)
    }

    private func emptyResponseHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(CeptraTheme.textMuted)
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyWorkspaceStage: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "network")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(CeptraTheme.cyan)
                Text("Ceptra API Client Studio")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(CeptraTheme.textPrimary)
                Text("Import, edit, run, and export collections & environments from Postman, Insomnia, OpenAPI, HAR, .http, or cURL — without leaving Ceptra.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CeptraTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)

                HStack(spacing: 8) {
                    Button("Import Postman / Insomnia / OpenAPI…") {
                        appState.presentImportAPIFilePanel()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CeptraTheme.accent)

                    Button("Import cURL…") {
                        showingImportCurlSheet = true
                    }
                    .buttonStyle(.bordered)

                    Button("Generate Sample Files on Disk…") {
                        appState.generateSampleAPIImportFilesPanel()
                    }
                    .buttonStyle(.bordered)
                }

                Button {
                    appState.presentImportAPIFilePanel()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CeptraTheme.accent)
                        Text("Drag & drop files or folders anywhere here to import (.json, .har, .http, .rest, .env, .curl)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: 520)
                    .background(CeptraTheme.panelBG.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                CeptraTheme.borderStrong.opacity(0.85),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    )
                }
                .buttonStyle(.plain)
                .help("Click to browse files or drag & drop files/folders anywhere in API Studio")

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("TRY LIVE RUNNABLE EXAMPLES")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(CeptraTheme.textMuted)
                        Spacer()
                        Button("Load All 3 Examples") {
                            appState.loadAllAPIExamples()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CeptraTheme.accent)
                        .buttonStyle(.plain)
                    }

                    ForEach(APIStudioStore.ExampleTemplate.allCases) { tpl in
                        Button {
                            appState.loadAPIExample(tpl)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: tpl.symbolName)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(CeptraTheme.cyan)
                                    .frame(width: 28, height: 28)
                                    .background(CeptraTheme.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tpl.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(CeptraTheme.textPrimary)
                                    Text(tpl.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 14))
                                    .foregroundStyle(CeptraTheme.accent)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(CeptraTheme.panelBG, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CeptraTheme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 520)
                .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(CeptraTheme.canvasBG)
    }

    private func shortMethodLabel(_ method: APIHTTPMethod) -> String {
        switch method {
        case .delete: return "DEL"
        case .options: return "OPT"
        case .patch: return "PAT"
        default: return method.rawValue
        }
    }

    private func methodColor(_ method: APIHTTPMethod) -> Color {
        switch method {
        case .get: return CeptraTheme.success
        case .post: return CeptraTheme.accent
        case .put: return CeptraTheme.accentWarm
        case .patch: return CeptraTheme.violet
        case .delete: return CeptraTheme.failure
        case .head, .options: return CeptraTheme.cyan
        }
    }
}

// MARK: - Environment Manager Sheet

struct APIEnvironmentManagerSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedEnvID: UUID?
    @State private var revealedSecretIDs: Set<UUID> = []
    @State private var redactSecretsOnExport: Bool = true
    @State private var isBulkMode: Bool = false
    @State private var bulkText: String = ""
    @State private var bulkIsDirty: Bool = false
    @State private var bulkTarget: APIEnvBulkEditTarget = .both

    private var selectedEnv: APIEnvironment? {
        if let id = selectedEnvID, let found = appState.apiEnvironments.first(where: { $0.id == id }) {
            return found
        }
        return appState.apiEnvironments.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Environments & Variables", systemImage: "slider.horizontal.3")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button("Import Environment…") {
                    if isBulkMode && bulkIsDirty, let env = selectedEnv {
                        commitBulkEdit(for: env)
                    }
                    dismiss()
                    DispatchQueue.main.async {
                        appState.presentImportAPIFilePanel()
                    }
                }
                .controlSize(.small)
                Button("Done") {
                    if isBulkMode && bulkIsDirty, let env = selectedEnv {
                        commitBulkEdit(for: env)
                    }
                    dismiss()
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(CeptraTheme.sidebarBG)
            .overlay(alignment: .bottom) {
                Rectangle().fill(CeptraTheme.border).frame(height: 1)
            }

            HStack(spacing: 0) {
                // Left list of environments
                VStack(spacing: 6) {
                    HStack {
                        Text("ENVIRONMENTS")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CeptraTheme.textMuted)
                        Spacer()
                        Button {
                            let created = appState.createAPIEnvironment()
                            selectedEnvID = created.id
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 10)

                    List(selection: $selectedEnvID) {
                        ForEach(appState.apiEnvironments) { env in
                            HStack {
                                Circle()
                                    .fill(appState.apiActiveEnvironmentID == env.id ? CeptraTheme.success : Color.clear)
                                    .frame(width: 6, height: 6)
                                Text(env.name)
                                    .font(.system(size: 12, weight: appState.apiActiveEnvironmentID == env.id ? .semibold : .regular))
                                Spacer()
                                Text("\(env.variables.count)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(CeptraTheme.textMuted)
                            }
                            .tag(env.id)
                            .contextMenu {
                                Button("Set as Active") {
                                    appState.apiActiveEnvironmentID = env.id
                                    appState.saveAPIStudio()
                                }
                                Button("Duplicate") { appState.duplicateAPIEnvironment(id: env.id) }
                                Button("Delete", role: .destructive) { appState.deleteAPIEnvironment(id: env.id) }
                            }
                        }
                    }
                    .listStyle(.sidebar)

                    HStack(spacing: 5) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 10))
                        Text("Drop .env or Postman env JSON")
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(CeptraTheme.textMuted)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
                .frame(width: 210)
                .background(CeptraTheme.sidebarBG)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(CeptraTheme.border).frame(width: 1)
                }

                // Right variable editor
                if let env = selectedEnv {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            TextField("Environment Name", text: Binding(
                                get: { env.name },
                                set: { var copy = env; copy.name = $0; appState.updateAPIEnvironment(copy) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, weight: .semibold))

                            Button(appState.apiActiveEnvironmentID == env.id ? "Active" : "Set Active") {
                                appState.apiActiveEnvironmentID = env.id
                                appState.saveAPIStudio()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appState.apiActiveEnvironmentID == env.id ? CeptraTheme.success : CeptraTheme.accent)
                            .controlSize(.small)

                            Menu("Export") {
                                ForEach(APIExportEnvironmentFormat.allCases) { fmt in
                                    Button(fmt.rawValue) {
                                        let targetEnv = (isBulkMode && bulkIsDirty) ? commitBulkEdit(for: env) : env
                                        appState.exportAPIEnvironment(targetEnv, format: fmt, redactSecrets: redactSecretsOnExport)
                                    }
                                }
                            }
                            .controlSize(.small)
                        }
                        .padding(12)

                        HStack(spacing: 8) {
                            Toggle("Redact secrets on export", isOn: $redactSecretsOnExport)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11))

                            if !isBulkMode && !env.variables.isEmpty {
                                envBatchActionsMenu(for: env)
                            }

                            Spacer(minLength: 6)

                            Picker("", selection: Binding<Bool>(
                                get: { isBulkMode },
                                set: { enteringBulk in
                                    if enteringBulk {
                                        bulkText = APIKeyValueBulkCodec.serialize(env.variables, target: bulkTarget)
                                        bulkIsDirty = false
                                        isBulkMode = true
                                    } else {
                                        if bulkIsDirty { commitBulkEdit(for: env) }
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
                        .padding(.bottom, 8)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(CeptraTheme.border).frame(height: 1)
                        }

                        if isBulkMode {
                            let preview = APIKeyValueBulkCodec.parseEnvironmentVariables(
                                bulkText,
                                existing: env.variables,
                                target: bulkTarget
                            )
                            let enabledCount = preview.filter(\.isEnabled).count
                            let disabledCount = preview.count - enabledCount

                            VStack(spacing: 6) {
                                HStack(spacing: 8) {
                                    Text("Target:")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(CeptraTheme.textSecondary)

                                    Picker("", selection: $bulkTarget) {
                                        ForEach(APIEnvBulkEditTarget.allCases) { target in
                                            Text(target.rawValue).tag(target)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    .frame(maxWidth: 300)

                                    Text("\(enabledCount) active\(disabledCount > 0 ? " · \(disabledCount) disabled" : "")")
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(CeptraTheme.cyan)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(CeptraTheme.cyan.opacity(0.12), in: Capsule())

                                    Spacer(minLength: 6)

                                    if bulkIsDirty {
                                        Button("Reset") {
                                            bulkText = APIKeyValueBulkCodec.serialize(env.variables, target: bulkTarget)
                                            bulkIsDirty = false
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }

                                    Button("Apply") {
                                        commitBulkEdit(for: env)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CeptraTheme.accent)
                                    .controlSize(.mini)
                                    .disabled(!bulkIsDirty)
                                }

                                HStack(spacing: 6) {
                                    Text("Supports .env (KEY=value, export KEY=\"val\"), Postman key:value, and # or // for disabled rows.")
                                        .font(.system(size: 10))
                                        .foregroundStyle(CeptraTheme.textMuted)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer()
                                    if env.variables.contains(where: \.isSecret) {
                                        Label("Secrets shown in plain text · lock flags preserved", systemImage: "lock.trianglebadge.exclamationmark")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(CeptraTheme.accentWarm)
                                    }
                                }

                                APISyntaxCodeEditor(
                                    text: Binding(
                                        get: { bulkText },
                                        set: { bulkText = $0; bulkIsDirty = true }
                                    ),
                                    language: .keyvalue,
                                    placeholder: "BASE_URL=https://api.example.com\nexport API_KEY=\"your-token\"\n# DEBUG=true",
                                    fontSize: 12
                                )
                            }
                            .padding(12)
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Text("").frame(width: 20)
                                        Text("KEY").frame(maxWidth: .infinity, alignment: .leading)
                                        Text("INITIAL (SHARED)").frame(maxWidth: .infinity, alignment: .leading)
                                        Text("CURRENT (LOCAL)").frame(maxWidth: .infinity, alignment: .leading)
                                        Text("").frame(width: 56)
                                    }
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(CeptraTheme.textMuted)

                                    ForEach(Array(env.variables.enumerated()), id: \.element.id) { idx, v in
                                        let isMasked = v.isSecret && !revealedSecretIDs.contains(v.id)
                                        HStack(spacing: 6) {
                                            Toggle("", isOn: Binding(
                                                get: { v.isEnabled },
                                                set: { var copy = env; copy.variables[idx].isEnabled = $0; appState.updateAPIEnvironment(copy) }
                                            ))
                                            .toggleStyle(.checkbox)
                                            .labelsHidden()

                                            TextField("key", text: Binding(
                                                get: { v.key },
                                                set: { var copy = env; copy.variables[idx].key = $0; appState.updateAPIEnvironment(copy) }
                                            ))
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 11.5, design: .monospaced))

                                            Group {
                                                if isMasked {
                                                    SecureField("initial", text: Binding(
                                                        get: { v.initialValue },
                                                        set: { var copy = env; copy.variables[idx].initialValue = $0; appState.updateAPIEnvironment(copy) }
                                                    ))
                                                } else {
                                                    TextField("initial", text: Binding(
                                                        get: { v.initialValue },
                                                        set: { var copy = env; copy.variables[idx].initialValue = $0; appState.updateAPIEnvironment(copy) }
                                                    ))
                                                }
                                            }
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 11.5, design: .monospaced))

                                            Group {
                                                if isMasked {
                                                    SecureField("current", text: Binding(
                                                        get: { v.currentValue },
                                                        set: { var copy = env; copy.variables[idx].currentValue = $0; appState.updateAPIEnvironment(copy) }
                                                    ))
                                                } else {
                                                    TextField("current", text: Binding(
                                                        get: { v.currentValue },
                                                        set: { var copy = env; copy.variables[idx].currentValue = $0; appState.updateAPIEnvironment(copy) }
                                                    ))
                                                }
                                            }
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 11.5, design: .monospaced))

                                            Button {
                                                var copy = env
                                                copy.variables[idx].isSecret.toggle()
                                                appState.updateAPIEnvironment(copy)
                                            } label: {
                                                Image(systemName: v.isSecret ? "lock.fill" : "lock.open")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(v.isSecret ? CeptraTheme.accentWarm : CeptraTheme.textMuted)
                                            }
                                            .buttonStyle(.plain)
                                            .help(v.isSecret ? "Marked as secret (click to unmark)" : "Mark as secret")

                                            if v.isSecret {
                                                Button {
                                                    if revealedSecretIDs.contains(v.id) { revealedSecretIDs.remove(v.id) }
                                                    else { revealedSecretIDs.insert(v.id) }
                                                } label: {
                                                    Image(systemName: isMasked ? "eye" : "eye.slash")
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(CeptraTheme.textMuted)
                                                }
                                                .buttonStyle(.plain)
                                            }

                                            Button {
                                                var copy = env
                                                copy.variables.remove(at: idx)
                                                appState.updateAPIEnvironment(copy)
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(CeptraTheme.textMuted)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    Button {
                                        var copy = env
                                        copy.variables.append(APIEnvironmentVariable())
                                        appState.updateAPIEnvironment(copy)
                                    } label: {
                                        Label("Add Variable", systemImage: "plus")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(CeptraTheme.accent)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.top, 4)
                                }
                                .padding(12)
                            }
                        }
                    }
                } else {
                    VStack(spacing: 10) {
                        Text("No environments yet")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CeptraTheme.textSecondary)
                        Button("Create Environment") {
                            let created = appState.createAPIEnvironment()
                            selectedEnvID = created.id
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CeptraTheme.accent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 820, minHeight: 480)
        .background(CeptraTheme.canvasBG)
        .apiStudioFileDropTarget(
            title: "Drop Environment or Collection Files to Import",
            multiItemTitleFormat: { "Drop \($0) Files to Import" },
            subtitle: "Supports Postman Environments, .env files, Insomnia v4, and Ceptra bundles.",
            formatBadges: [".env", "Postman Env", "Insomnia", "Ceptra Bundle"],
            compact: true,
            onDropURLs: { urls in
                if isBulkMode && bulkIsDirty, let env = selectedEnv {
                    commitBulkEdit(for: env)
                }
                let previousIDs = Set(appState.apiEnvironments.map(\.id))
                appState.importAPIFiles(urls: urls)
                if appState.pendingAPIImportPlan == nil {
                    if let newlyAdded = appState.apiEnvironments.last(where: { !previousIDs.contains($0.id) }) {
                        selectedEnvID = newlyAdded.id
                    } else if let activeID = appState.apiActiveEnvironmentID {
                        selectedEnvID = activeID
                    }
                }
            },
            onDropUnreadable: {
                appState.showBanner("Could not read dropped file(s).", isError: true)
            }
        )
        .onAppear {
            selectedEnvID = appState.apiActiveEnvironmentID ?? appState.apiEnvironments.first?.id
        }
        .onChange(of: selectedEnvID) { oldID, newID in
            guard isBulkMode else { return }
            if bulkIsDirty, let oldID, let prevEnv = appState.apiEnvironments.first(where: { $0.id == oldID }) {
                commitBulkEdit(for: prevEnv)
            }
            if let newID, let nextEnv = appState.apiEnvironments.first(where: { $0.id == newID }) {
                bulkText = APIKeyValueBulkCodec.serialize(nextEnv.variables, target: bulkTarget)
            } else {
                bulkText = ""
            }
            bulkIsDirty = false
        }
        .onChange(of: bulkTarget) { oldTarget, newTarget in
            guard isBulkMode, let env = selectedEnv else { return }
            if bulkIsDirty {
                let parsed = APIKeyValueBulkCodec.parseEnvironmentVariables(bulkText, existing: env.variables, target: oldTarget)
                var copy = env
                copy.variables = parsed
                appState.updateAPIEnvironment(copy)
                bulkText = APIKeyValueBulkCodec.serialize(parsed, target: newTarget)
            } else {
                bulkText = APIKeyValueBulkCodec.serialize(env.variables, target: newTarget)
            }
            bulkIsDirty = false
        }
    }

    private func envBatchActionsMenu(for env: APIEnvironment) -> some View {
        Menu {
            Button("Enable All") {
                var copy = env
                copy.variables = copy.variables.map { var c = $0; c.isEnabled = true; return c }
                appState.updateAPIEnvironment(copy)
            }
            Button("Disable All") {
                var copy = env
                copy.variables = copy.variables.map { var c = $0; c.isEnabled = false; return c }
                appState.updateAPIEnvironment(copy)
            }
            Button("Remove Disabled") {
                var copy = env
                copy.variables = copy.variables.filter(\.isEnabled)
                appState.updateAPIEnvironment(copy)
            }
            .disabled(env.variables.allSatisfy(\.isEnabled))
            Divider()
            Button("Copy as .env") {
                let txt = APIKeyValueBulkCodec.serialize(env.variables, target: bulkTarget)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(txt, forType: .string)
            }
            if env.variables.contains(where: \.isSecret) {
                Button("Copy as .env (Secrets Redacted)") {
                    let redacted = env.variables.map { v -> APIEnvironmentVariable in
                        guard v.isSecret else { return v }
                        var c = v
                        c.initialValue = ""
                        c.currentValue = ""
                        return c
                    }
                    let txt = APIKeyValueBulkCodec.serialize(redacted, target: bulkTarget)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(txt, forType: .string)
                }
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

    @discardableResult
    private func commitBulkEdit(for env: APIEnvironment) -> APIEnvironment {
        let parsed = APIKeyValueBulkCodec.parseEnvironmentVariables(
            bulkText,
            existing: env.variables,
            target: bulkTarget
        )
        var copy = env
        copy.variables = parsed
        appState.updateAPIEnvironment(copy)
        bulkText = APIKeyValueBulkCodec.serialize(parsed, target: bulkTarget)
        bulkIsDirty = false
        return copy
    }
}

// MARK: - Import cURL Sheet

struct APIImportCurlSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var curlText: String = ""
    @State private var targetCollectionID: UUID?

    private var previewRequests: [APIRequestItem] {
        APIFormatCodec.parseCurlCommands(curlText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Import cURL Command(s)", systemImage: "terminal")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button {
                    curlText = APICodeFormatter.beautify(curlText, language: .curl)
                } label: {
                    Label("Beautify", systemImage: "wand.and.stars")
                }
                .controlSize(.small)
                .disabled(curlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Paste from Clipboard") {
                    if let s = NSPasteboard.general.string(forType: .string) {
                        curlText = s
                    }
                }
                .controlSize(.small)
            }

            APISyntaxCodeEditor(
                text: $curlText,
                language: .curl,
                placeholder: "curl -X POST 'https://api.example.com/items' -H 'Content-Type: application/json' -d '{\"name\":\"demo\"}'",
                fontSize: 12
            )
            .frame(minHeight: 150)

            HStack {
                Text("Target Collection:")
                    .font(.system(size: 12))
                    .foregroundStyle(CeptraTheme.textSecondary)
                Picker("", selection: $targetCollectionID) {
                    Text("New Collection").tag(UUID?.none)
                    ForEach(appState.apiCollections) { col in
                        Text(col.name).tag(UUID?.some(col.id))
                    }
                }
                .labelsHidden()
                Spacer()
                Text(previewRequests.isEmpty ? "No cURL detected yet" : "Detected \(previewRequests.count) request(s)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(previewRequests.isEmpty ? CeptraTheme.textMuted : CeptraTheme.success)
            }

            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 10))
                    Text("Tip: Drop a .curl, .sh, or .txt file here")
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(CeptraTheme.textMuted)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Import") {
                    appState.importAPICurl(curlText, targetCollectionID: targetCollectionID)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(CeptraTheme.accent)
                .disabled(previewRequests.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 560, height: 320)
        .background(CeptraTheme.canvasBG)
        .apiStudioFileDropTarget(
            title: "Drop File to Load cURL Commands",
            multiItemTitleFormat: { "Drop \($0) Files to Import" },
            subtitle: "Loads .curl / .sh / .txt cURL commands into the editor, or imports other API formats directly.",
            formatBadges: [".curl", ".sh", ".txt", "Postman", "OpenAPI", ".http"],
            compact: true,
            onDropURLs: { urls in
                handleDroppedFiles(urls)
            },
            onDropUnreadable: {
                appState.showBanner("Could not read dropped file(s).", isError: true)
            }
        )
        .onAppear {
            targetCollectionID = appState.selectedAPICollection?.id
        }
    }

    private func handleDroppedFiles(_ urls: [URL]) {
        let resolved = APIImportFileResolver.resolve(urls: urls)
        guard !resolved.files.isEmpty else {
            if !resolved.errors.isEmpty {
                appState.showBanner(resolved.errors.joined(separator: " · "), isError: true)
            }
            return
        }

        var curlSegments: [String] = []
        var allAreCurl = true
        for fileURL in resolved.files {
            let didAccess = fileURL.startAccessingSecurityScopedResource()
            defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: fileURL),
                  let text = String(data: data, encoding: .utf8),
                  !APIFormatCodec.parseCurlCommands(text).isEmpty else {
                allAreCurl = false
                break
            }
            curlSegments.append(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if allAreCurl && !curlSegments.isEmpty {
            let combined = curlSegments.joined(separator: "\n\n")
            if curlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                curlText = combined
            } else {
                curlText = curlText.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + combined
            }
            return
        }

        dismiss()
        DispatchQueue.main.async {
            appState.importAPIFiles(urls: urls)
        }
    }
}
