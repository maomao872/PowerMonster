import Foundation

enum RunEndReason: Sendable {
    case durationReached
    case criticalThermalState
    case gpuError(String)
}

/// A cancelled monitor can already have an event in flight. This token makes
/// stopping one-shot and prevents an old monitor from touching a restarted run.
final class RunMonitorToken: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true

    func deactivate() {
        lock.lock()
        active = false
        lock.unlock()
    }

    func claimStop() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard active else { return false }
        active = false
        return true
    }
}

enum StressMode: String, CaseIterable, Identifiable {
    case combined
    case cpuOnly
    case gpuOnly

    var id: Self { self }

    var title: String {
        switch self {
        case .combined: "CPU + GPU"
        case .cpuOnly:
            #if os(macOS)
            "CPU Only"
            #else
            "CPU"
            #endif
        case .gpuOnly:
            #if os(macOS)
            "GPU Only"
            #else
            "GPU"
            #endif
        }
    }

    var usesCPU: Bool { self != .gpuOnly }
    var usesGPU: Bool { self != .cpuOnly }
}

enum StressDurationUnit: String, CaseIterable, Identifiable {
    static let userSelectableCases: [Self] = [.minutes, .hours]

    case seconds
    case minutes
    case hours

    var id: Self { self }

    var title: String {
        switch self {
        case .seconds: "Seconds"
        case .minutes: "Minutes"
        case .hours: "Hours"
        }
    }

    var shortTitle: String {
        switch self {
        case .seconds: "sec"
        case .minutes: "min"
        case .hours: "hr"
        }
    }

    var secondsMultiplier: TimeInterval {
        switch self {
        case .seconds: 1
        case .minutes: 60
        case .hours: 3_600
        }
    }

    func label(for amount: Double) -> String {
        let singular = abs(amount - 1) < .ulpOfOne
        return switch self {
        case .seconds: singular ? "second" : "seconds"
        case .minutes: singular ? "minute" : "minutes"
        case .hours: singular ? "hour" : "hours"
        }
    }
}
