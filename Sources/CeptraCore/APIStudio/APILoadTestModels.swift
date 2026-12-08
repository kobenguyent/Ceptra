import Foundation

// MARK: - Load Test Target & Profile Configuration

public enum APILoadTestTarget: Equatable, Hashable, Codable, Sendable {
    case collection(collectionID: UUID)
    case folder(collectionID: UUID, folderID: UUID)
    case request(collectionID: UUID, requestID: UUID)

    public var collectionID: UUID {
        switch self {
        case .collection(let cid), .folder(let cid, _), .request(let cid, _):
            return cid
        }
    }

    public var folderID: UUID? {
        if case .folder(_, let fid) = self { return fid }
        return nil
    }

    public var requestID: UUID? {
        if case .request(_, let rid) = self { return rid }
        return nil
    }
}

public enum APILoadProfileKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case fixed = "fixed"
    case rampUp = "rampUp"
    case spike = "spike"
    case peak = "peak"
    case constantArrivalRate = "constantArrivalRate"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fixed: return "Fixed"
        case .rampUp: return "Ramp-Up"
        case .spike: return "Spike"
        case .peak: return "Peak"
        case .constantArrivalRate: return "Target RPS"
        }
    }

    public var shortDescription: String {
        switch self {
        case .fixed:
            return "Constant number of virtual users from start to finish."
        case .rampUp:
            return "Gradually scales from initial to peak VUs, then holds steady."
        case .spike:
            return "Runs at baseline, surges suddenly to peak VUs, then drops back."
        case .peak:
            return "Smoothly ramps up to peak load, holds, and gracefully ramps down."
        case .constantArrivalRate:
            return "Open-model target requests/sec independent of server latency (avoids coordinated omission)."
        }
    }

    public var iconName: String {
        switch self {
        case .fixed: return "equal"
        case .rampUp: return "chart.line.uptrend.xyaxis"
        case .spike: return "bolt.fill"
        case .peak: return "waveform.path.ecg"
        case .constantArrivalRate: return "speedometer"
        }
    }
}

public enum APILoadConnectionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case sharedPool = "sharedPool"
    case perVirtualUser = "perVirtualUser"
    case freshPerRequest = "freshPerRequest"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sharedPool: return "Shared Keep-Alive Pool"
        case .perVirtualUser: return "Isolated Pool per VU"
        case .freshPerRequest: return "Fresh Connection per Request"
        }
    }

    public var hint: String {
        switch self {
        case .sharedPool:
            return "Highest throughput. All VUs share a tuned HTTP keep-alive connection pool."
        case .perVirtualUser:
            return "Each VU maintains its own URLSession & TCP/TLS connections (realistic distinct clients)."
        case .freshPerRequest:
            return "New TCP/TLS handshake every request. Stress-tests TLS termination & connection setup."
        }
    }
}

public enum APILoadDataDistribution: String, Codable, CaseIterable, Identifiable, Sendable {
    case roundRobin = "roundRobin"
    case sequentialPerVU = "sequentialPerVU"
    case random = "random"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .roundRobin: return "Round-Robin (Shared)"
        case .sequentialPerVU: return "Sequential per VU"
        case .random: return "Random Row"
        }
    }
}

// MARK: - SLA / Pass-Fail Thresholds

public enum APILoadThresholdMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case p95Ms = "p95Ms"
    case p99Ms = "p99Ms"
    case avgMs = "avgMs"
    case errorRatePercent = "errorRatePercent"
    case minRPS = "minRPS"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .p95Ms: return "P95 Latency"
        case .p99Ms: return "P99 Latency"
        case .avgMs: return "Avg Latency"
        case .errorRatePercent: return "Error Rate"
        case .minRPS: return "Throughput (RPS)"
        }
    }

    public var unit: String {
        switch self {
        case .p95Ms, .p99Ms, .avgMs: return "ms"
        case .errorRatePercent: return "%"
        case .minRPS: return "req/s"
        }
    }

    public var defaultOperator: APILoadThresholdOperator {
        switch self {
        case .minRPS: return .greaterThanOrEqual
        default: return .lessThan
        }
    }
}

public enum APILoadThresholdOperator: String, Codable, CaseIterable, Identifiable, Sendable {
    case lessThan = "<"
    case lessThanOrEqual = "<="
    case greaterThan = ">"
    case greaterThanOrEqual = ">="

    public var id: String { rawValue }

    public func evaluate(actual: Double, target: Double) -> Bool {
        switch self {
        case .lessThan: return actual < target
        case .lessThanOrEqual: return actual <= target
        case .greaterThan: return actual > target
        case .greaterThanOrEqual: return actual >= target
        }
    }
}

public struct APILoadThreshold: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var metric: APILoadThresholdMetric
    public var op: APILoadThresholdOperator
    public var targetValue: Double
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        metric: APILoadThresholdMetric,
        op: APILoadThresholdOperator? = nil,
        targetValue: Double,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.metric = metric
        self.op = op ?? metric.defaultOperator
        self.targetValue = targetValue
        self.isEnabled = isEnabled
    }

    public var displayExpression: String {
        let formattedTarget = targetValue.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", targetValue)
            : String(format: "%.2f", targetValue)
        return "\(metric.displayName) \(op.rawValue) \(formattedTarget)\(metric.unit == "%" ? "%" : " \(metric.unit)")"
    }
}

public struct APILoadThresholdEvaluation: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var threshold: APILoadThreshold
    public var actualValue: Double
    public var passed: Bool

    public init(id: UUID = UUID(), threshold: APILoadThreshold, actualValue: Double, passed: Bool) {
        self.id = id
        self.threshold = threshold
        self.actualValue = actualValue
        self.passed = passed
    }

    public var formattedActual: String {
        switch threshold.metric {
        case .p95Ms, .p99Ms, .avgMs:
            return String(format: "%.0f ms", actualValue)
        case .errorRatePercent:
            return String(format: "%.2f%%", actualValue)
        case .minRPS:
            return String(format: "%.1f req/s", actualValue)
        }
    }
}

