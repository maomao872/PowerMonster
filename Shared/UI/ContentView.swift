import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var controller: StressController
    @FocusState private var durationFieldFocused: Bool

    private let presets = [
        DurationPreset(label: "30 sec", amount: 30, unit: .seconds),
        DurationPreset(label: "1 min", amount: 1, unit: .minutes),
        DurationPreset(label: "5 min", amount: 5, unit: .minutes),
        DurationPreset(label: "15 min", amount: 15, unit: .minutes)
    ]

    var body: some View {
        ZStack {
            Surface.background
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    header
                    warningCard
                    configurationCard
                    metricsGrid
                    progressCard
                    systemMessage
                    footnote
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actionBar
        }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    durationFieldFocused = false
                }
            }
        }
        #endif
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
        .tint(.orange)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                brand
                Spacer(minLength: 12)
                statusBadge
            }

            VStack(alignment: .leading, spacing: 12) {
                brand
                statusBadge
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var brand: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.orange, Color(red: 1, green: 0.22, blue: 0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "bolt.fill")
                    .font(.system(size: 25, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 1) {
                Text("PowerMonster")
                    .font(.title2.weight(.black))
                Text("CPU + GPU STRESS LAB")
                    .font(.caption2.weight(.bold))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(controller.isRunning ? Color.orange : Color.secondary.opacity(0.65))
                .frame(width: 8, height: 8)
                .shadow(
                    color: controller.isRunning ? Color.orange.opacity(0.7) : .clear,
                    radius: 5
                )
            Text(controller.statusMessage)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.primary.opacity(0.07))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(controller.statusMessage)")
    }

    private var warningCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Expect rapid heating")
                    .font(.subheadline.weight(.bold))
                Text(heatWarning)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.orange.opacity(0.24))
        }
    }

    private var configurationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                Label("Run configuration", systemImage: "slider.horizontal.3")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 8) {
                    Text("WORKLOAD")
                        .sectionLabel()
                    Picker("Workload", selection: $controller.mode) {
                        ForEach(StressMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 9) {
                    Text("QUICK DURATION")
                        .sectionLabel()
                    HStack(spacing: 7) {
                        ForEach(presets) { preset in
                            Button(preset.label) {
                                controller.usePreset(
                                    amount: preset.amount,
                                    unit: preset.unit
                                )
                            }
                            .buttonStyle(PresetButtonStyle(isSelected: isSelected(preset)))
                            .accessibilityAddTraits(isSelected(preset) ? [.isSelected] : [])
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("CUSTOM DURATION")
                        .sectionLabel()
                    HStack(spacing: 10) {
                        TextField("Amount", text: $controller.durationText)
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                            .textFieldStyle(.plain)
                            .font(.body.monospacedDigit())
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(
                                Surface.control,
                                in: RoundedRectangle(cornerRadius: 11)
                            )
                            .focused($durationFieldFocused)
                            .accessibilityLabel("Duration amount")

                        Picker("Unit", selection: $controller.durationUnit) {
                            ForEach(StressDurationUnit.allCases) { unit in
                                Text(unit.title).tag(unit)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 8)
                        .frame(minWidth: 112, minHeight: 44)
                        .background(
                            Surface.control,
                            in: RoundedRectangle(cornerRadius: 11)
                        )
                    }

                    if let validation = controller.durationValidationMessage {
                        Label(validation, systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .disabled(controller.isRunning)
        .opacity(controller.isRunning ? 0.72 : 1)
    }

    private var metricsGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())],
            spacing: 10
        ) {
            MetricCard(
                title: "CPU",
                value: "\(controller.logicalCPUCount) workers",
                detail: cpuDetail,
                symbol: "cpu",
                accent: .orange,
                active: controller.isRunning && controller.mode.usesCPU
            )
            MetricCard(
                title: "GPU",
                value: controller.gpuName,
                detail: gpuDetail,
                symbol: "square.stack.3d.up.fill",
                accent: .purple,
                active: controller.isRunning && controller.mode.usesGPU
            )
            MetricCard(
                title: "THERMAL",
                value: controller.thermalLabel,
                detail: thermalDetail,
                symbol: controller.thermalSymbol,
                accent: thermalColor,
                active: controller.thermalState != .nominal
            )
            MetricCard(
                title: "POWER",
                value: controller.lowPowerModeEnabled ? "Low Power" : "Normal",
                detail: controller.lowPowerModeEnabled ? "Peak load may be limited" : "Full mode available",
                symbol: controller.lowPowerModeEnabled ? "leaf.fill" : "battery.100percent",
                accent: controller.lowPowerModeEnabled ? .yellow : .green,
                active: controller.lowPowerModeEnabled
            )
        }
    }

    private var progressCard: some View {
        Card {
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(controller.isRunning ? "ELAPSED" : "RUN TIMER")
                            .sectionLabel()
                        Text(controller.elapsedText)
                            .font(.title2.monospacedDigit().weight(.bold))
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(controller.isRunning ? "REMAINING" : "DURATION")
                            .sectionLabel()
                        Text(
                            controller.isRunning
                                ? controller.remainingText
                                : controller.configuredDurationText
                        )
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    }
                }

                ProgressView(value: controller.progress)
                    .tint(.orange)
                    .scaleEffect(x: 1, y: 1.7)
                    .accessibilityLabel("Run progress")
                    .accessibilityValue("\(Int(controller.progress * 100)) percent")
            }
        }
    }

    @ViewBuilder
    private var systemMessage: some View {
        if let error = controller.errorMessage {
            MessageRow(text: error, symbol: "exclamationmark.octagon.fill", color: .red)
        } else if controller.thermalState == .serious {
            MessageRow(
                text: "Serious thermal pressure: the system is likely throttling CPU and GPU clocks.",
                symbol: "thermometer.high",
                color: .orange
            )
        } else if controller.lowPowerModeEnabled {
            MessageRow(
                text: "Low Power Mode can reduce the load this app can achieve.",
                symbol: "leaf.fill",
                color: .yellow
            )
        }
    }

    private var footnote: some View {
        Text("PowerMonster uses public APIs only. The operating system controls clocks, power limits, scheduling, and thermal throttling; combined mode is therefore a best-effort maximum load.")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
    }

    private var actionBar: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                durationFieldFocused = false
                controller.isRunning ? controller.stop() : controller.start()
            } label: {
                Label(
                    controller.isRunning ? "Stop Load" : "Start Maximum Load",
                    systemImage: controller.isRunning ? "stop.fill" : "bolt.fill"
                )
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: 680)
                .frame(height: 54)
                .background(
                    controller.isRunning ? Color.red : Color.orange,
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
                .shadow(
                    color: (controller.isRunning ? Color.red : Color.orange).opacity(0.24),
                    radius: 10,
                    y: 4
                )
            }
            .buttonStyle(.plain)
            .disabled(!controller.isRunning && !controller.durationIsValid)
            .opacity(!controller.isRunning && !controller.durationIsValid ? 0.45 : 1)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(.regularMaterial)
    }

    private var cpuDetail: String {
        if controller.isRunning && controller.mode.usesCPU {
            return "\(controller.cpuChunksPerSecond.formatted(.number.precision(.fractionLength(0...1)))) chunks/s"
        }
        return controller.mode.usesCPU ? "All active processors" : "Not selected"
    }

    private var gpuDetail: String {
        if !controller.gpuAvailable { return "Metal unavailable" }
        if controller.isRunning && controller.mode.usesGPU {
            return "\(controller.gpuBuffersPerSecond.formatted(.number.precision(.fractionLength(0...1)))) buffers/s"
        }
        return controller.mode.usesGPU ? "Metal compute ready" : "Not selected"
    }

    private var thermalDetail: String {
        switch controller.thermalState {
        case .nominal: "No thermal pressure"
        case .fair: "Some pressure reported"
        case .serious: "Performance throttling"
        case .critical: "Automatic stop required"
        @unknown default: "State unavailable"
        }
    }

    private var thermalColor: Color {
        switch controller.thermalState {
        case .nominal: .green
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        @unknown default: .secondary
        }
    }

    private func isSelected(_ preset: DurationPreset) -> Bool {
        let amount = Double(controller.durationText)
            ?? (try? Double(controller.durationText, format: .number))
        guard let amount else { return false }
        return abs(amount * controller.durationUnit.secondsMultiplier
            - preset.amount * preset.unit.secondsMultiplier) < 0.000_001
    }

    private var heatWarning: String {
        #if os(macOS)
        "Save important work and keep the Mac ventilated. Expect heat, fan noise, and reduced responsiveness. Performance will throttle as temperatures rise."
        #else
        "Remove the case, connect power if needed, and keep the device ventilated. Performance will throttle as temperatures rise."
        #endif
    }
}

