import Combine
import Foundation
import Metal
import UIKit

@MainActor
final class StressController: ObservableObject {
    private static let maximumDurationSeconds: TimeInterval = 24 * 60 * 60

    @Published var mode: StressMode = .combined
    @Published var durationText = "1"
    @Published var durationUnit: StressDurationUnit = .minutes

    @Published private(set) var isRunning = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var thermalState = ProcessInfo.processInfo.thermalState
    @Published private(set) var lowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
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
    private let engineLifecycleLock = NSLock()
    private let monitorQueue = DispatchQueue(
        label: "local.edwin.PowerMonster.run-monitor",
        qos: .userInitiated
    )

    private var displayTimer: DispatchSourceTimer?
    private var runMonitor: DispatchSourceTimer?
    private var durationTimer: DispatchSourceTimer?
    private var runMonitorToken: RunMonitorToken?
    private var startedUptimeNanoseconds: UInt64?
    private var activeDurationSeconds: TimeInterval?
    private var lastMetricSample: (time: UInt64, cpu: UInt64, gpu: UInt64)?

    init() {
        gpuAvailable = gpuEngine.isAvailable
        gpuName = gpuEngine.deviceName
        refreshMetrics(calculateRates: false)
    }

    deinit {
        displayTimer?.cancel()
        runMonitorToken?.deactivate()
        runMonitor?.cancel()
        durationTimer?.cancel()
        cpuEngine.stop()
        gpuEngine.stop()
    }