// MARK: - Load Test Config & Profile Curve Math

public struct APILoadProfilePoint: Identifiable, Equatable, Sendable {
    public let second: Int
    public let value: Double
    public var id: Int { second }

    public init(second: Int, value: Double) {
        self.second = second
        self.value = value
    }
}

public struct APILoadTestConfig: Codable, Equatable, Sendable {
    public var profile: APILoadProfileKind
    public var virtualUsers: Int
    public var initialVirtualUsers: Int
    public var targetRPS: Double
    public var durationSeconds: Int
    public var rampDurationSeconds: Int
    public var spikeStartSeconds: Int
    public var spikeDurationSeconds: Int
    public var thinkTimeMs: Int
    public var thinkTimeJitterMs: Int
    public var timeoutSeconds: TimeInterval
    public var followRedirects: Bool
    public var connectionMode: APILoadConnectionMode
    public var runScripts: Bool
    public var runAssertions: Bool
    public var thresholds: [APILoadThreshold]
    public var dataFilePath: String?
    public var dataDistribution: APILoadDataDistribution

    public static var defaultThresholds: [APILoadThreshold] {
        [
            APILoadThreshold(metric: .p95Ms, op: .lessThan, targetValue: 500, isEnabled: true),
            APILoadThreshold(metric: .errorRatePercent, op: .lessThan, targetValue: 1.0, isEnabled: true)
        ]
    }

    public init(
        profile: APILoadProfileKind = .rampUp,
        virtualUsers: Int = 20,
        initialVirtualUsers: Int = 2,
        targetRPS: Double = 50,
        durationSeconds: Int = 30,
        rampDurationSeconds: Int = 10,
        spikeStartSeconds: Int = 10,
        spikeDurationSeconds: Int = 8,
        thinkTimeMs: Int = 0,
        thinkTimeJitterMs: Int = 0,
        timeoutSeconds: TimeInterval = 15,
        followRedirects: Bool = true,
        connectionMode: APILoadConnectionMode = .sharedPool,
        runScripts: Bool = true,
        runAssertions: Bool = true,
        thresholds: [APILoadThreshold] = APILoadTestConfig.defaultThresholds,
        dataFilePath: String? = nil,
        dataDistribution: APILoadDataDistribution = .roundRobin
    ) {
        self.profile = profile
        self.virtualUsers = virtualUsers
        self.initialVirtualUsers = initialVirtualUsers
        self.targetRPS = targetRPS
        self.durationSeconds = durationSeconds
        self.rampDurationSeconds = rampDurationSeconds
        self.spikeStartSeconds = spikeStartSeconds
        self.spikeDurationSeconds = spikeDurationSeconds
        self.thinkTimeMs = thinkTimeMs
        self.thinkTimeJitterMs = thinkTimeJitterMs
        self.timeoutSeconds = timeoutSeconds
        self.followRedirects = followRedirects
        self.connectionMode = connectionMode
        self.runScripts = runScripts
        self.runAssertions = runAssertions
        self.thresholds = thresholds
        self.dataFilePath = dataFilePath
        self.dataDistribution = dataDistribution
    }

    public func clamped() -> APILoadTestConfig {
        var copy = self
        copy.virtualUsers = max(1, min(1000, copy.virtualUsers))
        copy.initialVirtualUsers = max(1, min(copy.virtualUsers, copy.initialVirtualUsers))
        copy.targetRPS = max(1, min(5000, copy.targetRPS))
        copy.durationSeconds = max(3, min(3600, copy.durationSeconds))
        copy.rampDurationSeconds = max(1, min(copy.durationSeconds, copy.rampDurationSeconds))
        copy.spikeStartSeconds = max(1, min(max(1, copy.durationSeconds - 2), copy.spikeStartSeconds))
        copy.spikeDurationSeconds = max(1, min(max(1, copy.durationSeconds - copy.spikeStartSeconds), copy.spikeDurationSeconds))
        copy.thinkTimeMs = max(0, min(60_000, copy.thinkTimeMs))
        copy.thinkTimeJitterMs = max(0, min(30_000, copy.thinkTimeJitterMs))
        copy.timeoutSeconds = max(1, min(120, copy.timeoutSeconds))
        return copy
    }

    /// Computes desired active virtual users at a given elapsed time (in seconds).
    public func desiredVUs(atElapsedSeconds elapsed: Double) -> Int {
        let cfg = clamped()
        let t = max(0, min(Double(cfg.durationSeconds), elapsed))
        let peak = cfg.virtualUsers
        let initial = cfg.initialVirtualUsers

        switch cfg.profile {
        case .fixed, .constantArrivalRate:
            return peak

        case .rampUp:
            let ramp = Double(max(1, cfg.rampDurationSeconds))
            if t >= ramp { return peak }
            let progress = t / ramp
            return max(1, Int((Double(initial) + Double(peak - initial) * progress).rounded()))

        case .spike:
            let start = Double(cfg.spikeStartSeconds)
            let end = start + Double(cfg.spikeDurationSeconds)
            if t >= start && t < end {
                return peak
            }
            return initial

        case .peak:
            let dur = Double(cfg.durationSeconds)
            let ramp = min(Double(cfg.rampDurationSeconds), dur / 2.2)
            let holdEnd = dur - ramp
            if t < ramp {
                let p = ramp > 0 ? t / ramp : 1
                return max(1, Int((Double(initial) + Double(peak - initial) * p).rounded()))
            } else if t <= holdEnd {
                return peak
            } else {
                let downDur = max(0.001, dur - holdEnd)
                let p = max(0, min(1, (t - holdEnd) / downDur))
                return max(1, Int((Double(peak) - Double(peak - initial) * p).rounded()))
            }
        }
    }

