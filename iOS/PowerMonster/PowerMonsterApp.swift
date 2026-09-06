import SwiftUI
import UIKit

@main
struct PowerMonsterApp: App {
    @StateObject private var controller = StressController()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selfTestStarted = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .onAppear {
                    startSelfTestIfRequested()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active {
                        controller.stopForSceneTransition()
                    }
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.willTerminateNotification
                    )
                ) { _ in
                    controller.stopForSceneTransition()
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification
                    )
                ) { _ in
                    controller.stopForMemoryPressure()
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: ProcessInfo.thermalStateDidChangeNotification
                    )
                ) { _ in
                    controller.refreshSystemState()
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: .NSProcessInfoPowerStateDidChange
                    )
                ) { _ in
                    controller.refreshSystemState()
                }
        }
    }

    /// Simulator-friendly engine smoke test. It is dormant during normal app
    /// use and intentionally does not attempt to terminate the iOS process.
    private func startSelfTestIfRequested() {
        guard CommandLine.arguments.contains("--self-test"), !selfTestStarted else {
            return
        }
        selfTestStarted = true

        Task { @MainActor in
            // Allow the scene to finish its transition to active before load.
            try? await Task.sleep(for: .milliseconds(350))
            var snapshots: [(cpu: UInt64, gpu: UInt64)] = []

            for _ in 0..<2 {
                controller.mode = .combined
                controller.durationText = "1.5"
                controller.durationUnit = .seconds
                controller.start()
                try? await Task.sleep(for: .seconds(2))
                snapshots.append((controller.cpuChunks, controller.gpuCommandBuffers))
                controller.stop()
                try? await Task.sleep(for: .milliseconds(150))
            }

            let passed = snapshots.count == 2
                && snapshots.allSatisfy { $0.cpu > 0 && $0.gpu > 0 }
                && !controller.isRunning

            print(
                "POWERMONSTER_SELF_TEST_\(passed ? "PASS" : "FAIL") "
                    + "run1=\(snapshots.first?.cpu ?? 0)/\(snapshots.first?.gpu ?? 0) "
                    + "run2=\(snapshots.last?.cpu ?? 0)/\(snapshots.last?.gpu ?? 0)"
            )

            controller.mode = .combined
            controller.durationText = "1"
            controller.durationUnit = .minutes
        }
    }
}