/// Native semantic colors keep the shared layout readable in either appearance.
private enum Surface {
    #if os(macOS)
    static let background = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let control = Color(nsColor: .quaternaryLabelColor).opacity(0.35)
    #else
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let control = Color(uiColor: .tertiarySystemFill)
    #endif
}

private struct DurationPreset: Identifiable {
    let label: String
    let amount: Double
    let unit: StressDurationUnit
    var id: String { label }
}

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.card)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.055))
            }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let detail: String
    let symbol: String
    let accent: Color
    let active: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title)
                    .sectionLabel()
                Spacer()
                Image(systemName: symbol)
                    .foregroundStyle(accent)
            }
            Text(value)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(detail)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background(Surface.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(active ? accent.opacity(0.42) : Color.primary.opacity(0.05))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MessageRow: View {
    let text: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.caption)
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PresetButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(
                isSelected ? Color.orange : Surface.control,
                in: RoundedRectangle(cornerRadius: 10)
            )
            .opacity(configuration.isPressed ? 0.68 : 1)
    }
}

private extension View {
    func sectionLabel() -> some View {
        font(.caption2.weight(.bold))
            .tracking(0.7)
            .foregroundStyle(.secondary)
    }
}

#Preview {
    ContentView()
        .environmentObject(StressController())
}
