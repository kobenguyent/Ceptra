import Foundation

public enum APIImportMatchReason: Equatable, Hashable, Sendable {
    case sameID
    case sameName
    case sameEndpoints(matched: Int, total: Int)
    case sameVariables(matched: Int, total: Int)
    case duplicateInBatch

    public var badgeText: String {
        switch self {
        case .sameID:
            return "Same ID"
        case .sameName:
            return "Same Name"
        case .sameEndpoints(let matched, let total):
            return matched == total ? "Same endpoints (\(matched)/\(total))" : "\(matched)/\(total) endpoints overlap"
        case .sameVariables(let matched, let total):
            return "Same keys (\(matched)/\(total))"
        case .duplicateInBatch:
            return "Duplicate in batch"
        }
    }
}

public enum APIImportResolutionAction: String, CaseIterable, Identifiable, Sendable {
    case skip = "Skip"
    case merge = "Merge"
    case replace = "Replace"
    case keepBoth = "Keep Both"

    public var id: String { rawValue }

    public var shortDescription: String {
        switch self {
        case .skip: return "Keep existing untouched"
        case .merge: return "Add new & update matching items"
        case .replace: return "Overwrite existing contents"
        case .keepBoth: return "Import as a renamed copy"
        }
    }
}

public struct APICollectionDiffSummary: Equatable, Sendable {
    public let existingRequestCount: Int
    public let incomingRequestCount: Int
    public let addedRequestCount: Int
    public let updatedRequestCount: Int
    public let existingOnlyRequestCount: Int
    public let addedVariableCount: Int
    public let addedHeaderCount: Int
    public let isIdentical: Bool

    public var headlineText: String {
        if isIdentical {
            return "Identical (\(incomingRequestCount) request\(incomingRequestCount == 1 ? "" : "s"))"
        }
        var parts: [String] = []
        if addedRequestCount > 0 { parts.append("+\(addedRequestCount) new req") }
        if updatedRequestCount > 0 { parts.append("~\(updatedRequestCount) changed") }
        if existingOnlyRequestCount > 0 { parts.append("\(existingOnlyRequestCount) local-only") }
        if addedVariableCount > 0 { parts.append("+\(addedVariableCount) var") }
        if addedHeaderCount > 0 { parts.append("+\(addedHeaderCount) header") }
        if parts.isEmpty {
            return "Metadata / auth / scripts changed"
        }
        return parts.joined(separator: " · ")
    }
}

public struct APIEnvironmentDiffSummary: Equatable, Sendable {
    public let existingVariableCount: Int
    public let incomingVariableCount: Int
    public let addedKeys: [String]
    public let changedKeys: [String]
    public let preservedSecretKeys: [String]
    public let existingOnlyKeys: [String]
    public let isIdentical: Bool

    public var headlineText: String {
        if isIdentical {
            return "Identical (\(incomingVariableCount) variable\(incomingVariableCount == 1 ? "" : "s"))"
        }
        var parts: [String] = []
        if !addedKeys.isEmpty { parts.append("+\(addedKeys.count) new") }
        if !changedKeys.isEmpty { parts.append("~\(changedKeys.count) changed") }
        if !existingOnlyKeys.isEmpty { parts.append("\(existingOnlyKeys.count) local-only") }
        if !preservedSecretKeys.isEmpty { parts.append("\(preservedSecretKeys.count) secret\(preservedSecretKeys.count == 1 ? "" : "s") preserved on merge") }
        return parts.isEmpty ? "Metadata changed" : parts.joined(separator: " · ")
    }
}

public struct APICollectionImportConflict: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let incoming: APICollection
    public let sourceFileName: String?
    public let existingID: UUID
    public let existingName: String
    public let reasons: [APIImportMatchReason]
    public let diff: APICollectionDiffSummary
    public var action: APIImportResolutionAction

    public init(
        id: UUID = UUID(),
        incoming: APICollection,
        sourceFileName: String?,
        existingID: UUID,
        existingName: String,
        reasons: [APIImportMatchReason],
        diff: APICollectionDiffSummary,
        action: APIImportResolutionAction
    ) {
        self.id = id
        self.incoming = incoming
        self.sourceFileName = sourceFileName
        self.existingID = existingID
        self.existingName = existingName
        self.reasons = reasons
        self.diff = diff
        self.action = action
    }
}

