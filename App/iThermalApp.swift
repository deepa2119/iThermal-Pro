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

struct RootView: View {
    @StateObject private var monitor = Monitor()
    @Environment(\.scenePhase) private var scenePhase
    @State private var document = CSVDocument()
    @State private var exportName = "iThermal-session"
    @State private var exporting = false
    @State private var exportError: String?
    @State private var confirmingReset = false

    private var active: Bool { scenePhase == .active && !monitor.paused }
    private var loopID: String { "\(active)-\(monitor.interval)" }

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
                        HStack(spacing: 12) {
                            metric("Thermal state", value: monitor.latest?.thermalState ?? "—", icon: "thermometer.medium")
                            metric("Battery level", value: monitor.batteryLevel.map { "\($0)%" } ?? "—", icon: "bolt")
                        }
                        Text(monitor.charging).font(.subheadline).foregroundStyle(.secondary)
                        Text("Temperature history").font(.headline)
                        chart
                        Text("Last \(min(monitor.history.count, 300)) samples. Points are measured candidates; gaps are not interpolated.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { monitor.paused.toggle() } label: {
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
                        Text("Candidates are classified from service names. A valid-looking number does not prove physical sensor placement or scaling.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Export sensor inventory") { prepareExport(monitor.rawCSV(), name: "iThermal-sensors") }
                            .disabled(monitor.latest == nil)
                    }
                    Section("Temperature channels") {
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
                        }
                        Picker("Sampling interval", selection: $monitor.interval) {
                            ForEach([1, 2, 5, 10], id: \.self) { Text("\($0) s").tag($0) }
                        }
                        Toggle("Keep screen awake while monitoring", isOn: $monitor.keepAwake)
                        Text("Screen brightness and charging also affect temperature. Use identical conditions when comparing cooler settings.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Session statistics") {
                        stats("CPU candidate", key: \.cpu)
                        stats("Battery candidate", key: \.battery)
                        LabeledContent("Samples retained", value: "\(monitor.history.count) / 3600")
                        Button("Export session CSV") { prepareExport(CSV.samples(monitor.history), name: "iThermal-session") }
                            .disabled(monitor.history.isEmpty)
                        Button("Clear session", role: .destructive) { confirmingReset = true }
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
            if active { await monitor.run() }
        }
        .onChange(of: active, initial: true) { _, value in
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

    private func prepareExport(_ text: String, name: String) {
        document = CSVDocument(content: text)
        exportName = name
        exporting = true
    }
}