    /// Generates preview points across the configured duration for the configuration curve chart.
    public func previewCurvePoints() -> [APILoadProfilePoint] {
        let cfg = clamped()
        let steps = min(cfg.durationSeconds, 60)
        guard steps > 0 else { return [] }
        let strideSec = Double(cfg.durationSeconds) / Double(steps)
        var points: [APILoadProfilePoint] = []
        points.reserveCapacity(steps + 1)
        for i in 0...steps {
            let sec = Int((Double(i) * strideSec).rounded())
            let val: Double = cfg.profile == .constantArrivalRate
                ? cfg.targetRPS
                : Double(cfg.desiredVUs(atElapsedSeconds: Double(i) * strideSec))
            points.append(APILoadProfilePoint(second: sec, value: val))
        }
        return points
    }
}

// MARK: - CSV / JSON Iteration Data File Parser

public enum APILoadDataParser {
    public struct ParsedDataSet: Equatable, Sendable {
        public let columns: [String]
        public let rows: [[String: String]]
        public let format: String
    }

    public static func parseFile(atPath path: String) throws -> ParsedDataSet {
        let url = URL(fileURLWithPath: path)
        let raw = try String(contentsOf: url, encoding: .utf8)
        let ext = url.pathExtension.lowercased()
        if ext == "json" || raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[") {
            return try parseJSON(raw)
        }
        return parseCSV(raw)
    }

    public static func parseJSON(_ raw: String) throws -> ParsedDataSet {
        guard let data = raw.data(using: .utf8),
              let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "CeptraLoadData", code: 1, userInfo: [NSLocalizedDescriptionKey: "JSON data file must contain an array of objects."])
        }
        var columnOrder: [String] = []
        var seenCols: Set<String> = []
        var rows: [[String: String]] = []
        rows.reserveCapacity(arr.count)

        for obj in arr {
            var row: [String: String] = [:]
            for (k, v) in obj {
                if seenCols.insert(k).inserted {
                    columnOrder.append(k)
                }
                if v is NSNull {
                    row[k] = ""
                } else if let s = v as? String {
                    row[k] = s
                } else if let num = v as? NSNumber {
                    if CFGetTypeID(num) == CFBooleanGetTypeID() {
                        row[k] = num.boolValue ? "true" : "false"
                    } else {
                        row[k] = num.stringValue
                    }
                } else if JSONSerialization.isValidJSONObject(v),
                          let nested = try? JSONSerialization.data(withJSONObject: v),
                          let nestedStr = String(data: nested, encoding: .utf8) {
                    row[k] = nestedStr
                } else {
                    row[k] = String(describing: v)
                }
            }
            rows.append(row)
        }
        return ParsedDataSet(columns: columnOrder.sorted(), rows: rows, format: "JSON")
    }

    public static func parseCSV(_ raw: String) -> ParsedDataSet {
        let records = parseCSVRecords(raw)
        guard let headerRow = records.first else {
            return ParsedDataSet(columns: [], rows: [], format: "CSV")
        }
        let columns = headerRow.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var rows: [[String: String]] = []
        for record in records.dropFirst() {
            if record.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                continue
            }
            var dict: [String: String] = [:]
            for (i, col) in columns.enumerated() where !col.isEmpty {
                dict[col] = i < record.count ? record[i] : ""
            }
            rows.append(dict)
        }
        return ParsedDataSet(columns: columns.filter { !$0.isEmpty }, rows: rows, format: "CSV")
    }

    private static func parseCSVRecords(_ raw: String) -> [[String]] {
        var records: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(raw)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(c)
                }
            } else {
                if c == "\"" && currentField.isEmpty {
                    inQuotes = true
                } else if c == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if c == "\r" || c == "\n" {
                    if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                    currentRow.append(currentField)
                    currentField = ""
                    if !currentRow.isEmpty {
                        records.append(currentRow)
                        currentRow = []
                    }
                } else {
                    currentField.append(c)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            records.append(currentRow)
        }
        return records
    }
}

// MARK: - Fixed-Memory Precision Latency Histogram (HDR-style)

public struct APILoadHistogramBucket: Identifiable, Codable, Equatable, Sendable {
    public let lowerMs: Int
    public let upperMs: Int
    public let count: Int
    public var id: Int { lowerMs }

    public var label: String {
        if upperMs >= 120_000 {
            return ">=\(lowerMs >= 1000 ? "\(lowerMs / 1000)s" : "\(lowerMs)ms")"
        }
        return "\(formatShort(lowerMs))–\(formatShort(upperMs))"
    }

    private func formatShort(_ ms: Int) -> String {
        if ms >= 1000 {
            let s = Double(ms) / 1000.0
            return s.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(s))s" : String(format: "%.1fs", s)
        }
        return "\(ms)ms"
    }
}

/// Constant-memory (~6 KB) multi-resolution latency histogram supporting millions of samples
/// with 1ms precision under 200ms, 5ms under 1s, 25ms under 5s, 100ms under 30s, and 1s up to 120s.
public struct APILoadLatencyHistogram: Codable, Equatable, Sendable {
    // Tier boundaries (ms):
    // Tier 0: [0, 200)     step 1ms     -> 200 bins (indices 0..<200)
    // Tier 1: [200, 1000)  step 5ms     -> 160 bins (indices 200..<360)
    // Tier 2: [1000, 5000) step 25ms    -> 160 bins (indices 360..<520)
    // Tier 3: [5000, 30000) step 100ms  -> 250 bins (indices 520..<770)
    // Tier 4: [30000, 120000) step 1000ms -> 90 bins (indices 770..<860)
    // Overflow: >= 120000               -> 1 bin    (index 860)
    private static let totalBins = 861

