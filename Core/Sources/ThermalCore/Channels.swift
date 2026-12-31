import Foundation

/// The raw rows remain untouched. Only equivalent source/key/name groups are combined.
/// Missing or disagreeing duplicate values produce a gap, never a guessed value.
public struct Channel: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let key: String
    public let source: String
    public let kind: SensorKind
    public let count: Int
    public let value: Double?
    public var graphable: Bool { !key.isEmpty && kind != .calibration }
    public var label: String { key.isEmpty ? name : "\(name) [\(key)]" }

    public static func groups(_ sensors: [Sensor]) -> [Channel] {
        let buckets = Dictionary(grouping: sensors) { s in
            [s.source, s.kind.rawValue, s.key, s.name].map { "\($0.utf8.count):\($0)" }.joined()
        }
        return buckets.compactMap { entry -> Channel? in
            let (group, rows) = entry
            guard let first = rows.first else { return nil }
            let values = rows.compactMap { $0.celsius }
            let mean: Double?
            if !values.isEmpty, values.count == rows.count, let low = values.min(), let high = values.max(),
                high - low <= 2 {
                mean = values.reduce(0, +) / Double(values.count)
            } else { mean = nil }
            return Channel(id: group + ":\(rows.count)", name: first.name, key: first.key, source: first.source,
                           kind: first.kind, count: rows.count, value: mean)
        }.sorted { $0.id < $1.id }
    }

    public static func hottest(_ channels: [Channel], kind: SensorKind? = nil) -> Channel? {
        channels.filter { $0.kind != .calibration && $0.value != nil && (kind == nil || $0.kind == kind) }
            .max { a, b in
                let av = a.value ?? -.infinity, bv = b.value ?? -.infinity
                return av == bv ? a.id > b.id : av < bv
            }
    }
}

public struct Frame: Identifiable, Sendable {
    public let id = UUID()
    public let time: Date
    public let monotonic: TimeInterval
    public let channels: [Channel]
    public let thermal: String
    public let marker: String
    public let load: String
    public init(time: Date, monotonic: TimeInterval, channels: [Channel], thermal: String, marker: String, load: String) {
        self.time = time; self.monotonic = monotonic; self.channels = channels
        self.thermal = thermal; self.marker = marker; self.load = load
    }
    public func value(for id: String) -> Double? { channels.first { $0.id == id }?.value }
}

public enum LoadGuard {
    /// Conservative experiment cutoffs, not manufacturer safety specifications.
    public static func reason(thermal: String, batteryLevel: Int?, charging: String, lowPower: Bool,
                              age: TimeInterval, sensors: [Sensor]) -> String? {
        if thermal != "Nominal" { return "Thermal state is not nominal" }
        if lowPower { return "Low Power Mode is on" }
        guard let batteryLevel, batteryLevel >= 25 else { return "Battery level below 25% or unavailable" }
        if charging != "Unplugged" { return "Unplug charger for active workload testing" }
        if !age.isFinite || age < 0 || age > 3 { return "Sensor sample stale" }
        let battery = sensors.filter { $0.kind == .battery }.compactMap { $0.celsius }
        guard let highestBattery = battery.max() else { return "No valid battery temperature channel" }
        if highestBattery >= 40 { return "Battery candidate reached 40 °C cutoff" }
        let others = sensors.filter { $0.kind != .calibration && $0.kind != .battery }.compactMap { $0.celsius }
        if let highest = others.max(), highest >= 50 { return "Hardware candidate reached 50 °C cutoff" }
        return nil
    }
}

public struct BenchmarkRun: Sendable {
    public let channelID: String
    public let label: String
    public let marker: String
    public let workers: Int
    public let seconds: Int
    public let baseline: Double
    public let endpoint: Double
    public let operations: UInt64
    public var rise: Double { endpoint - baseline }

    public init?(channel: Channel, marker: String, workers: Int, seconds: Int,
                 baseline: Double?, endpoint: Double?, elapsed: TimeInterval, operations: UInt64) {
        guard channel.graphable, ["Cooler OFF", "Cooler ON"].contains(marker),
              (1...4).contains(workers), [15, 30].contains(seconds),
              let baseline, let endpoint, SensorRules.plausible(baseline) != nil,
              SensorRules.plausible(endpoint) != nil, elapsed.isFinite,
              abs(elapsed - Double(seconds)) <= 3, operations > 0 else { return nil }
        self.channelID = channel.id; self.label = channel.label; self.marker = marker
        self.workers = workers; self.seconds = seconds; self.baseline = baseline; self.endpoint = endpoint
        self.operations = operations
    }

    /// Positive means less warming in the ON run. Refuse incompatible or poorly matched pairs.
    public static func improvement(off: BenchmarkRun?, on: BenchmarkRun?) -> Double? {
        guard let off, let on, off.marker == "Cooler OFF", on.marker == "Cooler ON",
              off.channelID == on.channelID, off.workers == on.workers, off.seconds == on.seconds,
              abs(off.baseline - on.baseline) <= 1.5,
              abs(Double(off.operations) - Double(on.operations)) / Double(off.operations) <= 0.10 else { return nil }
        return off.rise - on.rise
    }
}

extension CSV {
    public static func frames(_ frames: [Frame]) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let header = "timestamp_utc,monotonic_seconds,channel_id,name,key,source,classification,duplicate_count,celsius_candidate,thermal_state,marker,load"
        var lines = [header]
        for frame in frames {
            for c in frame.channels {
                var fields = [field(iso.string(from: frame.time)), String(frame.monotonic),
                              field(c.id), field(c.name), field(c.key), field(c.source), field(c.kind.rawValue)]
                fields += [String(c.count), c.value.map { String($0) } ?? "", field(frame.thermal),
                           field(frame.marker), field(frame.load)]
                lines.append(fields.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Observed endpoint minus baseline for the same keyed group. Response is not
/// proof of physical location, causality, or a CPU/GPU temperature.
public struct SensorResponse: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let kind: SensorKind
    public let baseline: Double
    public let endpoint: Double
    public var delta: Double { endpoint - baseline }

    public static func compare(baseline: Frame, endpoint: Frame) -> [SensorResponse] {
        guard endpoint.monotonic > baseline.monotonic else { return [] }
        return baseline.channels.compactMap { c -> SensorResponse? in
            guard c.graphable, let start = c.value,
                  let end = endpoint.value(for: c.id),
                  SensorRules.plausible(start) != nil, SensorRules.plausible(end) != nil else { return nil }
            return SensorResponse(id: c.id, label: c.label, kind: c.kind, baseline: start, endpoint: end)
        }.sorted { abs($0.delta) == abs($1.delta) ? $0.id < $1.id : abs($0.delta) > abs($1.delta) }
    }
}
