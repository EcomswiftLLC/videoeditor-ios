import Foundation

/// Every error the engine shows to people. Messages are plain, true and say what to do next.
enum MTEngineError: LocalizedError, Equatable {
    case projectNotFound
    case projectDamaged(String)
    case saveFailed
    case emptyProject
    case mediaMissing(String)
    case unreadableMedia(String)
    case protectedMedia(String)
    case unsupportedFile(String)
    case noVideoTrack(String)
    case noAudioTrack(String)
    case notEnoughSpace
    case copyFailed(String)
    case compositionFailed(String)
    case exportFailed(String)
    case exportCancelled
    case exportStoppedInBackground
    case exportUnavailable(String)
    case photosAccessDenied
    case photosSaveFailed
    case reverseFailed(String)
    case reverseCancelled
    case frameGrabFailed
    case lutInvalid(String)
    case captionsNotAuthorized
    case captionsNotSupported(String)
    case captionsUnavailableNow
    case captionsNoSpeech
    case captionsFailed(String)
    case microphoneDenied
    case recordingFailed(String)
    case samplesMissing

    var errorDescription: String? {
        switch self {
        case .projectNotFound:
            return "This project could not be found. It may have been deleted."
        case .projectDamaged(let name):
            return "“\(name)” could not be opened because its project file is damaged. You can delete it from the projects list."
        case .saveFailed:
            return "Montara could not save this project. Free up some storage space and try again."
        case .emptyProject:
            return "This project has nothing on the timeline yet. Add a video or photo first."
        case .mediaMissing(let name):
            return "The file “\(name)” is missing from this project. Remove the clip and import the file again."
        case .unreadableMedia(let name):
            return "“\(name)” could not be read. The file may be damaged or in a format this iPhone or iPad cannot play."
        case .protectedMedia(let name):
            return "“\(name)” is copy protected (for example a purchased film or a song from a streaming service), so it cannot be edited."
        case .unsupportedFile(let name):
            return "“\(name)” is not a video, photo or audio file Montara can use."
        case .noVideoTrack(let name):
            return "“\(name)” has no picture to edit."
        case .noAudioTrack(let name):
            return "“\(name)” has no sound."
        case .notEnoughSpace:
            return "There is not enough free storage on this device. Free up some space and try again."
        case .copyFailed(let name):
            return "“\(name)” could not be copied into the project. Try importing it again."
        case .compositionFailed(let detail):
            return "The video could not be prepared for playback. \(detail)"
        case .exportFailed(let detail):
            return "The export did not finish. \(detail)"
        case .exportCancelled:
            return "The export was cancelled."
        case .exportStoppedInBackground:
            return "The export stopped because Montara left the screen. iOS does not let apps render video in the background, so keep Montara open while it exports, then try again."
        case .exportUnavailable(let detail):
            return detail
        case .photosAccessDenied:
            return "Montara is not allowed to add videos to your library. Turn on access in Settings > Privacy & Security > Photos > Montara, or use Share instead."
        case .photosSaveFailed:
            return "The video could not be saved to your library. Try again, or use Share instead."
        case .reverseFailed(let detail):
            return "The reversed copy could not be made. \(detail)"
        case .reverseCancelled:
            return "Reversing was cancelled."
        case .frameGrabFailed:
            return "The frame at the playhead could not be captured. Move the playhead a little and try again."
        case .lutInvalid(let detail):
            return "This .cube file cannot be used: \(detail)"
        case .captionsNotAuthorized:
            return "Montara needs permission for speech recognition to make captions. Turn it on in Settings > Privacy & Security > Speech Recognition."
        case .captionsNotSupported(let language):
            return "Auto captions need on-device speech recognition, which this device does not offer for \(language). Nothing is sent to a server, so captions are not available here. You can still add text by hand."
        case .captionsUnavailableNow:
            return "Speech recognition is not available right now. Try again in a moment."
        case .captionsNoSpeech:
            return "No speech was found in this project's sound."
        case .captionsFailed(let detail):
            return "Captions could not be made. \(detail)"
        case .microphoneDenied:
            return "Montara is not allowed to use the microphone. Turn it on in Settings > Privacy & Security > Microphone > Montara."
        case .recordingFailed(let detail):
            return "The recording could not be made. \(detail)"
        case .samplesMissing:
            return "The sample footage is not included in this build."
        }
    }

    /// Maps system errors to a plain message (out of space is the common one).
    static func describe(_ error: Error) -> String {
        if let e = error as? MTEngineError { return e.errorDescription ?? "" }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && (ns.code == NSFileWriteOutOfSpaceError) { return MTEngineError.notEnoughSpace.errorDescription ?? "" }
        if ns.domain == NSPOSIXErrorDomain && ns.code == 28 { return MTEngineError.notEnoughSpace.errorDescription ?? "" }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain, underlying.code == 28 {
            return MTEngineError.notEnoughSpace.errorDescription ?? ""
        }
        return ns.localizedDescription
    }
}