public struct APIEnvironmentImportConflict: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let incoming: APIEnvironment
    public let sourceFileName: String?
    public let existingID: UUID
    public let existingName: String
    public let reasons: [APIImportMatchReason]
    public let diff: APIEnvironmentDiffSummary
    public var action: APIImportResolutionAction

    public init(
        id: UUID = UUID(),
        incoming: APIEnvironment,
        sourceFileName: String?,
        existingID: UUID,
        existingName: String,
        reasons: [APIImportMatchReason],
        diff: APIEnvironmentDiffSummary,
        action: APIImportResolutionAction
    ) {
        self.id = id
        self.incoming = incoming
        self.sourceFileName = sourceFileName
        self.existingID = existingID
        self.existingName = existingName
        self.reasons = reasons
        self.diff = diff
        self.action = action
    }
}

public struct APIImportPlan: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var newCollections: [APICollection]
    public var newEnvironments: [APIEnvironment]
    public var collectionConflicts: [APICollectionImportConflict]
    public var environmentConflicts: [APIEnvironmentImportConflict]
    public var detectedFormats: [APISourceFormat]
    public var errors: [String]

    public var hasConflicts: Bool {
        !collectionConflicts.isEmpty || !environmentConflicts.isEmpty
    }

    public var totalConflictCount: Int {
        collectionConflicts.count + environmentConflicts.count
    }

    public var totalNewCount: Int {
        newCollections.count + newEnvironments.count
    }

    public init(
        id: UUID = UUID(),
        newCollections: [APICollection] = [],
        newEnvironments: [APIEnvironment] = [],
        collectionConflicts: [APICollectionImportConflict] = [],
        environmentConflicts: [APIEnvironmentImportConflict] = [],
        detectedFormats: [APISourceFormat] = [],
        errors: [String] = []
    ) {
        self.id = id
        self.newCollections = newCollections
        self.newEnvironments = newEnvironments
        self.collectionConflicts = collectionConflicts
        self.environmentConflicts = environmentConflicts
        self.detectedFormats = detectedFormats
        self.errors = errors
    }
}

public struct APIImportApplySummary: Equatable, Sendable {
    public var addedCollections: Int = 0
    public var mergedCollections: Int = 0
    public var replacedCollections: Int = 0
    public var copiedCollections: Int = 0
    public var skippedCollections: Int = 0

    public var addedEnvironments: Int = 0
    public var mergedEnvironments: Int = 0
    public var replacedEnvironments: Int = 0
    public var copiedEnvironments: Int = 0
    public var skippedEnvironments: Int = 0

    public var lastTouchedCollectionID: UUID?
    public var lastTouchedEnvironmentID: UUID?

    public var totalMutatedCount: Int {
        addedCollections + mergedCollections + replacedCollections + copiedCollections
            + addedEnvironments + mergedEnvironments + replacedEnvironments + copiedEnvironments
    }

    public var totalSkippedCount: Int {
        skippedCollections + skippedEnvironments
    }