    private var bins: [Int]
    public private(set) var count: Int
    public private(set) var sumMs: Int64
    public private(set) var minMs: Int
    public private(set) var maxMs: Int

    public init() {
        self.bins = Array(repeating: 0, count: Self.totalBins)
        self.count = 0
        self.sumMs = 0
        self.minMs = 0
        self.maxMs = 0
    }

    public mutating func record(_ rawMs: Int) {
        let ms = max(0, rawMs)
        let idx = Self.binIndex(for: ms)
        bins[idx] += 1
        if count == 0 {
            minMs = ms
            maxMs = ms
        } else {
            if ms < minMs { minMs = ms }
            if ms > maxMs { maxMs = ms }
        }
        count += 1
        sumMs += Int64(ms)
    }

    public mutating func merge(_ other: APILoadLatencyHistogram) {
        guard other.count > 0 else { return }
        if bins.count != other.bins.count {
            bins = Array(repeating: 0, count: Self.totalBins)
        }
        for i in 0..<Self.totalBins {
            bins[i] += other.bins[i]
        }
        if count == 0 {
            minMs = other.minMs
            maxMs = other.maxMs
        } else {
            minMs = min(minMs, other.minMs)
            maxMs = max(maxMs, other.maxMs)
        }
        count += other.count
        sumMs += other.sumMs
    }

    public var avgMs: Double {
        guard count > 0 else { return 0 }
        return Double(sumMs) / Double(count)
    }

    /// Computes percentile `p` in `0.0...1.0` (e.g. `0.95` for P95).
    public func percentile(_ p: Double) -> Double {
        guard count > 0 else { return 0 }
        let clampedP = max(0.0, min(1.0, p))
        if clampedP == 0 { return Double(minMs) }
        if clampedP >= 1.0 { return Double(maxMs) }

        let targetRank = max(1, Int(ceil(clampedP * Double(count))))
        var cumulative = 0
        for idx in 0..<bins.count {
            let c = bins[idx]
            if c == 0 { continue }
            cumulative += c
            if cumulative >= targetRank {
                let (low, high) = Self.binBounds(for: idx)
                let est: Double
                if idx == Self.totalBins - 1 {
                    est = Double(maxMs)
                } else {
                    let prevCum = cumulative - c
                    let frac = Double(targetRank - prevCum) / Double(c)
                    est = Double(low) + Double(high - low) * frac
                }
                return min(Double(maxMs), max(Double(minMs), est))
            }
        }
        return Double(maxMs)
    }

    /// Produces display-friendly latency distribution bars for charts.
    public func distributionBuckets() -> [APILoadHistogramBucket] {
        guard count > 0 else { return [] }
        let ranges: [(Int, Int)] = [
            (0, 25), (25, 50), (50, 100), (100, 200),
            (200, 350), (350, 500), (500, 750), (750, 1000),
            (1000, 2000), (2000, 5000), (5000, 10000), (10000, 120000)
        ]
        var totals = Array(repeating: 0, count: ranges.count)
        for idx in 0..<bins.count where bins[idx] > 0 {
            let (low, _) = Self.binBounds(for: idx)
            var placed = false
            for (rIdx, r) in ranges.enumerated() {
                if low >= r.0 && low < r.1 {
                    totals[rIdx] += bins[idx]
                    placed = true
                    break
                }
            }
            if !placed {
                totals[totals.count - 1] += bins[idx]
            }
        }
        // Trim leading and trailing empty buckets while keeping contiguous span
        guard let firstNonZero = totals.firstIndex(where: { $0 > 0 }),
              let lastNonZero = totals.lastIndex(where: { $0 > 0 }) else {
            return []
        }
        return (firstNonZero...lastNonZero).map { i in
            APILoadHistogramBucket(lowerMs: ranges[i].0, upperMs: ranges[i].1, count: totals[i])
        }
    }

    private static func binIndex(for ms: Int) -> Int {
        if ms < 200 { return ms }
        if ms < 1000 { return 200 + (ms - 200) / 5 }
        if ms < 5000 { return 360 + (ms - 1000) / 25 }
        if ms < 30000 { return 520 + (ms - 5000) / 100 }
        if ms < 120000 { return 770 + (ms - 30000) / 1000 }
        return 860
    }

    private static func binBounds(for idx: Int) -> (Int, Int) {
        if idx < 200 { return (idx, idx + 1) }
        if idx < 360 {
            let low = 200 + (idx - 200) * 5
            return (low, low + 5)
        }
        if idx < 520 {
            let low = 1000 + (idx - 360) * 25
            return (low, low + 25)
        }
        if idx < 770 {
            let low = 5000 + (idx - 520) * 100
            return (low, low + 100)
        }
        if idx < 860 {
            let low = 30000 + (idx - 770) * 1000
            return (low, low + 1000)
        }
        return (120000, 120000)
    }
}

// MARK: - Time-Series, Endpoint Breakdown & Failure Samples

public struct APILoadTimeBucket: Identifiable, Codable, Equatable, Sendable {
    public let secondOffset: Int
    public let activeVUs: Int
    public let requestsCompleted: Int
    public let errorCount: Int
    public let bytesReceived: Int64
    public let avgLatencyMs: Double
    public let p50LatencyMs: Double
    public let p90LatencyMs: Double
    public let p95LatencyMs: Double
    public let p99LatencyMs: Double

    public var id: Int { secondOffset }

    public var rps: Double { Double(requestsCompleted) }
    public var errorRatePercent: Double {
        guard requestsCompleted > 0 else { return 0 }
        return (Double(errorCount) / Double(requestsCompleted)) * 100.0
    }

