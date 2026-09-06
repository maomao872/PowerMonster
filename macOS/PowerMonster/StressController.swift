import Foundation
import Metal

private final class ProcessActivityToken: @unchecked Sendable {
    let value: NSObjectProtocol

    init(_ value: NSObjectProtocol) {
        self.value = value
    }
}

@MainActor
final class StressController: ObservableObject {
    private static let maximumDurationSeconds: TimeInterval = 100 * 365.25 * 24 * 60 * 60

    @Published var mode: StressMode = .combined
    @Published var durationText = "1"
    @Published var durationUnit: StressDurationUnit = .minutes

    @Published private(set) var isRunning = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var thermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var cpuChunks: UInt64 = 0
    @Published private(set) var gpuCommandBuffers: UInt64 = 0
    @Published private(set) var cpuChunksPerSecond: Double = 0
    @Published private(set) var gpuBuffersPerSecond: Double = 0
    @Published private(set) var statusMessage = "Ready"
    @Published private(set) var errorMessage: String?

    let logicalCPUCount = ProcessInfo.processInfo.activeProcessorCount
    let gpuName: String
    let gpuAvailable: Bool

    private let cpuEngine = CPUStressEngine()
    private let gpuEngine = GPUStressEngine()
    private var displayTimer: DispatchSourceTimer?
    private var runMonitor: DispatchSourceTimer?
    private var durationTimer: DispatchSourceTimer?
    private var runMonitorToken: RunMonitorToken?
    private let runMonitorQueue = DispatchQueue(
        label: "com.powermonster.run-monitor",
        qos: .userInitiated
    )
    private let engineLifecycleLock = NSLock()
    private var startedUptimeNanoseconds: UInt64?
    private var activeDurationSeconds: TimeInterval?
    private var activityToken: ProcessActivityToken?
    private var lastMetricSample: (time: UInt64, cpu: UInt64, gpu: UInt64)?

    init() {
        gpuAvailable = gpuEngine.isAvailable
        gpuName = gpuEngine.deviceName
        refreshMetrics()
    }

