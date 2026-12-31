import Foundation
import Metal

// One finite command buffer in flight. No new submissions after the watchdog stops.
// The result is completed dispatches and an actual GPU-written checksum, not GPU utilization.
enum GPUWorkload {
    static func run(seconds: Int, start: TimeInterval, watchdog: LoadWatchdog) async -> WorkReport {
        func fail(_ reason: String) -> WorkReport {
            WorkReport(operations: 0, checksum: 0, reason: reason)
        }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let buffer = device.makeBuffer(length: 32768 * MemoryLayout<UInt32>.stride, options: .storageModeShared) else {
            return fail("Metal compute unavailable")
        }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void thermalWork(device uint *output [[buffer(0)]], constant uint &seed [[buffer(1)]],
                                uint index [[thread_position_in_grid]]) {
            uint x = index ^ seed;
            for (uint j = 0; j < 256; ++j) {
                x = x * 1664525u + 1013904223u;
                x ^= x >> 13;
            }
            output[index] = x;
        }
        """
        guard let library = try? await device.makeLibrary(source: source, options: nil),
              let function = library.makeFunction(name: "thermalWork"),
              let pipeline = try? await device.makeComputePipelineState(function: function) else {
            return fail("Metal shader compilation failed")
        }
        let deadline = start + Double(seconds)
        var count: UInt64 = 0
        var checksum: UInt64 = 0
        while ProcessInfo.processInfo.systemUptime < deadline {
            if Task.isCancelled { watchdog.stop("Cancelled") }
            if ProcessInfo.processInfo.thermalState != .nominal { watchdog.stop("Thermal state changed") }
            if ProcessInfo.processInfo.isLowPowerModeEnabled { watchdog.stop("Low Power Mode enabled") }
            if watchdog.reason(now: ProcessInfo.processInfo.systemUptime) != nil { break }
            guard let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder() else {
                watchdog.stop("Metal command allocation failed"); break
            }
            var seed = UInt32(truncatingIfNeeded: count)
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(buffer, offset: 0, index: 0)
            encoder.setBytes(&seed, length: MemoryLayout<UInt32>.stride, index: 1)
            let width = min(128, pipeline.maxTotalThreadsPerThreadgroup)
            encoder.dispatchThreads(MTLSize(width: 32768, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1))
            encoder.endEncoding()
            let completed: Bool = await withCheckedContinuation { continuation in
                command.addCompletedHandler { result in continuation.resume(returning: result.status == .completed) }
                command.commit()
            }
            guard completed else { watchdog.stop("Metal command failed"); break }
            count += 1
            checksum ^= UInt64(buffer.contents().load(as: UInt32.self))
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return WorkReport(operations: count, checksum: checksum,
                          reason: watchdog.reason(now: ProcessInfo.processInfo.systemUptime) ?? (count == 0 ? "No completed GPU dispatches" : nil))
    }
}
