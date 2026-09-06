import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: StressController

    var body: some View {
        VStack(spacing: 18) {
            header
            warning
            configuration
            systemOverview
            runProgress
            primaryAction

            Text("Maximum load will cause heat, fan noise, throttling, and reduced responsiveness. macOS remains in control of hardware power and thermal limits.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 600)
        }
        .padding(24)
        .frame(width: 720, height: 560)
        .background(
            LinearGradient(
                colors: [Color(nsColor: .windowBackgroundColor), Color.orange.opacity(0.045)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 2) {
                Text("PowerMonster")
                    .font(.title2.weight(.bold))
                Text("Local CPU + GPU stress utility")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Label(controller.statusMessage, systemImage: controller.isRunning ? "waveform.path.ecg" : "circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(controller.isRunning ? .orange : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.quaternary, in: Capsule())
        }
    }

    private var warning: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Save important work before starting. The Mac may become temporarily sluggish.")
                .font(.callout.weight(.medium))
            Spacer()
        }
        .padding(12)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        }
    }

    private var configuration: some View {
        GroupBox("Run configuration") {
            Grid(horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow(alignment: .firstTextBaseline) {
                    Text("Workload")
                        .foregroundStyle(.secondary)
                        .frame(width: 100, alignment: .leading)
                        .gridColumnAlignment(.leading)

                    Picker("Workload", selection: $controller.mode) {
                        ForEach(StressMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 270)
                    .disabled(controller.isRunning)
                    .gridColumnAlignment(.leading)
                }

                GridRow(alignment: .firstTextBaseline) {
                    Text("Duration limit")
                        .foregroundStyle(.secondary)
                        .frame(width: 100, alignment: .leading)

                    HStack(spacing: 10) {
                        TextField(
                            "Amount",
                            text: $controller.durationText
                        )
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 100)
                        .disabled(controller.isRunning)

                        Picker("Unit", selection: $controller.durationUnit) {
                            ForEach(StressDurationUnit.userSelectableCases) { unit in
                                Text(unit.title).tag(unit)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                        .disabled(controller.isRunning)
                    }
                    .frame(width: 270, alignment: .leading)
                }

                if let validationMessage = controller.durationValidationMessage {
                    GridRow {
                        Label(validationMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(width: 382, alignment: .trailing)
                            .gridCellColumns(2)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 5)
        }
    }

    private var systemOverview: some View {
        HStack(spacing: 10) {
            MetricCard(
                title: "CPU",
                value: "\(controller.logicalCPUCount) workers",
                detail: controller.isRunning && controller.mode.usesCPU ? "\(controller.cpuChunks.formatted()) chunks" : "All active cores",
                symbol: "cpu"
            )
            MetricCard(
                title: "GPU",
                value: controller.gpuName,
                detail: controller.isRunning && controller.mode.usesGPU ? "\(controller.gpuCommandBuffers.formatted()) buffers" : (controller.gpuAvailable ? "Metal ready" : "Unavailable"),
                symbol: "rectangle.3.group"
            )
            MetricCard(
                title: "THERMAL",
                value: controller.thermalLabel,
                detail: controller.lowPowerModeEnabled ? "Low Power Mode on" : "Power mode normal",
                symbol: controller.thermalSymbol,
                accent: thermalAccent
            )
        }
    }

    private var runProgress: some View {
        VStack(spacing: 8) {
            HStack {
                Text(controller.isRunning ? "Elapsed \(controller.elapsedText)" : "Run timer")
                    .font(.subheadline.monospacedDigit())
                Spacer()
                Text(controller.isRunning ? "\(controller.remainingText) remaining" : controller.configuredDurationText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: controller.progress)
                .tint(.orange)

            if let error = controller.errorMessage {
                Label(error, systemImage: "exclamationmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if controller.thermalState == .serious {
                Label("Serious thermal pressure: macOS is likely throttling performance.", systemImage: "thermometer.high")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if controller.lowPowerModeEnabled {
                Label("Low Power Mode may reduce the obtainable load.", systemImage: "leaf.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var primaryAction: some View {
        Button {
            controller.isRunning ? controller.stop() : controller.start()
        } label: {
            Label(
                controller.isRunning ? "Stop Load" : "Start Maximum Load",
                systemImage: controller.isRunning ? "stop.fill" : "bolt.fill"
            )
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
        }
        .buttonStyle(.borderedProminent)
        .tint(controller.isRunning ? .red : .orange)
        .controlSize(.large)
        .disabled(!controller.isRunning && !controller.durationIsValid)
        .keyboardShortcut(controller.isRunning ? "." : .return, modifiers: controller.isRunning ? [.command] : [])
    }

    private var thermalAccent: Color {
        switch controller.thermalState {
        case .nominal: .green
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        @unknown default: .secondary
        }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let detail: String
    let symbol: String
    var accent: Color = .orange

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: symbol)
                    .foregroundStyle(accent)
            }
            Text(value)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(detail)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
}

#Preview {
    ContentView()
        .environmentObject(StressController())
}