    deinit {
        displayTimer?.cancel()
        runMonitorToken?.deactivate()
        runMonitor?.cancel()
        durationTimer?.cancel()
        cpuEngine.stop()
        gpuEngine.stop()

        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken.value)
        }
    }

    var progress: Double {
        guard let durationSeconds = displayedDurationSeconds,
              durationSeconds > 0 else {
            return 0
        }
        return min(elapsed / durationSeconds, 1)
    }

    var remainingText: String {
        let remaining = max(0, (displayedDurationSeconds ?? 0) - elapsed)
        return Self.formatTime(remaining)
    }

    var elapsedText: String {
        Self.formatTime(elapsed)
    }

    var configuredDurationText: String {
        guard let parsedDuration else { return "Invalid duration" }

        let amount = parsedDuration.amount.formatted(
            .number.precision(.significantDigits(1...12))
        )
        return "\(amount) \(durationUnit.label(for: parsedDuration.amount))"
    }

    var durationIsValid: Bool {
        parsedDuration != nil
    }

    var durationValidationMessage: String? {
        durationIsValid
            ? nil
            : "Enter a finite duration greater than zero and no longer than 100 years."
    }

    var thermalLabel: String {
        switch thermalState {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }

    var thermalSymbol: String {
        switch thermalState {
        case .nominal: "thermometer.low"
        case .fair: "thermometer.medium"
        case .serious, .critical: "thermometer.high"
        @unknown default: "thermometer.medium"
        }
    }

    var lowPowerModeEnabled: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func usePreset(amount: Double, unit: StressDurationUnit) {
        guard !isRunning else { return }
        durationText = amount.formatted(.number.precision(.fractionLength(0...3)))
        durationUnit = unit
    }

    func start() {
        guard !isRunning else { return }
        errorMessage = nil
        thermalState = ProcessInfo.processInfo.thermalState

        guard let requestedDurationSeconds = configuredDurationSeconds else {
            errorMessage = durationValidationMessage
            statusMessage = "Invalid duration"
            return
        }

        if thermalState == .critical {
            errorMessage = "macOS is reporting critical thermal pressure. Let the Mac cool before starting."
            statusMessage = "Cooling required"
            return
        }

        if mode.usesGPU && !gpuAvailable {
            errorMessage = "No compatible Metal GPU is available."
            statusMessage = "Unable to start"
            return
        }

        elapsed = 0
        cpuChunks = 0
        gpuCommandBuffers = 0
        cpuChunksPerSecond = 0
        gpuBuffersPerSecond = 0
        lastMetricSample = nil

        let loadStartedAt = DispatchTime.now().uptimeNanoseconds
        do {
            try startEngines()
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = "Unable to start"
            return
        }

        activityToken = ProcessActivityToken(
            ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled],
                reason: "User-requested CPU and GPU stress test"
            )
        )
        startedUptimeNanoseconds = loadStartedAt
        activeDurationSeconds = requestedDurationSeconds
        isRunning = true
        statusMessage = "Maximum load active"

        displayTimer?.cancel()
        let displayTimer = DispatchSource.makeTimerSource(queue: .main)
        displayTimer.schedule(
            deadline: .now() + .milliseconds(250),
            repeating: .milliseconds(250),
            leeway: .milliseconds(50)
        )
        displayTimer.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.tick()
            }
        }
        self.displayTimer = displayTimer
        displayTimer.resume()

        startRunMonitors(
            durationSeconds: requestedDurationSeconds,
            loadStartedAt: loadStartedAt,
            monitorGPU: mode.usesGPU
        )
        refreshMetrics()
    }

    func stop() {
        stop(message: "Stopped")
    }

    private func stop(message: String) {
        guard isRunning || cpuEngine.isRunning || gpuEngine.isRunning else { return }

        displayTimer?.cancel()
        displayTimer = nil
        engineLifecycleLock.lock()
        runMonitorToken?.deactivate()
        cpuEngine.stop()
        gpuEngine.stop()
        engineLifecycleLock.unlock()

        runMonitorToken = nil
        runMonitor?.cancel()
        runMonitor = nil
        durationTimer?.cancel()
        durationTimer = nil

        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken.value)
            self.activityToken = nil
        }

        elapsed = min(currentElapsed(), activeDurationSeconds ?? 0)
        refreshMetrics()
        isRunning = false
        startedUptimeNanoseconds = nil
        activeDurationSeconds = nil
        statusMessage = message
    }

    private func tick() {
        refreshMetrics()
        elapsed = min(currentElapsed(), activeDurationSeconds ?? 0)
    }

    private func startRunMonitors(
        durationSeconds: TimeInterval,
        loadStartedAt: UInt64,
        monitorGPU: Bool
    ) {
        runMonitorToken?.deactivate()
        runMonitor?.cancel()
        durationTimer?.cancel()

        let token = RunMonitorToken()
        let cpuEngine = self.cpuEngine
        let gpuEngine = self.gpuEngine
        let engineLifecycleLock = self.engineLifecycleLock
        let monitor = DispatchSource.makeTimerSource(queue: runMonitorQueue)
        let deadlineTimer = DispatchSource.makeTimerSource(queue: runMonitorQueue)
        let durationNanoseconds = UInt64(
            (durationSeconds * 1_000_000_000).rounded(.up)
        )
        let deadline = DispatchTime(
            uptimeNanoseconds: loadStartedAt + durationNanoseconds
        )

        let stopRun: @Sendable (RunEndReason) -> Void = { [weak self] reason in
            // Stop the engines on the monitor queue first. UI delivery can be
            // delayed while the main run loop is tracking a menu or window.
            // Serializing this with manual Stop prevents a stale monitor from
            // stopping engines belonging to a newly started run.
            engineLifecycleLock.lock()
            let claimedStop = token.claimStop()
            if claimedStop {
                cpuEngine.stop()
                gpuEngine.stop()
            }
            engineLifecycleLock.unlock()

            guard claimedStop else { return }

            Task { @MainActor in
                self?.finishRun(reason: reason, monitorToken: token)
            }
        }

        monitor.schedule(
            deadline: .now() + .milliseconds(100),
            repeating: .milliseconds(100),
            leeway: .milliseconds(25)
        )
        monitor.setEventHandler {
            if ProcessInfo.processInfo.thermalState == .critical {
                stopRun(.criticalThermalState)
            } else if monitorGPU, let gpuError = gpuEngine.lastError {
                stopRun(.gpuError(gpuError))
            }
        }

        deadlineTimer.schedule(deadline: deadline, leeway: .milliseconds(1))
        deadlineTimer.setEventHandler {
            stopRun(.durationReached)
        }

        runMonitorToken = token
        runMonitor = monitor
        durationTimer = deadlineTimer
        monitor.resume()
        deadlineTimer.resume()
    }

    private func startEngines() throws {
        engineLifecycleLock.lock()
        defer { engineLifecycleLock.unlock() }

        if mode.usesCPU {
            cpuEngine.start(workerCount: logicalCPUCount)
        }

        do {
            if mode.usesGPU {
                try gpuEngine.start()
            }
        } catch {
            cpuEngine.stop()
            throw error
        }
    }

    private func finishRun(
        reason: RunEndReason,
        monitorToken: RunMonitorToken
    ) {
        guard runMonitorToken === monitorToken else { return }

        switch reason {
        case .durationReached:
            stop(message: "Run complete")
        case .criticalThermalState:
            errorMessage = "The run was stopped because macOS reported critical thermal pressure."
            stop(message: "Thermal safety stop")
        case .gpuError(let message):
            errorMessage = message
            stop(message: "GPU error")
        }
    }

    private func currentElapsed() -> TimeInterval {
        guard let startedUptimeNanoseconds else { return elapsed }

        return Self.elapsedSeconds(since: startedUptimeNanoseconds)
    }

    private var parsedDuration: (amount: Double, seconds: TimeInterval)? {
        let trimmedText = durationText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(trimmedText), amount.isFinite, amount > 0 else {
            return nil
        }

        let seconds = amount * durationUnit.secondsMultiplier
        guard seconds.isFinite,
              seconds > 0,
              seconds <= Self.maximumDurationSeconds else {
            return nil
        }
        return (amount, seconds)
    }

    private var configuredDurationSeconds: TimeInterval? {
        parsedDuration?.seconds
    }

    private var displayedDurationSeconds: TimeInterval? {
        activeDurationSeconds ?? configuredDurationSeconds
    }

    private static func elapsedSeconds(since start: UInt64) -> TimeInterval {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now >= start else { return 0 }
        return Double(now - start) / 1_000_000_000
    }

    private func refreshMetrics() {
        let now = DispatchTime.now().uptimeNanoseconds
        let latestCPU = mode.usesCPU ? cpuEngine.completedChunks : 0
        let latestGPU = mode.usesGPU ? gpuEngine.completedCommandBuffers : 0
        if isRunning, let previous = lastMetricSample, now > previous.time {
            let interval = Double(now - previous.time) / 1_000_000_000
            cpuChunksPerSecond = Double(latestCPU >= previous.cpu ? latestCPU - previous.cpu : 0) / interval
            gpuBuffersPerSecond = Double(latestGPU >= previous.gpu ? latestGPU - previous.gpu : 0) / interval
        }
        if isRunning {
            lastMetricSample = (time: now, cpu: latestCPU, gpu: latestGPU)
        }
        thermalState = ProcessInfo.processInfo.thermalState
        cpuChunks = latestCPU
        gpuCommandBuffers = latestGPU
    }

    private static func formatTime(_ interval: TimeInterval) -> String {
        let normalizedInterval = max(0, interval)
        if normalizedInterval > 0, normalizedInterval < 1 {
            let value = normalizedInterval.formatted(
                .number.precision(.fractionLength(1...3))
            )
            return "\(value)s"
        }

        let roundedSeconds = normalizedInterval.rounded(.down)
        guard let seconds = Int(exactly: roundedSeconds) else { return "Very long" }

        if seconds >= 3_600 {
            return "\(padded(seconds / 3_600)):\(padded((seconds / 60) % 60)):\(padded(seconds % 60))"
        }
        return "\(padded(seconds / 60)):\(padded(seconds % 60))"
    }

    private static func padded(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
