import SwiftUI
import AppKit

/// Mango's one real window: version, updates, display diagnostics and credits.
///
/// The app is menu-bar only (LSUIElement), so it has no Dock icon to bring a
/// window forward. Opening activates the app explicitly and the window is kept
/// alive between showings rather than rebuilt.
@MainActor
final class AppWindowController {
    private var window: NSWindow?
    private let displays: Displays
    private let updates: UpdateChecker
    private let mediaKeysActive: () -> Bool

    init(displays: Displays, updates: UpdateChecker, mediaKeysActive: @escaping () -> Bool) {
        self.displays = displays
        self.updates = updates
        self.mediaKeysActive = mediaKeysActive
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: AppWindowView(
                displays: displays, updates: updates, mediaKeysActive: mediaKeysActive))
            host.sizingOptions = .preferredContentSize

            let window = NSWindow(contentViewController: host)
            window.title = "Mango"
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.center()
            self.window = window
        }
        displays.reload()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct AppWindowView: View {
    @ObservedObject var displays: Displays
    @ObservedObject var updates: UpdateChecker
    let mediaKeysActive: () -> Bool

    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            header
            updatesCard
            displayCard
            footer
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)  // clear the transparent title bar
        .padding(.bottom, 18)
        .frame(width: 380)
        .background(GlassBackground().ignoresSafeArea())
        .background(Color.black.opacity(0.28).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
            Text("Mango")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.glassText)
            Text(AppInfo.version == AppInfo.build
                 ? "Version \(AppInfo.version)"
                 : "Version \(AppInfo.version) (\(AppInfo.build))")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.glassSecondary)
                .textSelection(.enabled)
            Text("Brightness, volume and picture controls for your Mac and its external monitor.")
                .font(.system(size: 11))
                .foregroundStyle(Color.glassSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    // MARK: Updates

    private var updatesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: statusIcon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(statusTint)
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(statusTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.glassText)
                        if let detail = statusDetail {
                            Text(detail)
                                .font(.system(size: 10))
                                .foregroundStyle(Color.glassSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    updateButton
                }

                Divider().overlay(Color.glassStroke)

                Toggle(isOn: $updates.checksAutomatically) {
                    Text("Check for updates automatically")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.glassText)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Color.glassTint)
            }
        }
    }

    @ViewBuilder private var updateButton: some View {
        switch updates.state {
        case .checking:
            ProgressView().controlSize(.small)
        case .available(let release):
            Button("Download") { NSWorkspace.shared.open(release.page) }
                .buttonStyle(.borderedProminent)
                .tint(Color.glassTint)
                .controlSize(.small)
        default:
            Button("Check Now") { updates.check() }
                .controlSize(.small)
        }
    }

    private var statusTitle: String {
        switch updates.state {
        case .idle:                    "Updates"
        case .checking:                "Checking for updates…"
        case .upToDate:                "Mango is up to date"
        case .available(let release):  "Mango \(release.version) is available"
        case .failed:                  "Update check failed"
        }
    }

    private var statusDetail: String? {
        switch updates.state {
        case .idle:
            "You're on version \(AppInfo.version)."
        case .checking:
            nil
        case .upToDate(let checked):
            "Checked \(checked.formatted(date: .omitted, time: .shortened))."
        case .available:
            "Download the new DMG and drag Mango into Applications to replace this one."
        case .failed(let reason):
            reason
        }
    }

    private var statusIcon: String {
        switch updates.state {
        case .available:  "arrow.down.circle.fill"
        case .upToDate:   "checkmark.circle.fill"
        case .failed:     "exclamationmark.triangle.fill"
        default:          "arrow.triangle.2.circlepath"
        }
    }

    private var statusTint: Color {
        switch updates.state {
        case .available:  .glassTint
        case .upToDate:   .green
        case .failed:     .orange
        default:          .glassSecondary
        }
    }

    // MARK: Display diagnostics

    /// What Mango sees of the monitor. Useful when a monitor does not respond:
    /// the copied text says which port path and address were tried.
    private var details: [(String, String)] {
        var rows: [(String, String)] = []
        if displays.externalAvailable {
            rows.append(("Monitor", displays.externalName))
            if let code = displays.externalManufacturer, let id = displays.externalVendorID {
                rows.append(("Manufacturer", "\(code) (0x\(String(id, radix: 16, uppercase: true)))"))
            }
            if let address = displays.ddcAddress {
                rows.append(("DDC/CI", "Responding · \(address.label)"))
            } else {
                rows.append(("DDC/CI", "Not responding"))
            }
            rows.append(("Picture controls",
                         displays.externalIsBenQ ? "Available (BenQ)" : "Not available on this monitor"))
        } else {
            rows.append(("Monitor", "None connected"))
        }
        rows.append(("Function keys", mediaKeysActive() ? "Enabled" : "Needs Accessibility permission"))
        rows.append(("macOS", ProcessInfo.processInfo.operatingSystemVersionString))
        rows.append(("Mac", Self.hardwareModel))
        return rows
    }

    private var displayCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Details")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.glassText)
                    Spacer()
                    Button(copied ? "Copied" : "Copy") { copyDetails() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(copied ? Color.green : Color.glassTint)
                }
                ForEach(details, id: \.0) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.0)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.glassSecondary)
                            .frame(width: 96, alignment: .leading)
                        Text(row.1)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.glassText)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func copyDetails() {
        let text = (["Mango \(AppInfo.version) (\(AppInfo.build))"]
                    + details.map { "\($0.0): \($0.1)" }).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private static let hardwareModel: String = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }()

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Link("GitHub", destination: AppInfo.repository)
                Link("Release Notes", destination: AppInfo.releases)
                Link("Report an Issue", destination: AppInfo.issues)
            }
            .font(.system(size: 11, weight: .medium))
            .tint(Color.glassTint)

            Text((try? AttributedString(markdown:
                    "\(AppInfo.copyright). Released under the [MIT License](\(AppInfo.license.absoluteString)).")) ?? AttributedString(AppInfo.copyright))
                .font(.system(size: 10))
                .foregroundStyle(Color.glassSecondary)
                .tint(Color.glassSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 2)
    }
}
