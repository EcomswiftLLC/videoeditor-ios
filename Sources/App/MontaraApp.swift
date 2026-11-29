import SwiftUI
import UIKit

@main
struct MontaraApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var ads = AdsManager.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        MTAppearance.configure()
        ReviewPromptTracker.shared.recordSession()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(ads)
                .preferredColorScheme(.dark)
                .tint(MT.Palette.iris)
        }
        .onChange(of: scenePhase) { old, new in
            if old == .background && new != .background { appState.returnedFromBackground() }
            if new == .background { appState.wentToBackground() }
        }
    }
}

final class AppState: ObservableObject {
    @Published var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: "mt.hasOnboarded") }
    }
    private var backgroundedAt: Date?

    init() {
        hasOnboarded = UserDefaults.standard.bool(forKey: "mt.hasOnboarded")
    }

    func wentToBackground() { backgroundedAt = Date() }

    /// A return after 30 minutes away counts as a new session for the rating rules.
    func returnedFromBackground() {
        if let at = backgroundedAt, Date().timeIntervalSince(at) > 30 * 60 {
            ReviewPromptTracker.shared.recordSession()
        }
        backgroundedAt = nil
    }
}

/// Placeholder root until the Features layer lands (UI agent replaces this file's RootView).
struct RootView: View {
    var body: some View {
        VStack(spacing: MT.Space.m) {
            MontaraMark().frame(width: 72, height: 72)
            Text("Montara").cvDisplayPlaceholder()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mtScreen()
    }
}

private extension Text {
    func cvDisplayPlaceholder() -> some View { self.font(MT.Font.display(34)).foregroundStyle(MT.Palette.pearl) }
}

enum AppFlags {
    /// Debug builds only: `-mtNoAds YES` (UI tests and store captures) keeps Google's consent form and ads away.
    static var noAds: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "mtNoAds")
        #else
        return false
        #endif
    }
}
