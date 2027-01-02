import XCTest
@testable import ThermalCore

final class ThermalCoreTests: XCTestCase {
    func hid(_ name: String, _ value: Double?, id: String = "x", key: String = "") -> Sensor {
        SensorRules.hid(id: id, name: name, key: key, raw: value)
    }

    func testMissingNaNAndSentinelsStayMissing() {
        let rejected: [Double?] = [nil, .nan, .infinity, -.infinity, -9199.4, 0, 151]
        for value in rejected {
            XCTAssertNil(SensorRules.plausible(value))
        }
        XCTAssertEqual(SensorRules.plausible(42.3), 42.3)
    }

    func testClassificationDoesNotTreatPMUorGPUasCPU() {
        for name in ["ISP MTR", "SoC", "Skin CPU"] {
            XCTAssertEqual(SensorRules.classify(name), .other)
        }
        XCTAssertEqual(SensorRules.classify("pACC Temp Sensor0"), .cpu)
        XCTAssertEqual(SensorRules.classify("eACC Temp Sensor1"), .cpu)
        XCTAssertEqual(SensorRules.classify("CPU temperature"), .cpu)
        XCTAssertEqual(SensorRules.classify("gas gauge battery"), .battery)
        XCTAssertEqual(SensorRules.classify("gas gauge battery tcal"), .calibration)
        XCTAssertEqual(SensorRules.classify("PMU tdie1"), .pmu)
        XCTAssertEqual(SensorRules.classify("GPU temp"), .gpu)
    }

    func testCPUReportsActualHottestCandidate() {
        let a = hid("pACC Temp Sensor0", 48.1, id: "a")
        let b = hid("eACC Temp Sensor1", 51.2, id: "b")
        XCTAssertEqual(SensorRules.cpu([a, b, hid("PMU tdie", 100), hid("CPU", .nan)]), b)
        XCTAssertNil(SensorRules.cpu([hid("PMU tdie", 60), hid("GPU", 70)]))
    }

    func testRegistryScalingAndFallback() {
        let registry = SensorRules.registry(raw: 3250)
        XCTAssertEqual(registry.celsius, 32.5)
        XCTAssertNil(SensorRules.registry(raw: 32.5).celsius)
        XCTAssertNil(SensorRules.registry(raw: .nan).celsius)
        let a = hid("gas gauge battery", 33.1, id: "a", key: "TG0B")
        let b = hid("gas gauge battery", 35.0, id: "b", key: "TG0C")
        XCTAssertEqual(SensorRules.battery([b, a, registry]), registry)
        XCTAssertEqual(SensorRules.battery([b, a, SensorRules.registry(raw: nil)]), a)
    }

    func testDuplicateNamesRemainDistinctAndSelectionDeterministic() {
        let a = hid("CPU", 42, id: "a", key: "X")
        let b = hid("CPU", 42, id: "b", key: "X")
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(SensorRules.cpu([b, a]), a)
    }

    func testCSVDoesNotInventMissingValues() {
        let sample = Sample(time: Date(timeIntervalSince1970: 0), cpu: nil, battery: nil, thermalState: "Nominal", marker: "Cooler OFF")
        let row = CSV.samples([sample]).split(separator: "\n")[1]
        XCTAssertTrue(row.contains(",,"))
        XCTAssertEqual(row.split(separator: ",", omittingEmptySubsequences: false)[1], "")
        XCTAssertEqual(row.split(separator: ",", omittingEmptySubsequences: false)[5], "")
        XCTAssertTrue(row.contains("Cooler OFF"))
        XCTAssertEqual(CSV.field("=1+1"), "\"'=1+1\"")
        XCTAssertEqual(CSV.field("a,\"b\""), "\"a,\"\"b\"\"\"")
    }
}
