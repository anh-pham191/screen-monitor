import AppKit
import SwiftUI
import LGKit

struct MenuBarContent: View {
    @EnvironmentObject private var model: MonitorModel
    @EnvironmentObject private var software: SoftwareBrightness
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Inputs only mean something while the hardware screen is plugged in; without it (an
            // office with only DisplayLink screens) the panel starts with those screens instead.
            if model.hasHardwareScreen {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.details?.edid?.name ?? "Screen").font(.headline).lineLimit(1)
                    Spacer()
                    Text(model.details?.connection ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                // Shown even while the screen isn't answering: they're the way back to this Mac.
                VStack(spacing: 2) {
                    ForEach(Input.allCases, id: \.self) { input in
                        MenuRow(title: input.label, detail: input == model.macPort ? "This Mac" : nil,
                                checked: model.lastInput == input,
                                highlighted: model.lastInput == input) { model.switchTo(input) }
                    }
                }
                Divider()
                if model.connected {
                    ValueSlider(title: "Brightness", value: model.brightness, maximum: model.brightnessMax,
                                set: model.setBrightness)
                    ValueSlider(title: "Volume", value: model.volume, maximum: model.volumeMax,
                                valueText: model.muted ? "Muted" : nil, set: model.setVolume)
                } else {
                    HStack {
                        Text("Not answering").foregroundStyle(.secondary)
                        Spacer()
                        RetryButton()
                    }
                }
            }
            ForEach(Array(software.screens.enumerated()), id: \.element.id) { index, screen in
                if model.hasHardwareScreen || index > 0 { Divider() }
                SoftwareScreenRow(screen: screen)
            }
            if model.hasHardwareScreen || !software.screens.isEmpty { Divider() }
            KeepAwakeSection()
            Divider()
            VStack(spacing: 2) {
                MenuRow(title: "Open Screen Monitor") {
                    openWindow(id: "main")
                    AppPresentation.bringToFront()
                }
                MenuRow(title: "Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 300)
        .onAppear { if model.details == nil { model.loadDetails() } }
    }
}

private struct MenuRow: View {
    let title: String
    var detail: String?
    var checked: Bool?
    var highlighted = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let checked {
                    Image(systemName: "checkmark").opacity(checked ? 1 : 0).font(.caption)
                }
                Text(title).lineLimit(1)
                Spacer()
                if let detail {
                    Text(detail).font(.caption)
                        .foregroundStyle(highlighted ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .foregroundStyle(highlighted ? Color.white : Color.primary)
            .background(background, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private var background: AnyShapeStyle {
        if highlighted { return AnyShapeStyle(Color.accentColor) }
        return hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)
    }
}

/// A screen without hardware control: its name as the section label, then a brightness slider
/// that dims it in software.
private struct SoftwareScreenRow: View {
    @EnvironmentObject private var software: SoftwareBrightness
    let screen: SoftwareScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(screen.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            ValueSlider(title: "Brightness", value: Double(screen.level), maximum: 100) {
                software.setLevel(Int($0.rounded()), for: screen.id)
            }
            if software.warmthEnabled {
                ValueSlider(title: "Warmth", value: Double(screen.warmth), maximum: 100) {
                    software.setWarmth(Int($0.rounded()), for: screen.id)
                }
            }
        }
    }
}

private struct KeepAwakeSection: View {
    @EnvironmentObject private var keepAwake: KeepAwakeModel
    @EnvironmentObject private var monitor: MonitorModel
    // Starts closed each time: the panel rebuilds its content on every open.
    @State private var showOptions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text("Keep Awake").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if keepAwake.decision.hold, let reason = KeepAwakeState.reasonLabel(keepAwake.decision.reason) {
                    Text(reason).font(.system(size: 11)).foregroundStyle(.green)
                }
                Button { showOptions.toggle() } label: {
                    Image(systemName: showOptions ? "gearshape.fill" : "gearshape")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(showOptions ? Color.white : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(showOptions ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                                    in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showOptions ? "Hide Keep Awake options" : "Show Keep Awake options")
            }
            card
            // One row of seven, the six timers then ∞ for no limit: the panel is 300 pt wide, so
            // labels stay short and nothing wraps.
            HStack(spacing: 4) {
                ForEach(KeepAwakePreset.allCases, id: \.self) { preset in
                    PresetButton(label: preset.label, on: keepAwake.activePreset == preset) {
                        keepAwake.start(preset)
                    }
                }
                PresetButton(label: "∞", on: keepAwake.untilStopped) {
                    keepAwake.startUntilStopped()
                }
                .accessibilityLabel("No limit")
            }
            if showOptions { KeepAwakeOptions() }
            switch keepAwake.lastStop {
            case .lowBattery(let threshold):
                Text("Stopped: battery below \(threshold)%").font(.caption).foregroundStyle(.orange)
            case .tooHot:
                Text("Stopped: your Mac got too hot").font(.caption).foregroundStyle(.orange)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var card: some View {
        switch keepAwake.decision.reason {
        case .timer(let remaining) where keepAwake.decision.hold:
            let total = keepAwake.activePreset?.duration ?? 0
            RingCard(progress: KeepAwakePolicy.ringProgress(remaining: remaining, total: total),
                     title: KeepAwakePolicy.clockText(remaining),
                     subtitle: (keepAwake.timerEnd.map {
                         "until " + $0.formatted(Date.FormatStyle().hour().minute())
                     } ?? "") + lidNote,
                     stop: keepAwake.stop)
        case .untilStopped where keepAwake.decision.hold:
            RingCard(progress: 1, title: "No limit", subtitle: "until you stop it" + lidNote,
                     stop: keepAwake.stop)
        case .otherInput where keepAwake.decision.hold:
            // No stop button: the away rule is a setting, and the card can't switch it off.
            RingCard(progress: 1, title: monitor.lastInput?.label ?? "Other input",
                     subtitle: "while the screen shows it", stop: nil)
        default:
            EmptyView()
        }
    }

    /// Added to a manual session's subtitle while closing the lid won't sleep the Mac.
    private var lidNote: String {
        keepAwake.decision.holdLid ? " · lid can close" : ""
    }
}

/// Every Keep Awake option, opened from the gear beside the section title. They live here only,
/// not in the Settings window. Laid out like Control Center: icon, label, control on the right.
private struct KeepAwakeOptions: View {
    @EnvironmentObject private var keepAwake: KeepAwakeModel

    var body: some View {
        VStack(spacing: 0) {
            if LidSleep.isSupported {
                OptionRow(icon: "laptopcomputer", title: "Keep running with lid closed",
                          detail: "Stops if your Mac gets too hot") {
                    switchControl($keepAwake.lidRuleOn)
                }
                Divider().padding(.leading, 34)
            }
            OptionRow(icon: "display", title: "Let the screen turn off") {
                switchControl($keepAwake.screenCanSleep)
            }
            Divider().padding(.leading, 34)
            OptionRow(icon: "rectangle.2.swap", title: "Keep awake on another input") {
                switchControl($keepAwake.awayRuleOn)
            }
            Divider().padding(.leading, 34)
            OptionRow(icon: "battery.25percent", title: "Stop below battery",
                      detail: "Only while on battery power") {
                Menu {
                    ForEach(Array(stride(from: 5, through: 50, by: 5)), id: \.self) { level in
                        Button("\(level)%") { keepAwake.batteryThreshold = level }
                    }
                } label: {
                    Text("\(keepAwake.batteryThreshold)%").monospacedDigit()
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Stop below battery, \(keepAwake.batteryThreshold) percent")
            }
        }
        .padding(.vertical, 2)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, lineWidth: 0.5))
    }

    private func switchControl(_ isOn: Binding<Bool>) -> some View {
        Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
    }
}

/// One option: a tinted icon, a title with an optional note under it, and its control on the right.
private struct OptionRow<Control: View>: View {
    let icon: String
    let title: String
    var detail: String?
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11.5))
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            control()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

private struct RingCard: View {
    let progress: Double
    let title: String
    let subtitle: String
    let stop: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().strokeBorder(Color.accentColor.opacity(0.2), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .padding(2)
                    .rotationEffect(.degrees(-90))
                Image(systemName: "clock")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let stop {
                Button(action: stop) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(.quaternary, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop Keep Awake")
            }
        }
    }
}

private struct PresetButton: View {
    let label: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: on ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
