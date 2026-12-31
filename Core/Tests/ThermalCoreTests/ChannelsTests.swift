import XCTest
@testable import ThermalCore

final class ChannelsTests: XCTestCase {
    private func row(_ name: String, _ key: String, _ value: Double?, id: String = "a") -> Sensor {
        SensorRules.hid(id: id, name: name, key: key, raw: value)
    }

    func testObservedNamesAreNotCPU() {
        let rows = [row("PMU tdie3", "TP3b", 34.13), row("PMU tdev2", "TP2d", 34.19),
                    row("PMU tcal", "TP0Z", 51.82), row("gas gauge battery", "TG0B", 32.4),
                    row("Charger TQ0d", "TQ0d", 33.99), row("NAND CH0 temp", "TN0n", 34),
                    row("AppleHapticsSupportTemperatureReporter", "Tarc", 34.51),
                    row("PMU GPU temperature", "TPxx", 36)]
        XCTAssertNil(SensorRules.cpu(rows))
        let channels = Channel.groups(rows)
        XCTAssertNil(Channel.hottest(channels, kind: .gpu))
        XCTAssertEqual(Channel.hottest(channels)?.kind, .pmu)
        XCTAssertEqual(Channel.hottest(channels, kind: .haptic)?.key, "Tarc")
        XCTAssertEqual(channels.first { $0.key == "TP0Z" }?.kind, .calibration)
        XCTAssertFalse(channels.first { $0.key == "TP0Z" }!.graphable)
    }

    func testGroupStableUnderReorderingAndDuplicates() {
        let a = row("Charger TQ0j", "TQ0j", 32.35, id: "9")
        let b = row("Charger TQ0j", "TQ0j", 32.15, id: "1")
        let before = Channel.groups([a,b])
        let after = Channel.groups([b,a])
        XCTAssertEqual(before, after)
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(before[0].count, 2)
        XCTAssertEqual(before[0].value!, 32.25, accuracy: 0.00001)
        XCTAssertNotEqual(Channel.groups([a])[0].id, before[0].id)
    }

    func testDuplicateMissingOrDisagreementIsGap() {
        let a = row("CPU temp", "CPU1", 35)
        XCTAssertNil(Channel.groups([a, row("CPU temp", "CPU1", nil, id: "2")])[0].value)
        XCTAssertNil(Channel.groups([a, row("CPU temp", "CPU1", 40, id: "2")])[0].value)
    }

    func testGuardFailsClosedAndIgnoresCalibration() {
        let good = [row("gas gauge battery", "TG0B", 32), row("PMU tcal", "TP0Z", 51.82)]
        func reason(_ rows: [Sensor], state: String = "Nominal", age: Double = 1,
                    charging: String = "Unplugged", level: Int? = 60, lowPower: Bool = false) -> String? {
            LoadGuard.reason(thermal: state, batteryLevel: level, charging: charging, lowPower: lowPower, age: age, sensors: rows)
        }
        XCTAssertNil(reason(good))
        XCTAssertNotNil(reason(good, state: "Fair"))
        XCTAssertNotNil(reason(good, age: 4))
        XCTAssertNotNil(reason(good, charging: "Charging"))
        XCTAssertNotNil(reason(good, level: nil))
        XCTAssertNotNil(reason(good, lowPower: true))
        XCTAssertNotNil(reason([]))
        XCTAssertNotNil(reason(good + [row("gas gauge battery", "TG0C", 40)]))
        XCTAssertNotNil(reason(good + [row("PMU tdie3", "TP3b", 50)]))
    }

    func testBenchmarkRejectsInvalidPairs() {
        let c = Channel.groups([row("PMU tdie3", "TP3b", 34)])[0]
        let d = Channel.groups([row("PMU tdie2", "TP2b", 34)])[0]
        func run(_ channel: Channel, _ marker: String, _ base: Double, _ end: Double,
                 workers: Int = 1, operations: UInt64 = 100, elapsed: Double = 15) -> BenchmarkRun? {
            BenchmarkRun(channel: channel, marker: marker, workers: workers, seconds: 15,
                         baseline: base, endpoint: end, elapsed: elapsed, operations: operations)
        }
        let off = run(c, "Cooler OFF", 33, 37)
        let on = run(c, "Cooler ON", 33.5, 35.5)
        XCTAssertEqual(BenchmarkRun.improvement(off: off, on: on), 2)
        XCTAssertNil(BenchmarkRun.improvement(off: off, on: run(d, "Cooler ON", 33, 34)))
        XCTAssertNil(BenchmarkRun.improvement(off: off, on: run(c, "Cooler ON", 36, 37)))
        XCTAssertNil(BenchmarkRun.improvement(off: off, on: run(c, "Cooler ON", 33, 34, workers: 2)))
        XCTAssertNil(BenchmarkRun.improvement(off: off, on: run(c, "Cooler ON", 33, 34, operations: 80)))
        XCTAssertNil(run(c, "Cooler ON", 33, 34, elapsed: 5))
        XCTAssertNil(run(c, "Cooler ON", 33, 34, operations: 0))
    }

    func testFrameExportIncludesSourceAndMissing() {
        let c = Channel.groups([row("GPU temperature", "GPU", nil)])[0]
        let frame = Frame(time: Date(timeIntervalSince1970: 1), monotonic: 123, channels: [c], thermal: "Nominal", marker: "Cooler OFF", load: "Idle")
        XCTAssertNil(frame.value(for: c.id))
        let csv = CSV.frames([frame])
        XCTAssertTrue(csv.contains("HID temperature event"))
        XCTAssertTrue(csv.contains("celsius_candidate"))
        XCTAssertTrue(csv.contains(",1,,\"Nominal\""))
    }
}
