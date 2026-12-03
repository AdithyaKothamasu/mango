import SwiftUI

struct PanelView: View {
    @ObservedObject var displays: Displays
    @ObservedObject var volume: VolumeController
    @ObservedObject var features: Features
    let trackpadAvailable: Bool
    let mediaKeysActive: Bool
    let onRequestAccessibility: () -> Void
    let onUnlockBrightness: () -> Void
    @ObservedObject var updates: UpdateChecker
    let onOpenWindow: () -> Void

    @State private var outputs: [AudioDevice] = []
    @State private var inputs: [AudioDevice] = []
    @State private var currentOutput: AudioDevice?
    @State private var currentInput: AudioDevice?
    @State private var launchAtLogin = LoginItem.isEnabled

    private let amber = Color(red: 0.98, green: 0.76, blue: 0.35)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            featuresCard
            if features.monitorControl { brightnessCard }
            if features.monitorControl, displays.externalAvailable, displays.externalIsBenQ { pictureCard }
            if features.volumeControl { volumeCard }
            devicesCard

            if !mediaKeysActive, features.monitorControl || features.volumeControl {
                Button(action: onRequestAccessibility) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                        Text("Enable function keys…")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(Color.orange.opacity(0.95))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            footer
        }
        .padding(14)
        .frame(width: 288)
        .background(GlassBackground())
        .background(Color.black.opacity(0.28))
        .preferredColorScheme(.dark)
        .onAppear {
            reloadDevices()
            launchAtLogin = LoginItem.isEnabled
        }
    }

    // MARK: Features

    private var featuresCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 9) {
                featureToggle(icon: "sun.max.fill", tint: amber,
                              title: "Monitor control", detail: "Brightness · F1/F2",
                              isOn: $features.monitorControl)
                Divider().overlay(Color.glassStroke)
                featureToggle(icon: "speaker.wave.2.fill", tint: .glassTint,
                              title: "Volume control",
                              detail: trackpadAvailable
                                ? "Trackpad right edge · slider · keys"
                                : "Slider · keys (trackpad unavailable)",
                              isOn: $features.volumeControl)
            }
        }
    }

    private func featureToggle(icon: String, tint: Color, title: String,
                               detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? tint : Color.glassSecondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.glassText)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.glassSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Color.glassTint)
        }
    }

    // MARK: Brightness

    private var brightnessCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    rowLabel("Monitor",
                             detail: displays.externalAvailable ? displays.externalName : "Not connected",
                             value: displays.externalBrightness,
                             showValue: displays.externalAvailable)
                    GlassSlider(value: displays.externalBrightness,
                                icon: "sun.max.fill",
                                tint: amber,
                                enabled: displays.externalAvailable) {
                        displays.setExternalBrightness($0)
                    }
                    if displays.externalAvailable, displays.brightnessLocked {
                        Button(action: onUnlockBrightness) {
                            HStack(spacing: 5) {
                                Image(systemName: "lock.fill").font(.system(size: 9))
                                Text("Picture mode locks brightness · Unlock")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(Color.orange.opacity(0.95))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().overlay(Color.glassStroke)

                VStack(alignment: .leading, spacing: 8) {
                    rowLabel("Built-in", detail: "MacBook Display",
                             value: displays.builtInBrightness, showValue: true)
                    GlassSlider(value: displays.builtInBrightness,
                                icon: "sun.max.fill",
                                tint: amber) {
                        displays.setBuiltInBrightness($0)
                    }
                }
            }
        }
    }

    // MARK: Picture

    /// The monitor's own picture settings, the part of the OSD worth reaching
    /// without the joystick. Rows appear only when the current picture mode
    /// lets the monitor honour them.
    private var pictureCard: some View {
        let mode = displays.pictureMode
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "photo.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.glassSecondary)
                        .frame(width: 14)
                    Text("Picture")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.glassText)
                    Spacer()
                    Menu {
                        ForEach(PictureMode.all) { option in
                            Button {
                                displays.setPictureMode(option)
                            } label: {
                                if option == mode {
                                    Label(option.name, systemImage: "checkmark")
                                } else {
                                    Text(option.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(mode?.name ?? "Unknown")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.glassText)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Color.glassSecondary)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Picture mode")
                }

                if mode?.lowBlueLight == true, displays.lowBlueLightMax > 0 {
                    settingRow("Low Blue Light") {
                        GlassSegments(
                            options: (0...displays.lowBlueLightMax).map {
                                (id: $0, label: $0 == 0 ? "Off" : "\($0)")
                            },
                            selection: displays.lowBlueLight,
                            tint: amber
                        ) { displays.setLowBlueLight($0) }
                    }
                }

                if let temps = mode?.colorTemperatures, !temps.isEmpty {
                    settingRow("Color") {
                        GlassSegments(
                            options: temps.map { (id: $0, label: $0.name) },
                            selection: displays.colorTemperature
                        ) { displays.setColorTemperature($0) }
                    }
                }

                if mode?.brightnessIntelligence == true || mode?.aiContrast == true {
                    HStack(spacing: 14) {
                        if mode?.brightnessIntelligence == true {
                            miniToggle("B.I.+", isOn: displays.brightnessIntelligence) {
                                displays.setBrightnessIntelligence($0)
                            }
                        }
                        if mode?.aiContrast == true {
                            miniToggle("AI Contrast", isOn: displays.aiContrast) {
                                displays.setAIContrast($0)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func settingRow<Content: View>(_ title: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(Color.glassSecondary)
            content()
        }
    }

    private func miniToggle(_ title: String, isOn: Bool,
                            onChange: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: onChange)) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.glassText)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(Color.glassTint)
    }

    // MARK: Volume

    private var volumeCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                rowLabel(volume.isMuted ? "Volume · Muted" : "Volume",
                         detail: volume.deviceName,
                         value: volume.volume,
                         showValue: volume.controllable)
                HStack(spacing: 8) {
                    GlassSlider(value: volume.isMuted ? 0 : volume.volume,
                                icon: volume.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                enabled: volume.controllable) {
                        volume.setVolume($0)
                    }
                    Button {
                        volume.toggleMute()
                    } label: {
                        Image(systemName: volume.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(volume.isMuted ? Color.orange : Color.glassSecondary)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.glassSurface)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!volume.controllable)
                }
                if !volume.controllable {
                    Text("This output has no adjustable volume.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.glassSecondary)
                }
            }
        }
    }

    // MARK: Devices

    private var devicesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 9) {
                DevicePicker(icon: "speaker.wave.2", title: "Output",
                             devices: outputs, selection: currentOutput) { device in
                    Audio.selectOutput(device)
                    reloadDevices()
                    volume.reload()
                }
                Divider().overlay(Color.glassStroke)
                DevicePicker(icon: "mic", title: "Input",
                             devices: inputs, selection: currentInput) { device in
                    Audio.selectInput(device)
                    reloadDevices()
                }
            }
        }
    }

    // MARK: Chrome

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "circle.fill")
                .font(.system(size: 9))
                .foregroundStyle(
                    LinearGradient(colors: [Color(red: 0.96, green: 0.34, blue: 0.29),
                                            Color(red: 0.98, green: 0.77, blue: 0.24)],
                                   startPoint: .topTrailing, endPoint: .bottomLeading))
            Text("Mango")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.glassText)
            Spacer()
            if let release = updates.available {
                Button(action: onOpenWindow) {
                    Text("Update \(release.version)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.glassText)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.glassTint.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .help("A new version of Mango is available")
            }
            Button(action: onOpenWindow) {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Options")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.glassText)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(
                    Capsule().fill(Color.white.opacity(0.12))
                )
                .overlay(Capsule().strokeBorder(Color.glassStroke, lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Updates, version and display details")
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $launchAtLogin) {
                Text("Open at login")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.glassText)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(Color.glassTint)
            .onChange(of: launchAtLogin) { _, enabled in
                if !LoginItem.setEnabled(enabled) {
                    // Registration can be refused if the user blocked the app
                    // in System Settings; reflect the real state back.
                    launchAtLogin = LoginItem.isEnabled
                }
            }

            HStack {
                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.glassSecondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.glassSecondary)
            }
        }
    }

    private var hint: String {
        if features.monitorControl {
            return displays.externalAvailable
                ? "F1/F2 monitor · ⌥ built-in"
                : "No monitor · F1/F2 built-in"
        }
        if features.volumeControl, trackpadAvailable {
            return "Swipe the trackpad's right edge"
        }
        return ""
    }

    private func rowLabel(_ title: String, detail: String,
                          value: Double, showValue: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.glassText)
            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(Color.glassSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            if showValue {
                Text("\(Int((value * 100).rounded()))")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.glassSecondary)
            }
        }
    }

    private func reloadDevices() {
        outputs = Audio.outputs
        inputs = Audio.inputs
        currentOutput = Audio.defaultOutput
        currentInput = Audio.defaultInput
    }
}
