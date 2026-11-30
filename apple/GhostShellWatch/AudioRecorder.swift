import AVFAudio
import GhostShellKit

/// The watch's microphone. It records speech-sized AAC, small enough to cross to the iPhone quickly.
/// The `audio` background mode keeps a recording going when the wrist drops, once it has started in the foreground.
@MainActor
final class AudioRecorder: RecordingEngine {
    private var recorder: AVAudioRecorder?

    var micAllowed: Bool? {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        default: nil
        }
    }

    func requestMic() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func start(to url: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        // A little past the longest recording, so the flow's own stop at the limit always comes first.
        guard recorder.record(forDuration: TimeInterval(WatchRelay.maxRecordingSeconds + 5)) else { throw CocoaError(.fileWriteUnknown) }
        self.recorder = recorder
        RecordingFiles.protect(url)
    }

    func stop() {
        recorder?.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    func discard() {
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }
}