    var progress: Double {
        guard let duration = displayedDurationSeconds, duration > 0 else { return 0 }
        return min(elapsed / duration, 1)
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
            .number.precision(.significantDigits(1...8))
        )
        return "\(amount) \(durationUnit.label(for: parsedDuration.amount))"
    }

    var durationIsValid: Bool { parsedDuration != nil }

    var durationValidationMessage: String? {
        durationIsValid ? nil : "Enter a value greater than zero, up to 24 hours."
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

    func usePreset(amount: Double, unit: StressDurationUnit) {
        guard !isRunning else { return }
        durationText = amount.formatted(.number.precision(.fractionLength(0...3)))
        durationUnit = unit
    }

    func start() {
        guard !isRunning else { return }
        errorMessage = nil
        thermalState = ProcessInfo.processInfo.thermalState
        lowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled

        guard let requestedDuration = configuredDurationSeconds else {
            errorMessage = durationValidationMessage
            statusMessage = "Invalid duration"
            return
        }
        if thermalState == .critical {
            errorMessage = "iOS reports critical thermal pressure. Let the device cool before starting."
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

        let loadStartedAt = DispatchTime.now().uptimeNanoseconds
        do {
            try startEngines()
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = "Unable to start"
            return
        }

        startedUptimeNanoseconds = loadStartedAt
        activeDurationSeconds = requestedDuration
        lastMetricSample = (time: loadStartedAt, cpu: 0, gpu: 0)
        isRunning = true
        statusMessage = "Maximum load active"
        UIApplication.shared.isIdleTimerDisabled = true

        startDisplayTimer()
        startRunMonitors(
            durationSeconds: requestedDuration,
            loadStartedAt: loadStartedAt,
            monitorGPU: mode.usesGPU
        )
        refreshMetrics(calculateRates: false)
    }

    func stop() {
        stop(message: "Stopped")
    }

    /// iOS may suspend foreground work as soon as the scene becomes inactive.
    /// Stop synchronously instead of pretending stress can continue in the background.
    func stopForSceneTransition() {
        guard isRunning else { return }
        errorMessage = "The run stopped when PowerMonster left the foreground."
        stop(message: "Foreground required")
    }

    func stopForMemoryPressure() {
        guard isRunning else { return }
        errorMessage = "The run stopped because iOS reported memory pressure."
        stop(message: "Memory safety stop")
    }

    func refreshSystemState() {
        thermalState = ProcessInfo.processInfo.thermalState
        lowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        if isRunning && thermalState == .critical {
            errorMessage = "The run stopped because iOS reported critical thermal pressure."
            stop(message: "Thermal safety stop")
        }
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

        elapsed = min(currentElapsed(), activeDurationSeconds ?? 0)
        refreshMetrics(calculateRates: false)
        cpuChunksPerSecond = 0
        gpuBuffersPerSecond = 0
        isRunning = false
        startedUptimeNanoseconds = nil
        activeDurationSeconds = nil
        lastMetricSample = nil
        UIApplication.shared.isIdleTimerDisabled = false
        statusMessage = message
    }

    private func startDisplayTimer() {
        displayTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .milliseconds(250),
            repeating: .milliseconds(250),
            leeway: .milliseconds(40)
        )
        timer.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.tick()
            }
        }
        displayTimer = timer
        timer.resume()
    }

    private func tick() {
        refreshMetrics(calculateRates: true)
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
        let lifecycleLock = engineLifecycleLock
        let healthTimer = DispatchSource.makeTimerSource(queue: monitorQueue)
        let deadlineTimer = DispatchSource.makeTimerSource(queue: monitorQueue)
        let durationNanoseconds = UInt64((durationSeconds * 1_000_000_000).rounded(.up))
        let deadline = DispatchTime(uptimeNanoseconds: loadStartedAt + durationNanoseconds)

        let endRun: @Sendable (RunEndReason) -> Void = { [weak self] reason in
            lifecycleLock.lock()
            let claimedStop = token.claimStop()
            if claimedStop {
                cpuEngine.stop()
                gpuEngine.stop()
            }
            lifecycleLock.unlock()
            guard claimedStop else { return }

            Task { @MainActor in
                self?.finishRun(reason: reason, monitorToken: token)
            }
        }

        healthTimer.schedule(
            deadline: .now() + .milliseconds(100),
            repeating: .milliseconds(100),
            leeway: .milliseconds(20)
        )
        healthTimer.setEventHandler {
            if ProcessInfo.processInfo.thermalState == .critical {
                endRun(.criticalThermalState)
            } else if monitorGPU, let gpuError = gpuEngine.lastError {
                endRun(.gpuError(gpuError))
            }
        }

        deadlineTimer.schedule(deadline: deadline, leeway: .milliseconds(1))
        deadlineTimer.setEventHandler {
            endRun(.durationReached)
        }

        runMonitorToken = token
        runMonitor = healthTimer
        durationTimer = deadlineTimer
        healthTimer.resume()
        deadlineTimer.resume()
    }

    private func startEngines() throws {
        engineLifecycleLock.lock()
        defer { engineLifecycleLock.unlock() }

        // Prime Metal before CPU workers occupy every core.
        if mode.usesGPU {
            try gpuEngine.start()
        }
        if mode.usesCPU {
            cpuEngine.start(workerCount: logicalCPUCount)
        }
    }

    private func finishRun(reason: RunEndReason, monitorToken: RunMonitorToken) {
        guard runMonitorToken === monitorToken else { return }

        switch reason {
        case .durationReached:
            stop(message: "Run complete")
        case .criticalThermalState:
            errorMessage = "The run stopped because iOS reported critical thermal pressure."
            stop(message: "Thermal safety stop")
        case .gpuError(let message):
            errorMessage = message
            stop(message: "GPU error")
        }
    }

    private var parsedDuration: (amount: Double, seconds: TimeInterval)? {
        let text = durationText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let amount = Double(text), amount.isFinite, amount > 0 else { return nil }
        let seconds = amount * durationUnit.secondsMultiplier
        guard seconds.isFinite,
              seconds > 0,
              seconds <= Self.maximumDurationSeconds else {
            return nil
        }
        return (amount, seconds)
    }

    private var configuredDurationSeconds: TimeInterval? { parsedDuration?.seconds }
    private var displayedDurationSeconds: TimeInterval? {
        activeDurationSeconds ?? configuredDurationSeconds
    }

    private func currentElapsed() -> TimeInterval {
        guard let startedUptimeNanoseconds else { return elapsed }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now >= startedUptimeNanoseconds else { return 0 }
        return Double(now - startedUptimeNanoseconds) / 1_000_000_000
    }

    private func refreshMetrics(calculateRates: Bool) {
        let now = DispatchTime.now().uptimeNanoseconds
        // Engines retain their last counter after stop. Ignore the engine not
        // selected for this run so a prior mode cannot leak stale telemetry.
        let latestCPU = mode.usesCPU ? cpuEngine.completedChunks : 0
        let latestGPU = mode.usesGPU ? gpuEngine.completedCommandBuffers : 0

        if calculateRates,
           let previous = lastMetricSample,
           now > previous.time {
            let interval = Double(now - previous.time) / 1_000_000_000
            cpuChunksPerSecond = Double(latestCPU &- previous.cpu) / interval
            gpuBuffersPerSecond = Double(latestGPU &- previous.gpu) / interval
        }

        cpuChunks = latestCPU
        gpuCommandBuffers = latestGPU
        thermalState = ProcessInfo.processInfo.thermalState
        lowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        if isRunning {
            lastMetricSample = (time: now, cpu: latestCPU, gpu: latestGPU)
        }
    }

    private static func formatTime(_ interval: TimeInterval) -> String {
        let normalized = max(0, interval)
        if normalized > 0, normalized < 1 {
            return normalized.formatted(
                .number.precision(.fractionLength(1...2))
            ) + "s"
        }

        let seconds = Int(normalized.rounded(.down))
        if seconds >= 3_600 {
            return "\(padded(seconds / 3_600)):\(padded((seconds / 60) % 60)):\(padded(seconds % 60))"
        }
        return "\(padded(seconds / 60)):\(padded(seconds % 60))"
    }

    private static func padded(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
