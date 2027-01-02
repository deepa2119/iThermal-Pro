import SwiftUI
import UIKit
import Foundation

struct ProbeResult: Sendable {
    let sensors: [Sensor]
    let status: String
    let registryStatus: String
    let discovery: String
    let inventory: [String]
}

enum HardwareProbe {
    private static let queue = DispatchQueue(label: "local.ithermal.sensor", qos: .utility)
    static func diagnostics() async -> [String] {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: ITAdvancedDiagnostics()) }
        }
    }
    static func read(expanded: Bool) async -> ProbeResult {
        await withCheckedContinuation { continuation in
            queue.async {
                let base = ITReadSensors(false)
                let extra = expanded ? ITReadSensors(true) : nil
                func decode(_ data: [String: Any]) -> [Sensor] {
                    let rows = data["rows"] as? [[String: Any]] ?? []
                    return rows.compactMap { row in
                        guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
                        let source = row["source"] as? String ?? "HID temperature event"
                        return SensorRules.hid(id: source + ":" + id, name: name, key: row["key"] as? String ?? "",
                                               raw: (row["raw"] as? NSNumber)?.doubleValue, source: source)
                    }
                }
                var sensors = decode(base)
                if let extra {
                    // Always retain the proven narrow scan. Avoid double-counting services
                    // found again by the broad scan, even if usage metadata was hidden.
                    let baseKeys = Set(sensors.map { [$0.key, $0.name] })
                    let additions = decode(extra).filter { !baseKeys.contains([$0.key, $0.name]) }
                    sensors.append(contentsOf: additions)
                }
                sensors.append(SensorRules.registry(raw: (base["registry"] as? NSNumber)?.doubleValue))
                continuation.resume(returning: ProbeResult(sensors: sensors,
                    status: base["status"] as? String ?? "Unknown",
                    registryStatus: base["registryStatus"] as? String ?? "Unknown",
                    discovery: extra?["discovery"] as? String ?? (expanded ? "Unavailable" : "Expanded scan off"),
                    inventory: extra?["inventory"] as? [String] ?? []))
            }
        }
    }
}

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var latest: Sample?
    @Published private(set) var history: [Sample] = []
    @Published private(set) var frames: [Frame] = []
    @Published private(set) var sensors: [Sensor] = []
    @Published private(set) var channels: [Channel] = []
    @Published private(set) var hidStatus = "Waiting for first scan"
    @Published private(set) var registryStatus = "Waiting for first scan"
    @Published private(set) var discovery = "Expanded scan off"
    @Published private(set) var inventory: [String] = []
    @Published private(set) var batteryLevel: Int?
    @Published private(set) var charging = "Unknown"
    @Published private(set) var loadRunning = false
    @Published private(set) var loadStatus = "Idle"
    @Published private(set) var loadStart: TimeInterval?
    @Published private(set) var offRun: BenchmarkRun?
    @Published private(set) var onRun: BenchmarkRun?
    @Published var interval = 1
    @Published var paused = false
    @Published var marker = "Unmarked"
    @Published var keepAwake = false
    @Published var expanded = false
    @Published private(set) var diagnosticRunning = false
    @Published private(set) var diagnosticRows: [String] = []
    @Published private(set) var diagnosticStamp = ""
    @Published private(set) var responses: [SensorResponse] = []
    @Published private(set) var responseLabel = ""
    @Published var workload = "CPU"
    @Published var workers = 1
    @Published var duration = 15
    @Published var selectedChannel = ""
    private var watchdog: LoadWatchdog?
    private var scanActive = false
    private var latestUptime: TimeInterval?
    private var loadID = "Idle"

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    func run() async {
        UIDevice.current.isBatteryMonitoringEnabled = true
        scanActive = true
        while !Task.isCancelled {
            let result = await HardwareProbe.read(expanded: expanded && !loadRunning)
            guard !Task.isCancelled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            latestUptime = now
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
            let state = Self.thermal()
            sensors = result.sensors
            channels = Channel.groups(sensors)
            hidStatus = result.status
            registryStatus = result.registryStatus
            discovery = result.discovery
            inventory = result.inventory
            let sample = Sample(time: Date(), cpu: SensorRules.cpu(sensors), battery: SensorRules.battery(sensors),
                                thermalState: state, marker: marker)
            latest = sample
            history.append(sample)
            frames.append(Frame(time: sample.time, monotonic: now, channels: channels,
                                thermal: state, marker: marker, load: loadID))
            if history.count > 3600 { history.removeFirst(history.count - 3600) }
            if frames.count > 3600 { frames.removeFirst(frames.count - 3600) }
            watchdog?.update(sample: now, reason: currentGuard())
            do { try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000) }
            catch { return }
        }
    }

    func deactivate() {
        scanActive = false
        stopLoad("Monitoring paused or app left foreground")
    }

    func currentGuard() -> String? {
        let age = latestUptime.map { ProcessInfo.processInfo.systemUptime - $0 } ?? .infinity
        return LoadGuard.reason(thermal: Self.thermal(), batteryLevel: batteryLevel, charging: charging,
                                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, age: age, sensors: sensors)
    }

    func runDiagnostics() async {
        guard !diagnosticRunning, !loadRunning, UIApplication.shared.applicationState == .active else { return }
        diagnosticRunning = true
        diagnosticRows = []
        diagnosticStamp = ISO8601DateFormatter().string(from: Date())
        diagnosticRows = await HardwareProbe.diagnostics()
        diagnosticRunning = false
    }

    func diagnosticCSV() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let prefix = [diagnosticStamp, version, UIDevice.current.systemVersion].map(CSV.field)
        return (["timestamp_utc,app_version,ios_version,result"] + diagnosticRows.map {
            (prefix + [CSV.field($0)]).joined(separator: ",")
        }).joined(separator: "\n") + "\n"
    }

    func responseCSV() -> String {
        (["workload,channel_id,label,classification,baseline_celsius_candidate,endpoint_celsius_candidate,delta_celsius"] +
         responses.map { r in
             [responseLabel, r.id, r.label, r.kind.rawValue, String(r.baseline), String(r.endpoint), String(r.delta)]
                .map(CSV.field).joined(separator: ",")
         }).joined(separator: "\n") + "\n"
    }

    func startLoad() {
        guard !loadRunning, !diagnosticRunning, scanActive, UIApplication.shared.applicationState == .active, !paused, !expanded, interval == 1,
              (1...4).contains(workers), [15, 30].contains(duration) else {
            loadStatus = "Requires active standard monitoring at 1 second"; return
        }
        if let reason = currentGuard() { loadStatus = reason; return }
        guard let baselineFrame = frames.last else { loadStatus = "Waiting for sensor sample"; return }
        let target = channels.first { $0.id == selectedChannel && $0.graphable && $0.value != nil }
        let fixedMarker = marker, fixedWorkers = workers, fixedDuration = duration, fixedWorkload = workload
        guard fixedWorkload == "CPU" || (fixedWorkload == "GPU" && fixedMarker == "Unmarked") else {
            loadStatus = "GPU response trial requires Unmarked cooler; CPU-only matched cooler benchmark"; return
        }
        responses = []; responseLabel = ""
        if fixedMarker != "Unmarked", target == nil { loadStatus = "Select a valid keyed sensor for the benchmark"; return }
        // Clear this phase as soon as a replacement run starts; aborted runs must not leave stale success.
        if fixedMarker == "Cooler OFF" { offRun = nil }
        if fixedMarker == "Cooler ON" { onRun = nil }
        let start = ProcessInfo.processInfo.systemUptime
        let guardState = LoadWatchdog(lastSample: baselineFrame.monotonic)
        watchdog = guardState
        loadRunning = true; loadStart = start
        loadID = UUID().uuidString
        let runID = loadID
        loadStatus = "Running bounded \(fixedWorkload) workload"
        Task { [weak self] in
            let job = Task.detached(priority: .utility) {
                if fixedWorkload == "GPU" {
                    return await GPUWorkload.run(seconds: fixedDuration, start: start, watchdog: guardState)
                }
                return await CPUWorkload.run(workers: fixedWorkers, seconds: fixedDuration, start: start, watchdog: guardState)
            }
            let report = await job.value
            guard let self else { return }
            let end = ProcessInfo.processInfo.systemUptime
            let reason = report.reason ?? guardState.reason(now: end) ?? self.currentGuard()
            self.loadRunning = false; self.loadStart = nil; self.watchdog = nil; self.loadID = "Idle"
            if let reason { self.loadStatus = "Stopped: \(reason)"; return }
            let unit = fixedWorkload == "GPU" ? "GPU dispatches" : "CPU iterations"
            self.loadStatus = "Completed • \(report.operations) \(unit) • checksum \(String(report.checksum, radix: 16))"
            let endpoint = self.frames.last { $0.load == runID && $0.marker == fixedMarker }
            let elapsed = endpoint.map { $0.monotonic - start } ?? -1
            if let endpoint, abs(elapsed - Double(fixedDuration)) <= 3, report.operations > 0 {
                self.responses = SensorResponse.compare(baseline: baselineFrame, endpoint: endpoint)
                self.responseLabel = "\(fixedWorkload) • \(fixedDuration)s • \(fixedMarker)"
            }
            guard fixedMarker != "Unmarked", let target else { return }
            guard let run = BenchmarkRun(channel: target, marker: fixedMarker, workers: fixedWorkers, seconds: fixedDuration,
                baseline: baselineFrame.value(for: target.id), endpoint: endpoint?.value(for: target.id),
                elapsed: elapsed, operations: report.operations) else {
                self.loadStatus += " • benchmark invalid (missing or late sensor sample)"; return
            }
            if fixedMarker == "Cooler OFF" { self.offRun = run } else { self.onRun = run }
        }
    }

    func stopLoad(_ reason: String = "Stopped by user") { watchdog?.stop(reason) }
    func reset() {
        guard !loadRunning else { return }
        history.removeAll(); frames.removeAll(); offRun = nil; onRun = nil; responses = []; responseLabel = ""
    }

    func rawCSV() -> String {
        let stamp = latest.map { ISO8601DateFormatter().string(from: $0.time) } ?? ""
        let rows = sensors.map { s in
            let fields = [stamp, s.id, s.name, s.key, s.source, s.kind.rawValue, s.raw].map(CSV.field)
            return (fields + [s.celsius.map { String($0) } ?? ""]).joined(separator: ",")
        }
        return (["timestamp_utc,id,name,key,source,classification,raw,celsius_candidate"] + rows).joined(separator: "\n") + "\n"
    }
}
