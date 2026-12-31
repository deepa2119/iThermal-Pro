import Foundation

public enum SensorKind: String, Codable, Sendable {
    case cpu, gpu, battery, pmu, charger, storage, haptic, calibration, other
}

public struct Sensor: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let key: String
    public let source: String
    public let raw: String
    public let celsius: Double?
    public let kind: SensorKind

    public init(id: String, name: String, key: String, source: String, raw: String, celsius: Double?, kind: SensorKind) {
        self.id = id; self.name = name; self.key = key; self.source = source; self.raw = raw
        self.celsius = celsius; self.kind = kind
    }
}

public enum SensorRules {
    public static func plausible(_ x: Double?) -> Double? {
        guard let x, x.isFinite, x >= -40, x <= 150, x != 0 else { return nil }
        return x
    }

    public static func classify(_ name: String) -> SensorKind {
        let words = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if !words.isDisjoint(with: ["tcal", "calibration"]) { return .calibration }
        if words.contains("pmu") || words.contains("pmu2") { return .pmu }
        if words.contains("charger") || words.contains("charging") { return .charger }
        if words.contains("nand") || words.contains("storage") { return .storage }
        if name.lowercased().contains("haptic") { return .haptic }
        if words.contains("battery") || words.contains("gasgauge") ||
            (words.contains("gas") && words.contains("gauge")) { return .battery }
        if words.contains("skin") || words.contains("ambient") { return .other }
        if !words.isDisjoint(with: ["cpu", "pacc", "eacc"]) && !words.contains("gpu") { return .cpu }
        if words.contains("gpu") && words.isDisjoint(with: ["cpu", "pacc", "eacc"]) { return .gpu }
        return .other
    }

    public static func hid(id: String, name: String, key: String, raw: Double?, source: String = "HID temperature event") -> Sensor {
        Sensor(id: id, name: name, key: key, source: source, raw: raw.map { String($0) } ?? "no event",
               celsius: plausible(raw), kind: classify(name))
    }

    public static func registry(raw: Double?) -> Sensor {
        // Documented community convention, not an Apple guarantee.
        Sensor(id: "registry.battery", name: "AppleSmartBattery Temperature", key: "Temperature",
               source: "IORegistry / 100 (provisional)", raw: raw.map { String($0) } ?? "unavailable",
               celsius: raw.flatMap { (1000...10000).contains($0) ? plausible($0 / 100) : nil }, kind: .battery)
    }

    public static func cpu(_ sensors: [Sensor]) -> Sensor? {
        // Report an actual hottest CPU-labelled channel, not a SoC or PMU proxy.
        sensors.filter { $0.kind == .cpu && $0.celsius != nil }.sorted {
            if $0.celsius! == $1.celsius! { return $0.id < $1.id }
            return $0.celsius! > $1.celsius!
        }.first
    }

    public static func battery(_ sensors: [Sensor]) -> Sensor? {
        let valid = sensors.filter { $0.kind == .battery && $0.celsius != nil }
        if let registry = valid.first(where: { $0.id == "registry.battery" }) { return registry }
        // One actual channel, selected deterministically, rather than mixing sensors.
        return valid.sorted { ($0.name, $0.key, $0.id) < ($1.name, $1.key, $1.id) }.first
    }
}

public struct Sample: Identifiable, Sendable {
    public let id = UUID()
    public let time: Date
    public let cpu: Sensor?
    public let battery: Sensor?
    public let thermalState: String
    public let marker: String
    public init(time: Date, cpu: Sensor?, battery: Sensor?, thermalState: String, marker: String) {
        self.time = time; self.cpu = cpu; self.battery = battery; self.thermalState = thermalState; self.marker = marker
    }
}

public enum CSV {
    public static func field(_ s: String) -> String {
        // Protect spreadsheets from interpreting untrusted sensor names as formulas.
        let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func samples(_ samples: [Sample]) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let header = "timestamp_utc,cpu_candidate_c,cpu_id,cpu_name,cpu_key,battery_candidate_c,battery_id,battery_name,battery_key,battery_source,thermal_state,marker"
        let rows = samples.map { s -> String in
            let cpuFields = [s.cpu?.id ?? "", s.cpu?.name ?? "", s.cpu?.key ?? ""].map(field)
            let batteryFields = [s.battery?.id ?? "", s.battery?.name ?? "", s.battery?.key ?? "", s.battery?.source ?? ""].map(field)
            let cpuNumeric = s.cpu?.celsius.map { String($0) } ?? ""
            let batteryNumeric = s.battery?.celsius.map { String($0) } ?? ""
            var values = [field(formatter.string(from: s.time)), cpuNumeric]
            values.append(contentsOf: cpuFields)
            values.append(batteryNumeric)
            values.append(contentsOf: batteryFields)
            values.append(contentsOf: [field(s.thermalState), field(s.marker)])
            return values.joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }
}
