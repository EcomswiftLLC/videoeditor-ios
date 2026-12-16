import SwiftUI
import UIKit

@main
struct MontaraApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var ads = AdsManager.shared
    @StateObject private var library = ProjectLibrary()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        MTAppearance.configure()
        ReviewPromptTracker.shared.recordSession()
        // Finished exports from an earlier session are no longer being saved or shared.
        ExportCapabilities.sweepExports()
        ToolWorkspace.clearAtLaunch()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                .environmentObject(ads)
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .tint(MT.Palette.iris)
                // "Open in Montara" from Files or another app: the file goes to the Convert tool.
                .onOpenURL { url in IncomingFiles.shared.receive(url) }
        }
        .onChange(of: scenePhase) { [old = scenePhase] new in
            if old == .background && new != .background { appState.returnedFromBackground() }
            if new == .background {
                appState.wentToBackground()
                library.flushPendingSaves()
            }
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

/// Chooses between the welcome screen and Home, and starts ads only once the person is past the welcome screen.
/// Launch is never blocked by ads.
struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var ads: AdsManager
    @EnvironmentObject private var library: ProjectLibrary
    @State private var adsStarted = false

    var body: some View {
        ZStack {
            #if DEBUG
            if let screen = DebugScreens.requested {
                DebugScreens.view(for: screen, library: library)
            } else {
                content
            }
            #else
            content
            #endif
        }
        .mtScreen()
        .task(id: appState.hasOnboarded) { await startAdsWhenReady() }
    }

    @ViewBuilder
    private var content: some View {
        if appState.hasOnboarded {
            HomeView().transition(.opacity)
        } else {
            OnboardingView().transition(.opacity)
        }
    }

    private func startAdsWhenReady() async {
        if AppFlags.noAds { return }
        #if DEBUG
        if DebugScreens.requested != nil { return }
        #endif
        guard appState.hasOnboarded, !adsStarted else { return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled, !adsStarted else { return }
        adsStarted = true
        await ads.start()
    }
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
