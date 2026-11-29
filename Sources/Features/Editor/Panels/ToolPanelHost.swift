import SwiftUI

/// Shows the controls of one tool panel. Used by the iPhone drawer and the iPad / landscape inspector.
struct ToolPanelHost: View {
    @ObservedObject var model: EditorModel
    let panel: ToolPanel

    var body: some View {
        if panel == .reorder {
            ReorderPanel(model: model)
        } else {
            ScrollView {
                content
                    .padding(.horizontal, MT.Space.m)
                    .padding(.top, MT.Space.s)
                    .padding(.bottom, MT.Space.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .addMedia: AddMediaPanel(model: model, target: .main)
        case .addOverlay: AddMediaPanel(model: model, target: .overlay)
        case .addAudio: AddAudioPanel(model: model, recorder: model.recorder)
        case .addText: AddTextPanel(model: model)
        case .addSticker, .sticker: StickerPanel(model: model)
        case .captions: CaptionsPanel(model: model)
        case .canvas: CanvasPanel(model: model)
        case .looksAll, .looks: LooksPanel(model: model, allClips: panel == .looksAll)
        case .speed: SpeedPanel(model: model)
        case .volume: VolumePanel(model: model)
        case .reverse: ReversePanel(model: model)
        case .crop: CropPanel(model: model)
        case .adjust: AdjustPanel(model: model)
        case .lut: LUTPanel(model: model)
        case .chroma: ChromaPanel(model: model)
        case .transition: TransitionPanel(model: model)
        case .animation: AnimationPanel(model: model, playback: model.playback)
        case .blend: BlendPanel(model: model)
        case .textStyle: TextStylePanel(model: model)
        case .beats: BeatsPanel(model: model)
        case .reorder: EmptyView()
        }
    }
}