    public func bannerMessage(formatLabel: String = "") -> String {
        var parts: [String] = []
        let colCreated = addedCollections + copiedCollections
        if colCreated > 0 { parts.append("\(colCreated) collection\(colCreated == 1 ? "" : "s") added") }
        if mergedCollections > 0 { parts.append("\(mergedCollections) collection\(mergedCollections == 1 ? "" : "s") merged") }
        if replacedCollections > 0 { parts.append("\(replacedCollections) collection\(replacedCollections == 1 ? "" : "s") replaced") }

        let envCreated = addedEnvironments + copiedEnvironments
        if envCreated > 0 { parts.append("\(envCreated) env\(envCreated == 1 ? "" : "s") added") }
        if mergedEnvironments > 0 { parts.append("\(mergedEnvironments) env\(mergedEnvironments == 1 ? "" : "s") merged") }
        if replacedEnvironments > 0 { parts.append("\(replacedEnvironments) env\(replacedEnvironments == 1 ? "" : "s") replaced") }

        if totalSkippedCount > 0 { parts.append("\(totalSkippedCount) skipped") }
        if parts.isEmpty {
            return "Nothing imported"
        }
        return "Import complete: \(parts.joined(separator: " · "))\(formatLabel)"
    }
}

/// Pure-Swift duplicate detector and conflict resolver for API Studio collection & environment imports.
/// Detects duplicates by UUID / Postman ID, normalized name, endpoint signature overlap, or variable key set
/// across both existing workspace items and multi-file import batches.
public enum APIImportDuplicateDetector {
    public struct IncomingItem<T: Sendable>: Sendable {
        public let item: T
        public let sourceFileName: String?

        public init(item: T, sourceFileName: String? = nil) {
            self.item = item
            self.sourceFileName = sourceFileName
        }
    }

    public static func buildPlan(
        incomingCollections: [IncomingItem<APICollection>],
        incomingEnvironments: [IncomingItem<APIEnvironment>],
        existingCollections: [APICollection],
        existingEnvironments: [APIEnvironment],
        detectedFormats: [APISourceFormat] = [],
        errors: [String] = []
    ) -> APIImportPlan {
        var plan = APIImportPlan(detectedFormats: detectedFormats, errors: errors)

        // Track both existing items and newly accepted items in this batch (catches duplicates across multiple selected files)
        var knownCollections: [(collection: APICollection, fromBatch: Bool)] = existingCollections.map { ($0, false) }
        for entry in incomingCollections {
            let incoming = entry.item
            if let match = bestCollectionMatch(for: incoming, in: knownCollections) {
                var reasons = match.reasons
                if match.fromBatch {
                    reasons.append(.duplicateInBatch)
                }
                let diff = diffCollection(existing: match.collection, incoming: incoming)
                let defaultAction: APIImportResolutionAction = diff.isIdentical ? .skip : .merge
                plan.collectionConflicts.append(
                    APICollectionImportConflict(
                        incoming: incoming,
                        sourceFileName: entry.sourceFileName,
                        existingID: match.collection.id,
                        existingName: match.collection.name,
                        reasons: reasons,
                        diff: diff,
                        action: defaultAction
                    )
                )
            } else {
                plan.newCollections.append(incoming)
                knownCollections.append((incoming, true))
            }
        }

        var knownEnvs: [(environment: APIEnvironment, fromBatch: Bool)] = existingEnvironments.map { ($0, false) }
        for entry in incomingEnvironments {
            let incoming = entry.item
            if let match = bestEnvironmentMatch(for: incoming, in: knownEnvs) {
                var reasons = match.reasons
                if match.fromBatch {
                    reasons.append(.duplicateInBatch)
                }
                let diff = diffEnvironment(existing: match.environment, incoming: incoming)
                let defaultAction: APIImportResolutionAction = diff.isIdentical ? .skip : .merge
                plan.environmentConflicts.append(
                    APIEnvironmentImportConflict(
                        incoming: incoming,
                        sourceFileName: entry.sourceFileName,
                        existingID: match.environment.id,
                        existingName: match.environment.name,
                        reasons: reasons,
                        diff: diff,
                        action: defaultAction
                    )
                )
            } else {
                plan.newEnvironments.append(incoming)
                knownEnvs.append((incoming, true))
            }
        }

        return plan
    }

