import Foundation

/// When Montara may ask for an App Store rating (Apple's `requestReview` only, no custom star screens, no rewards).
///
/// Asked only right after a video was saved to Photos, from the 3rd such save, and only if all of these hold:
/// (a) at least 2 days or 3 sessions since install, (b) no ad shown in the last 60 seconds and no ad on screen,
/// (c) not yet asked in this app version and not in the last 120 days.
struct ReviewPromptPolicy: Equatable {
    static let minimumExports = 3
    static let minimumDaysSinceInstall: Double = 2
    static let minimumSessions = 3
    static let adQuietSeconds: TimeInterval = 60
    static let minimumDaysBetweenPrompts: Double = 120

    struct State: Equatable {
        var successfulExports: Int = 0
        var sessions: Int = 0
        var installDate: Date
        var lastPromptDate: Date?
        var lastPromptVersion: String?
        var lastAdShownAt: Date?
    }

    static func shouldPrompt(state: State, now: Date, currentVersion: String, adOrShareSheetOnScreen: Bool) -> Bool {
        guard state.successfulExports >= minimumExports else { return false }
        // (a)
        let days = now.timeIntervalSince(state.installDate) / 86_400
        guard days >= minimumDaysSinceInstall || state.sessions >= minimumSessions else { return false }
        // (b)
        if adOrShareSheetOnScreen { return false }
        if let ad = state.lastAdShownAt, now.timeIntervalSince(ad) < adQuietSeconds { return false }
        // (c)
        if state.lastPromptVersion == currentVersion { return false }
        if let last = state.lastPromptDate, now.timeIntervalSince(last) / 86_400 < minimumDaysBetweenPrompts { return false }
        return true
    }
}

/// Keeps the counters for `ReviewPromptPolicy` in UserDefaults.
final class ReviewPromptTracker {
    static let shared = ReviewPromptTracker()

    private let defaults: UserDefaults
    private let clock: () -> Date

    enum Key {
        static let exports = "mt.review.exports"
        static let sessions = "mt.review.sessions"
        static let install = "mt.review.installDate"
        static let lastPrompt = "mt.review.lastPromptDate"
        static let lastVersion = "mt.review.lastPromptVersion"
        static let lastAd = "mt.review.lastAdShownAt"
    }

    init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.clock = clock
        if defaults.object(forKey: Key.install) == nil {
            defaults.set(clock().timeIntervalSince1970, forKey: Key.install)
        }
    }

    var state: ReviewPromptPolicy.State {
        func date(_ key: String) -> Date? {
            guard defaults.object(forKey: key) != nil else { return nil }
            return Date(timeIntervalSince1970: defaults.double(forKey: key))
        }
        return ReviewPromptPolicy.State(
            successfulExports: defaults.integer(forKey: Key.exports),
            sessions: defaults.integer(forKey: Key.sessions),
            installDate: date(Key.install) ?? clock(),
            lastPromptDate: date(Key.lastPrompt),
            lastPromptVersion: defaults.string(forKey: Key.lastVersion),
            lastAdShownAt: date(Key.lastAd)
        )
    }

    func recordSession() {
        defaults.set(defaults.integer(forKey: Key.sessions) + 1, forKey: Key.sessions)
    }

    func recordAdShown() {
        defaults.set(clock().timeIntervalSince1970, forKey: Key.lastAd)
    }

    /// Records a video saved to Photos and returns true when the rating prompt should be shown now.
    /// The caller shows it with `requestReview` and then calls `recordPromptShown`.
    func recordSavedExport(adOrShareSheetOnScreen: Bool, version: String = AppInfo.version) -> Bool {
        defaults.set(defaults.integer(forKey: Key.exports) + 1, forKey: Key.exports)
        return ReviewPromptPolicy.shouldPrompt(state: state, now: clock(), currentVersion: version, adOrShareSheetOnScreen: adOrShareSheetOnScreen)
    }

    func recordPromptShown(version: String = AppInfo.version) {
        defaults.set(clock().timeIntervalSince1970, forKey: Key.lastPrompt)
        defaults.set(version, forKey: Key.lastVersion)
    }
}

/// App identity and links.
enum AppInfo {
    /// The App Store page, opened at "Write a Review".
    static let writeReviewURL = URL(string: "https://apps.apple.com/app/id6840748277?action=write-review")!

    static let privacyURL = URL(string: "https://ecomswiftllc.github.io/montara/privacy/")!
    static let termsURL = URL(string: "https://ecomswiftllc.github.io/montara/terms/")!
    static let supportURL = URL(string: "https://ecomswiftllc.github.io/montara/support/")!

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }
}
