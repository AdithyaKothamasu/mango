import SwiftUI
import AppKit

/// First-launch setup: the two things that decide whether Mango works at all.
///
/// 1. Accessibility permission, without which the brightness and volume keys
///    stay with macOS.
/// 2. DDC/CI, without which the monitor ignores every command. Many monitors
///    ship with it switched off in their own menu, and nothing on the Mac can
///    turn it on, so the only honest check is a visible brightness change.
@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?
    private let displays: Displays
    private let isTrusted: () -> Bool
    private let requestAccessibility: () -> Void

    private static let completedKey = "onboarding.completed"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    init(displays: Displays, isTrusted: @escaping () -> Bool,
         requestAccessibility: @escaping () -> Void) {
        self.displays = displays
        self.isTrusted = isTrusted
        self.requestAccessibility = requestAccessibility
    }

    func show() {
        if window == nil {
            let view = OnboardingView(
                displays: displays,
                isTrusted: isTrusted,
                requestAccessibility: requestAccessibility,
                onFinish: { [weak self] in self?.finish() })
            let host = NSHostingController(rootView: view)
            host.sizingOptions = .preferredContentSize

            let window = NSWindow(contentViewController: host)
            window.title = "Welcome to Mango"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            // Open on the Space the user is in, even a full-screen one,
            // rather than on a desktop hidden behind it.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.appearance = NSAppearance(named: .darkAqua)
            window.center()
            self.window = window
        }
        // macOS 14+ may decline activation when the launch was not a click
        // (login item, `open` from a script), which would leave the window
        // buried; ordering it front regardless keeps it visible either way.
        NSApp.activate()
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        window?.close()
        window = nil
    }
}

enum OnboardingStep: Int, CaseIterable {
    case welcome, keys, monitor, done
}

private enum MonitorCheck: Equatable {
    case idle
    case testing
    /// The monitor accepted the change; waiting for the user to say whether
    /// they saw it.
    case confirm(DDCAddress)
    case working(DDCAddress)
    case failed(Displays.BrightnessTestResult)
}

struct OnboardingView: View {
    @ObservedObject var displays: Displays
    let isTrusted: () -> Bool
    let requestAccessibility: () -> Void
    let onFinish: () -> Void

    @State private var step: OnboardingStep
    @State private var trusted = false
    @State private var check: MonitorCheck = .idle

