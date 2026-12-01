import BackgroundTasks
import Foundation
import LockyKit
import OSLog

/// Looks for a new version of Locky for Mac in the Sparkle feed of the site, at most twice a day.
///
/// iOS runs no timer in background: the check happens whenever Locky runs anyway (launch, return
/// to the foreground, the Bluetooth wake-ups of the Mac, constant near it) once the last one is
/// 12 hours old, and a background refresh is asked for 12 hours later, which iOS runs when it sees
/// fit. Only what changed is downloaded: the site answers 304 to an unchanged feed.
@MainActor
final class MacUpdateWatcher {
    static let taskIdentifier: String = "studio.lunabee.locky.macUpdates"
    /// Between two checks.
    static let interval: TimeInterval = 12 * 3600
    /// Between two attempts while the site cannot be reached.
    static let retryInterval: TimeInterval = 3600

    private let logger: Logger = .init(subsystem: "studio.lunabee.locky", category: "MacUpdates")
    private let defaults: UserDefaults = .standard
    private var isChecking: Bool = false

    private enum Key {
        static let lastCheck: String = "locky.macUpdates.lastCheck"
        static let lastAttempt: String = "locky.macUpdates.lastAttempt"
        static let etag: String = "locky.macUpdates.etag"
        static let latestVersion: String = "locky.macUpdates.latestVersion"
        static let latestBuild: String = "locky.macUpdates.latestBuild"
        static let notifiedBuild: String = "locky.macUpdates.notifiedBuild"
    }

    /// The build already announced: each version is announced once.
    var notifiedBuild: Int {
        get { defaults.integer(forKey: Key.notifiedBuild) }
        set { defaults.set(newValue, forKey: Key.notifiedBuild) }
    }

    private var isDue: Bool {
        let now: Date = .now
        if let lastAttempt = defaults.object(forKey: Key.lastAttempt) as? Date, now.timeIntervalSince(lastAttempt) < Self.retryInterval {
            return false
        }
        guard let lastCheck = defaults.object(forKey: Key.lastCheck) as? Date else { return true }
        return now.timeIntervalSince(lastCheck) >= Self.interval
    }

    /// The newest version of the feed when a check is due (or `force`), `nil` otherwise or when the
    /// site cannot be reached.
    func latestRelease(force: Bool = false) async -> MacRelease? {
        guard force || isDue, !isChecking else { return nil }
        isChecking = true
        defer { isChecking = false }
        defaults.set(Date.now, forKey: Key.lastAttempt)
        var request: URLRequest = .init(url: MacReleaseFeed.url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag = defaults.string(forKey: Key.etag), defaults.integer(forKey: Key.latestBuild) > 0 {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        do {
            let (data, response): (Data, URLResponse) = try await URLSession.shared.data(for: request)
            let http: HTTPURLResponse? = response as? HTTPURLResponse
            switch http?.statusCode {
            case 304:
                break
            case 200:
                guard let latest = MacReleaseFeed.parse(data).first else { return nil }
                defaults.set(latest.version, forKey: Key.latestVersion)
                defaults.set(latest.build, forKey: Key.latestBuild)
                defaults.set(http?.value(forHTTPHeaderField: "ETag"), forKey: Key.etag)
            default:
                logger.notice("Mac feed: HTTP \(http?.statusCode ?? 0)")
                return nil
            }
        } catch {
            logger.notice("Mac feed unreachable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        defaults.set(Date.now, forKey: Key.lastCheck)
        scheduleRefresh()
        let build: Int = defaults.integer(forKey: Key.latestBuild)
        guard build > 0, let version = defaults.string(forKey: Key.latestVersion) else { return nil }
        return .init(version: version, build: build, date: nil, notes: nil)
    }

    // MARK: - Background refresh

    /// Runs `check` when iOS grants the background refresh. Before the end of the launch, as
    /// BackgroundTasks requires.
    static func register(_ check: @escaping @MainActor () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: .main) { task in
            MainActor.assumeIsolated {
                let work: Task<Void, Never> = Task { @MainActor in
                    await check()
                    task.setTaskCompleted(success: true)
                }
                task.expirationHandler = {
                    work.cancel()
                }
            }
        }
    }

    /// Asks iOS for a background refresh once the next check is due.
    func scheduleRefresh() {
        let request: BGAppRefreshTaskRequest = .init(identifier: Self.taskIdentifier)
        let lastCheck: Date = defaults.object(forKey: Key.lastCheck) as? Date ?? .now
        request.earliestBeginDate = max(.now, lastCheck.addingTimeInterval(Self.interval))
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The simulator has no background refresh.
            logger.notice("Background refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }
}
