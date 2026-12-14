import AppKit
import CeptraCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

typealias APIStudioSelectionTarget = APIStudioTabTarget

enum APIVariableEditTarget: Equatable, Hashable {
    case environment(UUID)
    case collection(UUID)
}

enum APIExportCollectionFormat: String, CaseIterable, Identifiable {
    case postmanV21 = "Postman Collection v2.1 (JSON)"
    case insomniaV4 = "Insomnia v4 Export (JSON)"
    case httpFile = "REST Client / JetBrains (.http)"
    case ceptraBundle = "Ceptra API Studio Bundle (JSON)"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .postmanV21: return "postman_collection.json"
        case .insomniaV4: return "insomnia_v4.json"
        case .httpFile: return "http"
        case .ceptraBundle: return "ceptra-api.json"
        }
    }

    var contentType: UTType {
        switch self {
        case .httpFile: return .plainText
        default: return .json
        }
    }
}

enum APIExportEnvironmentFormat: String, CaseIterable, Identifiable {
    case postmanEnvironment = "Postman Environment (JSON)"
    case insomniaV4Environment = "Insomnia v4 Environment (JSON)"
    case dotEnv = ".env File"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .postmanEnvironment: return "postman_environment.json"
        case .insomniaV4Environment: return "insomnia_env_v4.json"
        case .dotEnv: return "env"
        }
    }

    var contentType: UTType {
        switch self {
        case .dotEnv: return .plainText
        default: return .json
        }
    }
}

@MainActor
extension AppState {
    // MARK: - Navigation & Lifecycle

    func toggleAPIStudio() {
        isAPIStudioVisible.toggle()
        if isAPIStudioVisible {
            ensureAPIStudioLoaded()
        }
    }

    func openAPIStudio() {
        isAPIStudioVisible = true
        ensureAPIStudioLoaded()
    }

    func loadAPIStudioForCurrentWorkspace() {
        cancelAPIExecution()
        let loaded = apiStudioStore.load(workspaceRoot: workspace?.rootURL)
        apiCollections = loaded.collections
        apiEnvironments = loaded.environments
        apiActiveEnvironmentID = loaded.activeEnvironmentID
            ?? loaded.environments.first?.id
        apiRecentlyClosedTabs = []
        apiResultsByRequestID = [:]
        apiLastResult = nil
        let loadedHistory = apiStudioStore.loadRunHistory(workspaceRoot: workspace?.rootURL)
        apiCollectionRunHistory = loadedHistory
        apiCollectionRunSummary = loadedHistory.first
        let loadedLoadHistory = apiStudioStore.loadLoadTestHistory(workspaceRoot: workspace?.rootURL)
        apiLoadTestHistory = loadedLoadHistory
        apiSelectedLoadTestSummary = loadedLoadHistory.first
        apiActiveLoadSnapshot = nil
        isAPILoadTestRunning = false
        apiLoadTestTask?.cancel()
        apiLoadTestTask = nil
        apiExecutionHistory = []

        let sanitized = APIStudioTabManager.sanitizedTabs(
            loaded.openTabs,
            activeTabID: loaded.activeTabID,
            collections: loaded.collections
        )
        if !sanitized.tabs.isEmpty {
            apiOpenTabs = sanitized.tabs
            if let activeID = sanitized.activeTabID {
                activateAPITab(id: activeID, persist: false)
            } else {
                clearAPISelection()
            }
        } else {
            apiOpenTabs = []
            apiActiveTabID = nil
            if let firstCol = loaded.collections.first {
                if let firstReqID = firstCol.flattenedRequests().first?.request.id {
                    openAPITab(for: .request(collectionID: firstCol.id, requestID: firstReqID), persist: false)
                } else {
                    openAPITab(for: .collection(firstCol.id), persist: false)
                }
            } else {
                clearAPISelection()
            }
        }
        apiHasLoadedStudio = true
    }

    func ensureAPIStudioLoaded() {
        if !apiHasLoadedStudio {
            loadAPIStudioForCurrentWorkspace()
        }
    }

    func saveAPIStudio() {
        let payload = APIStudioWorkspaceData(
            version: 1,
            collections: apiCollections,
            environments: apiEnvironments,
            activeEnvironmentID: apiActiveEnvironmentID,
            openTabs: apiOpenTabs,
            activeTabID: apiActiveTabID
        )
        apiStudioStore.save(payload, workspaceRoot: workspace?.rootURL)
    }

    // MARK: - Active Selection & Effective Environment Helpers

    var activeAPIEnvironment: APIEnvironment? {
        guard let id = apiActiveEnvironmentID else { return nil }
        return apiEnvironments.first(where: { $0.id == id })
    }

    /// Resolves the effective environment for `collection`: if `collection` has a pinned environment
    /// that still exists, it takes precedence over the global active environment.
    func effectiveAPIEnvironment(for collection: APICollection?) -> (environment: APIEnvironment?, isPinned: Bool) {
        if let pinnedID = collection?.pinnedEnvironmentID,
           let pinned = apiEnvironments.first(where: { $0.id == pinnedID }) {
            return (pinned, true)
        }
        return (activeAPIEnvironment, false)
    }

    var activeAPIEffectiveEnvironment: (environment: APIEnvironment?, isPinned: Bool) {
        effectiveAPIEnvironment(for: selectedAPICollection)
    }

    var selectedAPICollection: APICollection? {
        if let cid = apiSelectedCollectionID,
           let found = apiCollections.first(where: { $0.id == cid }) {
            return found
        }
        if let rid = apiSelectedRequestID {
            return apiCollections.first(where: { $0.request(withID: rid) != nil })
        }
        return apiCollections.first
    }

    var selectedAPIRequestContext: (collection: APICollection, request: APIRequestItem, effectiveAuth: APIAuthConfig)? {
        guard let rid = apiSelectedRequestID else { return nil }
        if let cid = apiSelectedCollectionID,
           let col = apiCollections.first(where: { $0.id == cid }),
           let found = col.request(withID: rid) {
            return (col, found.request, found.effectiveAuth)
        }
        for col in apiCollections {
            if let found = col.request(withID: rid) {
                return (col, found.request, found.effectiveAuth)
            }
        }
        return nil
    }

    var selectedAPIFolderContext: (
        collection: APICollection,
        folder: APIFolder,
        breadcrumb: [String],
        inheritedAuth: APIAuthConfig,
        inheritedAuthSource: String,
        inheritedHeaders: [APIInheritedHeader]
    )? {
        guard case .folder(let cid, let fid) = apiSelectionTarget,
              let col = apiCollections.first(where: { $0.id == cid }),
              let folder = col.folder(withID: fid) else {
            return nil
        }
        let inherited = col.inheritedAuthContext(forFolderID: fid) ?? (.none, "Collection \"\(col.name)\"")
        return (
            col,
            folder,
            col.ancestorPath(forFolderID: fid),
            inherited.auth,
            inherited.sourceName,
            col.inheritedHeaders(forFolderID: fid)
        )
    }

    var activeAPIMergedVariables: [String: String] {
        let col = selectedAPICollection
        let effEnv = effectiveAPIEnvironment(for: col).environment
        return APIVariableResolver.mergedVariables(
            collection: col,
            environment: effEnv
        )
    }

    // MARK: - Multi-Tab Management

    var activeAPITab: APIStudioTab? {
        guard let activeID = apiActiveTabID else { return nil }
        return apiOpenTabs.first(where: { $0.id == activeID })
    }

    var isAPICollectionRunning: Bool {
        apiCollectionRunProgress != nil
    }

    func isAPIRequestRunning(_ requestID: UUID) -> Bool {
        apiRunningRequestIDs.contains(requestID)
    }

    private func syncAPIRunningState() {
        isAPIRunning = !apiRunningRequestIDs.isEmpty || apiCollectionRunProgress != nil
    }

    private func clearAPISelection() {
        apiActiveTabID = nil
        apiSelectionTarget = nil
        apiSelectedFolderID = nil
        apiSelectedRequestID = nil
        apiLastResult = nil
    }

    private func applySelection(for target: APIStudioTabTarget) {
        apiSelectionTarget = target
        switch target {
        case .collection(let cid):
            apiSelectedCollectionID = cid
            apiSelectedFolderID = nil
            apiSelectedRequestID = nil
        case .folder(let cid, let fid):
            apiSelectedCollectionID = cid
            apiSelectedFolderID = fid
            apiSelectedRequestID = nil
        case .request(let cid, let rid):
            apiSelectedCollectionID = cid
            apiSelectedFolderID = nil
            apiSelectedRequestID = rid
            apiLastResult = apiResultsByRequestID[rid]
                ?? apiExecutionHistory.first(where: { $0.requestID == rid })
        }
    }

    @discardableResult
    func openAPITab(for target: APIStudioTabTarget, persist: Bool = true) -> APIStudioTab {
        if let existing = apiOpenTabs.first(where: { $0.target == target }) {
            activateAPITab(id: existing.id, persist: persist)
            return existing
        }
        let tab = APIStudioTab(target: target)
        apiOpenTabs.append(tab)
        apiRecentlyClosedTabs.removeAll { $0.target == target }
        activateAPITab(id: tab.id, persist: persist)
        return tab
    }

