import SwiftUI
import Photos
import StoreKit
import UIKit

/// Saving and sharing finished files. Each action runs as soon as it is tapped.
@MainActor
enum ToolExport {
    /// Share sheet (Messages, Mail, AirDrop, other apps). `completion` is true when the share finished.
    static func share(urls: [URL], completion: @escaping (Bool) -> Void) {
        guard !urls.isEmpty, let presenter = AdsPresenter.topViewController() else { completion(false); return }
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in completion(completed) }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }

    /// The Files app: a folder on the device, iCloud Drive, a USB drive or a network share.
    static func saveToFiles(urls: [URL], completion: @escaping (Bool) -> Void) {
        guard !urls.isEmpty, let presenter = AdsPresenter.topViewController() else { completion(false); return }
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        let delegate = FilesPickerDelegate(completion: completion)
        picker.delegate = delegate
        objc_setAssociatedObject(picker, filesDelegateKey, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        presenter.present(picker, animated: true)
    }

    /// Adds videos (`isPicture` false) and GIF or PNG animations (true) to the Photos library.
    static func saveToPhotos(_ items: [(url: URL, isPicture: Bool)]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.photosDenied }
        for item in items {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = item.url.lastPathComponent
                request.addResource(with: item.isPicture ? .photo : .video, fileURL: item.url, options: options)
            }
        }
    }

    enum ExportError: LocalizedError {
        case photosDenied
        var errorDescription: String? {
            "Montara needs permission to add to your photo library. You can allow it in Settings > Privacy & Security > Photos."
        }
    }

    /// A save to Photos finished. Same rule as the editor's export: see `ReviewPromptPolicy`.
    static func countSavedExport(_ requestReview: RequestReviewAction) {
        guard ReviewPromptTracker.shared.recordSavedExport() else { return }
        Task {
            // A moment after "Saved" appears.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            requestReview()
            ReviewPromptTracker.shared.recordPromptShown()
        }
    }
}

private let filesDelegateKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))

private final class FilesPickerDelegate: NSObject, UIDocumentPickerDelegate {
    let completion: (Bool) -> Void
    init(completion: @escaping (Bool) -> Void) { self.completion = completion }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        completion(true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion(false)
    }
}
