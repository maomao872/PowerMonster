import Dispatch
import Foundation

/// Runs sustained floating-point work on a caller-selected number of CPU workers.
///
/// State exposed by this type is lock-protected. `completedChunks` is reset for
/// each call to `start(workerCount:)` and remains available after `stop()`.
final class CPUStressEngine: @unchecked Sendable {
    private static let baseIterationsPerChunk: UInt64 = 524_288
    private static let iterationJitterMask: UInt64 = 0xFFFF

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var running = false
        private var configuredWorkerCount = 0
        private var chunks: UInt64 = 0
        private var generation: UInt64 = 0

        var isRunning: Bool {
            lock.lock()
            defer { lock.unlock() }
            return running
        }

        var workerCount: Int {
            lock.lock()
            defer { lock.unlock() }
            return configuredWorkerCount
        }

        var completedChunks: UInt64 {
            lock.lock()
            defer { lock.unlock() }
            return chunks
        }

        func begin(workerCount: Int) -> UInt64 {
            lock.lock()
            defer { lock.unlock() }

            generation &+= 1
            running = true
            configuredWorkerCount = workerCount
            chunks = 0
            return generation
        }

        func stop() {
            lock.lock()
            defer { lock.unlock() }

            generation &+= 1
            running = false
            configuredWorkerCount = 0
        }

        func isCurrent(_ expectedGeneration: UInt64) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return running && generation == expectedGeneration
        }

        /// Records work only if it belongs to the current run. The return value
        /// tells the worker whether it should immediately execute another chunk.
        func completeChunk(for expectedGeneration: UInt64) -> Bool {
            lock.lock()
            defer { lock.unlock() }

            guard running && generation == expectedGeneration else {
                return false
            }

            chunks &+= 1
            return true
        }
    }

    private let state = State()
    private let workerQueue = DispatchQueue(
        label: "com.powermonster.cpu-stress",
        qos: .userInitiated,
        attributes: .concurrent,
        autoreleaseFrequency: .workItem
    )

    var isRunning: Bool { state.isRunning }
    var workerCount: Int { state.workerCount }
    var completedChunks: UInt64 { state.completedChunks }

    /// Starts a new run. Calling this while a run is active supersedes the old
    /// run; its workers exit after their current bounded chunk completes.
    /// Passing a non-positive count is treated as `stop()`.
    func start(workerCount: Int) {
        guard workerCount > 0 else {
            stop()
            return
        }

        let generation = state.begin(workerCount: workerCount)
        let sharedState = state

        for workerIndex in 0..<workerCount {
            workerQueue.async {
                Self.runWorker(
                    index: workerIndex,
                    generation: generation,
                    state: sharedState
                )
            }
        }
    }

    /// Requests cancellation. A worker may take up to one bounded C chunk to
    /// observe the request; no thread is blocked waiting for workers to finish.
    func stop() {
        state.stop()
    }

    deinit {
        state.stop()
    }

    private static func runWorker(
        index: Int,
        generation: UInt64,
        state: State
    ) {
        guard state.isCurrent(generation) else { return }

        var seed = makeSeed(workerIndex: index, generation: generation)

        repeat {
            // Varying this runtime argument prevents whole-program optimization
            // from specializing the C loop to a compile-time iteration count.
            let iterations = baseIterationsPerChunk &+ (seed & iterationJitterMask)
            seed = PMCPUStressRunChunk(iterations, seed)
        } while state.completeChunk(for: generation)
    }

    private static func makeSeed(workerIndex: Int, generation: UInt64) -> UInt64 {
        var value = generation
        value &+= UInt64(truncatingIfNeeded: workerIndex) &* 0x9E3779B97F4A7C15
        value &+= 0xD1B54A32D192ED03
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        value ^= value >> 31
        return value == 0 ? 0xA0761D6478BD642F : value
    }
}