    func activateAPITab(id: UUID, persist: Bool = true) {
        guard let tab = apiOpenTabs.first(where: { $0.id == id }) else { return }
        apiActiveTabID = tab.id
        applySelection(for: tab.target)
        if persist && apiHasLoadedStudio {
            saveAPIStudio()
        }
    }

    func updateActiveAPITabSubTabs(requestTab: String? = nil, responseTab: String? = nil) {
        guard let activeID = apiActiveTabID,
              let idx = apiOpenTabs.firstIndex(where: { $0.id == activeID }) else { return }
        var changed = false
        if let requestTab, apiOpenTabs[idx].requestSubTabRaw != requestTab {
            apiOpenTabs[idx].requestSubTabRaw = requestTab
            changed = true
        }
        if let responseTab, apiOpenTabs[idx].responseSubTabRaw != responseTab {
            apiOpenTabs[idx].responseSubTabRaw = responseTab
            changed = true
        }
        if changed && apiHasLoadedStudio {
            saveAPIStudio()
        }
    }

    func openNewAPIRequestTab() {
        ensureAPIStudioLoaded()
        if case .folder(let cid, let fid) = apiSelectionTarget {
            _ = addAPIRequest(inCollection: cid, folderID: fid)
            return
        }
        if let col = selectedAPICollection ?? apiCollections.first {
            _ = addAPIRequest(inCollection: col.id)
            return
        }
        _ = createAPICollection()
    }

    func moveAPITab(fromIndex: Int, toIndex: Int) {
        if TabReorderEngine.move(&apiOpenTabs, fromIndex: fromIndex, toIndex: toIndex) {
            saveAPIStudio()
        }
    }

    func selectAdjacentAPITab(offset: Int) {
        guard apiOpenTabs.count > 1 else { return }
        let currentIdx = apiActiveTabID.flatMap { aid in apiOpenTabs.firstIndex(where: { $0.id == aid }) } ?? 0
        let count = apiOpenTabs.count
        let nextIdx = ((currentIdx + offset) % count + count) % count
        activateAPITab(id: apiOpenTabs[nextIdx].id)
    }

    private func applyAPITabClose(_ action: TabBatchCloseAction) {
        let result = TabReorderEngine.applyClose(
            apiOpenTabs,
            activeID: apiActiveTabID?.uuidString,
            action: action,
            id: { $0.id.uuidString }
        )
        guard !result.closed.isEmpty else { return }

        for closed in result.closed {
            apiRecentlyClosedTabs.removeAll { $0.target == closed.target }
            apiRecentlyClosedTabs.append(closed)
        }
        if apiRecentlyClosedTabs.count > 25 {
            apiRecentlyClosedTabs.removeFirst(apiRecentlyClosedTabs.count - 25)
        }

        apiOpenTabs = result.remaining
        if let nextIDStr = result.nextActiveID, let nextID = UUID(uuidString: nextIDStr) {
            activateAPITab(id: nextID, persist: false)
        } else {
            clearAPISelection()
        }
        saveAPIStudio()
    }

    func closeAPITab(id: UUID) {
        applyAPITabClose(.single(id: id.uuidString))
    }

    func closeOtherAPITabs(keeping id: UUID) {
        applyAPITabClose(.others(keepingID: id.uuidString))
    }

    func closeAPITabsToRight(of id: UUID) {
        applyAPITabClose(.toRight(ofID: id.uuidString))
    }

    func closeAPITabsToLeft(of id: UUID) {
        applyAPITabClose(.toLeft(ofID: id.uuidString))
    }

    func closeAllAPITabs() {
        applyAPITabClose(.all)
    }

    func reopenLastClosedAPITab() {
        while let candidate = apiRecentlyClosedTabs.popLast() {
            if APIStudioTabManager.isValid(target: candidate.target, in: apiCollections) {
                if let existing = apiOpenTabs.first(where: { $0.target == candidate.target }) {
                    activateAPITab(id: existing.id)
                } else {
                    apiOpenTabs.append(candidate)
                    activateAPITab(id: candidate.id)
                }
                return
            }
        }
    }

    func pruneInvalidAPITabs(persist: Bool = false) {
        apiRecentlyClosedTabs.removeAll { !APIStudioTabManager.isValid(target: $0.target, in: apiCollections) }
        let sanitized = APIStudioTabManager.sanitizedTabs(
            apiOpenTabs,
            activeTabID: apiActiveTabID,
            collections: apiCollections
        )
        apiOpenTabs = sanitized.tabs
        if let nextID = sanitized.activeTabID {
            activateAPITab(id: nextID, persist: persist)
        } else {
            clearAPISelection()
            if apiCollections.isEmpty {
                apiSelectedCollectionID = nil
            } else if let cid = apiSelectedCollectionID, !apiCollections.contains(where: { $0.id == cid }) {
                apiSelectedCollectionID = apiCollections.first?.id
            }
            if persist && apiHasLoadedStudio {
                saveAPIStudio()
            }
        }
    }

    func selectAPICollection(id: UUID) {
        openAPITab(for: .collection(id))
    }

    func selectAPIFolder(id: UUID, inCollection collectionID: UUID) {
        openAPITab(for: .folder(collectionID: collectionID, folderID: id))
    }

    func selectAPIRequest(id: UUID, inCollection collectionID: UUID) {
        openAPITab(for: .request(collectionID: collectionID, requestID: id))
    }

