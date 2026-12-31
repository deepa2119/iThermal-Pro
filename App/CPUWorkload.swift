import Foundation

// The lock guards only small, in-memory state. The worker never waits for the main thread.
final class LoadWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var lastSample: TimeInterval
    private var stopped: String?
    init(lastSample: TimeInterval) { self.lastSample = lastSample }
    func update(sample: TimeInterval, reason: String?) {
        lock.lock(); defer { lock.unlock() }
        lastSample = sample
        if stopped == nil, let reason { stopped = reason }
    }
    func stop(_ reason: String) {
        lock.lock(); defer { lock.unlock() }
        if stopped == nil { stopped = reason }
    }
    func reason(now: TimeInterval) -> String? {
        lock.lock(); defer { lock.unlock() }
        if stopped == nil && now - lastSample > 3 { stopped = "Sensor update timed out" }
        return stopped
    }
}

struct WorkReport: Sendable {
    var operations: UInt64
    var checksum: UInt64
    var reason: String?
}

enum CPUWorkload {
    static func run(workers: Int, seconds: Int, start: TimeInterval, watchdog: LoadWatchdog) async -> WorkReport {
        let deadline = start + Double(seconds)
        return await withTaskGroup(of: WorkReport.self) { group in
            for index in 0..<workers {
                group.addTask(priority: .utility) {
                    var x = UInt64(index + 1), count: UInt64 = 0
                    while ProcessInfo.processInfo.systemUptime < deadline {
                        if Task.isCancelled { watchdog.stop("Cancelled") }
                        if ProcessInfo.processInfo.thermalState != .nominal { watchdog.stop("Thermal state changed") }
                        if ProcessInfo.processInfo.isLowPowerModeEnabled { watchdog.stop("Low Power Mode enabled") }
                        if watchdog.reason(now: ProcessInfo.processInfo.systemUptime) != nil { break }
                        let burstEnd = min(deadline, ProcessInfo.processInfo.systemUptime + 0.012)
                        // Bounded 4k-operation chunks; checksum consumed by the UI.
                        repeat {
                            for _ in 0..<4096 {
                                x = (x &* 2862933555777941757) &+ 3037000493
                                x ^= x >> 17
                            }
                            count &+= 4096
                        } while ProcessInfo.processInfo.systemUptime < burstEnd
                        try? await Task.sleep(nanoseconds: 12_000_000)
                    }
                    return WorkReport(operations: count, checksum: x,
                                      reason: watchdog.reason(now: ProcessInfo.processInfo.systemUptime))
                }
            }
            var result = WorkReport(operations: 0, checksum: 0, reason: nil)
            for await r in group {
                result.operations &+= r.operations
                result.checksum ^= r.checksum
                if let reason = r.reason { result.reason = reason }
            }
            return result
        }
    }
}
