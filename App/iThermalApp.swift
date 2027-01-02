import SwiftUI
import UIKit
import Foundation
import Charts
import UniformTypeIdentifiers

struct CSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var content = ""
    init(content: String = "") { self.content = content }
    init(configuration: ReadConfiguration) throws {
        content = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(content.utf8))
    }
}

@main
struct IThermalApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

@MainActor
struct RootView: View {
    @StateObject private var monitor = Monitor()
    @Environment(\.scenePhase) private var scenePhase
    @State private var document = CSVDocument()
    @State private var exportName = "iThermal-session"
    @State private var exporting = false
    @State private var exportError: String?
    @State private var confirmingReset = false

    private var active: Bool { scenePhase == .active && !monitor.paused }
    private var loopID: String { "\(active)-\(monitor.interval)-\(monitor.expanded)" }

    var body: some View {
        TabView {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        statusBar
                        temperatureCard("CPU", sensor: monitor.latest?.cpu, color: .orange,
                                        description: "Hottest CPU-labelled channel • experimental", icon: "cpu")
                        temperatureCard("Battery", sensor: monitor.latest?.battery, color: .mint,
                                        description: "Selected battery channel • experimental", icon: "battery.75percent")
                        channelCard("GPU", kind: .gpu, color: .purple)
                        channelCard("Hottest hardware", kind: nil, color: .red)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach([SensorKind.pmu, .charger, .storage, .haptic], id: \.self) { kind in
                                metric(kind.rawValue.uppercased(), value: readout(Channel.hottest(monitor.channels, kind: kind)?.value), icon: "thermometer")
                            }
                        }
                        Text("PMU is power management, not CPU. Hardware cards show the hottest valid group; duplicate-group means are labelled in Sensors.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            metric("Thermal state", value: monitor.latest?.thermalState ?? "—", icon: "thermometer.medium")
                            metric("Battery level", value: monitor.batteryLevel.map { "\($0)%" } ?? "—", icon: "bolt")
                        }
                        Text(monitor.charging).font(.subheadline).foregroundStyle(.secondary)
                        Text("Temperature history").font(.headline)
                        chart
                        Text("Last \(min(monitor.history.count, 300)) samples. Points are measured candidates; gaps are not interpolated.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { if !monitor.paused { monitor.stopLoad("Monitoring paused") }; monitor.paused.toggle() } label: {
                            Label(monitor.paused ? "Resume monitoring" : "Pause monitoring",
                                  systemImage: monitor.paused ? "play.fill" : "pause.fill")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                    }.padding(20)
                }
                .navigationTitle("iThermal Pro")
            }.tabItem { Label("Live", systemImage: "waveform.path.ecg") }

            NavigationStack {
                List {
                    Section("Probe results") {
                        LabeledContent("HID", value: monitor.hidStatus)
                        LabeledContent("Battery registry", value: monitor.registryStatus)
                        Toggle("Expanded HID discovery", isOn: $monitor.expanded).disabled(monitor.loadRunning)
                        Text(monitor.discovery).font(.footnote).foregroundStyle(.secondary)
                        if monitor.expanded {
                            ForEach(Array(monitor.inventory.enumerated()), id: \.offset) { item in
                                Text(item.element).font(.caption.monospaced())
                            }
                        }
                        Text("Expanded scan lists visible HID services (inventory only unless typed temperature evidence exists). Standard readings are retained.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("Candidates are classified from service names. A valid-looking number does not prove physical sensor placement or scaling.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Export sensor inventory") { prepareExport(monitor.rawCSV(), name: "iThermal-sensors") }
                            .disabled(monitor.latest == nil || monitor.loadRunning)
                    }
                    Section("Advanced hardware diagnostics") {
                        Text("One-shot experimental AppleSMC connection and IOReport descriptor discovery; no sensor commands or samples. Private interfaces may fail or crash.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button(monitor.diagnosticRunning ? "Probing…" : "Run advanced diagnostics") {
                            Task { await monitor.runDiagnostics() }
                        }.disabled(monitor.diagnosticRunning || monitor.loadRunning || !active)
                        ForEach(Array(monitor.diagnosticRows.enumerated()), id: \.offset) { row in
                            Text(row.element).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        Button("Export diagnostic report") { prepareExport(monitor.diagnosticCSV(), name: "iThermal-diagnostics") }
                            .disabled(monitor.diagnosticRows.isEmpty || monitor.diagnosticRunning || monitor.loadRunning)
                    }
                    Section("Per-sensor graphs") {
                        ForEach(monitor.channels.filter { $0.graphable }) { channel in
                            NavigationLink {
                                ChannelDetail(channel: channel, monitor: monitor)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack { Text(channel.label); Spacer(); Text(readout(channel.value)).monospacedDigit() }
                                    Text("\(channel.kind.rawValue) • \(channel.count) service(s) • \(channel.count > 1 ? "group mean" : "single channel")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Section("Raw temperature channels") {
                        ForEach(monitor.sensors) { sensor in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(sensor.name).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(readout(sensor.celsius)).monospacedDigit()
                                }
                                Text("\(sensor.kind.rawValue.uppercased()) • \(sensor.key.isEmpty ? "No key" : sensor.key)")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(sensor.source).font(.caption).foregroundStyle(.secondary)
                                Text("Raw: \(sensor.raw)").font(.caption.monospaced())
                            }.padding(.vertical, 4)
                        }
                    }
                }.navigationTitle("Sensors")
            }.tabItem { Label("Sensors", systemImage: "list.bullet.rectangle") }

            NavigationStack {
                Form {
                    Section("Experiment") {
                        Picker("Cooler", selection: $monitor.marker) {
                            ForEach(["Unmarked", "Cooler OFF", "Cooler ON"], id: \.self) { Text($0) }
                        }.disabled(monitor.loadRunning)
                        Picker("Sampling interval", selection: $monitor.interval) {
                            ForEach([1, 2, 5, 10], id: \.self) { Text("\($0) s").tag($0) }
                        }.disabled(monitor.loadRunning)
                        Toggle("Keep screen awake while monitoring", isOn: $monitor.keepAwake)
                        Text("Screen brightness and charging also affect temperature. Use identical conditions when comparing cooler settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    workloadSection
                    Section("Observed sensor response") {
                        if monitor.responses.isEmpty {
                            Text("Complete a CPU or GPU trial to compare actual keyed sensor readings.").foregroundStyle(.secondary)
                        } else {
                            Text(monitor.responseLabel).font(.caption)
                            ForEach(monitor.responses) { response in
                                LabeledContent(response.label, value: String(format: "%+.2f °C", response.delta))
                            }
                            Button("Export response CSV") { prepareExport(monitor.responseCSV(), name: "iThermal-response") }
                                .disabled(monitor.loadRunning)
                        }
                        Text("Sorted by absolute temperature change. Response to load is not proof of CPU/GPU sensor identity.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    benchmarkSection
                    Section("Session statistics") {
                        stats("CPU candidate", key: \.cpu)
                        stats("Battery candidate", key: \.battery)
                        LabeledContent("Samples retained", value: "\(monitor.history.count) / 3600")
                        Button("Export CPU / battery session CSV") { prepareExport(CSV.samples(monitor.history), name: "iThermal-session") }
                            .disabled(monitor.history.isEmpty || monitor.loadRunning)
                        Button("Export all sensor history CSV") { prepareExport(CSV.frames(monitor.frames), name: "iThermal-all-sensors") }
                            .disabled(monitor.frames.isEmpty || monitor.loadRunning)
                        Button("Clear session", role: .destructive) { confirmingReset = true }.disabled(monitor.loadRunning)
                    }
                    Section("Limitations") {
                        Text("Foreground-only. Data stays in memory until exported and is lost when the process terminates. No network, ads or accounts. Private sensor APIs can stop working after an iOS update.")
                        Text("iOS thermal state is an official qualitative indicator, never converted into degrees Celsius.")
                    }
                }.navigationTitle("Experiment")
            }.tabItem { Label("Experiment", systemImage: "flask") }
        }
        .tint(.mint)
        .preferredColorScheme(.dark)
        .task(id: loopID) {
            if active { await monitor.run() } else { monitor.deactivate() }
        }
        .onChange(of: active, initial: true) { _, value in
            if !value { monitor.deactivate() }
            UIApplication.shared.isIdleTimerDisabled = value && monitor.keepAwake
        }
        .onChange(of: monitor.keepAwake) { _, value in
            UIApplication.shared.isIdleTimerDisabled = active && value
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText, defaultFilename: exportName) { result in
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: { Text(exportError ?? "") }
        .confirmationDialog("Clear all unsaved session samples?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { monitor.reset() }
        }
    }

    private var statusBar: some View {
        HStack {
            Circle().fill(active ? Color.mint : Color.gray).frame(width: 8, height: 8)
            Text(active ? "MONITORING" : "PAUSED").font(.caption.weight(.semibold))
            Spacer()
            if let time = monitor.latest?.time {
                Text("Read \(time.formatted(date: .omitted, time: .standard))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else { Text("Waiting for sensors").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func readout(_ value: Double?) -> String {
        value.map { String(format: "%.1f °C", $0) } ?? "Unavailable"
    }

    private func temperatureCard(_ label: String, sensor: Sensor?, color: Color, description: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(label, systemImage: icon).font(.headline).foregroundStyle(color)
            Text(readout(sensor?.celsius)).font(.system(size: sensor == nil ? 30 : 47, weight: .medium, design: .rounded))
                .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(description).font(.caption).foregroundStyle(.secondary)
            if let sensor {
                Text(sensor.name + (sensor.key.isEmpty ? "" : " [\(sensor.key)]"))
                    .font(.caption).foregroundStyle(.secondary)
                Text(sensor.source).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("No valid, identified channel returned by iOS.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

    private func metric(_ title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).minimumScaleFactor(0.6).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var chart: some View {
        let points = Array(monitor.history.suffix(300))
        return Group {
            if points.contains(where: { $0.cpu != nil || $0.battery != nil }) {
                Chart(points) { s in
                    if let cpu = s.cpu?.celsius {
                        PointMark(x: .value("Time", s.time), y: .value("°C", cpu))
                            .foregroundStyle(by: .value("Channel", "CPU")).symbolSize(12)
                    }
                    if let battery = s.battery?.celsius {
                        PointMark(x: .value("Time", s.time), y: .value("°C", battery))
                            .foregroundStyle(by: .value("Channel", "Battery")).symbolSize(12)
                    }
                }
                .chartForegroundStyleScale(["CPU": Color.orange, "Battery": Color.mint])
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 180)
            } else {
                ContentUnavailableView("No temperature readings", systemImage: "chart.xyaxis.line",
                                       description: Text("Open Sensors to inspect the probe results."))
                    .frame(minHeight: 150)
            }
        }
    }

    private func stats(_ title: String, key: KeyPath<Sample, Sensor?>) -> some View {
        let values = monitor.history.compactMap { $0[keyPath: key]?.celsius }
        let average = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            LabeledContent("Min / Max", value: "\(readout(values.min())) / \(readout(values.max()))")
            LabeledContent("Average", value: readout(average))
            Text("\(values.count) valid samples; may include different source channels.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func channelCard(_ label: String, kind: SensorKind?, color: Color) -> some View {
        let channel = Channel.hottest(monitor.channels, kind: kind)
        return VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.headline).foregroundStyle(color)
            Text(readout(channel?.value)).font(.system(size: 32, weight: .medium, design: .rounded)).monospacedDigit()
            Text(channel.map { $0.label + ($0.count > 1 ? " • group mean" : "") } ?? "No identified valid temperature channel")
                .font(.caption).foregroundStyle(.secondary)
            if let channel { Text(channel.source).font(.caption2).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

    private var workloadSection: some View {
        Section("Controlled workload") {
            Picker("Workload", selection: $monitor.workload) {
                Text("CPU").tag("CPU")
                Text("GPU (Metal)").tag("GPU")
            }.disabled(monitor.loadRunning)
            if monitor.workload == "CPU" {
            Picker("Workers", selection: $monitor.workers) {
                ForEach([1, 2, 3, 4], id: \.self) { Text("\($0)").tag($0) }
            }.disabled(monitor.loadRunning)
            }
            Picker("Duration", selection: $monitor.duration) {
                ForEach([15, 30], id: \.self) { Text("\($0) seconds").tag($0) }
            }.disabled(monitor.loadRunning)
            Text(monitor.workload == "CPU" ? "Short, approximately 50% duty-cycle integer workload per worker; iOS chooses core placement." : "Finite Metal compute dispatches, one in flight at a time. Use Unmarked cooler for GPU trials. Neither workload measures die temperature.")
                .font(.footnote).foregroundStyle(.secondary)
            Text("Stops on non-nominal thermal state, low power, stale readings, battery ≥ 40 °C or other hardware candidate ≥ 50 °C. Start unplugged, at ≥25% battery. These are conservative app cutoffs, not Apple limits.")
                .font(.footnote).foregroundStyle(.secondary)
            if monitor.loadRunning {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let seconds = monitor.loadStart.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
                    ProgressView(value: min(max(seconds, 0), Double(monitor.duration)), total: Double(monitor.duration))
                }
                Button("Stop workload", role: .destructive) { monitor.stopLoad() }
            } else {
                Button("Start workload") { monitor.startLoad() }
                    .disabled(!active || monitor.interval != 1 || monitor.expanded || monitor.diagnosticRunning)
            }
            Text(monitor.loadStatus).font(.footnote).foregroundStyle(.secondary)
            Text("Stop immediately if the phone feels uncomfortable, or moisture appears with a Peltier cooler. Do not defeat iOS protection.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var benchmarkSection: some View {
        Section("Cooler comparison") {
            Picker("Target sensor", selection: $monitor.selectedChannel) {
                Text("Select a sensor").tag("")
                ForEach(monitor.channels.filter { $0.graphable && $0.value != nil }) { channel in
                    Text(channel.label).tag(channel.id)
                }
            }.disabled(monitor.loadRunning)
            Text("Select Cooler OFF, run a workload; let the phone return to a similar baseline, then select Cooler ON and repeat with identical settings. Physical cooler state is manually marked.")
                .font(.footnote).foregroundStyle(.secondary)
            if let off = monitor.offRun { runSummary(off) }
            if let on = monitor.onRun { runSummary(on) }
            if let improvement = BenchmarkRun.improvement(off: monitor.offRun, on: monitor.onRun) {
                LabeledContent("Less warming with cooler", value: String(format: "%+.2f °C", improvement))
                Text("Positive means the ON run warmed less. This is a controlled comparison, not a CPU temperature estimate.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if monitor.offRun != nil && monitor.onRun != nil {
                Text("Not comparable: sensor, worker count, duration, initial temperature (within 1.5 °C) or work completed (within 10%) differed.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func runSummary(_ run: BenchmarkRun) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(run.marker).font(.headline)
            Text(run.label).font(.caption)
            LabeledContent("Baseline → end", value: "\(readout(run.baseline)) → \(readout(run.endpoint))")
            LabeledContent("Change", value: String(format: "%+.2f °C", run.rise))
            Text("\(run.workers) worker(s), \(run.seconds)s, \(run.operations) iterations").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func prepareExport(_ text: String, name: String) {
        document = CSVDocument(content: text)
        exportName = name
        exporting = true
    }
}

@MainActor
struct ChannelDetail: View {
    let channel: Channel
    @ObservedObject var monitor: Monitor
    private var current: Channel? { monitor.channels.first { $0.id == channel.id } }
    var body: some View {
        let frames = Array(monitor.frames.suffix(300))
        let values = frames.compactMap { $0.value(for: channel.id) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(current?.value.map { String(format: "%.2f °C", $0) } ?? "Unavailable")
                    .font(.largeTitle.monospacedDigit())
                Text(channel.source + (channel.count > 1 ? " • mean of duplicate services" : " • individual service"))
                    .font(.caption).foregroundStyle(.secondary)
                if values.isEmpty {
                    ContentUnavailableView("No valid samples", systemImage: "chart.xyaxis.line")
                } else {
                    Chart(frames) { frame in
                        if let value = frame.value(for: channel.id) {
                            PointMark(x: .value("Time", frame.time), y: .value("°C", value))
                                .foregroundStyle(by: .value("Phase", frame.marker)).symbolSize(14)
                        }
                    }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 250)
                    if let low = values.min(), let high = values.max() {
                        Text(String(format: "Min %.2f °C   Max %.2f °C   Mean %.2f °C", low, high,
                                    values.reduce(0, +) / Double(values.count)))
                            .font(.subheadline.monospacedDigit())
                    }
                }
                Text("Last 300 frames; missing or disagreeing duplicate values are not interpolated. Only stable keyed groups are graphed.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }.navigationTitle(channel.label).navigationBarTitleDisplayMode(.inline)
    }
}