    func pinEnvironment(_ environmentID: UUID?, forCollection collectionID: UUID) {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return }
        apiCollections[idx].pinnedEnvironmentID = environmentID
        apiCollections[idx].updatedAt = Date()
        saveAPIStudio()
        let colName = apiCollections[idx].name
        if let environmentID, let env = apiEnvironments.first(where: { $0.id == environmentID }) {
            showBanner("Pinned \"\(env.name)\" to \"\(colName)\"")
        } else {
            showBanner("Unpinned environment from \"\(colName)\" (using global active environment)")
        }
    }

    func upsertAPIVariable(key: String, value: String, isSecret: Bool? = nil, target: APIVariableEditTarget) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }
        switch target {
        case .environment(let envID):
            guard let idx = apiEnvironments.firstIndex(where: { $0.id == envID }) else { return }
            if let vIdx = apiEnvironments[idx].variables.lastIndex(where: { $0.isEnabled && $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedKey })
                ?? apiEnvironments[idx].variables.lastIndex(where: { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedKey }) {
                apiEnvironments[idx].variables[vIdx].key = trimmedKey
                apiEnvironments[idx].variables[vIdx].currentValue = value
                if apiEnvironments[idx].variables[vIdx].initialValue.isEmpty && !apiEnvironments[idx].variables[vIdx].isSecret {
                    apiEnvironments[idx].variables[vIdx].initialValue = value
                }
                apiEnvironments[idx].variables[vIdx].isEnabled = true
                if let isSecret { apiEnvironments[idx].variables[vIdx].isSecret = isSecret }
            } else {
                let secret = isSecret ?? false
                apiEnvironments[idx].variables.append(
                    APIEnvironmentVariable(
                        key: trimmedKey,
                        initialValue: secret ? "" : value,
                        currentValue: value,
                        isEnabled: true,
                        isSecret: secret
                    )
                )
            }
            apiEnvironments[idx].updatedAt = Date()
            saveAPIStudio()

        case .collection(let colID):
            guard let idx = apiCollections.firstIndex(where: { $0.id == colID }) else { return }
            if let vIdx = apiCollections[idx].variables.lastIndex(where: { $0.isEnabled && $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedKey })
                ?? apiCollections[idx].variables.lastIndex(where: { $0.key.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedKey }) {
                apiCollections[idx].variables[vIdx].key = trimmedKey
                apiCollections[idx].variables[vIdx].value = value
                apiCollections[idx].variables[vIdx].isEnabled = true
                if let isSecret { apiCollections[idx].variables[vIdx].isSecret = isSecret }
            } else {
                apiCollections[idx].variables.append(
                    APIKeyValueItem(key: trimmedKey, value: value, isEnabled: true, isSecret: isSecret ?? false)
                )
            }
            apiCollections[idx].updatedAt = Date()
            saveAPIStudio()
        }
    }

    func toggleAPIVariableSecret(key: String, target: APIVariableEditTarget) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }
        switch target {
        case .environment(let envID):
            guard let idx = apiEnvironments.firstIndex(where: { $0.id == envID }),
                  let vIdx = apiEnvironments[idx].variables.firstIndex(where: { $0.key == trimmedKey }) else { return }
            apiEnvironments[idx].variables[vIdx].isSecret.toggle()
            apiEnvironments[idx].updatedAt = Date()
            saveAPIStudio()
        case .collection(let colID):
            guard let idx = apiCollections.firstIndex(where: { $0.id == colID }),
                  let vIdx = apiCollections[idx].variables.firstIndex(where: { $0.key == trimmedKey }) else { return }
            apiCollections[idx].variables[vIdx].isSecret.toggle()
            apiCollections[idx].updatedAt = Date()
            saveAPIStudio()
        }
    }

    func deleteAPIVariable(key: String, target: APIVariableEditTarget) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case .environment(let envID):
            guard let idx = apiEnvironments.firstIndex(where: { $0.id == envID }) else { return }
            apiEnvironments[idx].variables.removeAll { $0.key == trimmedKey }
            apiEnvironments[idx].updatedAt = Date()
            saveAPIStudio()
        case .collection(let colID):
            guard let idx = apiCollections.firstIndex(where: { $0.id == colID }) else { return }
            apiCollections[idx].variables.removeAll { $0.key == trimmedKey }
            apiCollections[idx].updatedAt = Date()
            saveAPIStudio()
        }
    }

    // MARK: - Collection / Folder / Request CRUD

    @discardableResult
    func createAPICollection(name: String = "New Collection") -> APICollection {
        let initialReq = APIRequestItem(
            name: "GET Example",
            method: .get,
            url: "{{baseUrl}}/todos/1",
            headers: [APIKeyValueItem(key: "Accept", value: "application/json")],
            assertions: [APIAssertionRule(name: "Status 200", target: .statusCode, op: .equals, expectedValue: "200")]
        )
        let col = APICollection(
            name: name,
            variables: [APIKeyValueItem(key: "baseUrl", value: "https://jsonplaceholder.typicode.com")],
            requests: [initialReq]
        )
        apiCollections.append(col)
        selectAPIRequest(id: initialReq.id, inCollection: col.id)
        saveAPIStudio()
        return col
    }

    func createStarterAPISample() {
        loadAPIExample(.restCRUDChaining)
    }

    func loadAPIExample(_ template: APIStudioStore.ExampleTemplate) {
        ensureAPIStudioLoaded()
        var ex = APIStudioStore.makeExample(template)
        var matchedEnvID: UUID?
        for env in ex.environments {
            if let existing = apiEnvironments.first(where: { $0.name == env.name }) {
                apiActiveEnvironmentID = existing.id
                matchedEnvID = existing.id
            } else {
                apiEnvironments.append(env)
                apiActiveEnvironmentID = env.id
                matchedEnvID = env.id
            }
        }
        // Auto-pin the example collection's matching environment so switching between examples works seamlessly
        ex.collection.pinnedEnvironmentID = matchedEnvID
        apiCollections.append(ex.collection)
        if let firstReqID = ex.collection.flattenedRequests().first?.request.id {
            selectAPIRequest(id: firstReqID, inCollection: ex.collection.id)
        } else {
            selectAPICollection(id: ex.collection.id)
        }
        saveAPIStudio()
        isAPIStudioVisible = true
        showBanner("Loaded example: \(template.shortTitle)")
    }

    func loadAllAPIExamples() {
        ensureAPIStudioLoaded()
        var lastCol: APICollection?
        for template in APIStudioStore.ExampleTemplate.allCases {
            var ex = APIStudioStore.makeExample(template)
            var matchedEnvID: UUID?
            for env in ex.environments {
                if let existing = apiEnvironments.first(where: { $0.name == env.name }) {
                    matchedEnvID = existing.id
                } else {
                    apiEnvironments.append(env)
                    matchedEnvID = env.id
                }
            }
            ex.collection.pinnedEnvironmentID = matchedEnvID
            apiCollections.append(ex.collection)
            lastCol = ex.collection
        }
        if let first = apiCollections.last(where: { $0.id == lastCol?.id }) ?? apiCollections.first {
            if let reqID = first.flattenedRequests().first?.request.id {
                selectAPIRequest(id: reqID, inCollection: first.id)
            } else {
                selectAPICollection(id: first.id)
            }
        }
        if apiActiveEnvironmentID == nil {
            apiActiveEnvironmentID = apiEnvironments.first?.id
        }
        saveAPIStudio()
        isAPIStudioVisible = true
        showBanner("Loaded all \(APIStudioStore.ExampleTemplate.allCases.count) runnable API example collections (environments auto-pinned)")
    }

    func generateSampleAPIImportFilesPanel() {
        let panel = NSSavePanel()
        panel.title = "Create Sample API Collection & Environment Files"
        panel.message = "Generates Postman v2.1, Postman Environment, Insomnia v4, OpenAPI 3.0, .http, and .env sample files to test importing & exporting."
        panel.prompt = "Create Examples"
        panel.nameFieldStringValue = "api-examples"
        panel.canCreateDirectories = true
        if let root = workspace?.rootURL {
            panel.directoryURL = root
        }

        guard panel.runModal() == .OK, let dirURL = panel.url else { return }
        do {
            let files = try APIStudioStore.createSampleImportFiles(at: dirURL)
            if let root = workspace?.rootURL, dirURL.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) {
                rescanWorkspace()
                isSidebarVisible = true
                if let first = files.first {
                    pendingRevealTreePath = first.path
                }
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([dirURL])
            }
            showBanner("Created \(files.count) sample files (Postman, Insomnia, OpenAPI, .http, .env) in \(dirURL.lastPathComponent)/")
        } catch {
            showBanner("Could not create sample files: \(error.localizedDescription)", isError: true)
        }
    }

    func renameAPICollection(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = apiCollections.firstIndex(where: { $0.id == id }) else { return }
        apiCollections[idx].name = trimmed
        apiCollections[idx].updatedAt = Date()
        saveAPIStudio()
    }

    func duplicateAPICollection(id: UUID) {
        guard let src = apiCollections.first(where: { $0.id == id }) else { return }
        func cloneFolder(_ f: APIFolder) -> APIFolder {
            APIFolder(
                id: UUID(),
                name: f.name,
                description: f.description,
                auth: f.auth,
                headers: f.headers,
                preRequestScript: f.preRequestScript,
                postResponseScript: f.postResponseScript,
                folders: f.folders.map(cloneFolder),
                requests: f.requests.map { cloneRequest($0) }
            )
        }
        func cloneRequest(_ r: APIRequestItem) -> APIRequestItem {
            var copy = r
            copy.id = UUID()
            return copy
        }
        let copy = APICollection(
            id: UUID(),
            name: "\(src.name) Copy",
            description: src.description,
            sourceFormat: src.sourceFormat,
            auth: src.auth,
            headers: src.headers,
            variables: src.variables,
            preRequestScript: src.preRequestScript,
            postResponseScript: src.postResponseScript,
            pinnedEnvironmentID: src.pinnedEnvironmentID,
            folders: src.folders.map(cloneFolder),
            requests: src.requests.map(cloneRequest)
        )
        apiCollections.append(copy)
        if let firstReqID = copy.flattenedRequests().first?.request.id {
            selectAPIRequest(id: firstReqID, inCollection: copy.id)
        } else {
            selectAPICollection(id: copy.id)
        }
        saveAPIStudio()
    }

    func deleteAPICollection(id: UUID) {
        apiCollections.removeAll(where: { $0.id == id })
        pruneInvalidAPITabs(persist: false)
        saveAPIStudio()
    }

    @discardableResult
    func addAPIFolder(name: String = "New Folder", inCollection collectionID: UUID, parentFolderID: UUID? = nil) -> APIFolder? {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return nil }
        let folder = APIFolder(name: name)
        apiCollections[idx].appendFolder(folder, toFolderID: parentFolderID)
        selectAPIFolder(id: folder.id, inCollection: collectionID)
        saveAPIStudio()
        return folder
    }

    func updateAPIFolder(_ updated: APIFolder, inCollection collectionID: UUID) {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return }
        if apiCollections[idx].updateFolder(updated) {
            saveAPIStudio()
        }
    }

    func renameAPIFolder(collectionID: UUID, folderID: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return }
        apiCollections[idx].renameFolder(id: folderID, newName: trimmed)
        saveAPIStudio()
    }

    func deleteAPIFolder(collectionID: UUID, folderID: UUID) {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return }
        apiCollections[idx].removeFolder(id: folderID)
        pruneInvalidAPITabs(persist: false)
        saveAPIStudio()
    }

    @discardableResult
    func addAPIRequest(
        name: String = "New Request",
        method: APIHTTPMethod = .get,
        url: String = "{{baseUrl}}/",
        inCollection collectionID: UUID,
        folderID: UUID? = nil
    ) -> APIRequestItem? {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return nil }
        let req = APIRequestItem(name: name, method: method, url: url)
        apiCollections[idx].appendRequest(req, toFolderID: folderID)
        selectAPIRequest(id: req.id, inCollection: collectionID)
        saveAPIStudio()
        return req
    }

    func updateAPIRequest(_ updated: APIRequestItem) {
        for idx in apiCollections.indices {
            if apiCollections[idx].updateRequest(updated) {
                saveAPIStudio()
                return
            }
        }
    }

    func updateAPICollection(_ updated: APICollection) {
        guard let idx = apiCollections.firstIndex(where: { $0.id == updated.id }) else { return }
        apiCollections[idx] = updated
        saveAPIStudio()
    }

    func duplicateAPIRequest(id: UUID, inCollection collectionID: UUID) {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }),
              let found = apiCollections[idx].request(withID: id) else { return }
        var copy = found.request
        copy.id = UUID()
        copy.name = "\(found.request.name) Copy"
        apiCollections[idx].appendRequest(copy, toFolderID: nil)
        selectAPIRequest(id: copy.id, inCollection: collectionID)
        saveAPIStudio()
    }

    func deleteAPIRequest(id: UUID, inCollection collectionID: UUID) {
        guard let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) else { return }
        apiRequestExecutionTasks[id]?.cancel()
        apiRequestExecutionTasks.removeValue(forKey: id)
        apiRunningRequestIDs.remove(id)
        apiResultsByRequestID.removeValue(forKey: id)
        syncAPIRunningState()
        apiCollections[idx].removeRequest(id: id)
        pruneInvalidAPITabs(persist: false)
        saveAPIStudio()
    }

    // MARK: - Environment CRUD

    @discardableResult
    func createAPIEnvironment(name: String = "New Environment") -> APIEnvironment {
        let env = APIEnvironment(
            name: name,
            variables: [APIEnvironmentVariable(key: "baseUrl", initialValue: "https://api.example.com")]
        )
        apiEnvironments.append(env)
        apiActiveEnvironmentID = env.id
        saveAPIStudio()
        return env
    }

    func updateAPIEnvironment(_ updated: APIEnvironment) {
        guard let idx = apiEnvironments.firstIndex(where: { $0.id == updated.id }) else { return }
        apiEnvironments[idx] = updated
        saveAPIStudio()
    }

    func duplicateAPIEnvironment(id: UUID) {
        guard let src = apiEnvironments.first(where: { $0.id == id }) else { return }
        let copy = APIEnvironment(
            id: UUID(),
            name: "\(src.name) Copy",
            sourceFormat: src.sourceFormat,
            variables: src.variables.map { v in
                var vc = v
                vc.id = UUID()
                return vc
            }
        )
        apiEnvironments.append(copy)
        apiActiveEnvironmentID = copy.id
        saveAPIStudio()
    }

    func deleteAPIEnvironment(id: UUID) {
        apiEnvironments.removeAll(where: { $0.id == id })
        if apiActiveEnvironmentID == id {
            apiActiveEnvironmentID = apiEnvironments.first?.id
        }
        for idx in apiCollections.indices where apiCollections[idx].pinnedEnvironmentID == id {
            apiCollections[idx].pinnedEnvironmentID = nil
        }
        saveAPIStudio()
    }

    // MARK: - Multi-Format Import & Export

    func presentImportAPIFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "Import API Collection or Environment"
        panel.message = "Supports Postman v2.1/v2.0 JSON, Postman Environments, Insomnia v4 JSON, OpenAPI 3.x / Swagger 2.0 JSON, HAR 1.2, .http/.rest, .env, and cURL."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.json, .plainText, .data]

        if panel.runModal() == .OK {
            importAPIFiles(urls: panel.urls)
        }
    }

    func importAPIFiles(urls: [URL]) {
        guard !urls.isEmpty else { return }
        ensureAPIStudioLoaded()

        let resolved = APIImportFileResolver.resolve(urls: urls)
        var incomingCollections: [APIImportDuplicateDetector.IncomingItem<APICollection>] = []
        var incomingEnvironments: [APIImportDuplicateDetector.IncomingItem<APIEnvironment>] = []
        var detectedFormats: [APISourceFormat] = []
        var errors: [String] = resolved.errors

        for url in resolved.files {
            let didAccess = url.startAccessingSecurityScopedResource()
            defer {
                if didAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            do {
                let data = try Data(contentsOf: url)
                let outcome = try APIFormatCodec.importData(data, fileName: url.lastPathComponent)
                if !detectedFormats.contains(outcome.detectedFormat) {
                    detectedFormats.append(outcome.detectedFormat)
                }
                for col in outcome.collections {
                    incomingCollections.append(.init(item: col, sourceFileName: url.lastPathComponent))
                }
                for env in outcome.environments {
                    incomingEnvironments.append(.init(item: env, sourceFileName: url.lastPathComponent))
                }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        guard !incomingCollections.isEmpty || !incomingEnvironments.isEmpty else {
            if !errors.isEmpty {
                showBanner(errors.joined(separator: " · "), isError: true)
            }
            return
        }

        let plan = APIImportDuplicateDetector.buildPlan(
            incomingCollections: incomingCollections,
            incomingEnvironments: incomingEnvironments,
            existingCollections: apiCollections,
            existingEnvironments: apiEnvironments,
            detectedFormats: detectedFormats,
            errors: errors
        )

        if plan.hasConflicts {
            isAPIStudioVisible = true
            pendingAPIImportPlan = plan
        } else {
            applyAPIImportPlan(plan)
        }
    }

    func applyAPIImportPlan(_ plan: APIImportPlan) {
        let outcome = APIImportDuplicateDetector.apply(
            plan: plan,
            toCollections: apiCollections,
            environments: apiEnvironments
        )
        apiCollections = outcome.collections
        apiEnvironments = outcome.environments
        pendingAPIImportPlan = nil
        pruneInvalidAPITabs(persist: false)

        if let cid = outcome.summary.lastTouchedCollectionID,
           let col = apiCollections.first(where: { $0.id == cid }) {
            if let existingReqID = apiSelectedRequestID, col.request(withID: existingReqID) != nil {
                selectAPIRequest(id: existingReqID, inCollection: col.id)
            } else if let firstReqID = col.flattenedRequests().first?.request.id {
                selectAPIRequest(id: firstReqID, inCollection: col.id)
            } else {
                selectAPICollection(id: col.id)
            }
        }

        let hadCollectionsInPlan = !plan.newCollections.isEmpty || !plan.collectionConflicts.isEmpty
        if let eid = outcome.summary.lastTouchedEnvironmentID,
           (apiActiveEnvironmentID == nil || !hadCollectionsInPlan) {
            apiActiveEnvironmentID = eid
        }

        if outcome.summary.totalMutatedCount > 0 {
            saveAPIStudio()
            isAPIStudioVisible = true
        }

        let fmtLabel: String
        if plan.detectedFormats.isEmpty {
            fmtLabel = ""
        } else {
            fmtLabel = " (\(plan.detectedFormats.map(\.displayName).joined(separator: ", ")))"
        }

        let hasSummary = outcome.summary.totalMutatedCount > 0 || outcome.summary.totalSkippedCount > 0
        if hasSummary && !plan.errors.isEmpty {
            let summaryText = outcome.summary.bannerMessage(formatLabel: fmtLabel)
            showBanner("\(summaryText) · \(plan.errors.joined(separator: " · "))", isError: true)
        } else if hasSummary {
            showBanner(outcome.summary.bannerMessage(formatLabel: fmtLabel))
        } else if !plan.errors.isEmpty {
            showBanner(plan.errors.joined(separator: " · "), isError: true)
        }
    }

    func cancelPendingAPIImport() {
        pendingAPIImportPlan = nil
    }

    func importAPICurl(_ rawCurl: String, targetCollectionID: UUID?) {
        let parsed = APIFormatCodec.parseCurlCommands(rawCurl)
        guard !parsed.isEmpty else {
            showBanner("Could not parse a valid cURL command. Make sure it includes a URL.", isError: true)
            return
        }
        ensureAPIStudioLoaded()
        if let cid = targetCollectionID, let idx = apiCollections.firstIndex(where: { $0.id == cid }) {
            for req in parsed {
                apiCollections[idx].appendRequest(req, toFolderID: nil)
            }
            if let first = parsed.first {
                selectAPIRequest(id: first.id, inCollection: cid)
            }
        } else {
            let col = APICollection(name: "Imported cURL", sourceFormat: .curl, requests: parsed)
            apiCollections.append(col)
            if let first = parsed.first {
                selectAPIRequest(id: first.id, inCollection: col.id)
            } else {
                selectAPICollection(id: col.id)
            }
        }
        saveAPIStudio()
        isAPIStudioVisible = true
        showBanner("Imported \(parsed.count) request(s) from cURL")
    }

    func exportAPICollection(_ collection: APICollection, format: APIExportCollectionFormat, redactSecrets: Bool = true) {
        let panel = NSSavePanel()
        panel.title = "Export \(collection.name) as \(format.rawValue)"
        panel.allowedContentTypes = [format.contentType]
        let safeStem = collection.name
            .replacingOccurrences(of: #"[^a-zA-Z0-9._-]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        panel.nameFieldStringValue = "\(safeStem.isEmpty ? "collection" : safeStem).\(format.fileExtension)"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data: Data
            switch format {
            case .postmanV21:
                data = try APIFormatCodec.exportPostmanCollectionV21(collection)
            case .insomniaV4:
                data = try APIFormatCodec.exportInsomniaV4(collection: collection, environment: effectiveAPIEnvironment(for: collection).environment, redactSecrets: redactSecrets)
            case .httpFile:
                data = Data(APIFormatCodec.exportHTTPFile(collection).utf8)
            case .ceptraBundle:
                data = try APIFormatCodec.exportCeptraBundle(collections: [collection], environments: apiEnvironments, redactSecrets: redactSecrets)
            }
            try data.write(to: url, options: .atomic)
            showBanner("Exported \(collection.name) to \(url.lastPathComponent)")
        } catch {
            showBanner("Export failed: \(error.localizedDescription)", isError: true)
        }
    }

    func exportAPIEnvironment(_ environment: APIEnvironment, format: APIExportEnvironmentFormat, redactSecrets: Bool = true) {
        let panel = NSSavePanel()
        panel.title = "Export \(environment.name) as \(format.rawValue)"
        panel.allowedContentTypes = [format.contentType]
        let safeStem = environment.name
            .replacingOccurrences(of: #"[^a-zA-Z0-9._-]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        panel.nameFieldStringValue = "\(safeStem.isEmpty ? "environment" : safeStem).\(format.fileExtension)"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data: Data
            switch format {
            case .postmanEnvironment:
                data = try APIFormatCodec.exportPostmanEnvironment(environment, redactSecrets: redactSecrets)
            case .insomniaV4Environment:
                data = try APIFormatCodec.exportInsomniaV4(collection: nil, environment: environment, redactSecrets: redactSecrets)
            case .dotEnv:
                data = Data(APIFormatCodec.exportDotEnv(environment, redactSecrets: redactSecrets).utf8)
            }
            try data.write(to: url, options: .atomic)
            let redactNote = redactSecrets ? " (secrets redacted)" : ""
            showBanner("Exported \(environment.name) to \(url.lastPathComponent)\(redactNote)")
        } catch {
            showBanner("Export failed: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Single Request & Collection Execution

    func sendSelectedAPIRequest() {
        guard let ctx = selectedAPIRequestContext else { return }
        let req = ctx.request
        apiRequestExecutionTasks[req.id]?.cancel()
        apiRunningRequestIDs.insert(req.id)
        syncAPIRunningState()

        let effectiveEnv = effectiveAPIEnvironment(for: ctx.collection).environment
        let mergedVars = APIVariableResolver.mergedVariables(collection: ctx.collection, environment: effectiveEnv)
        var colVars: [String: String] = [:]
        for item in ctx.collection.variables where item.isEnabled {
            let k = item.key.trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { continue }
            colVars[k] = item.value
        }
        var envVars: [String: String] = [:]
        if let effectiveEnv {
            for item in effectiveEnv.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                envVars[k] = item.effectiveValue
            }
        }
        let auth = ctx.effectiveAuth
        let currentCol = ctx.collection
        let colID = currentCol.id
        let envID = effectiveEnv?.id
        let folderPath = currentCol.folderPath(forRequestID: req.id)
        let ancestorScripts = currentCol.ancestorScriptUnits(forRequestID: req.id)
        let ancestorHeaders = currentCol.inheritedEffectiveHeaders(forRequestID: req.id)
        let allCols = apiCollections
        let opts = apiRunOptions

        let reqID = req.id
        apiRequestExecutionTasks[reqID] = Task { [weak self] in
            let result = await APIRequestRunner.execute(
                request: req,
                effectiveAuth: auth,
                variables: mergedVars,
                collectionVariables: colVars,
                environmentVariables: envVars,
                environmentID: envID,
                collectionName: currentCol.name,
                folderPath: folderPath,
                inheritedHeaders: ancestorHeaders,
                inheritedPreRequestScripts: ancestorScripts.preScripts,
                inheritedPostResponseScripts: ancestorScripts.postScripts,
                currentCollection: currentCol,
                availableCollections: allCols,
                options: opts
            )
            guard let self, !Task.isCancelled else { return }
            self.apiRequestExecutionTasks.removeValue(forKey: reqID)
            self.apiRunningRequestIDs.remove(reqID)
            self.syncAPIRunningState()
            if auth.kind == .oauth2 {
                self.apiOAuth2TokenRevision &+= 1
            }
            self.apiResultsByRequestID[reqID] = result
            if self.apiSelectedRequestID == reqID {
                self.apiLastResult = result
            }
            self.apiExecutionHistory.insert(result, at: 0)
            if self.apiExecutionHistory.count > 40 {
                self.apiExecutionHistory.removeLast(self.apiExecutionHistory.count - 40)
            }
            self.applyExecutionVariableMutations(
                result: result,
                collectionID: colID,
                environmentID: envID
            )
        }
    }

    func cancelAPIRequest(id: UUID) {
        apiRequestExecutionTasks[id]?.cancel()
        apiRequestExecutionTasks.removeValue(forKey: id)
        apiRunningRequestIDs.remove(id)
        syncAPIRunningState()
    }

    func runAPICollection(collectionID: UUID, folderID: UUID? = nil) {
        guard let col = apiCollections.first(where: { $0.id == collectionID }) else { return }
        apiExecutionTask?.cancel()
        apiCollectionRunSummary = nil
        let totalExpected = folderID.flatMap { col.folder(withID: $0)?.totalRequestCount } ?? col.totalRequestCount
        apiCollectionRunProgress = (0, max(1, totalExpected))
        syncAPIRunningState()
        let effectiveEnv = effectiveAPIEnvironment(for: col).environment
        let envID = effectiveEnv?.id
        let allCols = apiCollections
        let opts = apiRunOptions

        apiExecutionTask = Task { [weak self] in
            let weakSelf = self
            let outcome = await APIRequestRunner.runCollection(
                col,
                folderID: folderID,
                environment: effectiveEnv,
                availableCollections: allCols,
                options: opts,
                onProgress: { [weak weakSelf] completed, total, latest in
                    Task { @MainActor in
                        weakSelf?.apiCollectionRunProgress = (completed, total)
                        weakSelf?.apiResultsByRequestID[latest.requestID] = latest
                        if weakSelf?.apiSelectedRequestID == latest.requestID {
                            weakSelf?.apiLastResult = latest
                        }
                    }
                }
            )
            guard let self, !Task.isCancelled else { return }
            self.recordAPICollectionRun(outcome.summary)
            for res in outcome.summary.results {
                self.apiResultsByRequestID[res.requestID] = res
            }
            if let activeReqID = self.apiSelectedRequestID, let latest = self.apiResultsByRequestID[activeReqID] {
                self.apiLastResult = latest
            }
            self.apiExecutionHistory.insert(contentsOf: outcome.summary.results.reversed(), at: 0)
            if self.apiExecutionHistory.count > 60 {
                self.apiExecutionHistory.removeLast(self.apiExecutionHistory.count - 60)
            }
            var didPersistVarChanges = false
            var targetEnvID = envID
            if targetEnvID == nil && self.apiEnvironments.isEmpty && !outcome.environmentUpdates.isEmpty {
                let created = APIEnvironment(name: "Default Environment")
                self.apiEnvironments.append(created)
                self.apiActiveEnvironmentID = created.id
                targetEnvID = created.id
                didPersistVarChanges = true
            }
            if let targetEnvID,
               let eIdx = self.apiEnvironments.firstIndex(where: { $0.id == targetEnvID }) {
                for res in outcome.summary.results {
                    for k in res.environmentUnsets where outcome.environmentUpdates[k] == nil {
                        self.apiEnvironments[eIdx].unsetVariable(key: k)
                        didPersistVarChanges = true
                    }
                }
                for (k, v) in outcome.environmentUpdates {
                    self.apiEnvironments[eIdx].setVariable(key: k, value: v)
                    didPersistVarChanges = true
                }
            }
            if let cIdx = self.apiCollections.firstIndex(where: { $0.id == collectionID }) {
                for res in outcome.summary.results {
                    for k in res.collectionUnsets where outcome.collectionUpdates[k] == nil {
                        self.apiCollections[cIdx].unsetVariable(key: k)
                        didPersistVarChanges = true
                    }
                }
                for (k, v) in outcome.collectionUpdates {
                    self.apiCollections[cIdx].setVariable(key: k, value: v)
                    didPersistVarChanges = true
                }
            }
            if didPersistVarChanges {
                self.saveAPIStudio()
            }
            self.apiExecutionTask = nil
            self.apiCollectionRunProgress = nil
            self.syncAPIRunningState()
            let skippedText = outcome.summary.skippedCount > 0 ? ", \(outcome.summary.skippedCount) skipped" : ""
            self.showBanner("Ran \(outcome.summary.collectionName): \(outcome.summary.passedCount) passed, \(outcome.summary.failedCount) failed\(skippedText) (\(outcome.summary.totalDurationMs)ms)", isError: outcome.summary.failedCount > 0)
        }
    }

    func cancelAPIExecution() {
        apiExecutionTask?.cancel()
        apiExecutionTask = nil
        for (_, task) in apiRequestExecutionTasks {
            task.cancel()
        }
        apiRequestExecutionTasks.removeAll()
        apiRunningRequestIDs.removeAll()
        apiCollectionRunProgress = nil
        syncAPIRunningState()
    }

    private func applyExecutionVariableMutations(
        result: APIExecutionResult,
        collectionID: UUID,
        environmentID: UUID?
    ) {
        var changed = false

        if !result.environmentUpdates.isEmpty || !result.environmentUnsets.isEmpty {
            var targetEnvID = environmentID
            // If user ran `pm.environment.set(...)` before creating any environment, create a Default Environment automatically
            if targetEnvID == nil && apiEnvironments.isEmpty && !result.environmentUpdates.isEmpty {
                let created = APIEnvironment(name: "Default Environment")
                apiEnvironments.append(created)
                apiActiveEnvironmentID = created.id
                targetEnvID = created.id
                changed = true
            }
            if let envID = targetEnvID, let idx = apiEnvironments.firstIndex(where: { $0.id == envID }) {
                for (k, v) in result.environmentUpdates {
                    apiEnvironments[idx].setVariable(key: k, value: v)
                    changed = true
                }
                for k in result.environmentUnsets {
                    apiEnvironments[idx].unsetVariable(key: k)
                    changed = true
                }
            } else if !result.environmentUpdates.isEmpty {
                showBanner("Script set \(result.environmentUpdates.count) env var(s) — select or pin an environment to persist them.")
            }
        }

        if !result.collectionUpdates.isEmpty || !result.collectionUnsets.isEmpty,
           let idx = apiCollections.firstIndex(where: { $0.id == collectionID }) {
            for (k, v) in result.collectionUpdates {
                apiCollections[idx].setVariable(key: k, value: v)
                changed = true
            }
            for k in result.collectionUnsets {
                apiCollections[idx].unsetVariable(key: k)
                changed = true
            }
        }

        if changed {
            saveAPIStudio()
        }
    }

    // MARK: - Collection Run History Management

    func recordAPICollectionRun(_ summary: APICollectionRunSummary) {
        apiCollectionRunSummary = summary
        apiCollectionRunHistory.removeAll { $0.id == summary.id }
        apiCollectionRunHistory.insert(summary, at: 0)
        if apiCollectionRunHistory.count > 50 {
            apiCollectionRunHistory.removeLast(apiCollectionRunHistory.count - 50)
        }
        apiStudioStore.saveRunHistory(apiCollectionRunHistory, workspaceRoot: workspace?.rootURL)
    }

    func selectAPICollectionRun(_ summary: APICollectionRunSummary) {
        apiCollectionRunSummary = summary
    }

    func deleteAPICollectionRun(id: UUID) {
        apiCollectionRunHistory.removeAll { $0.id == id }
        if apiCollectionRunSummary?.id == id {
            apiCollectionRunSummary = apiCollectionRunHistory.first
        }
        apiStudioStore.saveRunHistory(apiCollectionRunHistory, workspaceRoot: workspace?.rootURL)
    }

    func clearAPICollectionRunHistory(forCollectionID collectionID: UUID? = nil) {
        if let collectionID {
            apiCollectionRunHistory.removeAll { $0.collectionID == collectionID }
            if apiCollectionRunSummary?.collectionID == collectionID {
                apiCollectionRunSummary = apiCollectionRunHistory.first
            }
        } else {
            apiCollectionRunHistory.removeAll()
            apiCollectionRunSummary = nil
        }
        apiStudioStore.saveRunHistory(apiCollectionRunHistory, workspaceRoot: workspace?.rootURL)
    }

    func rerunCollectionRun(_ summary: APICollectionRunSummary) {
        guard apiCollections.contains(where: { $0.id == summary.collectionID }) else {
            showBanner("Collection \"\(summary.collectionName)\" no longer exists in this workspace.", isError: true)
            return
        }
        runAPICollection(collectionID: summary.collectionID, folderID: summary.folderID)
    }

    func collectionRunHistory(forCollectionID collectionID: UUID) -> [APICollectionRunSummary] {
        apiCollectionRunHistory.filter { $0.collectionID == collectionID }
    }

    func previousCollectionRun(before run: APICollectionRunSummary) -> APICollectionRunSummary? {
        let sameCollection = apiCollectionRunHistory.filter {
            $0.collectionID == run.collectionID && $0.folderID == run.folderID
        }
        guard let idx = sameCollection.firstIndex(where: { $0.id == run.id }),
              idx + 1 < sameCollection.count else {
            return nil
        }
        return sameCollection[idx + 1]
    }

    // MARK: - Replay HTML & Automated Test Suite Bridge

    func openAPICollectionRunInReplay(_ summary: APICollectionRunSummary) {
        let projectPath = workspace?.rootURL.path ?? NSHomeDirectory()
        let projectName = workspace?.config.projectName ?? "API Studio"
        let (report, bundle) = summary.toTimeTravelReport(projectPath: projectPath, projectName: projectName)
        recordSyntheticAPIReplay(report: report, bundle: bundle)
    }

    func exportAPICollectionRunReplayHTML(_ summary: APICollectionRunSummary) {
        let projectPath = workspace?.rootURL.path ?? NSHomeDirectory()
        let projectName = workspace?.config.projectName ?? "API Studio"
        let (report, bundle) = summary.toTimeTravelReport(projectPath: projectPath, projectName: projectName)
        let html = TimeTravelHTMLReportBuilder.build(report, traceBundle: bundle)

        let panel = NSSavePanel()
        panel.title = "Export API Collection Replay HTML Report"
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "ceptra-api-replay.html"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.open(url)
                showBanner("Exported interactive Replay HTML to \(url.lastPathComponent)")
            } catch {
                showBanner("Failed to export Replay HTML: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func generateAutomatedTestSuiteFile(from collection: APICollection) {
        let framework = activeFramework
        let generated = APICodeGenerator.generateTestFile(
            for: collection,
            environment: effectiveAPIEnvironment(for: collection).environment,
            framework: framework
        )

        let panel = NSSavePanel()
        panel.title = "Generate \(framework.displayName) API Test File"
        panel.nameFieldStringValue = generated.suggestedFileName
        panel.canCreateDirectories = true
        if let root = workspace?.rootURL {
            let testsDir = root.appendingPathComponent("tests", isDirectory: true)
            panel.directoryURL = FileManager.default.fileExists(atPath: testsDir.path) ? testsDir : root
        }

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try generated.content.write(to: url, atomically: true, encoding: .utf8)
                rescanWorkspace()
                isAPIStudioVisible = false
                openFileByURL(url)
                showBanner("Generated \(url.lastPathComponent) for \(framework.displayName)")
            } catch {
                showBanner("Could not write test file: \(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - API Load Testing

    func startAPILoadTest(target: APILoadTestTarget, config rawConfig: APILoadTestConfig) {
        guard let collection = apiCollections.first(where: { $0.id == target.collectionID }) else {
            showBanner("Selected collection is no longer available for load testing.", isError: true)
            return
        }
        let clampedConfig = rawConfig.clamped()
        apiLoadTestConfig = clampedConfig
        stopAPILoadTest()

        let resolvedEnv = effectiveAPIEnvironment(for: collection).environment
        let allCollections = apiCollections
        let runToken = UUID()
        apiActiveLoadRunToken = runToken
        isAPILoadTestRunning = true
        apiActiveLoadSnapshot = nil

        final class WeakAppStateBox: @unchecked Sendable {
            weak var value: AppState?
            init(_ value: AppState?) { self.value = value }
        }
        let appBox = WeakAppStateBox(self)

        apiLoadTestTask = Task {
            let summary = await APILoadTestEngine.run(
                collection: collection,
                target: target,
                environment: resolvedEnv,
                availableCollections: allCollections,
                config: clampedConfig
            ) { snapshot in
                Task { @MainActor in
                    guard let strongSelf = appBox.value,
                          strongSelf.apiActiveLoadRunToken == runToken,
                          strongSelf.isAPILoadTestRunning else { return }
                    strongSelf.apiActiveLoadSnapshot = snapshot
                }
            }

            await MainActor.run {
                guard let strongSelf = appBox.value,
                      strongSelf.apiActiveLoadRunToken == runToken else { return }
                strongSelf.isAPILoadTestRunning = false
                strongSelf.apiLoadTestTask = nil
                strongSelf.apiActiveLoadSnapshot = nil
                if summary.totalRequests > 0 || !summary.wasAborted {
                    strongSelf.recordAPILoadTestSummary(summary)
                }
                let rpsStr = String(format: "%.1f", summary.averageRPS)
                let p95Str = String(format: "%.0f", summary.p95Ms)
                if summary.wasAborted {
                    strongSelf.showBanner("Load test stopped — \(summary.totalRequests) reqs (\(rpsStr) req/s, P95 \(p95Str) ms)")
                } else {
                    let slaLabel = summary.allThresholdsPassed ? "SLA Passed" : "SLA Failed"
                    strongSelf.showBanner(
                        "Load test complete (\(slaLabel)) — \(summary.totalRequests) reqs · \(rpsStr) req/s · P95 \(p95Str) ms",
                        isError: !summary.allThresholdsPassed
                    )
                }
            }
        }
    }

    func stopAPILoadTest() {
        apiLoadTestTask?.cancel()
        apiLoadTestTask = nil
        if isAPILoadTestRunning {
            isAPILoadTestRunning = false
        }
    }

    func recordAPILoadTestSummary(_ summary: APILoadTestSummary) {
        apiSelectedLoadTestSummary = summary
        apiLoadTestHistory.removeAll { $0.id == summary.id }
        apiLoadTestHistory.insert(summary, at: 0)
        if apiLoadTestHistory.count > 30 {
            apiLoadTestHistory.removeLast(apiLoadTestHistory.count - 30)
        }
        apiStudioStore.saveLoadTestHistory(apiLoadTestHistory, workspaceRoot: workspace?.rootURL)
    }

    func deleteAPILoadTestSummary(id: UUID) {
        apiLoadTestHistory.removeAll { $0.id == id }
        if apiSelectedLoadTestSummary?.id == id {
            apiSelectedLoadTestSummary = apiLoadTestHistory.first
        }
        apiStudioStore.saveLoadTestHistory(apiLoadTestHistory, workspaceRoot: workspace?.rootURL)
    }

    func clearAPILoadTestHistory(forCollectionID collectionID: UUID? = nil) {
        if let collectionID {
            apiLoadTestHistory.removeAll { $0.collectionID == collectionID }
            if apiSelectedLoadTestSummary?.collectionID == collectionID {
                apiSelectedLoadTestSummary = apiLoadTestHistory.first
            }
        } else {
            apiLoadTestHistory.removeAll()
            apiSelectedLoadTestSummary = nil
        }
        apiStudioStore.saveLoadTestHistory(apiLoadTestHistory, workspaceRoot: workspace?.rootURL)
    }

    func loadTestHistory(forCollectionID collectionID: UUID) -> [APILoadTestSummary] {
        apiLoadTestHistory.filter { $0.collectionID == collectionID }
    }

    func previousLoadTestRun(before summary: APILoadTestSummary) -> APILoadTestSummary? {
        let sameTarget = apiLoadTestHistory.filter {
            $0.collectionID == summary.collectionID &&
            $0.folderID == summary.folderID &&
            $0.requestID == summary.requestID
        }
        guard let idx = sameTarget.firstIndex(where: { $0.id == summary.id }),
              idx + 1 < sameTarget.count else {
            return nil
        }
        return sameTarget[idx + 1]
    }

    func exportAPILoadTestHTML(_ summary: APILoadTestSummary, baseline: APILoadTestSummary? = nil) {
        let diff = baseline.map { APILoadTestAnalytics.diff(current: summary, baseline: $0) }
        let html = APILoadTestAnalytics.exportHTML(summary: summary, baselineDiff: diff)

        let panel = NSSavePanel()
        panel.title = "Export Load Test HTML Report"
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "ceptra-load-report.html"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.open(url)
                showBanner("Exported Load Test HTML report to \(url.lastPathComponent)")
            } catch {
                showBanner("Failed to export Load Test HTML: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func exportAPILoadTestCSV(_ summary: APILoadTestSummary) {
        let csv = APILoadTestAnalytics.exportCSV(summary: summary)
        let panel = NSSavePanel()
        panel.title = "Export Load Test CSV Data"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "ceptra-load-report.csv"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                showBanner("Exported Load Test CSV to \(url.lastPathComponent)")
            } catch {
                showBanner("Failed to export Load Test CSV: \(error.localizedDescription)", isError: true)
            }
        }
    }

    func exportAPILoadTestK6Script(target: APILoadTestTarget, config: APILoadTestConfig) {
        guard let collection = apiCollections.first(where: { $0.id == target.collectionID }) else { return }
        let env = effectiveAPIEnvironment(for: collection).environment
        let generated = APICodeGenerator.generateK6LoadTestScript(
            for: collection,
            target: target,
            environment: env,
            config: config
        )

        let panel = NSSavePanel()
        panel.title = "Export Grafana k6 Load Test Script"
        panel.allowedContentTypes = [.javaScript]
        panel.nameFieldStringValue = generated.suggestedFileName
        panel.canCreateDirectories = true
        if let root = workspace?.rootURL {
            panel.directoryURL = root
        }
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try generated.content.write(to: url, atomically: true, encoding: .utf8)
                showBanner("Exported k6 load test script to \(url.lastPathComponent)")
            } catch {
                showBanner("Failed to export k6 script: \(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - OAuth 2.0 / OIDC Browser Authentication Flow

    func oauth2ResolvedContext(forCollectionID collectionID: UUID?) -> (collection: APICollection?, environmentID: UUID?, variables: [String: String]) {
        let col: APICollection? = {
            if let cid = collectionID, let found = apiCollections.first(where: { $0.id == cid }) {
                return found
            }
            return selectedAPICollection
        }()
        let env: APIEnvironment? = col.map { effectiveAPIEnvironment(for: $0).environment } ?? activeAPIEffectiveEnvironment.environment
        let merged = APIVariableResolver.mergedVariables(collection: col, environment: env)
        return (col, env?.id, merged)
    }

    func oauth2TokenBundle(for config: APIOAuth2Config, collectionID: UUID?) -> APIOAuth2TokenBundle? {
        _ = apiOAuth2TokenRevision
        let ctx = oauth2ResolvedContext(forCollectionID: collectionID)
        let key = config.cacheKey(environmentID: ctx.environmentID)
        return APIOAuth2TokenStoreShared.default.token(forKey: key)
    }

    func cancelOAuth2Flow() {
        apiOAuth2Task?.cancel()
        apiOAuth2Task = nil
        apiOAuth2FlowToken = nil
        apiOAuth2InProgressConfigID = nil
        apiOAuth2StatusMessage = nil
        apiOAuth2BrowserSession = nil
    }

    func startOAuth2TokenFlow(
        config: APIOAuth2Config,
        collectionID: UUID?,
        forcePromptLogin: Bool = false
    ) {
        cancelOAuth2Flow()
        apiOAuth2LastError = nil

        let ctx = oauth2ResolvedContext(forCollectionID: collectionID)
        let envID = ctx.environmentID
        let vars = ctx.variables
        let cacheKey = config.cacheKey(environmentID: envID)
        let flowToken = UUID()
        apiOAuth2FlowToken = flowToken
        apiOAuth2InProgressConfigID = config.configID

        // Non-browser grants: Client Credentials & Password (ROPC)
        if !config.grantType.usesBrowser {
            apiOAuth2StatusMessage = "Requesting token from \(config.grantType.displayName) endpoint…"
            final class WeakBox: @unchecked Sendable {
                weak var value: AppState?
                init(_ v: AppState?) { self.value = v }
            }
            let box = WeakBox(self)
            apiOAuth2Task = Task {
                do {
                    let bundle: APIOAuth2TokenBundle
                    if config.grantType == .clientCredentials {
                        bundle = try await APIOAuth2Manager.fetchClientCredentialsToken(config: config, variables: vars)
                    } else {
                        bundle = try await APIOAuth2Manager.fetchPasswordToken(config: config, variables: vars)
                    }
                    await MainActor.run {
                        guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                        strongSelf.storeOAuth2Token(bundle, config: config, cacheKey: cacheKey, collectionID: collectionID, label: "Obtained OAuth 2.0 token")
                    }
                } catch {
                    await MainActor.run {
                        guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                        strongSelf.finishOAuth2WithError(error)
                    }
                }
            }
            return
        }

        // Browser-based grants (Auth Code + PKCE, Auth Code, Implicit)
        let pkce: APIOAuth2PKCE? = config.grantType.usesPKCE ? APIOAuth2Manager.generatePKCE() : nil
        let configuredState = APIVariableResolver.resolve(config.state, variables: vars).trimmingCharacters(in: .whitespacesAndNewlines)
        let state = configuredState.isEmpty ? APIOAuth2Manager.generateState() : configuredState
        let resolvedRedirect = APIVariableResolver.resolve(config.redirectURI, variables: vars).trimmingCharacters(in: .whitespacesAndNewlines)

        // Mode B: Embedded In-App WebView sheet (supports any redirect URI, including remote hosts)
        if config.browserMode == .inAppWebView {
            do {
                let authURL = try APIOAuth2Manager.buildAuthorizationURL(
                    config: config,
                    variables: vars,
                    pkce: pkce,
                    state: state,
                    overrideRedirectURI: resolvedRedirect,
                    forcePromptLogin: forcePromptLogin
                )
                apiOAuth2StatusMessage = "Complete sign-in in the embedded browser…"
                apiOAuth2BrowserSession = APIOAuth2BrowserSessionRequest(
                    config: config,
                    collectionID: collectionID,
                    environmentID: envID,
                    variables: vars,
                    authorizationURL: authURL,
                    expectedRedirectURI: resolvedRedirect,
                    expectedState: state,
                    pkceVerifier: pkce?.codeVerifier,
                    ephemeralSession: forcePromptLogin
                )
            } catch {
                finishOAuth2WithError(error)
            }
            return
        }

        // Mode A: System Browser + Ephemeral Loopback HTTP Callback Server
        apiOAuth2StatusMessage = "Starting local callback listener & opening browser…"
        final class WeakBox: @unchecked Sendable {
            weak var value: AppState?
            init(_ v: AppState?) { self.value = v }
        }
        let box = WeakBox(self)

        apiOAuth2Task = Task {
            do {
                let server = try await APIOAuth2LoopbackServer.start(forRedirectURI: resolvedRedirect)
                let effectiveRedirect = server.effectiveRedirectURI
                let authURL = try APIOAuth2Manager.buildAuthorizationURL(
                    config: config,
                    variables: vars,
                    pkce: pkce,
                    state: state,
                    overrideRedirectURI: effectiveRedirect,
                    forcePromptLogin: forcePromptLogin
                )

                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    strongSelf.apiOAuth2StatusMessage = "Waiting for browser login on \(effectiveRedirect)…"
                    NSWorkspace.shared.open(authURL)
                }

                let callbackURL = try await server.waitForCallback(timeoutSeconds: 300)
                let parsed = try APIOAuth2Manager.parseCallbackURL(
                    callbackURL,
                    expectedState: state,
                    grantType: config.grantType,
                    tokenURL: APIVariableResolver.resolve(config.tokenURL, variables: vars),
                    clientID: APIVariableResolver.resolve(config.clientID, variables: vars)
                )

                let bundle: APIOAuth2TokenBundle
                switch parsed {
                case .implicitToken(let implicitBundle):
                    bundle = implicitBundle
                case .authorizationCode(let code, _):
                    await MainActor.run {
                        guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                        strongSelf.apiOAuth2StatusMessage = "Exchanging authorization code for access token…"
                    }
                    bundle = try await APIOAuth2Manager.exchangeAuthorizationCode(
                        config: config,
                        variables: vars,
                        code: code,
                        redirectURI: effectiveRedirect,
                        pkceVerifier: pkce?.codeVerifier
                    )
                }

                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    strongSelf.storeOAuth2Token(bundle, config: config, cacheKey: cacheKey, collectionID: collectionID, label: "Signed in via browser")
                }
            } catch {
                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    if case APIOAuth2Error.cancelled = error {
                        strongSelf.cancelOAuth2Flow()
                    } else {
                        NSApp.activate(ignoringOtherApps: true)
                        strongSelf.finishOAuth2WithError(error)
                    }
                }
            }
        }
    }

    func completeInAppOAuth2Callback(session: APIOAuth2BrowserSessionRequest, callbackURL: URL) {
        apiOAuth2BrowserSession = nil
        let flowToken = apiOAuth2FlowToken ?? UUID()
        apiOAuth2FlowToken = flowToken
        apiOAuth2InProgressConfigID = session.config.configID
        apiOAuth2StatusMessage = "Exchanging authorization code for access token…"

        let cacheKey = session.config.cacheKey(environmentID: session.environmentID)
        final class WeakBox: @unchecked Sendable {
            weak var value: AppState?
            init(_ v: AppState?) { self.value = v }
        }
        let box = WeakBox(self)

        apiOAuth2Task = Task {
            do {
                let parsed = try APIOAuth2Manager.parseCallbackURL(
                    callbackURL,
                    expectedState: session.expectedState,
                    grantType: session.config.grantType,
                    tokenURL: APIVariableResolver.resolve(session.config.tokenURL, variables: session.variables),
                    clientID: APIVariableResolver.resolve(session.config.clientID, variables: session.variables)
                )
                let bundle: APIOAuth2TokenBundle
                switch parsed {
                case .implicitToken(let implicitBundle):
                    bundle = implicitBundle
                case .authorizationCode(let code, _):
                    bundle = try await APIOAuth2Manager.exchangeAuthorizationCode(
                        config: session.config,
                        variables: session.variables,
                        code: code,
                        redirectURI: session.expectedRedirectURI,
                        pkceVerifier: session.pkceVerifier
                    )
                }
                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    strongSelf.storeOAuth2Token(bundle, config: session.config, cacheKey: cacheKey, collectionID: session.collectionID, label: "Signed in via in-app browser")
                }
            } catch {
                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    strongSelf.finishOAuth2WithError(error)
                }
            }
        }
    }

    func refreshOAuth2Token(config: APIOAuth2Config, collectionID: UUID?) {
        let ctx = oauth2ResolvedContext(forCollectionID: collectionID)
        let cacheKey = config.cacheKey(environmentID: ctx.environmentID)
        guard let existing = APIOAuth2TokenStoreShared.default.token(forKey: cacheKey) else {
            showBanner("No cached token to refresh. Click \"Get New Token\".", isError: true)
            return
        }

        cancelOAuth2Flow()
        apiOAuth2LastError = nil
        let flowToken = UUID()
        apiOAuth2FlowToken = flowToken
        apiOAuth2InProgressConfigID = config.configID
        apiOAuth2StatusMessage = "Refreshing access token…"

        final class WeakBox: @unchecked Sendable {
            weak var value: AppState?
            init(_ v: AppState?) { self.value = v }
        }
        let box = WeakBox(self)

        apiOAuth2Task = Task {
            do {
                let refreshed = try await APIOAuth2Manager.refreshToken(
                    config: config,
                    variables: ctx.variables,
                    existingBundle: existing
                )
                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    strongSelf.storeOAuth2Token(refreshed, config: config, cacheKey: cacheKey, collectionID: collectionID, label: "Refreshed OAuth 2.0 token")
                }
            } catch {
                await MainActor.run {
                    guard let strongSelf = box.value, strongSelf.apiOAuth2FlowToken == flowToken else { return }
                    strongSelf.finishOAuth2WithError(error)
                }
            }
        }
    }

    func clearOAuth2Token(config: APIOAuth2Config, collectionID: UUID?) {
        let ctx = oauth2ResolvedContext(forCollectionID: collectionID)
        let cacheKey = config.cacheKey(environmentID: ctx.environmentID)
        APIOAuth2TokenStoreShared.default.remove(forKey: cacheKey)
        apiOAuth2TokenRevision &+= 1
        apiOAuth2LastError = nil
        showBanner("Cleared cached OAuth 2.0 token")
    }

    func logoutOAuth2Session(config: APIOAuth2Config, collectionID: UUID?) {
        let ctx = oauth2ResolvedContext(forCollectionID: collectionID)
        let cacheKey = config.cacheKey(environmentID: ctx.environmentID)
        let existing = APIOAuth2TokenStoreShared.default.token(forKey: cacheKey)
        if let logoutURL = APIOAuth2Manager.buildLogoutURL(config: config, variables: ctx.variables, tokenBundle: existing) {
            NSWorkspace.shared.open(logoutURL)
        }
        APIOAuth2TokenStoreShared.default.remove(forKey: cacheKey)
        apiOAuth2TokenRevision &+= 1
        showBanner("Cleared token and opened IdP logout endpoint")
    }

    private func storeOAuth2Token(
        _ bundle: APIOAuth2TokenBundle,
        config: APIOAuth2Config,
        cacheKey: String,
        collectionID: UUID?,
        label: String
    ) {
        APIOAuth2TokenStoreShared.default.save(bundle, forKey: cacheKey)
        apiOAuth2TokenRevision &+= 1
        apiOAuth2InProgressConfigID = nil
        apiOAuth2StatusMessage = nil
        apiOAuth2LastError = nil
        apiOAuth2Task = nil
        apiOAuth2FlowToken = nil
        syncOAuth2VariableIfConfigured(config: config, bundle: bundle, collectionID: collectionID)

        let principal = bundle.inspectJWT(for: config.tokenField)?.displayPrincipal
        let principalNote = principal.map { " (\($0))" } ?? ""
        showBanner("\(label)\(principalNote) — ready for requests")
    }

    private func finishOAuth2WithError(_ error: Error) {
        apiOAuth2InProgressConfigID = nil
        apiOAuth2StatusMessage = nil
        apiOAuth2Task = nil
        apiOAuth2FlowToken = nil
        apiOAuth2BrowserSession = nil
        apiOAuth2LastError = error.localizedDescription
        showBanner("OAuth 2.0 failed: \(error.localizedDescription)", isError: true)
    }

    private func syncOAuth2VariableIfConfigured(
        config: APIOAuth2Config,
        bundle: APIOAuth2TokenBundle,
        collectionID: UUID?
    ) {
        let varName = config.syncVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !varName.isEmpty else { return }
        let tokenValue = bundle.effectiveToken(for: config.tokenField)
        let ctx = oauth2ResolvedContext(forCollectionID: collectionID)

        if let envID = ctx.environmentID, let envIdx = apiEnvironments.firstIndex(where: { $0.id == envID }) {
            if let vIdx = apiEnvironments[envIdx].variables.firstIndex(where: { $0.key.trimmingCharacters(in: .whitespaces) == varName }) {
                apiEnvironments[envIdx].variables[vIdx].currentValue = tokenValue
                apiEnvironments[envIdx].variables[vIdx].isEnabled = true
                apiEnvironments[envIdx].variables[vIdx].isSecret = true
            } else {
                apiEnvironments[envIdx].variables.append(
                    APIEnvironmentVariable(key: varName, initialValue: "", currentValue: tokenValue, isEnabled: true, isSecret: true)
                )
            }
            saveAPIStudio()
        } else if let colID = ctx.collection?.id, let colIdx = apiCollections.firstIndex(where: { $0.id == colID }) {
            apiCollections[colIdx].setVariable(key: varName, value: tokenValue)
            saveAPIStudio()
        }
    }
}
