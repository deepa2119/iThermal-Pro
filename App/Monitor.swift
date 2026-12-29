import SwiftUI
import UIKit
import Foundation

struct ProbeResult: Sendable {
    let sensors: [Sensor]
    let status: String
    let registryStatus: String
}

enum HardwareProbe {
    private static let queue = DispatchQueue(label: "local.ithermal.sensor", qos: .utility)
    static func read() async -> ProbeResult {
        await withCheckedContinuation { continuation in
            queue.async {
                let data = ITReadSensors()
                let rows = data["rows"] as? [[String: Any]] ?? []
                var sensors = rows.compactMap { row -> Sensor? in
                    guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
                    return SensorRules.hid(id: id, name: name, key: row["key"] as? String ?? "",
                                           raw: (row["raw"] as? NSNumber)?.doubleValue)
                }
                sensors.append(SensorRules.registry(raw: (data["registry"] as? NSNumber)?.doubleValue))
                continuation.resume(returning: ProbeResult(sensors: sensors, status: data["status"] as? String ?? "Unknown",
                                                            registryStatus: data["registryStatus"] as? String ?? "Unknown"))
            }
        }
    }
}

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var latest: Sample?
    @Published private(set) var history: [Sample] = []
    @Published private(set) var sensors: [Sensor] = []
    @Published private(set) var hidStatus = "Waiting for first scan"
    @Published private(set) var registryStatus = "Waiting for first scan"
    @Published private(set) var batteryLevel: Int?
    @Published private(set) var charging = "Unknown"
    @Published var interval = 1
    @Published var paused = false
    @Published var marker = "Unmarked"
    @Published var keepAwake = false

    func run() async {
        UIDevice.current.isBatteryMonitoringEnabled = true
        while !Task.isCancelled {
            let result = await HardwareProbe.read()
            guard !Task.isCancelled else { return }
            let device = UIDevice.current
            let level = device.batteryLevel
            batteryLevel = level >= 0 ? Int((level * 100).rounded()) : nil
            switch device.batteryState {
            case .unknown: charging = "Unknown"
            case .unplugged: charging = "Unplugged"
            case .charging: charging = "Charging"
            case .full: charging = "Full"
            @unknown default: charging = "Unknown"
            }
            let state: String
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: state = "Nominal"
            case .fair: state = "Fair"
            case .serious: state = "Serious"
            case .critical: state = "Critical"
            @unknown default: state = "Unknown"
            }
            sensors = result.sensors
            hidStatus = result.status
            registryStatus = result.registryStatus
            let sample = Sample(time: Date(), cpu: SensorRules.cpu(sensors), battery: SensorRules.battery(sensors),
                                thermalState: state, marker: marker)
            latest = sample
            history.append(sample)
            if history.count > 3600 { history.removeFirst(history.count - 3600) }
            do { try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000) }
            catch { return }
        }
    }

    func reset() { history.removeAll() }

    func rawCSV() -> String {
        let stamp = latest.map { ISO8601DateFormatter().string(from: $0.time) } ?? ""
        let rows = sensors.map { s in
            [stamp, s.id, s.name, s.key, s.source, s.kind.rawValue, s.raw, s.celsius.map { String($0) } ?? ""]
                .map(CSV.field).joined(separator: ",")
        }
        return (["timestamp_utc,id,name,key,source,classification,raw,celsius_candidate"] + rows).joined(separator: "\n") + "\n"
    }
}