    /// Applies the user-approved `plan` to `collections` and `environments`, preserving pinned environment IDs
    /// on replace/merge, preserving local secret values when incoming exported secrets are blank, and regenerating
    /// unique IDs & names on `keepBoth`.
    public static func apply(
        plan: APIImportPlan,
        toCollections existingCollections: [APICollection],
        environments existingEnvironments: [APIEnvironment]
    ) -> (collections: [APICollection], environments: [APIEnvironment], summary: APIImportApplySummary) {
        var collections = existingCollections
        var environments = existingEnvironments
        var summary = APIImportApplySummary()

        // 1. Add all non-conflicting environments first (so pins/references stay valid)
        for env in plan.newEnvironments {
            environments.append(env)
            summary.addedEnvironments += 1
            summary.lastTouchedEnvironmentID = env.id
        }

        // 2. Resolve environment conflicts
        for conflict in plan.environmentConflicts {
            switch conflict.action {
            case .skip:
                summary.skippedEnvironments += 1

            case .replace:
                if let idx = environments.firstIndex(where: { $0.id == conflict.existingID }) {
                    var replacement = conflict.incoming
                    replacement.id = conflict.existingID // preserve collection pins & active selection!
                    replacement.updatedAt = Date()
                    environments[idx] = replacement
                    summary.replacedEnvironments += 1
                    summary.lastTouchedEnvironmentID = replacement.id
                } else {
                    environments.append(conflict.incoming)
                    summary.addedEnvironments += 1
                    summary.lastTouchedEnvironmentID = conflict.incoming.id
                }

            case .merge:
                if let idx = environments.firstIndex(where: { $0.id == conflict.existingID }) {
                    environments[idx] = mergeEnvironment(existing: environments[idx], incoming: conflict.incoming)
                    summary.mergedEnvironments += 1
                    summary.lastTouchedEnvironmentID = environments[idx].id
                } else {
                    environments.append(conflict.incoming)
                    summary.addedEnvironments += 1
                    summary.lastTouchedEnvironmentID = conflict.incoming.id
                }

            case .keepBoth:
                let uniqueName = makeUniqueName(base: conflict.incoming.name, existingNames: environments.map(\.name))
                let copy = cloneEnvironmentWithFreshIDs(conflict.incoming, name: uniqueName)
                environments.append(copy)
                summary.copiedEnvironments += 1
                summary.lastTouchedEnvironmentID = copy.id
            }
        }

        // 3. Add all non-conflicting collections
        for col in plan.newCollections {
            collections.append(col)
            summary.addedCollections += 1
            summary.lastTouchedCollectionID = col.id
        }

        // 4. Resolve collection conflicts
        for conflict in plan.collectionConflicts {
            switch conflict.action {
            case .skip:
                summary.skippedCollections += 1

            case .replace:
                if let idx = collections.firstIndex(where: { $0.id == conflict.existingID }) {
                    let preservedPin = collections[idx].pinnedEnvironmentID
                    let preservedCreated = collections[idx].createdAt
                    var replacement = cloneCollectionWithFreshChildIDs(conflict.incoming, id: conflict.existingID, name: conflict.incoming.name)
                    replacement.pinnedEnvironmentID = conflict.incoming.pinnedEnvironmentID ?? preservedPin
                    replacement.createdAt = preservedCreated
                    replacement.updatedAt = Date()
                    collections[idx] = replacement
                    summary.replacedCollections += 1
                    summary.lastTouchedCollectionID = replacement.id
                } else {
                    collections.append(conflict.incoming)
                    summary.addedCollections += 1
                    summary.lastTouchedCollectionID = conflict.incoming.id
                }

            case .merge:
                if let idx = collections.firstIndex(where: { $0.id == conflict.existingID }) {
                    collections[idx] = mergeCollection(existing: collections[idx], incoming: conflict.incoming)
                    summary.mergedCollections += 1
                    summary.lastTouchedCollectionID = collections[idx].id
                } else {
                    collections.append(conflict.incoming)
                    summary.addedCollections += 1
                    summary.lastTouchedCollectionID = conflict.incoming.id
                }

            case .keepBoth:
                let uniqueName = makeUniqueName(base: conflict.incoming.name, existingNames: collections.map(\.name))
                let copy = cloneCollectionWithFreshChildIDs(conflict.incoming, id: UUID(), name: uniqueName)
                collections.append(copy)
                summary.copiedCollections += 1
                summary.lastTouchedCollectionID = copy.id
            }
        }

        return (collections, environments, summary)
    }

