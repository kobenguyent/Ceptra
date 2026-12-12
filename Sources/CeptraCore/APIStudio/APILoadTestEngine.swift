import Darwin
import Foundation

/// High-throughput, zero-dependency native Swift load testing engine for API Studio.
///
/// Features:
/// - Reused & tuned `URLSession` pooling (`httpMaximumConnectionsPerHost`) with per-task `URLSessionTaskMetrics`
/// - Safe macOS soft `RLIMIT_NOFILE` headroom elevation
/// - Closed-model Virtual User profiles (`fixed`, `rampUp`, `spike`, `peak`) + open-model `constantArrivalRate`
/// - Isolated per-VU variable state + CSV/JSON `pm.iterationData` distribution
/// - Constant-memory precision latency histograms & 1-second time-series bucketing via Swift `actor`
/// - Throttled ~3 Hz live telemetry snapshots so `@MainActor` UI stays fluid at high RPS
public enum APILoadTestEngine {
    private static let maxFailureSamples = 60
    private static let maxResponseSnippetChars = 512
    private static let maxBodyDecodeForEvalBytes = 512 * 1024

    // MARK: - Prepared Entry (Pre-computed Once Before Load Starts)

    private struct PreparedLoadEntry: Sendable {
        let request: APIRequestItem
        let effectiveAuth: APIAuthConfig
        let folderPath: String
        let mergedHeaderItems: [APIKeyValueItem]
        let preScripts: [APIScriptUnit]
        let postScripts: [APIScriptUnit]
        let locationPath: [String]
        let preResolvedOAuth2Token: String?
    }

    private struct LeanRequestOutcome: Sendable {
        let sample: LeanSample
        let envUpdates: [String: String]
        let envUnsets: [String]
        let colUpdates: [String: String]
        let colUnsets: [String]
        let hasNextRequestOverride: Bool
        let nextRequestOverride: String?
    }

    private struct LeanSample: Sendable {
        let secondOffset: Int
        let requestID: UUID
        let requestName: String
        let folderPath: String
        let method: APIHTTPMethod
        let resolvedURL: String
        let statusCode: Int?
        let durationMs: Int
        let ttfbMs: Int?
        let bytesReceived: Int64
        let isSkipped: Bool
        let isSuccess: Bool
        let assertionPassedCount: Int
        let assertionFailedCount: Int
        let errorMessage: String?
        let responseSnippet: String?
        let timestamp: Date
    }

    // MARK: - File Descriptor Headroom

