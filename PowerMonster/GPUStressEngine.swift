import Foundation
import Metal

enum GPUStressError: LocalizedError, Sendable {
    case metalUnavailable
    case commandQueueCreationFailed
    case shaderLibraryUnavailable
    case shaderFunctionUnavailable(String)
    case pipelineCreationFailed(String)
    case resourceAllocationFailed
    case alreadyRunning
    case commandBufferCreationFailed
    case commandEncoderCreationFailed
    case commandBufferFailed(String)

    var errorDescription: String? {
        switch self {
        case .metalUnavailable:
            return "Metal is unavailable on this Mac."
        case .commandQueueCreationFailed:
            return "Unable to create a Metal command queue."
        case .shaderLibraryUnavailable:
            return "Unable to load the app's default Metal shader library."
        case .shaderFunctionUnavailable(let name):
            return "The Metal shader function \"\(name)\" is unavailable."
        case .pipelineCreationFailed(let detail):
            return "Unable to create the GPU stress pipeline: \(detail)"
        case .resourceAllocationFailed:
            return "Unable to allocate the buffers required for GPU stress."
        case .alreadyRunning:
            return "GPU stress is already running."
        case .commandBufferCreationFailed:
            return "Unable to create a Metal command buffer."
        case .commandEncoderCreationFailed:
            return "Unable to create a Metal compute command encoder."
        case .commandBufferFailed(let detail):
            return "A GPU stress command buffer failed: \(detail)"
        }
    }
}

/// Continuously submits bounded, short Metal compute workloads.
///
/// The class is safe to call from multiple threads. `stop()` prevents new work
/// from being submitted; Metal has no API to cancel work that is already
/// committed, so at most three short command buffers may finish afterward.
final class GPUStressEngine: @unchecked Sendable {
    private final class WeakEngineReference: @unchecked Sendable {
        weak var engine: GPUStressEngine?

        init(_ engine: GPUStressEngine) {
            self.engine = engine
        }
    }

    private struct KernelParameters {
        var iterations: UInt32
        var seed: UInt32
        var elementCount: UInt32
        var padding: UInt32 = 0
    }

    private static let kernelFunctionName = "powerMonsterStressKernel"
    private static let maximumInFlightCommandBuffers = 3

    // One million independent threads provides ample parallel work without
    // turning any individual dispatch into an unbounded watchdog risk.
    private static let elementCount = 1 << 20
    // Keep each committed dispatch short so Stop and thermal cutoffs take
    // effect promptly while the three in-flight buffers sustain full load.
    private static let iterationsPerThread: UInt32 = 128
    private static let preferredThreadsPerThreadgroup = 256
    private static let permitPollInterval = DispatchTimeInterval.milliseconds(50)

    let isAvailable: Bool
    let deviceName: String

    var isRunning: Bool {
        withStateLock { _isRunning }
    }

    var completedCommandBuffers: UInt64 {
        withStateLock { _completedCommandBuffers }
    }

    var lastError: String? {
        withStateLock { _lastError?.localizedDescription }
    }

    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let pipelineState: MTLComputePipelineState?
    private let outputBuffers: [MTLBuffer]
    private let initializationError: GPUStressError?

    private let submissionQueue = DispatchQueue(
        label: "com.powermonster.gpu-stress.submission",
        qos: .userInitiated
    )
    private let inFlightSemaphore = DispatchSemaphore(
        value: GPUStressEngine.maximumInFlightCommandBuffers
    )

    // NSCondition guards mutable state and lets stop() or an asynchronous Metal
    // error invalidate the current generation safely.
    private let stateCondition = NSCondition()
    private var _isRunning = false
    private var _completedCommandBuffers: UInt64 = 0
    private var _lastError: GPUStressError?
    private var generation: UInt64 = 0