    // MARK: - Matching Heuristics

    private static func bestCollectionMatch(
        for incoming: APICollection,
        in candidates: [(collection: APICollection, fromBatch: Bool)]
    ) -> (collection: APICollection, fromBatch: Bool, reasons: [APIImportMatchReason])? {
        let inName = normalizedName(incoming.name)
        let inEndpoints = endpointSignatures(of: incoming)

        var best: (score: Int, collection: APICollection, fromBatch: Bool, reasons: [APIImportMatchReason])?

        for candidate in candidates {
            let ex = candidate.collection
            var reasons: [APIImportMatchReason] = []
            var score = 0

            if ex.id == incoming.id {
                reasons.append(.sameID)
                score += 100
            }
            if !inName.isEmpty && normalizedName(ex.name) == inName {
                reasons.append(.sameName)
                score += 60
            }

            if !inEndpoints.isEmpty {
                let exEndpoints = endpointSignatures(of: ex)
                let shared = inEndpoints.intersection(exEndpoints).count
                let total = max(inEndpoints.count, exEndpoints.count)
                let isExactSet = (shared == inEndpoints.count && inEndpoints.count == exEndpoints.count)
                let highOverlap = (inEndpoints.count >= 2 && total > 0 && Double(shared) / Double(total) >= 0.8)
                if isExactSet || highOverlap {
                    reasons.append(.sameEndpoints(matched: shared, total: total))
                    score += isExactSet ? 40 : 25
                }
            }

            guard !reasons.isEmpty else { continue }
            if best == nil || score > best!.score {
                best = (score, ex, candidate.fromBatch, reasons)
            }
        }

        guard let best else { return nil }
        return (best.collection, best.fromBatch, best.reasons)
    }

    private static func bestEnvironmentMatch(
        for incoming: APIEnvironment,
        in candidates: [(environment: APIEnvironment, fromBatch: Bool)]
    ) -> (environment: APIEnvironment, fromBatch: Bool, reasons: [APIImportMatchReason])? {
        let inName = normalizedName(incoming.name)
        let inKeys = Set(incoming.variables.map { normalizedName($0.key) }.filter { !$0.isEmpty })

        var best: (score: Int, environment: APIEnvironment, fromBatch: Bool, reasons: [APIImportMatchReason])?

        for candidate in candidates {
            let ex = candidate.environment
            var reasons: [APIImportMatchReason] = []
            var score = 0

            if ex.id == incoming.id {
                reasons.append(.sameID)
                score += 100
            }
            if !inName.isEmpty && normalizedName(ex.name) == inName {
                reasons.append(.sameName)
                score += 60
            }

            if inKeys.count >= 2 {
                let exKeys = Set(ex.variables.map { normalizedName($0.key) }.filter { !$0.isEmpty })
                if !exKeys.isEmpty && inKeys == exKeys {
                    reasons.append(.sameVariables(matched: inKeys.count, total: exKeys.count))
                    score += 30
                }
            }

            guard !reasons.isEmpty else { continue }
            if best == nil || score > best!.score {
                best = (score, ex, candidate.fromBatch, reasons)
            }
        }

        guard let best else { return nil }
        return (best.environment, best.fromBatch, best.reasons)
    }

    // MARK: - Diff Computation

