import XCTest
@testable import ThermalCore

final class ResponseTests: XCTestCase {
    func testResponsePreservesIdentityAndRejectsMissing() {
        func frame(_ time: Double, _ reading: Double?, key: String = "TP3b") -> Frame {
            let rows = [SensorRules.hid(id: "1", name: "PMU tdie3", key: key, raw: reading),
                        SensorRules.hid(id: "2", name: "PMU tcal", key: "TP0Z", raw: 51)]
            return Frame(time: Date(), monotonic: time, channels: Channel.groups(rows), thermal: "Nominal", marker: "Unmarked", load: "trial")
        }
        let baseline = frame(10, 33)
        let results = SensorResponse.compare(baseline: baseline, endpoint: frame(25, 35))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.kind, .pmu)
        XCTAssertEqual(results.first?.delta, 2)
        XCTAssertTrue(SensorResponse.compare(baseline: baseline, endpoint: frame(25, nil)).isEmpty)
        XCTAssertTrue(SensorResponse.compare(baseline: baseline, endpoint: frame(25, 35, key: "TP4b")).isEmpty)
        XCTAssertTrue(SensorResponse.compare(baseline: baseline, endpoint: frame(9, 35)).isEmpty)
    }
}