    public init(
        secondOffset: Int,
        activeVUs: Int,
        requestsCompleted: Int,
        errorCount: Int,
        bytesReceived: Int64,
        avgLatencyMs: Double,
        p50LatencyMs: Double,
        p90LatencyMs: Double,
        p95LatencyMs: Double,
        p99LatencyMs: Double
    ) {
        self.secondOffset = secondOffset
        self.activeVUs = activeVUs
        self.requestsCompleted = requestsCompleted
        self.errorCount = errorCount
        self.bytesReceived = bytesReceived
        self.avgLatencyMs = avgLatencyMs
        self.p50LatencyMs = p50LatencyMs
        self.p90LatencyMs = p90LatencyMs
        self.p95LatencyMs = p95LatencyMs
        self.p99LatencyMs = p99LatencyMs
    }
}

public struct APILoadEndpointMetrics: Identifiable, Codable, Equatable, Sendable {
    public let requestID: UUID
    public let requestName: String
    public let folderPath: String
    public let method: APIHTTPMethod
    public let totalRequests: Int
    public let successCount: Int
    public let errorCount: Int
    public let skippedCount: Int
    public let assertionPassedCount: Int
    public let assertionFailedCount: Int
    public let bytesReceived: Int64
    public let rps: Double
    public let minMs: Int
    public let avgMs: Double
    public let p50Ms: Double
    public let p90Ms: Double
    public let p95Ms: Double
    public let p99Ms: Double
    public let maxMs: Int
    public let avgTtfbMs: Double
    public let statusCodeCounts: [Int: Int]

    public var id: UUID { requestID }

    public var errorRatePercent: Double {
        let nonSkipped = max(0, totalRequests - skippedCount)
        guard nonSkipped > 0 else { return 0 }
        return (Double(errorCount) / Double(nonSkipped)) * 100.0
    }

    public init(
        requestID: UUID,
        requestName: String,
        folderPath: String,
        method: APIHTTPMethod,
        totalRequests: Int,
        successCount: Int,
        errorCount: Int,
        skippedCount: Int = 0,
        assertionPassedCount: Int = 0,
        assertionFailedCount: Int = 0,
        bytesReceived: Int64 = 0,
        rps: Double = 0,
        minMs: Int = 0,
        avgMs: Double = 0,
        p50Ms: Double = 0,
        p90Ms: Double = 0,
        p95Ms: Double = 0,
        p99Ms: Double = 0,
        maxMs: Int = 0,
        avgTtfbMs: Double = 0,
        statusCodeCounts: [Int: Int] = [:]
    ) {
        self.requestID = requestID
        self.requestName = requestName
        self.folderPath = folderPath
        self.method = method
        self.totalRequests = totalRequests
        self.successCount = successCount
        self.errorCount = errorCount
        self.skippedCount = skippedCount
        self.assertionPassedCount = assertionPassedCount
        self.assertionFailedCount = assertionFailedCount
        self.bytesReceived = bytesReceived
        self.rps = rps
        self.minMs = minMs
        self.avgMs = avgMs
        self.p50Ms = p50Ms
        self.p90Ms = p90Ms
        self.p95Ms = p95Ms
        self.p99Ms = p99Ms
        self.maxMs = maxMs
        self.avgTtfbMs = avgTtfbMs
        self.statusCodeCounts = statusCodeCounts
    }
}

public struct APILoadFailureSample: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let requestID: UUID
    public let requestName: String
    public let method: APIHTTPMethod
    public let resolvedURL: String
    public let statusCode: Int?
    public let durationMs: Int
    public let errorMessage: String
    public let responseSnippet: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        requestID: UUID,
        requestName: String,
        method: APIHTTPMethod,
        resolvedURL: String,
        statusCode: Int? = nil,
        durationMs: Int,
        errorMessage: String,
        responseSnippet: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.requestID = requestID
        self.requestName = requestName
        self.method = method
        self.resolvedURL = resolvedURL
        self.statusCode = statusCode
        self.durationMs = durationMs
        self.errorMessage = errorMessage
        self.responseSnippet = responseSnippet
    }
}

// MARK: - Live Snapshot & Persisted Load Test Summary

public struct APILoadTestSnapshot: Equatable, Sendable {
    public let runID: UUID
    public let targetName: String
    public let config: APILoadTestConfig
    public let startedAt: Date
    public let elapsedSeconds: Double
    public let activeVUs: Int
    public let totalRequests: Int
    public let successCount: Int
    public let errorCount: Int
    public let skippedCount: Int
    public let totalBytesReceived: Int64
    public let currentRPS: Double
    public let averageRPS: Double
    public let minMs: Int
    public let avgMs: Double
    public let p50Ms: Double
    public let p90Ms: Double
    public let p95Ms: Double
    public let p99Ms: Double
    public let maxMs: Int
    public let statusCodeCounts: [Int: Int]
    public let timeBuckets: [APILoadTimeBucket]
    public let distributionBuckets: [APILoadHistogramBucket]
    public let endpointMetrics: [APILoadEndpointMetrics]
    public let failureSamples: [APILoadFailureSample]
    public let thresholdEvaluations: [APILoadThresholdEvaluation]
    public let fdLimitWarning: String?
    public let isFinishing: Bool

    public var progress: Double {
        let dur = Double(max(1, config.durationSeconds))
        return max(0, min(1, elapsedSeconds / dur))
    }

    public var errorRatePercent: Double {
        let nonSkipped = max(0, totalRequests - skippedCount)
        guard nonSkipped > 0 else { return 0 }
        return (Double(errorCount) / Double(nonSkipped)) * 100.0
    }

    public var allThresholdsPassed: Bool {
        thresholdEvaluations.allSatisfy(\.passed)
    }
}