    private static func diffCollection(existing: APICollection, incoming: APICollection) -> APICollectionDiffSummary {
        let exFlat = existing.flattenedRequests()
        let inFlat = incoming.flattenedRequests()

        func requestKey(_ entry: (request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)) -> String {
            "\(normalizedName(entry.folderPath))::\(normalizedName(entry.request.name))::\(entry.request.method.rawValue)"
        }

        func requestFingerprint(_ r: APIRequestItem) -> String {
            let q = r.queryParams.map { "\($0.isEnabled):\($0.key)=\($0.value)" }.joined(separator: "&")
            let h = r.headers.map { "\($0.isEnabled):\($0.key.lowercased())=\($0.value)" }.joined(separator: "|")
            let b = "\(r.body.mode.rawValue):\(r.body.rawText):\(r.body.graphqlQuery):\(r.body.graphqlVariables)"
            return "\(r.method.rawValue)|\(r.url)|\(q)|\(h)|\(r.auth.kind.rawValue)|\(b)|\(r.preRequestScript)|\(r.postResponseScript)|\(r.description)"
        }

        var exMap: [String: String] = [:]
        for e in exFlat { exMap[requestKey(e)] = requestFingerprint(e.request) }

        var added = 0
        var updated = 0
        var matchedKeys: Set<String> = []
        for e in inFlat {
            let k = requestKey(e)
            if let oldFP = exMap[k] {
                matchedKeys.insert(k)
                if oldFP != requestFingerprint(e.request) {
                    updated += 1
                }
            } else {
                added += 1
            }
        }
        let existingOnly = max(0, exMap.count - matchedKeys.count)

        let exVarKeys = Set(existing.variables.map(\.key))
        let addedVars = incoming.variables.filter { !exVarKeys.contains($0.key) && !$0.key.isEmpty }.count

        let exHdrKeys = Set(existing.headers.map { $0.key.lowercased() })
        let addedHdrs = incoming.headers.filter { !exHdrKeys.contains($0.key.lowercased()) && !$0.key.isEmpty }.count

        let sameMeta = existing.description == incoming.description
            && existing.auth == incoming.auth
            && existing.preRequestScript == incoming.preRequestScript
            && existing.postResponseScript == incoming.postResponseScript
            && existing.variables.map({ "\($0.isEnabled):\($0.key)=\($0.value)" }) == incoming.variables.map({ "\($0.isEnabled):\($0.key)=\($0.value)" })
            && existing.headers.map({ "\($0.isEnabled):\($0.key.lowercased())=\($0.value)" }) == incoming.headers.map({ "\($0.isEnabled):\($0.key.lowercased())=\($0.value)" })

        let identical = added == 0 && updated == 0 && existingOnly == 0 && addedVars == 0 && addedHdrs == 0 && sameMeta

        return APICollectionDiffSummary(
            existingRequestCount: existing.totalRequestCount,
            incomingRequestCount: incoming.totalRequestCount,
            addedRequestCount: added,
            updatedRequestCount: updated,
            existingOnlyRequestCount: existingOnly,
            addedVariableCount: addedVars,
            addedHeaderCount: addedHdrs,
            isIdentical: identical
        )
    }

    private static func diffEnvironment(existing: APIEnvironment, incoming: APIEnvironment) -> APIEnvironmentDiffSummary {
        var exByKey: [String: APIEnvironmentVariable] = [:]
        for v in existing.variables where !v.key.isEmpty { exByKey[v.key] = v }

        var added: [String] = []
        var changed: [String] = []
        var preservedSecrets: [String] = []
        var seen: Set<String> = []

        for v in incoming.variables where !v.key.isEmpty {
            seen.insert(v.key)
            if let old = exByKey[v.key] {
                if old.isSecret && !old.effectiveValue.isEmpty && v.effectiveValue.isEmpty {
                    preservedSecrets.append(v.key)
                } else if old.effectiveValue != v.effectiveValue || old.initialValue != v.initialValue || old.isEnabled != v.isEnabled {
                    changed.append(v.key)
                }
            } else {
                added.append(v.key)
            }
        }
        let existingOnly = existing.variables.map(\.key).filter { !$0.isEmpty && !seen.contains($0) }
        let identical = added.isEmpty && changed.isEmpty && existingOnly.isEmpty && preservedSecrets.isEmpty

        return APIEnvironmentDiffSummary(
            existingVariableCount: existing.variables.count,
            incomingVariableCount: incoming.variables.count,
            addedKeys: added,
            changedKeys: changed,
            preservedSecretKeys: preservedSecrets,
            existingOnlyKeys: existingOnly,
            isIdentical: identical
        )
    }

