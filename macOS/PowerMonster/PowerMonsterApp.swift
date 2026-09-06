import AppKit
import SwiftUI

@main
struct PowerMonsterApp: App {
    @StateObject private var controller = StressController()
    @State private var selfTestStarted = false

    var body: some Scene {
        Window("PowerMonster", id: "main") {
            ContentView()
                .environmentObject(controller)
                .onDisappear {
                    controller.stop()
                }
                .onAppear {
                    startSelfTestIfRequested()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    controller.stop()
                }
        }
        .defaultSize(width: 720, height: 860)
        .windowResizability(.contentSize)
        .commands {
            CommandMenu("Stress Test") {
                if controller.isRunning {
                    Button("Stop") {
                        controller.stop()
                    }
                    .keyboardShortcut(".", modifiers: [.command])
                } else {
                    Button("Start") {
                        controller.start()
                    }
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(!controller.durationIsValid)
                }
            }
        }
    }

    private func startSelfTestIfRequested() {
        guard CommandLine.arguments.contains("--self-test"), !selfTestStarted else {
            return
        }
        selfTestStarted = true

        Task { @MainActor in
            controller.mode = .combined
            var snapshots: [(cpu: UInt64, gpu: UInt64)] = []

            for _ in 0..<2 {
                controller.start()
                try? await Task.sleep(for: .milliseconds(1_500))
                controller.stop()
                snapshots.append((controller.cpuChunks, controller.gpuCommandBuffers))
                try? await Task.sleep(for: .milliseconds(200))
            }

            controller.durationText = "0"
            controller.durationUnit = .seconds
            controller.start()
            let zeroRejected = !controller.isRunning
                && controller.statusMessage == "Invalid duration"

            controller.durationText = "not-a-number"
            controller.start()
            let nonFiniteRejected = !controller.isRunning
                && controller.statusMessage == "Invalid duration"

            controller.durationText = "0.25"
            controller.durationUnit = .seconds
            controller.start()
            // Prove the active run uses its captured limit, not later edits.
            controller.durationText = "30"
            try? await Task.sleep(for: .milliseconds(700))
            let timedRunPassed = !controller.isRunning
                && controller.statusMessage == "Run complete"
                && controller.cpuChunks > 0
                && controller.gpuCommandBuffers > 0

            let passed = snapshots.count == 2
                && snapshots.allSatisfy { $0.cpu > 0 && $0.gpu > 0 }
                && timedRunPassed
                && zeroRejected
                && nonFiniteRejected
            let marker = passed ? "PASS" : "FAIL"
            print(
                "POWERMONSTER_SELF_TEST_\(marker) "
                    + "run1=\(snapshots.first?.cpu ?? 0)/\(snapshots.first?.gpu ?? 0) "
                    + "run2=\(snapshots.last?.cpu ?? 0)/\(snapshots.last?.gpu ?? 0) "
                    + "arbitraryDuration=\(timedRunPassed) "
                    + "invalidRejected=\(zeroRejected && nonFiniteRejected)"
            )
            fflush(stdout)
            NSApplication.shared.terminate(nil)
        }
    }
}
