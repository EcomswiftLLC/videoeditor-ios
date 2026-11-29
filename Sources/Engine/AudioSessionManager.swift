import Foundation
import AVFoundation

/// The app's audio session. Preview playback uses `.playback` (sound plays even with the silent switch on, like
/// every video app). While a voiceover records, the session stays in `.playAndRecord` (set by VoiceoverRecorder,
/// speaker and Bluetooth allowed) so the preview can play along and the microphone keeps working.
enum AudioSessionManager {
    private static let lock = NSLock()
    private static var recordingCount = 0

    /// True while a voiceover is recording; `activatePlayback()` then leaves the session alone.
    static var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return recordingCount > 0
    }

    /// Called by VoiceoverRecorder.
    static func recordingStarted() {
        lock.lock(); recordingCount += 1; lock.unlock()
    }

    /// Called by VoiceoverRecorder.
    static func recordingEnded() {
        lock.lock(); recordingCount = max(0, recordingCount - 1); lock.unlock()
    }

    /// Video playback: category `.playback`, mode `.moviePlayback`. Safe to call repeatedly. Does nothing while a
    /// voiceover is recording (switching category would cut the microphone).
    static func activatePlayback() {
        guard !isRecording else { return }
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .moviePlayback {
            try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        }
        try? session.setActive(true)
    }
}