    // MARK: - Merging & Cloning

    private static func mergeEnvironment(existing: APIEnvironment, incoming: APIEnvironment) -> APIEnvironment {
        var merged = existing
        for inc in incoming.variables where !inc.key.isEmpty {
            if let idx = merged.variables.firstIndex(where: { $0.key == inc.key }) {
                let old = merged.variables[idx]
                // Preserve locally populated secrets when incoming exported value is redacted/empty
                if old.isSecret && !old.effectiveValue.isEmpty && inc.effectiveValue.isEmpty {
                    merged.variables[idx].isEnabled = inc.isEnabled
                    continue
                }
                merged.variables[idx].isSecret = old.isSecret || inc.isSecret
                merged.variables[idx].isEnabled = inc.isEnabled
                if !inc.initialValue.isEmpty {
                    merged.variables[idx].initialValue = inc.initialValue
                }
                if !inc.currentValue.isEmpty {
                    merged.variables[idx].currentValue = inc.currentValue
                } else if !inc.initialValue.isEmpty && old.currentValue.isEmpty {
                    merged.variables[idx].currentValue = inc.initialValue
                }
            } else {
                var fresh = inc
                fresh.id = UUID()
                merged.variables.append(fresh)
            }
        }
        merged.updatedAt = Date()
        return merged
    }