    init() {
        let resolvedDevice = MTLCreateSystemDefaultDevice()
        var resolvedCommandQueue: MTLCommandQueue?
        var resolvedPipelineState: MTLComputePipelineState?
        var resolvedOutputBuffers: [MTLBuffer] = []
        var setupError: GPUStressError?

        if let resolvedDevice {
            if let queue = resolvedDevice.makeCommandQueue() {
                resolvedCommandQueue = queue
                queue.label = "PowerMonster GPU Stress Queue"
            } else {
                setupError = .commandQueueCreationFailed
            }

            if setupError == nil {
                guard let library = resolvedDevice.makeDefaultLibrary() else {
                    self.device = resolvedDevice
                    self.commandQueue = resolvedCommandQueue
                    self.pipelineState = nil
                    self.outputBuffers = []
                    self.initializationError = .shaderLibraryUnavailable
                    self.isAvailable = false
                    self.deviceName = resolvedDevice.name
                    self._lastError = nil
                    return
                }

                guard let function = library.makeFunction(
                    name: GPUStressEngine.kernelFunctionName
                ) else {
                    let error = GPUStressError.shaderFunctionUnavailable(
                        GPUStressEngine.kernelFunctionName
                    )
                    self.device = resolvedDevice
                    self.commandQueue = resolvedCommandQueue
                    self.pipelineState = nil
                    self.outputBuffers = []
                    self.initializationError = error
                    self.isAvailable = false
                    self.deviceName = resolvedDevice.name
                    self._lastError = nil
                    return
                }

                do {
                    resolvedPipelineState = try resolvedDevice.makeComputePipelineState(
                        function: function
                    )
                } catch {
                    setupError = .pipelineCreationFailed(error.localizedDescription)
                }
            }

            if setupError == nil, resolvedPipelineState != nil {
                let bufferLength = GPUStressEngine.elementCount
                    * MemoryLayout<SIMD4<Float>>.stride

                for index in 0..<GPUStressEngine.maximumInFlightCommandBuffers {
                    guard let buffer = resolvedDevice.makeBuffer(
                        length: bufferLength,
                        options: .storageModePrivate
                    ) else {
                        setupError = .resourceAllocationFailed
                        resolvedOutputBuffers.removeAll()
                        break
                    }
                    buffer.label = "PowerMonster GPU Stress Output \(index)"
                    resolvedOutputBuffers.append(buffer)
                }
            }
        } else {
            setupError = .metalUnavailable
        }

        device = resolvedDevice
        commandQueue = resolvedCommandQueue
        pipelineState = resolvedPipelineState
        outputBuffers = resolvedOutputBuffers
        initializationError = setupError
        isAvailable = setupError == nil
            && resolvedDevice != nil
            && resolvedCommandQueue != nil
            && resolvedPipelineState != nil
            && resolvedOutputBuffers.count == GPUStressEngine.maximumInFlightCommandBuffers
        deviceName = resolvedDevice?.name ?? "Metal unavailable"
        // Availability failures are surfaced by isAvailable and thrown by
        // start(); lastError is reserved for an attempted or active run.
        _lastError = nil
    }

    deinit {
        stop()
    }

    func start() throws {
        guard isAvailable,
              device != nil,
              commandQueue != nil,
              pipelineState != nil,
              outputBuffers.count == GPUStressEngine.maximumInFlightCommandBuffers else {
            let error = initializationError ?? .metalUnavailable
            setLastError(error)
            throw error
        }

        let runGeneration: UInt64
        stateCondition.lock()
        if _isRunning {
            stateCondition.unlock()
            throw GPUStressError.alreadyRunning
        }

        generation &+= 1
        runGeneration = generation
        _isRunning = true
        _completedCommandBuffers = 0
        _lastError = nil
        stateCondition.unlock()

        let engineReference = WeakEngineReference(self)
        submissionQueue.async {
            Self.runContinuous(
                engineReference: engineReference,
                generation: runGeneration
            )
        }
    }

    func stop() {
        stateCondition.lock()
        guard _isRunning else {
            stateCondition.unlock()
            return
        }

        _isRunning = false
        // Invalidate completion handlers and submission work belonging to the
        // stopped run. A later start receives a distinct generation as well.
        generation &+= 1
        stateCondition.broadcast()
        stateCondition.unlock()
    }

    private static func runContinuous(
        engineReference: WeakEngineReference,
        generation runGeneration: UInt64
    ) {
        var sequence: UInt64 = 0

        while submitNextCommandBuffer(
            engineReference: engineReference,
            sequence: sequence,
            generation: runGeneration
        ) {
            sequence &+= 1
        }
    }

    /// Holds the engine strongly for one bounded submission only. The outer
    /// loop retains just a weak reference, so releasing a running engine can
    /// reach deinit and request cancellation.
    private static func submitNextCommandBuffer(
        engineReference: WeakEngineReference,
        sequence: UInt64,
        generation runGeneration: UInt64
    ) -> Bool {
        guard let engine = engineReference.engine,
              engine.isCurrentRun(runGeneration),
              engine.acquireInFlightPermit(generation: runGeneration) else {
            return false
        }

        return engine.submitCommandBuffer(
            sequence: sequence,
            generation: runGeneration
        )
    }