    public static func ensureFileDescriptorHeadroom(desiredConnections: Int) -> String? {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return nil }
        let targetSoft = rlim_t(min(max(1024, desiredConnections * 4 + 256), 8192))
        if limit.rlim_cur < targetSoft {
            let hard = min(targetSoft, limit.rlim_max)
            var updated = rlimit(rlim_cur: max(limit.rlim_cur, hard), rlim_max: limit.rlim_max)
            _ = setrlimit(RLIMIT_NOFILE, &updated)
            _ = getrlimit(RLIMIT_NOFILE, &limit)
        }
        let needed = rlim_t(desiredConnections * 2 + 64)
        if limit.rlim_cur < needed {
            return "macOS open-file limit (\(limit.rlim_cur)) is tight for \(desiredConnections) concurrent connections. Consider using Shared Pool mode or fewer VUs."
        }
        return nil
    }

    // MARK: - Multiplexed URLSession Delegate & Pool

    private final class LoadTimingDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let followRedirects: Bool
        private let lock = NSLock()
        private var timingsByTaskID: [Int: (ttfbMs: Int?, totalMs: Int?)] = [:]

        init(followRedirects: Bool) {
            self.followRedirects = followRedirects
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didFinishCollecting metrics: URLSessionTaskMetrics
        ) {
            guard let m = metrics.transactionMetrics.last else { return }
            func msBetween(_ start: Date?, _ end: Date?) -> Int? {
                guard let start, let end else { return nil }
                let diff = Int((end.timeIntervalSince(start) * 1000.0).rounded())
                return diff >= 0 ? diff : nil
            }
            let ttfb = msBetween(m.requestEndDate ?? m.requestStartDate, m.responseStartDate)
            let total = msBetween(m.fetchStartDate, m.responseEndDate)
            lock.lock()
            timingsByTaskID[task.taskIdentifier] = (ttfb, total)
            lock.unlock()
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(followRedirects ? request : nil)
        }

        func consumeTimings(forTaskID id: Int) -> (ttfbMs: Int?, totalMs: Int?)? {
            lock.lock()
            defer { lock.unlock() }
            return timingsByTaskID.removeValue(forKey: id)
        }
    }

    private final class ManagedLoadSession: @unchecked Sendable {
        let session: URLSession
        let delegate: LoadTimingDelegate

        init(maxConnectionsPerHost: Int, timeoutSeconds: TimeInterval, followRedirects: Bool) {
            let del = LoadTimingDelegate(followRedirects: followRedirects)
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpMaximumConnectionsPerHost = max(6, maxConnectionsPerHost)
            cfg.timeoutIntervalForRequest = timeoutSeconds
            cfg.timeoutIntervalForResource = max(timeoutSeconds * 2, 30)
            cfg.httpCookieStorage = nil
            cfg.httpShouldSetCookies = false
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.urlCache = nil
            self.delegate = del
            self.session = URLSession(configuration: cfg, delegate: del, delegateQueue: nil)
        }

        /// Executes `request` with exact per-task `URLSessionTaskMetrics` lookup and immediate task cancellation.
        func perform(_ request: URLRequest) async throws -> (data: Data, response: URLResponse, ttfbMs: Int?, metricTotalMs: Int?) {
            final class TaskBox: @unchecked Sendable {
                private let lock = NSLock()
                private var task: URLSessionDataTask?
                private var isCancelled = false

                func bind(_ t: URLSessionDataTask) -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    task = t
                    return isCancelled
                }

                func cancel() {
                    lock.lock()
                    isCancelled = true
                    let t = task
                    lock.unlock()
                    t?.cancel()
                }
            }

            final class TaskIDBox: @unchecked Sendable {
                var id: Int = -1
            }

            let box = TaskBox()
            let idBox = TaskIDBox()
            let del = delegate
            let sess = session

            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let dataTask = sess.dataTask(with: request) { data, response, error in
                        let metrics = del.consumeTimings(forTaskID: idBox.id)
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let response else {
                            continuation.resume(throwing: URLError(.badServerResponse))
                            return
                        }
                        continuation.resume(returning: (data ?? Data(), response, metrics?.ttfbMs, metrics?.totalMs))
                    }
                    idBox.id = dataTask.taskIdentifier
                    if box.bind(dataTask) {
                        dataTask.cancel()
                    } else {
                        dataTask.resume()
                    }
                }
            } onCancel: {
                box.cancel()
            }
        }

        func invalidate() {
            session.invalidateAndCancel()
        }

        func finishAndInvalidate() {
            session.finishTasksAndInvalidate()
        }
    }

    // MARK: - Bounded Async Semaphore (for JSC scripts & open-model concurrency cap)

    private actor AsyncSemaphore {
        private var permits: Int
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(permits: Int) {
            self.permits = max(1, permits)
        }

        func acquire() async {
            if permits > 0 {
                permits -= 1
                return
            }
            await withCheckedContinuation { cont in
                waiters.append(cont)
            }
        }

        func release() {
            if !waiters.isEmpty {
                let next = waiters.removeFirst()
                next.resume()
            } else {
                permits += 1
            }
        }
    }

    // MARK: - Per-VU Stop Signal & Iteration Data Cursor

    private final class AtomicFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false

        func set() {
            lock.lock()
            flag = true
            lock.unlock()
        }

        func isSet() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return flag
        }
    }

    private final class DataRowCursor: @unchecked Sendable {
        private let rows: [[String: String]]
        private let distribution: APILoadDataDistribution
        private let lock = NSLock()
        private var index: Int = 0

        init(rows: [[String: String]], distribution: APILoadDataDistribution) {
            self.rows = rows
            self.distribution = distribution
        }

        var isEmpty: Bool { rows.isEmpty }

        func nextRow(vuIteration: Int) -> [String: String] {
            guard !rows.isEmpty else { return [:] }
            switch distribution {
            case .roundRobin:
                lock.lock()
                let row = rows[index % rows.count]
                index += 1
                lock.unlock()
                return row
            case .sequentialPerVU:
                return rows[vuIteration % rows.count]
            case .random:
                return rows[Int.random(in: 0..<rows.count)]
            }
        }
    }

    // MARK: - Thread-Safe Metrics Aggregator Actor

    private actor MetricsAggregator {
        private struct BucketAcc {
            var activeVUs: Int = 0
            var requestsCompleted: Int = 0
            var errorCount: Int = 0
            var bytesReceived: Int64 = 0
            var histogram = APILoadLatencyHistogram()
        }

        private struct EndpointAcc {
            let requestID: UUID
            let requestName: String
            let folderPath: String
            let method: APIHTTPMethod
            var totalRequests: Int = 0
            var successCount: Int = 0
            var errorCount: Int = 0
            var skippedCount: Int = 0
            var assertionPassedCount: Int = 0
            var assertionFailedCount: Int = 0
            var bytesReceived: Int64 = 0
            var histogram = APILoadLatencyHistogram()
            var ttfbSumMs: Int64 = 0
            var ttfbCount: Int = 0
            var statusCodeCounts: [Int: Int] = [:]
        }

        let runID = UUID()
        let collectionID: UUID
        let folderID: UUID?
        let requestID: UUID?
        let targetName: String
        let environmentName: String?
        let config: APILoadTestConfig
        let startedAt: Date
        let fdLimitWarning: String?

        private var activeVUs: Int = 0
        private var peakActiveVUs: Int = 0
        private var totalRequests: Int = 0
        private var successCount: Int = 0
        private var errorCount: Int = 0
        private var skippedCount: Int = 0
        private var totalBytesReceived: Int64 = 0
        private var overallHistogram = APILoadLatencyHistogram()
        private var statusCodeCounts: [Int: Int] = [:]
        private var buckets: [Int: BucketAcc] = [:]
        private var endpoints: [UUID: EndpointAcc] = [:]
        private var endpointOrder: [UUID] = []
        private var failureSamples: [APILoadFailureSample] = []

        init(
            collectionID: UUID,
            folderID: UUID?,
            requestID: UUID?,
            targetName: String,
            environmentName: String?,
            config: APILoadTestConfig,
            startedAt: Date,
            entries: [PreparedLoadEntry],
            fdLimitWarning: String?
        ) {
            self.collectionID = collectionID
            self.folderID = folderID
            self.requestID = requestID
            self.targetName = targetName
            self.environmentName = environmentName
            self.config = config
            self.startedAt = startedAt
            self.fdLimitWarning = fdLimitWarning
            for e in entries {
                if endpoints[e.request.id] == nil {
                    endpointOrder.append(e.request.id)
                    endpoints[e.request.id] = EndpointAcc(
                        requestID: e.request.id,
                        requestName: e.request.name,
                        folderPath: e.folderPath,
                        method: e.request.method
                    )
                }
            }
        }

        func setActiveVUs(_ count: Int, atSecond second: Int) {
            activeVUs = max(0, count)
            if activeVUs > peakActiveVUs {
                peakActiveVUs = activeVUs
            }
            var b = buckets[second] ?? BucketAcc()
            b.activeVUs = max(b.activeVUs, activeVUs)
            buckets[second] = b
        }

        func record(_ sample: LeanSample) {
            totalRequests += 1
            if sample.isSkipped {
                skippedCount += 1
            } else if sample.isSuccess {
                successCount += 1
            } else {
                errorCount += 1
            }
            totalBytesReceived += sample.bytesReceived

            if !sample.isSkipped {
                overallHistogram.record(sample.durationMs)
            }
            if let code = sample.statusCode {
                statusCodeCounts[code, default: 0] += 1
            } else if !sample.isSkipped && !sample.isSuccess {
                statusCodeCounts[0, default: 0] += 1
            }

            // Per-second bucket
            var b = buckets[sample.secondOffset] ?? BucketAcc()
            b.activeVUs = max(b.activeVUs, activeVUs)
            b.requestsCompleted += 1
            if !sample.isSkipped && !sample.isSuccess {
                b.errorCount += 1
            }
            b.bytesReceived += sample.bytesReceived
            if !sample.isSkipped {
                b.histogram.record(sample.durationMs)
            }
            buckets[sample.secondOffset] = b

            // Per-endpoint accumulator
            var ep = endpoints[sample.requestID] ?? EndpointAcc(
                requestID: sample.requestID,
                requestName: sample.requestName,
                folderPath: sample.folderPath,
                method: sample.method
            )
            if endpoints[sample.requestID] == nil {
                endpointOrder.append(sample.requestID)
            }
            ep.totalRequests += 1
            if sample.isSkipped {
                ep.skippedCount += 1
            } else if sample.isSuccess {
                ep.successCount += 1
            } else {
                ep.errorCount += 1
            }
            ep.assertionPassedCount += sample.assertionPassedCount
            ep.assertionFailedCount += sample.assertionFailedCount
            ep.bytesReceived += sample.bytesReceived
            if !sample.isSkipped {
                ep.histogram.record(sample.durationMs)
                if let ttfb = sample.ttfbMs {
                    ep.ttfbSumMs += Int64(ttfb)
                    ep.ttfbCount += 1
                }
            }
            if let code = sample.statusCode {
                ep.statusCodeCounts[code, default: 0] += 1
            } else if !sample.isSkipped && !sample.isSuccess {
                ep.statusCodeCounts[0, default: 0] += 1
            }
            endpoints[sample.requestID] = ep

            // Bounded failure samples
            if !sample.isSkipped && !sample.isSuccess {
                if failureSamples.count >= maxFailureSamples {
                    failureSamples.removeFirst()
                }
                failureSamples.append(APILoadFailureSample(
                    timestamp: sample.timestamp,
                    requestID: sample.requestID,
                    requestName: sample.requestName,
                    method: sample.method,
                    resolvedURL: sample.resolvedURL,
                    statusCode: sample.statusCode,
                    durationMs: sample.durationMs,
                    errorMessage: sample.errorMessage ?? (sample.statusCode.map { "HTTP \($0)" } ?? "Assertion or request failure"),
                    responseSnippet: sample.responseSnippet
                ))
            }
        }

        private func buildTimeBuckets(upToSecond maxSec: Int) -> [APILoadTimeBucket] {
            guard maxSec >= 0 else { return [] }
            let cap = max(maxSec, buckets.keys.max() ?? 0)
            var out: [APILoadTimeBucket] = []
            out.reserveCapacity(cap + 1)
            var lastVUs = 0
            for sec in 0...cap {
                if let acc = buckets[sec] {
                    lastVUs = acc.activeVUs
                    out.append(APILoadTimeBucket(
                        secondOffset: sec,
                        activeVUs: acc.activeVUs,
                        requestsCompleted: acc.requestsCompleted,
                        errorCount: acc.errorCount,
                        bytesReceived: acc.bytesReceived,
                        avgLatencyMs: acc.histogram.avgMs,
                        p50LatencyMs: acc.histogram.percentile(0.50),
                        p90LatencyMs: acc.histogram.percentile(0.90),
                        p95LatencyMs: acc.histogram.percentile(0.95),
                        p99LatencyMs: acc.histogram.percentile(0.99)
                    ))
                } else {
                    out.append(APILoadTimeBucket(
                        secondOffset: sec,
                        activeVUs: lastVUs,
                        requestsCompleted: 0,
                        errorCount: 0,
                        bytesReceived: 0,
                        avgLatencyMs: 0,
                        p50LatencyMs: 0,
                        p90LatencyMs: 0,
                        p95LatencyMs: 0,
                        p99LatencyMs: 0
                    ))
                }
            }
            return out
        }

        private func buildEndpointMetrics(elapsedSeconds: Double) -> [APILoadEndpointMetrics] {
            let safeDur = max(0.001, elapsedSeconds)
            return endpointOrder.compactMap { id -> APILoadEndpointMetrics? in
                guard let ep = endpoints[id] else { return nil }
                let avgTtfb = ep.ttfbCount > 0 ? Double(ep.ttfbSumMs) / Double(ep.ttfbCount) : 0
                return APILoadEndpointMetrics(
                    requestID: ep.requestID,
                    requestName: ep.requestName,
                    folderPath: ep.folderPath,
                    method: ep.method,
                    totalRequests: ep.totalRequests,
                    successCount: ep.successCount,
                    errorCount: ep.errorCount,
                    skippedCount: ep.skippedCount,
                    assertionPassedCount: ep.assertionPassedCount,
                    assertionFailedCount: ep.assertionFailedCount,
                    bytesReceived: ep.bytesReceived,
                    rps: Double(ep.totalRequests) / safeDur,
                    minMs: ep.histogram.minMs,
                    avgMs: ep.histogram.avgMs,
                    p50Ms: ep.histogram.percentile(0.50),
                    p90Ms: ep.histogram.percentile(0.90),
                    p95Ms: ep.histogram.percentile(0.95),
                    p99Ms: ep.histogram.percentile(0.99),
                    maxMs: ep.histogram.maxMs,
                    avgTtfbMs: avgTtfb,
                    statusCodeCounts: ep.statusCodeCounts
                )
            }
        }

        func makeSnapshot(elapsedSeconds: Double, isFinishing: Bool) -> APILoadTestSnapshot {
            let safeElapsed = max(0.05, elapsedSeconds)
            let secIdx = max(0, Int(floor(elapsedSeconds)))
            let timeSeries = buildTimeBuckets(upToSecond: secIdx)
            let currentRPS: Double = {
                if secIdx > 0, let prev = buckets[secIdx - 1] {
                    return Double(prev.requestsCompleted)
                }
                if let curr = buckets[secIdx] {
                    return Double(curr.requestsCompleted) / max(0.25, elapsedSeconds - Double(secIdx))
                }
                return 0
            }()
            let avgRPS = Double(totalRequests) / safeElapsed
            let nonSkipped = max(0, totalRequests - skippedCount)
            let errPct = nonSkipped > 0 ? (Double(errorCount) / Double(nonSkipped)) * 100.0 : 0
            let p50 = overallHistogram.percentile(0.50)
            let p90 = overallHistogram.percentile(0.90)
            let p95 = overallHistogram.percentile(0.95)
            let p99 = overallHistogram.percentile(0.99)
            let evaluations = APILoadTestAnalytics.evaluateThresholds(
                config.thresholds,
                avgMs: overallHistogram.avgMs,
                p95Ms: p95,
                p99Ms: p99,
                errorRatePercent: errPct,
                averageRPS: avgRPS
            )

            return APILoadTestSnapshot(
                runID: runID,
                targetName: targetName,
                config: config,
                startedAt: startedAt,
                elapsedSeconds: elapsedSeconds,
                activeVUs: activeVUs,
                totalRequests: totalRequests,
                successCount: successCount,
                errorCount: errorCount,
                skippedCount: skippedCount,
                totalBytesReceived: totalBytesReceived,
                currentRPS: currentRPS,
                averageRPS: avgRPS,
                minMs: overallHistogram.minMs,
                avgMs: overallHistogram.avgMs,
                p50Ms: p50,
                p90Ms: p90,
                p95Ms: p95,
                p99Ms: p99,
                maxMs: overallHistogram.maxMs,
                statusCodeCounts: statusCodeCounts,
                timeBuckets: timeSeries,
                distributionBuckets: overallHistogram.distributionBuckets(),
                endpointMetrics: buildEndpointMetrics(elapsedSeconds: safeElapsed),
                failureSamples: failureSamples,
                thresholdEvaluations: evaluations,
                fdLimitWarning: fdLimitWarning,
                isFinishing: isFinishing
            )
        }

        func makeFinalSummary(finishedAt: Date, wasAborted: Bool) -> APILoadTestSummary {
            let elapsed = max(0.05, finishedAt.timeIntervalSince(startedAt))
            let secIdx = max(0, Int(floor(elapsed)))
            let timeSeries = buildTimeBuckets(upToSecond: secIdx)
            let avgRPS = Double(totalRequests) / elapsed
            let peakRPS = timeSeries.map(\.rps).max() ?? avgRPS
            let nonSkipped = max(0, totalRequests - skippedCount)
            let errPct = nonSkipped > 0 ? (Double(errorCount) / Double(nonSkipped)) * 100.0 : 0
            let p50 = overallHistogram.percentile(0.50)
            let p90 = overallHistogram.percentile(0.90)
            let p95 = overallHistogram.percentile(0.95)
            let p99 = overallHistogram.percentile(0.99)
            let evaluations = APILoadTestAnalytics.evaluateThresholds(
                config.thresholds,
                avgMs: overallHistogram.avgMs,
                p95Ms: p95,
                p99Ms: p99,
                errorRatePercent: errPct,
                averageRPS: avgRPS
            )

            return APILoadTestSummary(
                id: runID,
                collectionID: collectionID,
                folderID: folderID,
                requestID: requestID,
                targetName: targetName,
                environmentName: environmentName,
                config: config,
                startedAt: startedAt,
                finishedAt: finishedAt,
                wasAborted: wasAborted,
                peakActiveVUs: max(peakActiveVUs, 1),
                totalRequests: totalRequests,
                successCount: successCount,
                errorCount: errorCount,
                skippedCount: skippedCount,
                totalBytesReceived: totalBytesReceived,
                averageRPS: avgRPS,
                peakRPS: peakRPS,
                minMs: overallHistogram.minMs,
                avgMs: overallHistogram.avgMs,
                p50Ms: p50,
                p90Ms: p90,
                p95Ms: p95,
                p99Ms: p99,
                maxMs: overallHistogram.maxMs,
                statusCodeCounts: statusCodeCounts,
                timeBuckets: timeSeries,
                distributionBuckets: overallHistogram.distributionBuckets(),
                endpointMetrics: buildEndpointMetrics(elapsedSeconds: elapsed),
                failureSamples: failureSamples,
                thresholdEvaluations: evaluations,
                fdLimitWarning: fdLimitWarning
            )
        }
    }

    // MARK: - Main Entry Point

    public static func run(
        collection: APICollection,
        target: APILoadTestTarget,
        environment: APIEnvironment?,
        availableCollections: [APICollection] = [],
        config rawConfig: APILoadTestConfig,
        dataRows overrideDataRows: [[String: String]]? = nil,
        onSnapshot: (@Sendable (APILoadTestSnapshot) -> Void)? = nil
    ) async -> APILoadTestSummary {
        let config = rawConfig.clamped()
        let startedAt = Date()
        let monoOrigin = DispatchTime.now().uptimeNanoseconds

        // 1. Resolve target entries & display label
        let rawEntries: [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)]
        let targetName: String
        switch target {
        case .collection:
            rawEntries = collection.flattenedRequests()
            targetName = collection.name
        case .folder(_, let fid):
            if let folder = collection.folder(withID: fid) {
                let baseAuth = collection.auth.kind == .inherit ? APIAuthConfig.none : collection.auth
                rawEntries = folder.flattenedRequests(inheritedAuth: baseAuth)
                targetName = "\(collection.name) / \(folder.name)"
            } else {
                rawEntries = []
                targetName = collection.name
            }
        case .request(_, let rid):
            if let found = collection.flattenedRequests().first(where: { $0.request.id == rid }) {
                rawEntries = [found]
                targetName = found.folderPath.isEmpty ? "\(collection.name) / \(found.request.name)" : "\(collection.name) / \(found.folderPath) / \(found.request.name)"
            } else {
                rawEntries = []
                targetName = collection.name
            }
        }

        // Baseline variables copied into each VU for strict isolation
        var baseColVars: [String: String] = [:]
        for item in collection.variables where item.isEnabled {
            let k = item.key.trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { continue }
            baseColVars[k] = item.value
        }
        var baseEnvVars: [String: String] = [:]
        if let environment {
            for item in environment.variables where item.isEnabled {
                let k = item.key.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                baseEnvVars[k] = item.effectiveValue
            }
        }
        let immutableColVars = baseColVars
        let immutableEnvVars = baseEnvVars
        let mergedBaseVars = immutableColVars.merging(immutableEnvVars) { _, envVal in envVal }

        // Pre-resolve OAuth 2.0 tokens once per distinct configID before launching VUs
        var resolvedOAuthTokens: [UUID: String] = [:]
        for entry in rawEntries where entry.effectiveAuth.kind == .oauth2 {
            let cid = entry.effectiveAuth.oauth2.configID
            if resolvedOAuthTokens[cid] == nil {
                let resolved = await APIOAuth2Manager.resolveValidToken(
                    config: entry.effectiveAuth.oauth2,
                    variables: mergedBaseVars,
                    environmentID: environment?.id
                )
                if let tok = resolved.token, !tok.isEmpty {
                    resolvedOAuthTokens[cid] = tok
                }
            }
        }

        // Pre-compile headers, scripts & location paths once
        let preparedEntries: [PreparedLoadEntry] = rawEntries.map { entry in
            let inheritedHeaders = collection.inheritedEffectiveHeaders(forRequestID: entry.request.id)
            let mergedHeaders = APICollection.mergeHeaderLayers([inheritedHeaders, entry.request.headers])
            let ancestorScripts = collection.ancestorScriptUnits(forRequestID: entry.request.id)
            var pre = ancestorScripts.preScripts
            if !entry.request.preRequestScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pre.append(APIScriptUnit(sourceLabel: "Request: \(entry.request.name) (Pre-request)", code: entry.request.preRequestScript, scopeName: entry.request.name))
            }
            var post = ancestorScripts.postScripts
            if !entry.request.postResponseScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                post.append(APIScriptUnit(sourceLabel: "Request: \(entry.request.name) (Post-response)", code: entry.request.postResponseScript, scopeName: entry.request.name))
            }
            var locPath: [String] = [collection.name]
            if !entry.folderPath.isEmpty {
                for seg in entry.folderPath.components(separatedBy: " / ") where !seg.isEmpty {
                    locPath.append(seg)
                }
            }
            locPath.append(entry.request.name)
            return PreparedLoadEntry(
                request: entry.request,
                effectiveAuth: entry.effectiveAuth,
                folderPath: entry.folderPath,
                mergedHeaderItems: mergedHeaders,
                preScripts: pre,
                postScripts: post,
                locationPath: locPath,
                preResolvedOAuth2Token: entry.effectiveAuth.kind == .oauth2 ? resolvedOAuthTokens[entry.effectiveAuth.oauth2.configID] : nil
            )
        }

        // Load optional CSV/JSON iterationData rows
        let resolvedDataRows: [[String: String]] = {
            if let overrideDataRows { return overrideDataRows }
            if let path = config.dataFilePath, !path.isEmpty,
               let parsed = try? APILoadDataParser.parseFile(atPath: path) {
                return parsed.rows
            }
            return []
        }()
        let dataCursor = DataRowCursor(rows: resolvedDataRows, distribution: config.dataDistribution)

        // Ensure OS file descriptor headroom
        let fdWarning = ensureFileDescriptorHeadroom(desiredConnections: config.virtualUsers)

        let aggregator = MetricsAggregator(
            collectionID: collection.id,
            folderID: target.folderID,
            requestID: target.requestID,
            targetName: targetName,
            environmentName: environment?.name,
            config: config,
            startedAt: startedAt,
            entries: preparedEntries,
            fdLimitWarning: fdWarning
        )

        guard !preparedEntries.isEmpty else {
            return await aggregator.makeFinalSummary(finishedAt: Date(), wasAborted: false)
        }

        // Prepare sub-request search collections once
        let searchCollections: [APICollection] = {
            var list: [APICollection] = [collection]
            var seen: Set<UUID> = [collection.id]
            for c in availableCollections where seen.insert(c.id).inserted {
                list.append(c)
            }
            return list
        }()

        let scriptSemaphore = AsyncSemaphore(permits: max(4, ProcessInfo.processInfo.activeProcessorCount * 2))

        // Shared session pool (used in `.sharedPool` mode)
        let sharedSession: ManagedLoadSession? = (config.connectionMode == .sharedPool)
            ? ManagedLoadSession(
                maxConnectionsPerHost: max(64, config.virtualUsers),
                timeoutSeconds: config.timeoutSeconds,
                followRedirects: config.followRedirects
            )
            : nil
        defer {
            sharedSession?.finishAndInvalidate()
        }

        let durationNs = UInt64(config.durationSeconds) * 1_000_000_000
        let deadlineNs = monoOrigin + durationNs
        let hardStopFlag = AtomicFlag()

        // Snapshot ticker task (pushes live UI state at ~3 Hz off the hot request path)
        let tickerTask = Task.detached(priority: .utility) {
            while !Task.isCancelled && !hardStopFlag.isSet() {
                let nowNs = DispatchTime.now().uptimeNanoseconds
                let elapsed = Double(nowNs &- monoOrigin) / 1_000_000_000.0
                let snap = await aggregator.makeSnapshot(elapsedSeconds: elapsed, isFinishing: false)
                onSnapshot?(snap)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }

        // Execute either Open-Model (Target RPS) or Closed-Model (VU Profiles)
        if config.profile == .constantArrivalRate {
            await runOpenModelArrivalRate(
                config: config,
                collection: collection,
                searchCollections: searchCollections,
                entries: preparedEntries,
                rawEntries: rawEntries,
                baseColVars: immutableColVars,
                baseEnvVars: immutableEnvVars,
                dataCursor: dataCursor,
                sharedSession: sharedSession,
                scriptSemaphore: scriptSemaphore,
                aggregator: aggregator,
                monoOrigin: monoOrigin,
                deadlineNs: deadlineNs
            )
        } else {
            await runClosedModelProfiles(
                config: config,
                collection: collection,
                searchCollections: searchCollections,
                entries: preparedEntries,
                rawEntries: rawEntries,
                baseColVars: immutableColVars,
                baseEnvVars: immutableEnvVars,
                dataCursor: dataCursor,
                sharedSession: sharedSession,
                scriptSemaphore: scriptSemaphore,
                aggregator: aggregator,
                monoOrigin: monoOrigin,
                deadlineNs: deadlineNs
            )
        }

        hardStopFlag.set()
        tickerTask.cancel()
        _ = await tickerTask.value

        let wasAborted = Task.isCancelled
        let finishedAt = Date()
        let finalSnap = await aggregator.makeSnapshot(
            elapsedSeconds: finishedAt.timeIntervalSince(startedAt),
            isFinishing: true
        )
        onSnapshot?(finalSnap)
        return await aggregator.makeFinalSummary(finishedAt: finishedAt, wasAborted: wasAborted)
    }

    // MARK: - Closed-Model Scheduler (Fixed / Ramp-Up / Spike / Peak)

    private static func runClosedModelProfiles(
        config: APILoadTestConfig,
        collection: APICollection,
        searchCollections: [APICollection],
        entries: [PreparedLoadEntry],
        rawEntries: [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)],
        baseColVars: [String: String],
        baseEnvVars: [String: String],
        dataCursor: DataRowCursor,
        sharedSession: ManagedLoadSession?,
        scriptSemaphore: AsyncSemaphore,
        aggregator: MetricsAggregator,
        monoOrigin: UInt64,
        deadlineNs: UInt64
    ) async {
        struct VUHandle {
            let stopFlag: AtomicFlag
            let task: Task<Void, Never>
        }

        var activeHandles: [VUHandle] = []
        activeHandles.reserveCapacity(config.virtualUsers)

        func spawnVU() -> VUHandle {
            let stopFlag = AtomicFlag()
            let task = Task.detached(priority: .userInitiated) {
                let perVUSession: ManagedLoadSession? = (config.connectionMode == .perVirtualUser)
                    ? ManagedLoadSession(
                        maxConnectionsPerHost: 8,
                        timeoutSeconds: config.timeoutSeconds,
                        followRedirects: config.followRedirects
                    )
                    : nil
                defer { perVUSession?.finishAndInvalidate() }

                var iteration = 0
                while !Task.isCancelled && !stopFlag.isSet() && DispatchTime.now().uptimeNanoseconds < deadlineNs {
                    let iterRow = dataCursor.nextRow(vuIteration: iteration)
                    await runSingleIteration(
                        config: config,
                        collection: collection,
                        searchCollections: searchCollections,
                        entries: entries,
                        rawEntries: rawEntries,
                        baseColVars: baseColVars,
                        baseEnvVars: baseEnvVars,
                        iterationData: iterRow,
                        session: sharedSession ?? perVUSession,
                        scriptSemaphore: scriptSemaphore,
                        aggregator: aggregator,
                        monoOrigin: monoOrigin,
                        deadlineNs: deadlineNs,
                        stopFlag: stopFlag
                    )
                    iteration += 1

                    if config.thinkTimeMs > 0 && !Task.isCancelled && !stopFlag.isSet() {
                        let sleepMs = computeThinkTimeMs(base: config.thinkTimeMs, jitter: config.thinkTimeJitterMs)
                        if sleepMs > 0 {
                            let remaining = deadlineNs > DispatchTime.now().uptimeNanoseconds
                                ? deadlineNs - DispatchTime.now().uptimeNanoseconds
                                : 0
                            let sleepNs = min(UInt64(sleepMs) * 1_000_000, remaining)
                            if sleepNs > 0 {
                                try? await Task.sleep(nanoseconds: sleepNs)
                            }
                        }
                    }
                }
            }
            return VUHandle(stopFlag: stopFlag, task: task)
        }

        // Control loop adjusting active VU count every 200ms until deadline or cancellation
        while !Task.isCancelled {
            let nowNs = DispatchTime.now().uptimeNanoseconds
            if nowNs >= deadlineNs { break }

            let elapsedSec = Double(nowNs &- monoOrigin) / 1_000_000_000.0
            let desired = config.desiredVUs(atElapsedSeconds: elapsedSec)
            let secBucket = max(0, Int(floor(elapsedSec)))

            if activeHandles.count < desired {
                let toAdd = desired - activeHandles.count
                for _ in 0..<toAdd {
                    activeHandles.append(spawnVU())
                }
            } else if activeHandles.count > desired {
                let toRemove = activeHandles.count - desired
                for _ in 0..<toRemove {
                    if let removed = activeHandles.popLast() {
                        removed.stopFlag.set()
                    }
                }
            }

            await aggregator.setActiveVUs(activeHandles.count, atSecond: secBucket)

            let sleepNs = min(UInt64(200_000_000), deadlineNs > nowNs ? (deadlineNs - nowNs) : 0)
            if sleepNs > 0 {
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }

        // Signal all remaining VUs to stop and cancel in-flight tasks cleanly
        let wasCancelled = Task.isCancelled
        for handle in activeHandles {
            handle.stopFlag.set()
            if wasCancelled {
                handle.task.cancel()
            }
        }

        // Give active requests a short grace window to finish on normal deadline, then cancel stragglers
        if !wasCancelled {
            let graceDeadline = DispatchTime.now().uptimeNanoseconds + 1_500_000_000
            for handle in activeHandles {
                if DispatchTime.now().uptimeNanoseconds >= graceDeadline {
                    handle.task.cancel()
                }
                await handle.task.value
            }
        } else {
            for handle in activeHandles {
                await handle.task.value
            }
        }
    }

    // MARK: - Open-Model Scheduler (Constant Arrival Rate / Target RPS)

    private static func runOpenModelArrivalRate(
        config: APILoadTestConfig,
        collection: APICollection,
        searchCollections: [APICollection],
        entries: [PreparedLoadEntry],
        rawEntries: [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)],
        baseColVars: [String: String],
        baseEnvVars: [String: String],
        dataCursor: DataRowCursor,
        sharedSession: ManagedLoadSession?,
        scriptSemaphore: AsyncSemaphore,
        aggregator: MetricsAggregator,
        monoOrigin: UInt64,
        deadlineNs: UInt64
    ) async {
        // Iterations per second = targetRPS / entries.count so total HTTP requests match targetRPS
        let requestsPerIteration = Double(max(1, entries.count))
        let iterationsPerSecond = max(0.2, config.targetRPS / requestsPerIteration)
        let intervalNs = UInt64((1_000_000_000.0 / iterationsPerSecond).rounded())
        let concurrencyGate = AsyncSemaphore(permits: config.virtualUsers)
        let stopFlag = AtomicFlag()
        let activeCounter = AtomicCounter()

        await withTaskGroup(of: Void.self) { group in
            var nextFireNs = monoOrigin
            var iterationIdx = 0

            while !Task.isCancelled {
                let nowNs = DispatchTime.now().uptimeNanoseconds
                if nowNs >= deadlineNs { break }

                if nextFireNs > nowNs {
                    let waitNs = min(nextFireNs - nowNs, deadlineNs - nowNs)
                    if waitNs > 0 {
                        try? await Task.sleep(nanoseconds: waitNs)
                    }
                    if Task.isCancelled || DispatchTime.now().uptimeNanoseconds >= deadlineNs { break }
                }

                await concurrencyGate.acquire()
                if Task.isCancelled || DispatchTime.now().uptimeNanoseconds >= deadlineNs {
                    await concurrencyGate.release()
                    break
                }

                let iterNum = iterationIdx
                iterationIdx += 1
                let iterRow = dataCursor.nextRow(vuIteration: iterNum)
                let curActive = activeCounter.increment()
                let elapsedSec = Double(DispatchTime.now().uptimeNanoseconds &- monoOrigin) / 1_000_000_000.0
                await aggregator.setActiveVUs(curActive, atSecond: max(0, Int(floor(elapsedSec))))

                group.addTask {
                    defer {
                        _ = activeCounter.decrement()
                        Task { await concurrencyGate.release() }
                    }
                    let sessionToUse: ManagedLoadSession? = sharedSession ?? (
                        config.connectionMode == .perVirtualUser
                            ? ManagedLoadSession(
                                maxConnectionsPerHost: 4,
                                timeoutSeconds: config.timeoutSeconds,
                                followRedirects: config.followRedirects
                            )
                            : nil
                    )
                    defer {
                        if sharedSession == nil {
                            sessionToUse?.finishAndInvalidate()
                        }
                    }
                    await runSingleIteration(
                        config: config,
                        collection: collection,
                        searchCollections: searchCollections,
                        entries: entries,
                        rawEntries: rawEntries,
                        baseColVars: baseColVars,
                        baseEnvVars: baseEnvVars,
                        iterationData: iterRow,
                        session: sessionToUse,
                        scriptSemaphore: scriptSemaphore,
                        aggregator: aggregator,
                        monoOrigin: monoOrigin,
                        deadlineNs: deadlineNs,
                        stopFlag: stopFlag
                    )
                }

                nextFireNs &+= intervalNs
                // Catch up if significantly behind (avoid unbounded burst after OS pause)
                let afterNs = DispatchTime.now().uptimeNanoseconds
                if nextFireNs + 1_000_000_000 < afterNs {
                    nextFireNs = afterNs
                }
            }

            stopFlag.set()
            if Task.isCancelled {
                group.cancelAll()
            }
            await group.waitForAll()
        }
    }

    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int = 0

        func increment() -> Int {
            lock.lock()
            value += 1
            let v = value
            lock.unlock()
            return v
        }

        func decrement() -> Int {
            lock.lock()
            value = max(0, value - 1)
            let v = value
            lock.unlock()
            return v
        }
    }

    // MARK: - Single Collection / Request Iteration Execution

    private static func runSingleIteration(
        config: APILoadTestConfig,
        collection: APICollection,
        searchCollections: [APICollection],
        entries: [PreparedLoadEntry],
        rawEntries: [(request: APIRequestItem, effectiveAuth: APIAuthConfig, folderPath: String)],
        baseColVars: [String: String],
        baseEnvVars: [String: String],
        iterationData: [String: String],
        session: ManagedLoadSession?,
        scriptSemaphore: AsyncSemaphore,
        aggregator: MetricsAggregator,
        monoOrigin: UInt64,
        deadlineNs: UInt64,
        stopFlag: AtomicFlag
    ) async {
        var colVars = baseColVars
        var envVars = baseEnvVars
        let maxSteps = max(entries.count * 10, 50)
        var stepCount = 0
        var currentIndex: Int? = entries.isEmpty ? nil : 0

        while let idx = currentIndex {
            if Task.isCancelled || stopFlag.isSet() || DispatchTime.now().uptimeNanoseconds >= deadlineNs {
                break
            }
            stepCount += 1
            let entry = entries[idx]

            let outcome = await executeLeanRequest(
                entry: entry,
                collection: collection,
                searchCollections: searchCollections,
                colVars: colVars,
                envVars: envVars,
                iterationData: iterationData,
                config: config,
                session: session,
                scriptSemaphore: scriptSemaphore,
                monoOrigin: monoOrigin
            )

            // Propagate variable mutations strictly inside this VU's isolated scope
            for (k, v) in outcome.envUpdates { envVars[k] = v }
            for k in outcome.envUnsets { envVars.removeValue(forKey: k) }
            for (k, v) in outcome.colUpdates { colVars[k] = v }
            for k in outcome.colUnsets { colVars.removeValue(forKey: k) }

            await aggregator.record(outcome.sample)

            // Workflow navigation (`pm.execution.setNextRequest`)
            var nextIndex: Int?
            if outcome.hasNextRequestOverride {
                if let target = outcome.nextRequestOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !target.isEmpty {
                    nextIndex = APIRequestRunner.findEntryIndex(target: target, in: rawEntries)
                } else {
                    nextIndex = nil
                }
            } else {
                nextIndex = (idx + 1 < entries.count) ? (idx + 1) : nil
            }

            if nextIndex != nil && stepCount >= maxSteps {
                nextIndex = nil
            }
            currentIndex = nextIndex
        }
    }

    // MARK: - Lean Single HTTP Request Execution

    private static func executeLeanRequest(
        entry: PreparedLoadEntry,
        collection: APICollection,
        searchCollections: [APICollection],
        colVars initialColVars: [String: String],
        envVars initialEnvVars: [String: String],
        iterationData: [String: String],
        config: APILoadTestConfig,
        session: ManagedLoadSession?,
        scriptSemaphore: AsyncSemaphore,
        monoOrigin: UInt64
    ) async -> LeanRequestOutcome {
        let request = entry.request
        var colVars = initialColVars
        var envVars = initialEnvVars
        var localVars: [String: String] = [:]

        func currentMergedVariables() -> [String: String] {
            var merged = colVars
            for (k, v) in envVars { merged[k] = v }
            for (k, v) in iterationData { merged[k] = v }
            for (k, v) in localVars { merged[k] = v }
            return merged
        }

        var activeVars = currentMergedVariables()
        var envUpdates: [String: String] = [:]
        var envUnsets: Set<String> = []
        var colUpdates: [String: String] = [:]
        var colUnsets: Set<String> = []
        var preScriptAssertions: [APIAssertionResult] = []
        var hasNextRequestOverride = false
        var nextRequestOverride: String? = nil

        func resolveHeaders(using vars: [String: String]) -> [String: String] {
            var dict: [String: String] = [:]
            var keyByLower: [String: String] = [:]
            for h in entry.mergedHeaderItems where h.isEnabled {
                let k = APIVariableResolver.resolve(h.key, variables: vars).trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                let lower = k.lowercased()
                if let prevKey = keyByLower[lower], prevKey != k {
                    dict.removeValue(forKey: prevKey)
                }
                keyByLower[lower] = k
                dict[k] = APIVariableResolver.resolve(h.value, variables: vars)
            }
            return dict
        }

        let runOptions = APIRunOptions(
            timeoutSeconds: config.timeoutSeconds,
            followRedirects: config.followRedirects,
            delayBetweenRequestsMs: 0,
            stopOnError: false
        )

        var workingURLTemplate = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
        var scriptQueryMutatedURL: String? = nil
        var scriptHeaderUpserts: [String: String] = [:]
        var scriptHeaderRemovals: Set<String> = []

        // 1. Optional Pre-request scripts (gated by semaphore to protect libdispatch thread pool)
        if config.runScripts && !entry.preScripts.isEmpty {
            let initialHeaders = resolveHeaders(using: activeVars)
            let preBodyRaw: String = {
                switch request.body.mode {
                case .json, .raw: return request.body.rawText
                case .graphql: return request.body.graphqlQuery
                default: return ""
                }
            }()
            let preCtx = APIScriptExecutionContext(
                phase: .preRequest,
                requestID: request.id,
                requestName: request.name,
                locationPath: entry.locationPath,
                method: request.method.rawValue,
                url: APIVariableResolver.resolve(workingURLTemplate, variables: activeVars),
                headers: initialHeaders,
                bodyMode: request.body.mode.rawValue,
                rawBody: APIVariableResolver.resolve(preBodyRaw, variables: activeVars),
                authType: entry.effectiveAuth.kind.rawValue,
                environmentVariables: envVars,
                collectionVariables: colVars,
                localVariables: localVars,
                iterationData: iterationData
            )
            let subHandler = APIRequestRunner.makeSubRequestHandler(
                currentCollectionID: collection.id,
                searchCollections: searchCollections,
                subRequestDepth: 0,
                options: runOptions
            )
            await scriptSemaphore.acquire()
            let preOutcome = await APIScriptRuntime.run(
                scripts: entry.preScripts,
                context: preCtx,
                runRequestHandler: subHandler
            )
            await scriptSemaphore.release()

            envVars = preOutcome.environmentVariables
            colVars = preOutcome.collectionVariables
            localVars = preOutcome.localVariables
            activeVars = currentMergedVariables()
            preScriptAssertions.append(contentsOf: preOutcome.assertions)
            for (k, v) in preOutcome.environmentUpdates { envUpdates[k] = v; envUnsets.remove(k) }
            for k in preOutcome.environmentUnsets { envUpdates.removeValue(forKey: k); envUnsets.insert(k) }
            for (k, v) in preOutcome.collectionUpdates { colUpdates[k] = v; colUnsets.remove(k) }
            for k in preOutcome.collectionUnsets { colUpdates.removeValue(forKey: k); colUnsets.insert(k) }
            if preOutcome.hasNextRequestOverride {
                hasNextRequestOverride = true
                nextRequestOverride = preOutcome.nextRequestOverride
            }
            if let updatedURL = preOutcome.mutatedURL, !updatedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let trimmed = updatedURL.trimmingCharacters(in: .whitespacesAndNewlines)
                if preOutcome.didReplaceURLBase {
                    workingURLTemplate = trimmed
                } else {
                    scriptQueryMutatedURL = trimmed
                }
            }
            scriptHeaderUpserts = preOutcome.headerUpserts
            scriptHeaderRemovals = Set(preOutcome.headerRemovals.map { $0.lowercased() })

            if preOutcome.requestSkipped {
                let secOffset = max(0, Int((DispatchTime.now().uptimeNanoseconds &- monoOrigin) / 1_000_000_000))
                let sample = LeanSample(
                    secondOffset: secOffset,
                    requestID: request.id,
                    requestName: request.name,
                    folderPath: entry.folderPath,
                    method: request.method,
                    resolvedURL: APIVariableResolver.resolve(workingURLTemplate, variables: activeVars),
                    statusCode: nil,
                    durationMs: 0,
                    ttfbMs: nil,
                    bytesReceived: 0,
                    isSkipped: true,
                    isSuccess: true,
                    assertionPassedCount: preScriptAssertions.filter(\.passed).count,
                    assertionFailedCount: preScriptAssertions.filter { !$0.passed }.count,
                    errorMessage: nil,
                    responseSnippet: nil,
                    timestamp: Date()
                )
                return LeanRequestOutcome(
                    sample: sample,
                    envUpdates: envUpdates,
                    envUnsets: Array(envUnsets),
                    colUpdates: colUpdates,
                    colUnsets: Array(colUnsets),
                    hasNextRequestOverride: hasNextRequestOverride,
                    nextRequestOverride: nextRequestOverride
                )
            }
        }

        // 2. Resolve URL & Query params
        var resolvedBase = APIVariableResolver.resolve(workingURLTemplate, variables: activeVars)
        if let queryOnlyURL = scriptQueryMutatedURL {
            resolvedBase = APIRequestRunner.applyScriptQueryString(from: queryOnlyURL, onto: resolvedBase, variables: activeVars)
        }
        var resolvedParams: [APIKeyValueItem] = request.queryParams
            .filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { item in
                APIKeyValueItem(
                    key: APIVariableResolver.resolve(item.key, variables: activeVars),
                    value: APIVariableResolver.resolve(item.value, variables: activeVars)
                )
            }
        if entry.effectiveAuth.kind == .apiKey && entry.effectiveAuth.apiKeyIn == .query {
            let k = APIVariableResolver.resolve(entry.effectiveAuth.apiKeyName, variables: activeVars).trimmingCharacters(in: .whitespaces)
            let v = APIVariableResolver.resolve(entry.effectiveAuth.apiKeyValue, variables: activeVars)
            if !k.isEmpty {
                resolvedParams.append(APIKeyValueItem(key: k, value: v))
            }
        } else if entry.effectiveAuth.kind == .oauth2 && entry.effectiveAuth.oauth2.addTokenTo == .query,
                  let tok = entry.preResolvedOAuth2Token, !tok.isEmpty {
            let paramName = APIVariableResolver.resolve(entry.effectiveAuth.oauth2.queryParamName, variables: activeVars).trimmingCharacters(in: .whitespaces)
            resolvedParams.append(APIKeyValueItem(key: paramName.isEmpty ? "access_token" : paramName, value: tok))
        }
        let resolvedURLString = APIRequestRunner.buildFinalURLString(base: resolvedBase, queryParams: resolvedParams)
        guard let url = URL(string: resolvedURLString), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            let secOffset = max(0, Int((DispatchTime.now().uptimeNanoseconds &- monoOrigin) / 1_000_000_000))
            let sample = LeanSample(
                secondOffset: secOffset,
                requestID: request.id,
                requestName: request.name,
                folderPath: entry.folderPath,
                method: request.method,
                resolvedURL: resolvedURLString,
                statusCode: nil,
                durationMs: 0,
                ttfbMs: nil,
                bytesReceived: 0,
                isSkipped: false,
                isSuccess: false,
                assertionPassedCount: 0,
                assertionFailedCount: 0,
                errorMessage: "Invalid HTTP/HTTPS URL: \"\(resolvedURLString)\"",
                responseSnippet: nil,
                timestamp: Date()
            )
            return LeanRequestOutcome(
                sample: sample,
                envUpdates: envUpdates,
                envUnsets: Array(envUnsets),
                colUpdates: colUpdates,
                colUnsets: Array(colUnsets),
                hasNextRequestOverride: hasNextRequestOverride,
                nextRequestOverride: nextRequestOverride
            )
        }

        // 3. Headers & Auth
        var headers = resolveHeaders(using: activeVars)
        if !scriptHeaderRemovals.isEmpty {
            for existingKey in Array(headers.keys) where scriptHeaderRemovals.contains(existingKey.lowercased()) {
                headers.removeValue(forKey: existingKey)
            }
        }
        if !scriptHeaderUpserts.isEmpty {
            var keyByLower: [String: String] = [:]
            for k in headers.keys { keyByLower[k.lowercased()] = k }
            for (rawK, rawV) in scriptHeaderUpserts {
                let k = APIVariableResolver.resolve(rawK, variables: activeVars).trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { continue }
                let lower = k.lowercased()
                if let prevKey = keyByLower[lower], prevKey != k {
                    headers.removeValue(forKey: prevKey)
                }
                keyByLower[lower] = k
                headers[k] = APIVariableResolver.resolve(rawV, variables: activeVars)
            }
        }
        switch entry.effectiveAuth.kind {
        case .bearer:
            let token = APIVariableResolver.resolve(entry.effectiveAuth.bearerToken, variables: activeVars)
            if !token.isEmpty && !headers.keys.contains(where: { $0.lowercased() == "authorization" }) {
                headers["Authorization"] = "Bearer \(token)"
            }
        case .basic:
            let user = APIVariableResolver.resolve(entry.effectiveAuth.basicUsername, variables: activeVars)
            let pass = APIVariableResolver.resolve(entry.effectiveAuth.basicPassword, variables: activeVars)
            let encoded = Data("\(user):\(pass)".utf8).base64EncodedString()
            if !headers.keys.contains(where: { $0.lowercased() == "authorization" }) {
                headers["Authorization"] = "Basic \(encoded)"
            }
        case .apiKey where entry.effectiveAuth.apiKeyIn == .header:
            let name = APIVariableResolver.resolve(entry.effectiveAuth.apiKeyName, variables: activeVars).trimmingCharacters(in: .whitespaces)
            let val = APIVariableResolver.resolve(entry.effectiveAuth.apiKeyValue, variables: activeVars)
            if !name.isEmpty && !headers.keys.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                headers[name] = val
            }
        case .oauth2 where entry.effectiveAuth.oauth2.addTokenTo == .header:
            if let tok = entry.preResolvedOAuth2Token, !tok.isEmpty,
               !headers.keys.contains(where: { $0.lowercased() == "authorization" }) {
                let prefix = APIVariableResolver.resolve(entry.effectiveAuth.oauth2.headerPrefix, variables: activeVars).trimmingCharacters(in: .whitespaces)
                headers["Authorization"] = prefix.isEmpty ? tok : "\(prefix) \(tok)"
            }
        default:
            break
        }

        // 4. Request Body
        var urlRequest = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: config.timeoutSeconds)
        urlRequest.httpMethod = request.method.rawValue
        var sentBodyForScript: String = ""

        if request.method != .get && request.method != .head {
            switch request.body.mode {
            case .none:
                break
            case .json:
                let resolved = APIVariableResolver.resolve(request.body.rawText, variables: activeVars)
                urlRequest.httpBody = Data(resolved.utf8)
                sentBodyForScript = resolved
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = "application/json"
                }
            case .raw:
                let resolved = APIVariableResolver.resolve(request.body.rawText, variables: activeVars)
                urlRequest.httpBody = Data(resolved.utf8)
                sentBodyForScript = resolved
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = request.body.rawContentType
                }
            case .formURLEncoded:
                let pairs = request.body.formItems
                    .filter { $0.isEnabled && !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }
                    .map { item -> String in
                        let k = APIRequestRunner.formEncode(APIVariableResolver.resolve(item.key, variables: activeVars))
                        let v = APIRequestRunner.formEncode(APIVariableResolver.resolve(item.value, variables: activeVars))
                        return "\(k)=\(v)"
                    }
                let encoded = pairs.joined(separator: "&")
                urlRequest.httpBody = Data(encoded.utf8)
                sentBodyForScript = encoded
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = "application/x-www-form-urlencoded"
                }
            case .multipartFormData:
                let boundary = "CeptraLoad-\(UUID().uuidString.prefix(12))"
                var data = Data()
                for item in request.body.formItems where item.isEnabled && !item.key.trimmingCharacters(in: .whitespaces).isEmpty {
                    let k = APIVariableResolver.resolve(item.key, variables: activeVars)
                    data.append(Data("--\(boundary)\r\n".utf8))
                    if let filePath = item.filePath, !filePath.isEmpty {
                        let resolvedPath = APIVariableResolver.resolve(filePath, variables: activeVars)
                        let fileURL = URL(fileURLWithPath: resolvedPath)
                        let fileBytes = (try? Data(contentsOf: fileURL)) ?? Data()
                        data.append(Data("Content-Disposition: form-data; name=\"\(k)\"; filename=\"\(fileURL.lastPathComponent)\"\r\n".utf8))
                        data.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
                        data.append(fileBytes)
                        data.append(Data("\r\n".utf8))
                    } else {
                        let v = APIVariableResolver.resolve(item.value, variables: activeVars)
                        data.append(Data("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".utf8))
                        data.append(Data("\(v)\r\n".utf8))
                    }
                }
                data.append(Data("--\(boundary)--\r\n".utf8))
                urlRequest.httpBody = data
                headers["Content-Type"] = "multipart/form-data; boundary=\(boundary)"
            case .graphql:
                let query = APIVariableResolver.resolve(request.body.graphqlQuery, variables: activeVars)
                let varsRaw = APIVariableResolver.resolve(request.body.graphqlVariables, variables: activeVars).trimmingCharacters(in: .whitespacesAndNewlines)
                var gqlObj: [String: Any] = ["query": query]
                if !varsRaw.isEmpty, let vd = varsRaw.data(using: .utf8),
                   let parsedVars = try? JSONSerialization.jsonObject(with: vd) {
                    gqlObj["variables"] = parsedVars
                }
                if let bodyData = try? JSONSerialization.data(withJSONObject: gqlObj, options: [.sortedKeys]) {
                    urlRequest.httpBody = bodyData
                    sentBodyForScript = String(data: bodyData, encoding: .utf8) ?? ""
                }
                if !headers.keys.contains(where: { $0.lowercased() == "content-type" }) {
                    headers["Content-Type"] = "application/json"
                }
            }
        }

        for (k, v) in headers {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }

        // 5. Execute over pooled/VU/fresh URLSession
        let ephemeralSession: ManagedLoadSession? = (session == nil)
            ? ManagedLoadSession(
                maxConnectionsPerHost: 4,
                timeoutSeconds: config.timeoutSeconds,
                followRedirects: config.followRedirects
            )
            : nil
        defer { ephemeralSession?.finishAndInvalidate() }
        let activeSession = session ?? ephemeralSession!

        let reqMonoStart = DispatchTime.now().uptimeNanoseconds
        do {
            let (data, response, ttfbMs, metricTotalMs) = try await activeSession.perform(urlRequest)
            let reqMonoEnd = DispatchTime.now().uptimeNanoseconds
            let elapsedMs = metricTotalMs ?? max(0, Int((reqMonoEnd &- reqMonoStart) / 1_000_000))
            let secOffset = max(0, Int((reqMonoEnd &- monoOrigin) / 1_000_000_000))

            guard let http = response as? HTTPURLResponse else {
                let sample = LeanSample(
                    secondOffset: secOffset,
                    requestID: request.id,
                    requestName: request.name,
                    folderPath: entry.folderPath,
                    method: request.method,
                    resolvedURL: resolvedURLString,
                    statusCode: nil,
                    durationMs: elapsedMs,
                    ttfbMs: ttfbMs,
                    bytesReceived: Int64(data.count),
                    isSkipped: false,
                    isSuccess: false,
                    assertionPassedCount: 0,
                    assertionFailedCount: 0,
                    errorMessage: "Received non-HTTP response.",
                    responseSnippet: nil,
                    timestamp: Date()
                )
                return LeanRequestOutcome(
                    sample: sample,
                    envUpdates: envUpdates,
                    envUnsets: Array(envUnsets),
                    colUpdates: colUpdates,
                    colUnsets: Array(colUnsets),
                    hasNextRequestOverride: hasNextRequestOverride,
                    nextRequestOverride: nextRequestOverride
                )
            }

            let needsPostScripts = config.runScripts && !entry.postScripts.isEmpty
            let needsAssertions = config.runAssertions && request.assertions.contains(where: \.isEnabled)
            let needsExtractors = request.extractors.contains(where: \.isEnabled)
            let isHTTPError = !(200...399).contains(http.statusCode)

            var bodyText = ""
            var responseHeaders: [APIKeyValueItem] = []

            if needsPostScripts || needsAssertions || needsExtractors || isHTTPError {
                responseHeaders = http.allHeaderFields.compactMap { k, v in
                    guard let ks = k as? String else { return nil }
                    return APIKeyValueItem(key: ks, value: String(describing: v))
                }
                let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                if !APIRequestRunner.isLikelyBinary(contentType: contentType, data: data) {
                    let slice = data.count > maxBodyDecodeForEvalBytes ? data.prefix(maxBodyDecodeForEvalBytes) : data
                    bodyText = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
                }
            }

            var scriptAssertions = preScriptAssertions
            if needsPostScripts {
                let statusText = HTTPURLResponse.localizedString(forStatusCode: http.statusCode).capitalized
                let cookies = APIRequestRunner.parseCookies(from: http, url: url)
                let responseSnapshot = APIScriptResponseSnapshot(
                    statusCode: http.statusCode,
                    statusText: statusText,
                    headers: responseHeaders,
                    cookies: cookies,
                    body: bodyText,
                    responseTimeMs: elapsedMs,
                    responseSizeBytes: data.count
                )
                let postCtx = APIScriptExecutionContext(
                    phase: .postResponse,
                    requestID: request.id,
                    requestName: request.name,
                    locationPath: entry.locationPath,
                    method: request.method.rawValue,
                    url: http.url?.absoluteString ?? resolvedURLString,
                    headers: headers,
                    bodyMode: request.body.mode.rawValue,
                    rawBody: sentBodyForScript,
                    authType: entry.effectiveAuth.kind.rawValue,
                    environmentVariables: envVars,
                    collectionVariables: colVars,
                    localVariables: localVars,
                    iterationData: iterationData,
                    response: responseSnapshot
                )
                let subHandler = APIRequestRunner.makeSubRequestHandler(
                    currentCollectionID: collection.id,
                    searchCollections: searchCollections,
                    subRequestDepth: 0,
                    options: runOptions
                )
                await scriptSemaphore.acquire()
                let postOutcome = await APIScriptRuntime.run(
                    scripts: entry.postScripts,
                    context: postCtx,
                    runRequestHandler: subHandler
                )
                await scriptSemaphore.release()

                envVars = postOutcome.environmentVariables
                colVars = postOutcome.collectionVariables
                localVars = postOutcome.localVariables
                activeVars = currentMergedVariables()
                scriptAssertions.append(contentsOf: postOutcome.assertions)
                for (k, v) in postOutcome.environmentUpdates { envUpdates[k] = v; envUnsets.remove(k) }
                for k in postOutcome.environmentUnsets { envUpdates.removeValue(forKey: k); envUnsets.insert(k) }
                for (k, v) in postOutcome.collectionUpdates { colUpdates[k] = v; colUnsets.remove(k) }
                for k in postOutcome.collectionUnsets { colUpdates.removeValue(forKey: k); colUnsets.insert(k) }
                if postOutcome.hasNextRequestOverride {
                    hasNextRequestOverride = true
                    nextRequestOverride = postOutcome.nextRequestOverride
                }
            }

            // Declarative Assertions
            var combinedAssertions = scriptAssertions
            if needsAssertions {
                let decl = APIRequestRunner.evaluateAssertions(
                    rules: request.assertions,
                    statusCode: http.statusCode,
                    durationMs: elapsedMs,
                    headers: responseHeaders,
                    body: bodyText,
                    variables: activeVars
                )
                let scriptTitles = Set(scriptAssertions.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                combinedAssertions.append(contentsOf: decl.filter { !scriptTitles.contains($0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) })
            }

            // Declarative Extractors (propagated inside VU)
            if needsExtractors {
                let extracted = APIRequestRunner.extractVariables(
                    extractors: request.extractors,
                    headers: responseHeaders,
                    body: bodyText
                )
                for ext in request.extractors where ext.isEnabled {
                    let key = ext.targetVariableName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let val = extracted[key], !key.isEmpty else { continue }
                    switch ext.scope {
                    case .environment:
                        if envUpdates[key] == nil && !envUnsets.contains(key) {
                            envUpdates[key] = val
                        }
                    case .collection:
                        if colUpdates[key] == nil && !colUnsets.contains(key) {
                            colUpdates[key] = val
                        }
                    }
                }
            }

            let passedAssertions = combinedAssertions.filter(\.passed).count
            let failedAssertions = combinedAssertions.filter { !$0.passed }
            let isSuccess = !isHTTPError && failedAssertions.isEmpty

            let errMsg: String?
            if isHTTPError {
                errMsg = "HTTP \(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode).capitalized)"
            } else if let firstFailed = failedAssertions.first {
                let detail = firstFailed.message.map { " (\($0))" } ?? ""
                errMsg = "Assertion failed: \(firstFailed.title)\(detail)"
            } else {
                errMsg = nil
            }
            let snippet: String? = (!isSuccess && !bodyText.isEmpty)
                ? String(bodyText.prefix(maxResponseSnippetChars))
                : nil

            let sample = LeanSample(
                secondOffset: secOffset,
                requestID: request.id,
                requestName: request.name,
                folderPath: entry.folderPath,
                method: request.method,
                resolvedURL: http.url?.absoluteString ?? resolvedURLString,
                statusCode: http.statusCode,
                durationMs: elapsedMs,
                ttfbMs: ttfbMs,
                bytesReceived: Int64(data.count),
                isSkipped: false,
                isSuccess: isSuccess,
                assertionPassedCount: passedAssertions,
                assertionFailedCount: failedAssertions.count,
                errorMessage: errMsg,
                responseSnippet: snippet,
                timestamp: Date()
            )
            return LeanRequestOutcome(
                sample: sample,
                envUpdates: envUpdates,
                envUnsets: Array(envUnsets),
                colUpdates: colUpdates,
                colUnsets: Array(colUnsets),
                hasNextRequestOverride: hasNextRequestOverride,
                nextRequestOverride: nextRequestOverride
            )
        } catch {
            let reqMonoEnd = DispatchTime.now().uptimeNanoseconds
            let elapsedMs = max(0, Int((reqMonoEnd &- reqMonoStart) / 1_000_000))
            let secOffset = max(0, Int((reqMonoEnd &- monoOrigin) / 1_000_000_000))
            let nsErr = error as NSError
            // Treat cancellation during graceful shutdown as skipped rather than server error
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled && Task.isCancelled {
                let sample = LeanSample(
                    secondOffset: secOffset,
                    requestID: request.id,
                    requestName: request.name,
                    folderPath: entry.folderPath,
                    method: request.method,
                    resolvedURL: resolvedURLString,
                    statusCode: nil,
                    durationMs: elapsedMs,
                    ttfbMs: nil,
                    bytesReceived: 0,
                    isSkipped: true,
                    isSuccess: true,
                    assertionPassedCount: 0,
                    assertionFailedCount: 0,
                    errorMessage: nil,
                    responseSnippet: nil,
                    timestamp: Date()
                )
                return LeanRequestOutcome(
                    sample: sample,
                    envUpdates: envUpdates,
                    envUnsets: Array(envUnsets),
                    colUpdates: colUpdates,
                    colUnsets: Array(colUnsets),
                    hasNextRequestOverride: hasNextRequestOverride,
                    nextRequestOverride: nextRequestOverride
                )
            }

            let sample = LeanSample(
                secondOffset: secOffset,
                requestID: request.id,
                requestName: request.name,
                folderPath: entry.folderPath,
                method: request.method,
                resolvedURL: resolvedURLString,
                statusCode: nil,
                durationMs: elapsedMs,
                ttfbMs: nil,
                bytesReceived: 0,
                isSkipped: false,
                isSuccess: false,
                assertionPassedCount: 0,
                assertionFailedCount: 0,
                errorMessage: error.localizedDescription,
                responseSnippet: nil,
                timestamp: Date()
            )
            return LeanRequestOutcome(
                sample: sample,
                envUpdates: envUpdates,
                envUnsets: Array(envUnsets),
                colUpdates: colUpdates,
                colUnsets: Array(colUnsets),
                hasNextRequestOverride: hasNextRequestOverride,
                nextRequestOverride: nextRequestOverride
            )
        }
    }

    private static func computeThinkTimeMs(base: Int, jitter: Int) -> Int {
        guard base > 0 else { return 0 }
        guard jitter > 0 else { return base }
        let delta = Int.random(in: -jitter...jitter)
        return max(0, base + delta)
    }
}