    private static func mergeCollection(existing: APICollection, incoming: APICollection) -> APICollection {
        var merged = existing
        if !incoming.description.isEmpty { merged.description = incoming.description }
        if incoming.auth.kind != .none && incoming.auth.kind != .inherit { merged.auth = incoming.auth }
        if !incoming.preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            merged.preRequestScript = incoming.preRequestScript
        }
        if !incoming.postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            merged.postResponseScript = incoming.postResponseScript
        }

        // Merge variables (preserve local secret values when incoming is blank)
        for v in incoming.variables where !v.key.isEmpty {
            if let idx = merged.variables.firstIndex(where: { $0.key == v.key }) {
                if merged.variables[idx].isSecret && !merged.variables[idx].value.isEmpty && v.value.isEmpty {
                    continue
                }
                merged.variables[idx].value = v.value
                merged.variables[idx].isEnabled = v.isEnabled
                merged.variables[idx].isSecret = merged.variables[idx].isSecret || v.isSecret
            } else {
                var fresh = v
                fresh.id = UUID()
                merged.variables.append(fresh)
            }
        }

        // Merge headers (case-insensitive)
        merged.headers = mergeKeyValuesCaseInsensitive(existing: merged.headers, incoming: incoming.headers)

        // Merge root requests and nested folders recursively
        merged.requests = mergeRequestList(existing: merged.requests, incoming: incoming.requests)
        merged.folders = mergeFolderList(existing: merged.folders, incoming: incoming.folders)
        merged.updatedAt = Date()
        return merged
    }

    private static func mergeKeyValuesCaseInsensitive(existing: [APIKeyValueItem], incoming: [APIKeyValueItem]) -> [APIKeyValueItem] {
        var out = existing
        for item in incoming where !item.key.trimmingCharacters(in: .whitespaces).isEmpty {
            if let idx = out.firstIndex(where: { $0.key.caseInsensitiveCompare(item.key) == .orderedSame }) {
                out[idx].key = item.key
                out[idx].value = item.value
                out[idx].isEnabled = item.isEnabled
                if !item.description.isEmpty { out[idx].description = item.description }
            } else {
                var fresh = item
                fresh.id = UUID()
                out.append(fresh)
            }
        }
        return out
    }

    private static func mergeRequestList(existing: [APIRequestItem], incoming: [APIRequestItem]) -> [APIRequestItem] {
        var out = existing
        for inc in incoming {
            let incName = normalizedName(inc.name)
            let incURL = normalizedName(inc.url)
            if let idx = out.firstIndex(where: {
                (normalizedName($0.name) == incName && $0.method == inc.method)
                    || (!incURL.isEmpty && normalizedName($0.url) == incURL && $0.method == inc.method)
            }) {
                var updated = inc
                updated.id = out[idx].id // keep existing selection ID stable
                out[idx] = updated
            } else {
                var fresh = inc
                fresh.id = UUID()
                out.append(fresh)
            }
        }
        return out
    }

    private static func mergeFolderList(existing: [APIFolder], incoming: [APIFolder]) -> [APIFolder] {
        var out = existing
        for inc in incoming {
            let incName = normalizedName(inc.name)
            if let idx = out.firstIndex(where: { normalizedName($0.name) == incName }) {
                if !inc.description.isEmpty { out[idx].description = inc.description }
                if inc.auth.kind != .inherit && inc.auth.kind != .none { out[idx].auth = inc.auth }
                out[idx].headers = mergeKeyValuesCaseInsensitive(existing: out[idx].headers, incoming: inc.headers)
                if !inc.preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out[idx].preRequestScript = inc.preRequestScript
                }
                if !inc.postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    out[idx].postResponseScript = inc.postResponseScript
                }
                out[idx].requests = mergeRequestList(existing: out[idx].requests, incoming: inc.requests)
                out[idx].folders = mergeFolderList(existing: out[idx].folders, incoming: inc.folders)
            } else {
                out.append(cloneFolderWithFreshIDs(inc))
            }
        }
        return out
    }

    private static func cloneFolderWithFreshIDs(_ f: APIFolder) -> APIFolder {
        APIFolder(
            id: UUID(),
            name: f.name,
            description: f.description,
            auth: f.auth,
            headers: f.headers.map { var h = $0; h.id = UUID(); return h },
            preRequestScript: f.preRequestScript,
            postResponseScript: f.postResponseScript,
            folders: f.folders.map(cloneFolderWithFreshIDs),
            requests: f.requests.map { var r = $0; r.id = UUID(); return r }
        )
    }

    private static func cloneCollectionWithFreshChildIDs(_ c: APICollection, id: UUID, name: String) -> APICollection {
        APICollection(
            id: id,
            name: name,
            description: c.description,
            sourceFormat: c.sourceFormat,
            auth: c.auth,
            headers: c.headers.map { var h = $0; h.id = UUID(); return h },
            variables: c.variables.map { var v = $0; v.id = UUID(); return v },
            preRequestScript: c.preRequestScript,
            postResponseScript: c.postResponseScript,
            pinnedEnvironmentID: c.pinnedEnvironmentID,
            folders: c.folders.map(cloneFolderWithFreshIDs),
            requests: c.requests.map { var r = $0; r.id = UUID(); return r },
            createdAt: Date(),
            updatedAt: Date()
        )
    }

    private static func cloneEnvironmentWithFreshIDs(_ e: APIEnvironment, name: String) -> APIEnvironment {
        APIEnvironment(
            id: UUID(),
            name: name,
            sourceFormat: e.sourceFormat,
            variables: e.variables.map { var v = $0; v.id = UUID(); return v },
            updatedAt: Date()
        )
    }

    public static func makeUniqueName(base: String, existingNames: [String]) -> String {
        let existingLower = Set(existingNames.map(normalizedName))
        var n = 2
        while existingLower.contains(normalizedName("\(base) (\(n))")) {
            n += 1
        }
        return "\(base) (\(n))"
    }

    private static func normalizedName(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func endpointSignatures(of collection: APICollection) -> Set<String> {
        Set(
            collection.flattenedRequests().compactMap { entry -> String? in
                let url = entry.request.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !url.isEmpty else { return nil }
                return "\(entry.request.method.rawValue) \(url)"
            }
        )
    }
}
