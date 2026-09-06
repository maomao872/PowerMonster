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
            "Metal is unavailable on this device."
        case .commandQueueCreationFailed:
            "Unable to create a Metal command queue."
        case .shaderLibraryUnavailable:
            "Unable to load the app's Metal shader library."
        case .shaderFunctionUnavailable(let name):
            "The Metal shader function \"\(name)\" is unavailable."
        case .pipelineCreationFailed(let detail):
            "Unable to create the GPU stress pipeline: \(detail)"
        case .resourceAllocationFailed:
            "Unable to allocate private GPU stress buffers."
        case .alreadyRunning:
            "GPU stress is already running."
        case .commandBufferCreationFailed:
            "Unable to create a Metal command buffer."
        case .commandEncoderCreationFailed:
            "Unable to create a Metal compute encoder."
        case .commandBufferFailed(let detail):
            "A Metal command buffer failed: \(detail)"
        }
    }
}

/// Keeps three bounded Metal compute dispatches in flight to sustain GPU load.
///
/// Metal cannot cancel committed work. A generation token prevents stale
/// completions from affecting a later run, and each dispatch is short enough
/// for Stop and thermal cutoffs to take effect promptly on mobile hardware.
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
    #if os(macOS)
    private static let elementCount = 1 << 20
    private static let iterationsPerThread: UInt32 = 128
    #else
    private static let elementCount = 1 << 19
    private static let iterationsPerThread: UInt32 = 160
    #endif
    private static let preferredThreadsPerThreadgroup = 256
    private static let permitPollInterval = DispatchTimeInterval.milliseconds(40)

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

    private let commandQueue: MTLCommandQueue?
    private let pipelineState: MTLComputePipelineState?
    private let outputBuffers: [MTLBuffer]
    private let initializationError: GPUStressError?

    private let submissionQueue = DispatchQueue(
        label: "local.edwin.PowerMonster.gpu-submission",
        qos: .userInitiated
    )
    private let inFlightSemaphore = DispatchSemaphore(
        value: GPUStressEngine.maximumInFlightCommandBuffers
    )

    private let stateCondition = NSCondition()
    private var _isRunning = false
    private var _completedCommandBuffers: UInt64 = 0
    private var _lastError: GPUStressError?
    private var generation: UInt64 = 0

    init() {
        let device = MTLCreateSystemDefaultDevice()
        var queue: MTLCommandQueue?
        var pipeline: MTLComputePipelineState?
        var buffers: [MTLBuffer] = []
        var setupError: GPUStressError?

        if let device {
            queue = device.makeCommandQueue()
            queue?.label = "PowerMonster GPU Stress Queue"
            if queue == nil {
                setupError = .commandQueueCreationFailed
            }

            if setupError == nil {
                guard let library = device.makeDefaultLibrary() else {
                    commandQueue = queue
                    pipelineState = nil
                    outputBuffers = []
                    initializationError = .shaderLibraryUnavailable
                    isAvailable = false
                    deviceName = device.name
                    return
                }

                guard let function = library.makeFunction(name: Self.kernelFunctionName) else {
                    commandQueue = queue
                    pipelineState = nil
                    outputBuffers = []
                    initializationError = .shaderFunctionUnavailable(Self.kernelFunctionName)
                    isAvailable = false
                    deviceName = device.name
                    return
                }

                do {
                    pipeline = try device.makeComputePipelineState(function: function)
                } catch {
                    setupError = .pipelineCreationFailed(error.localizedDescription)
                }
            }

            if setupError == nil, pipeline != nil {
                let length = Self.elementCount * MemoryLayout<SIMD4<Float>>.stride
                for index in 0..<Self.maximumInFlightCommandBuffers {
                    guard let buffer = device.makeBuffer(
                        length: length,
                        options: .storageModePrivate
                    ) else {
                        buffers.removeAll()
                        setupError = .resourceAllocationFailed
                        break
                    }
                    buffer.label = "PowerMonster GPU Output \(index)"
                    buffers.append(buffer)
                }
            }
        } else {
            setupError = .metalUnavailable
        }

        commandQueue = queue
        pipelineState = pipeline
        outputBuffers = buffers
        initializationError = setupError
        isAvailable = setupError == nil
            && queue != nil
            && pipeline != nil
            && buffers.count == Self.maximumInFlightCommandBuffers
        deviceName = device?.name ?? "Metal unavailable"
    }

    deinit {
        stop()
    }

    func start() throws {
        guard isAvailable,
              commandQueue != nil,
              pipelineState != nil,
              outputBuffers.count == Self.maximumInFlightCommandBuffers else {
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

        let reference = WeakEngineReference(self)
        submissionQueue.async {
            Self.runContinuous(reference: reference, generation: runGeneration)
        }
    }

    func stop() {
        stateCondition.lock()
        guard _isRunning else {
            stateCondition.unlock()
            return
        }
        _isRunning = false
        generation &+= 1
        stateCondition.broadcast()
        stateCondition.unlock()
    }

    private static func runContinuous(
        reference: WeakEngineReference,
        generation: UInt64
    ) {
        var sequence: UInt64 = 0
        while autoreleasepool(invoking: {
            submitNext(
                reference: reference,
                sequence: sequence,
                generation: generation
            )
        }) {
            sequence &+= 1
        }
    }

    private static func submitNext(
        reference: WeakEngineReference,
        sequence: UInt64,
        generation: UInt64
    ) -> Bool {
        guard let engine = reference.engine,
              engine.isCurrentRun(generation),
              engine.acquirePermit(generation: generation) else {
            return false
        }
        return engine.submitCommandBuffer(sequence: sequence, generation: generation)
    }

    private func acquirePermit(generation runGeneration: UInt64) -> Bool {
        while isCurrentRun(runGeneration) {
            if inFlightSemaphore.wait(timeout: .now() + Self.permitPollInterval) == .success {
                guard isCurrentRun(runGeneration) else {
                    inFlightSemaphore.signal()
                    return false
                }
                return true
            }
        }
        return false
    }

    /// The caller owns one in-flight semaphore permit.
    private func submitCommandBuffer(
        sequence: UInt64,
        generation runGeneration: UInt64
    ) -> Bool {
        guard isCurrentRun(runGeneration) else {
            inFlightSemaphore.signal()
            return false
        }

        guard let commandQueue, let pipelineState else {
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

        let output = outputBuffers[Int(sequence % UInt64(outputBuffers.count))]
        var parameters = KernelParameters(
            iterations: Self.iterationsPerThread,
            seed: UInt32(truncatingIfNeeded: sequence) &* 747_796_405 &+ 2_891_336_453,
            elementCount: UInt32(Self.elementCount)
        )

        encoder.label = "PowerMonster ALU Stress"
        encoder.setComputePipelineState(pipelineState)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.setBytes(
            &parameters,
            length: MemoryLayout<KernelParameters>.stride,
            index: 1
        )

        let executionWidth = pipelineState.threadExecutionWidth
        let preferredWidth = min(
            Self.preferredThreadsPerThreadgroup,
            pipelineState.maxTotalThreadsPerThreadgroup
        )
        let threadgroupWidth = max(
            executionWidth,
            (preferredWidth / executionWidth) * executionWidth
        )
        let threadgroupCount = MTLSize(
            width: (Self.elementCount + threadgroupWidth - 1) / threadgroupWidth,
            height: 1,
            depth: 1
        )
        let threadsPerThreadgroup = MTLSize(width: threadgroupWidth, height: 1, depth: 1)

        encoder.dispatchThreadgroups(
            threadgroupCount,
            threadsPerThreadgroup: threadsPerThreadgroup
        )
        encoder.endEncoding()

        commandBuffer.label = "PowerMonster GPU Stress \(sequence)"
        let semaphore = inFlightSemaphore
        commandBuffer.addCompletedHandler { [weak self] completedBuffer in
            defer { semaphore.signal() }
            self?.handleCompletion(completedBuffer, generation: runGeneration)
        }

        // Serialize the final check and commit with stop(). This closes the
        // lifecycle race where a command buffer could otherwise be committed
        // just after the app resigns active.
        stateCondition.lock()
        guard _isRunning && generation == runGeneration else {
            stateCondition.unlock()
            inFlightSemaphore.signal()
            return false
        }
        commandBuffer.commit()
        stateCondition.unlock()
        return true
    }

    private func handleCompletion(
        _ commandBuffer: MTLCommandBuffer,
        generation runGeneration: UInt64
    ) {
        if commandBuffer.status == .error {
            let detail = commandBuffer.error?.localizedDescription
                ?? "Metal reported an unknown error."
            recordFailure(.commandBufferFailed(detail), generation: runGeneration)
            return
        }

        stateCondition.lock()
        if generation == runGeneration {
            _completedCommandBuffers &+= 1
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
        withStateLock { _isRunning && generation == runGeneration }
    }

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateCondition.lock()
        defer { stateCondition.unlock() }
        return body()
    }
}