    private func acquireInFlightPermit(generation runGeneration: UInt64) -> Bool {
        while isCurrentRun(runGeneration) {
            if inFlightSemaphore.wait(
                timeout: .now() + GPUStressEngine.permitPollInterval
            ) == .success {
                guard isCurrentRun(runGeneration) else {
                    inFlightSemaphore.signal()
                    return false
                }
                return true
            }
        }
        return false
    }

    /// Submits one command buffer. The caller must own one in-flight permit.
    private func submitCommandBuffer(
        sequence: UInt64,
        generation runGeneration: UInt64,
        completion: (@Sendable () -> Void)? = nil
    ) -> Bool {
        guard isCurrentRun(runGeneration) else {
            inFlightSemaphore.signal()
            return false
        }

        guard let commandQueue,
              let pipelineState,
              !outputBuffers.isEmpty else {
            inFlightSemaphore.signal()
            recordFailure(.metalUnavailable, generation: runGeneration)
            return false
        }

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            recordFailure(.commandBufferCreationFailed, generation: runGeneration)
            return false
        }

        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            inFlightSemaphore.signal()
            recordFailure(.commandEncoderCreationFailed, generation: runGeneration)
            return false
        }

        let outputBuffer = outputBuffers[Int(sequence % UInt64(outputBuffers.count))]
        var parameters = KernelParameters(
            iterations: GPUStressEngine.iterationsPerThread,
            seed: UInt32(truncatingIfNeeded: sequence) &* 747_796_405 &+ 2_891_336_453,
            elementCount: UInt32(GPUStressEngine.elementCount)
        )

        encoder.label = "PowerMonster ALU Stress"
        encoder.setComputePipelineState(pipelineState)
        encoder.setBuffer(outputBuffer, offset: 0, index: 0)
        encoder.setBytes(
            &parameters,
            length: MemoryLayout<KernelParameters>.stride,
            index: 1
        )

        let executionWidth = pipelineState.threadExecutionWidth
        let preferredWidth = min(
            GPUStressEngine.preferredThreadsPerThreadgroup,
            pipelineState.maxTotalThreadsPerThreadgroup
        )
        let threadgroupWidth = max(
            executionWidth,
            (preferredWidth / executionWidth) * executionWidth
        )
        let threadgroups = MTLSize(
            width: (GPUStressEngine.elementCount + threadgroupWidth - 1) / threadgroupWidth,
            height: 1,
            depth: 1
        )
        let threadsPerThreadgroup = MTLSize(
            width: threadgroupWidth,
            height: 1,
            depth: 1
        )

        encoder.dispatchThreadgroups(
            threadgroups,
            threadsPerThreadgroup: threadsPerThreadgroup
        )
        encoder.endEncoding()

        commandBuffer.label = "PowerMonster GPU Stress \(sequence)"
        let inFlightSemaphore = self.inFlightSemaphore
        commandBuffer.addCompletedHandler { [weak self] completedBuffer in
            defer {
                completion?()
                inFlightSemaphore.signal()
            }

            self?.handleCompletion(
                completedBuffer,
                generation: runGeneration
            )
        }

        // Check cancellation once more immediately before committing. Work
        // committed concurrently with stop() is deliberately short and bounded.
        guard isCurrentRun(runGeneration) else {
            inFlightSemaphore.signal()
            return false
        }

        commandBuffer.commit()
        return true
    }

    private func handleCompletion(
        _ commandBuffer: MTLCommandBuffer,
        generation runGeneration: UInt64
    ) {
        if commandBuffer.status == .error {
            let detail = commandBuffer.error?.localizedDescription
                ?? "Metal reported an unknown command-buffer error."
            recordFailure(.commandBufferFailed(detail), generation: runGeneration)
            return
        }

        stateCondition.lock()
        if generation == runGeneration {
            _completedCommandBuffers += 1
        }
        stateCondition.unlock()
    }

    private func recordFailure(
        _ error: GPUStressError,
        generation runGeneration: UInt64
    ) {
        stateCondition.lock()
        if generation == runGeneration {
            _lastError = error
            _isRunning = false
            generation &+= 1
            stateCondition.broadcast()
        }
        stateCondition.unlock()
    }

    private func setLastError(_ error: GPUStressError) {
        stateCondition.lock()
        _lastError = error
        stateCondition.unlock()
    }

    private func isCurrentRun(_ runGeneration: UInt64) -> Bool {
        withStateLock {
            _isRunning && generation == runGeneration
        }
    }

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateCondition.lock()
        defer { stateCondition.unlock() }
        return body()
    }
}