public struct APILoadTestSummary: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let collectionID: UUID
    public let folderID: UUID?
    public let requestID: UUID?
    public let targetName: String
    public let environmentName: String?
    public let config: APILoadTestConfig
    public let startedAt: Date
    public let finishedAt: Date
    public let wasAborted: Bool
    public let peakActiveVUs: Int
    public let totalRequests: Int
    public let successCount: Int
    public let errorCount: Int
    public let skippedCount: Int
    public let totalBytesReceived: Int64
    public let averageRPS: Double
    public let peakRPS: Double
    public let minMs: Int
    public let avgMs: Double
    public let p50Ms: Double
    public let p90Ms: Double
    public let p95Ms: Double
    public let p99Ms: Double
    public let maxMs: Int
    public let statusCodeCounts: [Int: Int]
    public let timeBuckets: [APILoadTimeBucket]
    public let distributionBuckets: [APILoadHistogramBucket]
    public let endpointMetrics: [APILoadEndpointMetrics]
    public let failureSamples: [APILoadFailureSample]
    public let thresholdEvaluations: [APILoadThresholdEvaluation]
    public let fdLimitWarning: String?

    public var durationSeconds: Double {
        max(0.001, finishedAt.timeIntervalSince(startedAt))
    }

    public var errorRatePercent: Double {
        let nonSkipped = max(0, totalRequests - skippedCount)
        guard nonSkipped > 0 else { return 0 }
        return (Double(errorCount) / Double(nonSkipped)) * 100.0
    }

    public var successRatePercent: Double {
        max(0, 100.0 - errorRatePercent)
    }

    public var allThresholdsPassed: Bool {
        if thresholdEvaluations.isEmpty {
            return errorCount == 0 && totalRequests > 0
        }
        return thresholdEvaluations.allSatisfy(\.passed)
    }

    public var bytesPerSecond: Double {
        Double(totalBytesReceived) / durationSeconds
    }

    public var target: APILoadTestTarget {
        if let rid = requestID {
            return .request(collectionID: collectionID, requestID: rid)
        }
        if let fid = folderID {
            return .folder(collectionID: collectionID, folderID: fid)
        }
        return .collection(collectionID: collectionID)
    }

    public init(
        id: UUID = UUID(),
        collectionID: UUID,
        folderID: UUID? = nil,
        requestID: UUID? = nil,
        targetName: String,
        environmentName: String? = nil,
        config: APILoadTestConfig,
        startedAt: Date,
        finishedAt: Date,
        wasAborted: Bool = false,
        peakActiveVUs: Int,
        totalRequests: Int,
        successCount: Int,
        errorCount: Int,
        skippedCount: Int = 0,
        totalBytesReceived: Int64 = 0,
        averageRPS: Double,
        peakRPS: Double,
        minMs: Int,
        avgMs: Double,
        p50Ms: Double,
        p90Ms: Double,
        p95Ms: Double,
        p99Ms: Double,
        maxMs: Int,
        statusCodeCounts: [Int: Int] = [:],
        timeBuckets: [APILoadTimeBucket] = [],
        distributionBuckets: [APILoadHistogramBucket] = [],
        endpointMetrics: [APILoadEndpointMetrics] = [],
        failureSamples: [APILoadFailureSample] = [],
        thresholdEvaluations: [APILoadThresholdEvaluation] = [],
        fdLimitWarning: String? = nil
    ) {
        self.id = id
        self.collectionID = collectionID
        self.folderID = folderID
        self.requestID = requestID
        self.targetName = targetName
        self.environmentName = environmentName
        self.config = config
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.wasAborted = wasAborted
        self.peakActiveVUs = peakActiveVUs
        self.totalRequests = totalRequests
        self.successCount = successCount
        self.errorCount = errorCount
        self.skippedCount = skippedCount
        self.totalBytesReceived = totalBytesReceived
        self.averageRPS = averageRPS
        self.peakRPS = peakRPS
        self.minMs = minMs
        self.avgMs = avgMs
        self.p50Ms = p50Ms
        self.p90Ms = p90Ms
        self.p95Ms = p95Ms
        self.p99Ms = p99Ms
        self.maxMs = maxMs
        self.statusCodeCounts = statusCodeCounts
        self.timeBuckets = timeBuckets
        self.distributionBuckets = distributionBuckets
        self.endpointMetrics = endpointMetrics
        self.failureSamples = failureSamples
        self.thresholdEvaluations = thresholdEvaluations
        self.fdLimitWarning = fdLimitWarning
    }
}

// MARK: - Load Test Diff, Threshold Evaluation & Report Export

public struct APILoadTestDiff: Equatable, Sendable {
    public let baselineID: UUID
    public let baselineStartedAt: Date
    public let rpsDelta: Double
    public let rpsDeltaPercent: Double
    public let p95DeltaMs: Double
    public let p95DeltaPercent: Double
    public let p99DeltaMs: Double
    public let avgDeltaMs: Double
    public let errorRateDeltaPercent: Double

    public var isLatencyRegression: Bool { p95DeltaPercent > 10.0 && p95DeltaMs > 15.0 }
    public var isLatencyImprovement: Bool { p95DeltaPercent < -10.0 && p95DeltaMs < -15.0 }
    public var isErrorRegression: Bool { errorRateDeltaPercent > 0.5 }
}

public enum APILoadTestAnalytics {
    public static func evaluateThresholds(
        _ thresholds: [APILoadThreshold],
        avgMs: Double,
        p95Ms: Double,
        p99Ms: Double,
        errorRatePercent: Double,
        averageRPS: Double
    ) -> [APILoadThresholdEvaluation] {
        thresholds.filter(\.isEnabled).map { rule in
            let actual: Double
            switch rule.metric {
            case .p95Ms: actual = p95Ms
            case .p99Ms: actual = p99Ms
            case .avgMs: actual = avgMs
            case .errorRatePercent: actual = errorRatePercent
            case .minRPS: actual = averageRPS
            }
            return APILoadThresholdEvaluation(
                threshold: rule,
                actualValue: actual,
                passed: rule.op.evaluate(actual: actual, target: rule.targetValue)
            )
        }
    }

