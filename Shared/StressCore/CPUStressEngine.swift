import Dispatch
import Foundation

/// Sustains floating-point work on one worker per active processor.
///
/// Each worker executes bounded native chunks so cancellation remains prompt.
/// All cross-thread state is protected by a lock; stale workers from an older
/// generation cannot update a newly started run.
final class CPUStressEngine: @unchecked Sendable {
    #if os(macOS)
    private static let baseIterationsPerChunk: UInt64 = 524_288
    #else
    private static let baseIterationsPerChunk: UInt64 = 393_216
    #endif
    private static let iterationJitterMask: UInt64 = 0xFFFF

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var running = false
        private var configuredWorkerCount = 0
        private var chunks: UInt64 = 0
        private var generation: UInt64 = 0

        var isRunning: Bool {
            withLock { running }
        }

        var workerCount: Int {
            withLock { configuredWorkerCount }
        }

        var completedChunks: UInt64 {
            withLock { chunks }
        }

        func begin(workerCount: Int) -> UInt64 {
            withLock {
                generation &+= 1
                running = true
                configuredWorkerCount = workerCount
                chunks = 0
                return generation
            }
        }

        func stop() {
            withLock {
                generation &+= 1
                running = false
                configuredWorkerCount = 0
            }
        }

        func isCurrent(_ expectedGeneration: UInt64) -> Bool {
            withLock { running && generation == expectedGeneration }
        }

        func completeChunk(for expectedGeneration: UInt64) -> Bool {
            withLock {
                guard running && generation == expectedGeneration else {
                    return false
                }
                chunks &+= 1
                return true
            }
        }

        private func withLock<T>(_ body: () -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body()
        }
    }

    private let state = State()
    private let workerQueue = DispatchQueue(
        label: "local.edwin.PowerMonster.cpu-stress",
        qos: .userInitiated,
        attributes: .concurrent,
        autoreleaseFrequency: .workItem
    )

    var isRunning: Bool { state.isRunning }
    var workerCount: Int { state.workerCount }
    var completedChunks: UInt64 { state.completedChunks }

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
            // The runtime-varying count prevents whole-program specialization.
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