    init(displays: Displays, isTrusted: @escaping () -> Bool,
         requestAccessibility: @escaping () -> Void, onFinish: @escaping () -> Void,
         startAt step: OnboardingStep = .welcome) {
        self.displays = displays
        self.isTrusted = isTrusted
        self.requestAccessibility = requestAccessibility
        self.onFinish = onFinish
        _step = State(initialValue: step)
    }

    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let amber = Color(red: 0.98, green: 0.76, blue: 0.35)

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .keys:    keys
                case .monitor: monitor
                case .done:    done
                }
            }
            .frame(maxWidth: .infinity, minHeight: 300, alignment: .top)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))

            controls
        }
        .padding(.horizontal, 28)
        .padding(.top, 36)
        .padding(.bottom, 20)
        .frame(width: 460)
        .background(GlassBackground().ignoresSafeArea())
        .background(Color.black.opacity(0.28).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: step)
        .animation(.easeOut(duration: 0.2), value: check)
        .onAppear { trusted = isTrusted() }
        .onReceive(poll) { _ in trusted = isTrusted() }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Welcome to Mango")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.glassText)
            Text("Brightness and volume for your MacBook and your external monitor, from the menu bar and the keys you already use.")
                .font(.system(size: 12))
                .foregroundStyle(Color.glassSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("Two quick checks and you're set.")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.glassText)
                .padding(.top, 6)
        }
    }

    private var keys: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeader(number: 1, icon: "keyboard", title: "Brightness and volume keys")
            Text("To make F1/F2 and the volume keys control your monitor, macOS needs to let Mango see those key presses. Mango only reacts to the brightness and volume keys and passes everything else through.")
                .font(.system(size: 12))
                .foregroundStyle(Color.glassSecondary)
                .fixedSize(horizontal: false, vertical: true)

            GlassCard {
                HStack(spacing: 10) {
                    statusDot(trusted ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trusted ? "Accessibility is on" : "Accessibility is off")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.glassText)
                        Text(trusted
                             ? "The keys will drive your displays."
                             : "Open the settings, then turn Mango on in the list.")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.glassSecondary)
                    }
                    Spacer()
                    if !trusted {
                        Button("Open Settings") { requestAccessibility() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.glassTint)
                            .controlSize(.small)
                    }
                }
            }

            if !trusted {
                Text("Already on but still showing off? Remove Mango from the list with −, then add it back with +. macOS ties the permission to each exact build.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.glassSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var monitor: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeader(number: 2, icon: "display", title: "Monitor connection")
            Text("Mango talks to your monitor over DDC/CI, a control channel built into almost every monitor. No software from the monitor's maker is needed. Let's check it works: your monitor will dim for a moment, then go back.")
                .font(.system(size: 12))
                .foregroundStyle(Color.glassSecondary)
                .fixedSize(horizontal: false, vertical: true)

            GlassCard { monitorStatus }

            if case .failed(let reason) = check, reason != .noMonitor {
                ddcHelp
            }
        }
    }

    @ViewBuilder private var monitorStatus: some View {
        switch check {
        case .idle:
            HStack(spacing: 10) {
                statusDot(displays.externalAvailable ? .glassTint : .glassSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displays.externalAvailable ? displays.externalName : "No external monitor")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.glassText)
                    Text(displays.externalAvailable
                         ? "Ready to test."
                         : "Plug one in to test it, or skip this step.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.glassSecondary)
                }
                Spacer()
                Button("Test Brightness") { runTest() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.glassTint)
                    .controlSize(.small)
            }

        case .testing:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Dimming your monitor… watch the screen.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.glassText)
                Spacer()
            }

        case .confirm:
            VStack(alignment: .leading, spacing: 10) {
                Text("Did your monitor dim, then brighten again?")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.glassText)
                HStack(spacing: 8) {
                    Button("Yes, it changed") {
                        if case .confirm(let address) = check { check = .working(address) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    Button("No, nothing happened") { check = .failed(.notApplied) }
                    Spacer()
                    Button("Try Again") { runTest() }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.glassTint)
                }
                .controlSize(.small)
            }

        case .working(let address):
            HStack(spacing: 10) {
                statusDot(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your monitor responds")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.glassText)
                    Text("\(displays.externalName) · \(address.label)")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.glassSecondary)
                }
                Spacer()
            }

        case .failed(let reason):
            HStack(spacing: 10) {
                statusDot(reason == .noMonitor ? .glassSecondary : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(failureTitle(reason))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.glassText)
                    Text(failureDetail(reason))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.glassSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Test Again") { runTest() }
                    .controlSize(.small)
            }
        }
    }

    /// What to do when DDC/CI does not work. The fix is almost always in the
    /// monitor's own menu, which Mango cannot reach.
    private var ddcHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How to fix it")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.glassText)
            helpRow("1", "Turn on **DDC/CI** in your monitor's own on-screen menu, using the buttons or joystick on the monitor. It's usually under *General*, *System* or *Other settings*.")
            if displays.brightnessLocked {
                helpRow("2", "Your monitor is in an HDR or cinema picture mode, which controls brightness by itself. Switch it to **Standard** in the Mango panel.")
            } else {
                helpRow("2", "Connect the monitor directly with USB-C, DisplayPort or HDMI. Some docks, hubs and cheap adapters don't pass DDC/CI through.")
            }
            helpRow("3", "Then click **Test Again**. Brightness keys and the slider start working as soon as the test passes.")
        }
        .padding(.horizontal, 4)
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 40, height: 40)
                Text("You're all set")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.glassText)
            }
            VStack(alignment: .leading, spacing: 10) {
                tip("menubar.rectangle", "Mango lives in the menu bar, at the top right of your screen. Click the mango for every control.")
                tip("sun.max.fill", "**F1/F2** change your monitor's brightness. Hold **⌥** for the MacBook's own screen.")
                tip("speaker.wave.2.fill", "Volume keys work for any output, including monitor speakers. Or rest a finger on the trackpad's right edge until it clicks, then slide.")
                tip("gearshape.fill", "**Options** in the panel shows updates and connection details. You can run this setup again from there.")
            }
        }
    }

    // MARK: Navigation

    private var controls: some View {
        HStack {
            if step != .welcome, step != .done {
                Button("Back") { move(-1) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.glassSecondary)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases, id: \.self) { s in
                    Circle()
                        .fill(s == step ? Color.glassText : Color.glassSecondary.opacity(0.5))
                        .frame(width: 6, height: 6)
                }
            }
            Spacer()
            Button(primaryTitle) {
                if step == .done { onFinish() } else { move(1) }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.glassTint)
            .keyboardShortcut(.defaultAction)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.top, 16)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: "Get Started"
        case .keys:    trusted ? "Continue" : "Skip for Now"
        case .monitor:
            if case .working = check { "Continue" } else { "Skip for Now" }
        case .done:    "Done"
        }
    }

    private func move(_ delta: Int) {
        guard let next = OnboardingStep(rawValue: step.rawValue + delta) else { return }
        step = next
    }

    private func runTest() {
        check = .testing
        displays.testExternalBrightness { result in
            switch result {
            case .applied(let address): check = .confirm(address)
            default:                    check = .failed(result)
            }
        }
    }

    private func failureTitle(_ reason: Displays.BrightnessTestResult) -> String {
        switch reason {
        case .noMonitor:  "No external monitor found"
        case .noResponse: "Your monitor isn't answering"
        case .notApplied: "Your monitor didn't change"
        case .applied:    ""
        }
    }

    private func failureDetail(_ reason: Displays.BrightnessTestResult) -> String {
        switch reason {
        case .noMonitor:  "Plug one in and test again, or skip. Your MacBook's own screen works either way."
        case .noResponse: "Mango could not reach the monitor over DDC/CI."
        case .notApplied: "The monitor received the command but didn't act on it."
        case .applied:    ""
        }
    }

    // MARK: Pieces

    private func stepHeader(number: Int, icon: String, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(amber)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.glassSurface))
            VStack(alignment: .leading, spacing: 1) {
                Text("Step \(number) of 2")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.glassSecondary)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.glassText)
            }
        }
    }

    private func statusDot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .shadow(color: color.opacity(0.6), radius: 4)
    }

    private func helpRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number)
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(Color.glassSecondary)
                .frame(width: 12)
            Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                .font(.system(size: 11))
                .foregroundStyle(Color.glassText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(amber)
                .frame(width: 18)
            Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                .font(.system(size: 12))
                .foregroundStyle(Color.glassText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