    public static func diff(current: APILoadTestSummary, baseline: APILoadTestSummary) -> APILoadTestDiff {
        let rpsDelta = current.averageRPS - baseline.averageRPS
        let rpsPct = baseline.averageRPS > 0 ? (rpsDelta / baseline.averageRPS) * 100.0 : 0
        let p95Delta = current.p95Ms - baseline.p95Ms
        let p95Pct = baseline.p95Ms > 0 ? (p95Delta / baseline.p95Ms) * 100.0 : 0
        let p99Delta = current.p99Ms - baseline.p99Ms
        let avgDelta = current.avgMs - baseline.avgMs
        let errDelta = current.errorRatePercent - baseline.errorRatePercent
        return APILoadTestDiff(
            baselineID: baseline.id,
            baselineStartedAt: baseline.startedAt,
            rpsDelta: rpsDelta,
            rpsDeltaPercent: rpsPct,
            p95DeltaMs: p95Delta,
            p95DeltaPercent: p95Pct,
            p99DeltaMs: p99Delta,
            avgDeltaMs: avgDelta,
            errorRateDeltaPercent: errDelta
        )
    }

    public static func exportCSV(summary: APILoadTestSummary) -> String {
        var lines: [String] = []
        lines.append("# Ceptra API Load Test Report")
        lines.append("# Target,\(csvEscape(summary.targetName))")
        lines.append("# Profile,\(summary.config.profile.displayName)")
        lines.append("# Duration (s),\(String(format: "%.2f", summary.durationSeconds))")
        lines.append("# Total Requests,\(summary.totalRequests)")
        lines.append("# Avg RPS,\(String(format: "%.2f", summary.averageRPS))")
        lines.append("# Error Rate (%),\(String(format: "%.2f", summary.errorRatePercent))")
        lines.append("# Avg / P50 / P90 / P95 / P99 / Max (ms),\(String(format: "%.1f", summary.avgMs)) / \(String(format: "%.1f", summary.p50Ms)) / \(String(format: "%.1f", summary.p90Ms)) / \(String(format: "%.1f", summary.p95Ms)) / \(String(format: "%.1f", summary.p99Ms)) / \(summary.maxMs)")
        lines.append("")
        lines.append("Section,Method,Endpoint,Requests,Success,Errors,ErrorRatePct,RPS,MinMs,AvgMs,P50Ms,P90Ms,P95Ms,P99Ms,MaxMs,AvgTTFBMs,Bytes")
        for ep in summary.endpointMetrics {
            let row = [
                "Endpoint",
                ep.method.rawValue,
                csvEscape(ep.folderPath.isEmpty ? ep.requestName : "\(ep.folderPath) / \(ep.requestName)"),
                "\(ep.totalRequests)",
                "\(ep.successCount)",
                "\(ep.errorCount)",
                String(format: "%.2f", ep.errorRatePercent),
                String(format: "%.2f", ep.rps),
                "\(ep.minMs)",
                String(format: "%.1f", ep.avgMs),
                String(format: "%.1f", ep.p50Ms),
                String(format: "%.1f", ep.p90Ms),
                String(format: "%.1f", ep.p95Ms),
                String(format: "%.1f", ep.p99Ms),
                "\(ep.maxMs)",
                String(format: "%.1f", ep.avgTtfbMs),
                "\(ep.bytesReceived)"
            ]
            lines.append(row.joined(separator: ","))
        }
        lines.append("")
        lines.append("Second,ActiveVUs,RPS,Errors,ErrorRatePct,AvgMs,P50Ms,P90Ms,P95Ms,P99Ms,Bytes")
        for b in summary.timeBuckets {
            let row = [
                "\(b.secondOffset)",
                "\(b.activeVUs)",
                String(format: "%.1f", b.rps),
                "\(b.errorCount)",
                String(format: "%.2f", b.errorRatePercent),
                String(format: "%.1f", b.avgLatencyMs),
                String(format: "%.1f", b.p50LatencyMs),
                String(format: "%.1f", b.p90LatencyMs),
                String(format: "%.1f", b.p95LatencyMs),
                String(format: "%.1f", b.p99LatencyMs),
                "\(b.bytesReceived)"
            ]
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    public static func exportHTML(summary: APILoadTestSummary, baselineDiff: APILoadTestDiff? = nil) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .medium
        let statusBadge = summary.allThresholdsPassed
            ? "<span class=\"badge pass\">SLA PASSED</span>"
            : "<span class=\"badge fail\">SLA FAILED</span>"

        let thresholdRows = summary.thresholdEvaluations.map { ev in
            let cls = ev.passed ? "pass" : "fail"
            return "<tr><td>\(htmlEscape(ev.threshold.displayExpression))</td><td class=\"mono\">\(htmlEscape(ev.formattedActual))</td><td><span class=\"badge \(cls)\">\(ev.passed ? "PASS" : "FAIL")</span></td></tr>"
        }.joined(separator: "\n")

        let endpointRows = summary.endpointMetrics.map { ep in
            let name = ep.folderPath.isEmpty ? ep.requestName : "\(ep.folderPath) / \(ep.requestName)"
            return """
            <tr>
              <td><span class="method">\(htmlEscape(ep.method.rawValue))</span> \(htmlEscape(name))</td>
              <td class="mono">\(ep.totalRequests)</td>
              <td class="mono">\(String(format: "%.1f", ep.rps))</td>
              <td class="mono \(ep.errorCount > 0 ? "err" : "")">\(String(format: "%.2f%%", ep.errorRatePercent))</td>
              <td class="mono">\(String(format: "%.0f", ep.avgMs)) ms</td>
              <td class="mono">\(String(format: "%.0f", ep.p50Ms)) ms</td>
              <td class="mono">\(String(format: "%.0f", ep.p95Ms)) ms</td>
              <td class="mono">\(String(format: "%.0f", ep.p99Ms)) ms</td>
              <td class="mono">\(ep.maxMs) ms</td>
            </tr>
            """
        }.joined(separator: "\n")

        let diffBanner: String
        if let d = baselineDiff {
            diffBanner = """
            <div class="card diff">
              <strong>Baseline Comparison</strong> vs. \(htmlEscape(df.string(from: d.baselineStartedAt))):
              RPS \(String(format: "%+.1f%%", d.rpsDeltaPercent)) ·
              P95 \(String(format: "%+.0f ms (%+.1f%%)", d.p95DeltaMs, d.p95DeltaPercent)) ·
              Error Rate \(String(format: "%+.2f%%", d.errorRateDeltaPercent))
            </div>
            """
        } else {
            diffBanner = ""
        }

        return """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <title>Ceptra Load Test Report — \(htmlEscape(summary.targetName))</title>
          <style>
            :root { color-scheme: dark; }
            body { font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; background: #0d1016; color: #e8ecf4; margin: 0; padding: 28px; }
            .wrap { max-width: 1120px; margin: 0 auto; }
            h1 { margin: 0 0 6px; font-size: 22px; display: flex; align-items: center; gap: 10px; }
            .meta { color: #94a3b8; font-size: 13px; margin-bottom: 20px; }
            .grid { display: grid; grid-template-columns: repeat(5, 1fr); gap: 12px; margin-bottom: 18px; }
            .card { background: #151923; border: 1px solid #262e3f; border-radius: 10px; padding: 14px 16px; }
            .kpi-label { font-size: 11px; text-transform: uppercase; letter-spacing: .06em; color: #8c9ab5; }
            .kpi-val { font-size: 22px; font-weight: 700; margin-top: 6px; font-variant-numeric: tabular-nums; }
            .kpi-sub { font-size: 11.5px; color: #8c9ab5; margin-top: 4px; }
            .badge { display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 700; }
            .pass { background: rgba(34,197,94,.16); color: #4ade80; border: 1px solid rgba(34,197,94,.35); }
            .fail { background: rgba(239,68,68,.16); color: #f87171; border: 1px solid rgba(239,68,68,.35); }
            .diff { margin-bottom: 18px; font-size: 13px; color: #cbd5e1; }
            table { width: 100%; border-collapse: collapse; margin-top: 8px; font-size: 13px; }
            th, td { text-align: left; padding: 9px 10px; border-bottom: 1px solid #232a3a; }
            th { font-size: 11px; text-transform: uppercase; letter-spacing: .05em; color: #8c9ab5; }
            .mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; }
            .method { font-weight: 700; font-size: 11px; padding: 2px 6px; border-radius: 4px; background: #1e293b; color: #38bdf8; margin-right: 6px; }
            .err { color: #f87171; }
            h2 { font-size: 15px; margin: 22px 0 8px; }
          </style>
        </head>
        <body>
          <div class="wrap">
            <h1>\(htmlEscape(summary.targetName)) \(statusBadge)</h1>
            <div class="meta">
              Profile: <strong>\(htmlEscape(summary.config.profile.displayName))</strong> ·
              Peak VUs: <strong>\(summary.peakActiveVUs)</strong> ·
              Duration: <strong>\(String(format: "%.1fs", summary.durationSeconds))</strong> ·
              Environment: <strong>\(htmlEscape(summary.environmentName ?? "None"))</strong> ·
              Executed: \(htmlEscape(df.string(from: summary.startedAt)))
            </div>
            \(diffBanner)
            <div class="grid">
              <div class="card"><div class="kpi-label">Throughput</div><div class="kpi-val">\(String(format: "%.1f", summary.averageRPS)) <span style="font-size:12px">req/s</span></div><div class="kpi-sub">Peak \(String(format: "%.1f", summary.peakRPS)) req/s</div></div>
              <div class="card"><div class="kpi-label">P95 Latency</div><div class="kpi-val">\(String(format: "%.0f", summary.p95Ms)) ms</div><div class="kpi-sub">P99 \(String(format: "%.0f", summary.p99Ms)) ms · Avg \(String(format: "%.0f", summary.avgMs)) ms</div></div>
              <div class="card"><div class="kpi-label">Error Rate</div><div class="kpi-val \(summary.errorCount > 0 ? "err" : "")">\(String(format: "%.2f%%", summary.errorRatePercent))</div><div class="kpi-sub">\(summary.errorCount) errors / \(summary.totalRequests) total</div></div>
              <div class="card"><div class="kpi-label">Requests</div><div class="kpi-val">\(summary.totalRequests)</div><div class="kpi-sub">\(summary.successCount) passed · \(summary.skippedCount) skipped</div></div>
              <div class="card"><div class="kpi-label">Transfer</div><div class="kpi-val">\(ByteCountFormatter.string(fromByteCount: summary.totalBytesReceived, countStyle: .binary))</div><div class="kpi-sub">\(ByteCountFormatter.string(fromByteCount: Int64(summary.bytesPerSecond), countStyle: .binary))/s</div></div>
            </div>
            \(summary.thresholdEvaluations.isEmpty ? "" : "<h2>SLA Thresholds</h2><div class=\"card\"><table><thead><tr><th>Rule</th><th>Actual</th><th>Result</th></tr></thead><tbody>\(thresholdRows)</tbody></table></div>")
            <h2>Endpoint Breakdown</h2>
            <div class="card">
              <table>
                <thead><tr><th>Endpoint</th><th>Reqs</th><th>RPS</th><th>Errors</th><th>Avg</th><th>P50</th><th>P95</th><th>P99</th><th>Max</th></tr></thead>
                <tbody>\(endpointRows)</tbody>
              </table>
            </div>
          </div>
        </body>
        </html>
        """
    }

    private static func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"" + raw.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return raw
    }

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
