import Foundation

/// Where Mango lives, for update checks and the About window's links.
enum AppInfo {
    static let repository = URL(string: "https://github.com/AdithyaKothamasu/mango")!
    static let issues = URL(string: "https://github.com/AdithyaKothamasu/mango/issues")!
    static let releases = URL(string: "https://github.com/AdithyaKothamasu/mango/releases")!
    static let license = URL(string: "https://github.com/AdithyaKothamasu/mango/blob/main/LICENSE")!
    static let latestReleaseAPI =
        URL(string: "https://api.github.com/repos/AdithyaKothamasu/mango/releases/latest")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
            ?? "© 2026 Sai Adithya Kothamasu"
    }
}

/// Checks GitHub for a newer release.
///
/// Releases are not notarised and Mango has no installer framework, so an
/// update is a download link to the release page rather than a self-replace:
/// the user drags the new DMG in exactly as they did the first time.
@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Equatable {
        let version: String
        let page: URL
        let published: Date?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(checked: Date)
        case available(Release)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    @Published var checksAutomatically: Bool {
        didSet { UserDefaults.standard.set(checksAutomatically, forKey: Keys.auto) }
    }

    /// The newer release, if the last check found one.
    var available: Release? {
        if case let .available(release) = state { return release }
        return nil
    }

    private enum Keys {
        static let auto = "updates.checkAutomatically"
        static let lastCheck = "updates.lastCheck"
    }

    /// Automatic checks run at most this often.
    private static let interval: TimeInterval = 24 * 60 * 60

    init() {
        UserDefaults.standard.register(defaults: [Keys.auto: true])
        checksAutomatically = UserDefaults.standard.bool(forKey: Keys.auto)
    }

    /// Called at launch and when the panel opens; does nothing unless an
    /// automatic check is due.
    func checkIfDue() {
        guard checksAutomatically, state != .checking else { return }
        let last = UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.interval else { return }
        check()
    }

    func check() {
        guard state != .checking else { return }
        state = .checking
        Task {
            do {
                let release = try await Self.fetchLatest()
                UserDefaults.standard.set(Date(), forKey: Keys.lastCheck)
                state = Self.isNewer(release.version, than: AppInfo.version)
                    ? .available(release)
                    : .upToDate(checked: Date())
            } catch {
                state = .failed("Couldn't reach GitHub. Check your connection and try again.")
            }
        }
    }

    private static func fetchLatest() async throws -> Release {
        var request = URLRequest(url: AppInfo.latestReleaseAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Mango-macOS", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        struct Payload: Decodable {
            let tag_name: String
            let html_url: URL
            let published_at: Date?
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(Payload.self, from: data)
        let version = payload.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        return Release(version: version, page: payload.html_url, published: payload.published_at)
    }

    /// Numeric dotted-version comparison: "1.10.0" is newer than "1.9.2".
    nonisolated static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}
