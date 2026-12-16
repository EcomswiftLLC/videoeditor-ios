import SwiftUI

/// The Compress tool, opened from Home: choose videos, pick a size or a quality, compress, save or share.
struct CompressToolView: View {
    @StateObject private var model: CompressModel
    private let close: () -> Void

    init(close: @escaping () -> Void) {
        _model = StateObject(wrappedValue: CompressModel())
        self.close = close
    }

    #if DEBUG
    /// Screenshot runs only: opens the tool on a model that already holds videos or results.
    init(seeded: CompressModel) {
        _model = StateObject(wrappedValue: seeded)
        close = {}
    }
    #endif

    var body: some View {
        NavigationStack(path: $model.path) {
            CompressStartView(close: {
                model.finish()
                close()
            })
            .navigationDestination(for: CompressScreen.self) { screen in
                switch screen {
                case .setup: CompressSetupView()
                case .run: CompressRunView()
                }
            }
        }
        .environmentObject(model)
        .preferredColorScheme(.dark)
        .tint(MT.Palette.iris)
    }
}
