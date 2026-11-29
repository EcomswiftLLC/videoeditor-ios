import Foundation
import AVFoundation

/// The app's audio session. Preview playback uses `.playback` (sound plays even with the silent switch on, like
/// every video app); the voiceover recorder switches to play-and-record and back.
enum AudioSessionManager {
    /// Video playback: category `.playback`, mode `.moviePlayback`. Safe to call repeatedly.
    static func activatePlayback() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .moviePlayback {
            try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        }
        try? session.setActive(true)
    }
}
