import AVFoundation
import Observation

@Observable final class VoiceRecorder {
    private(set) var recording = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var unwanted = false
    @ObservationIgnored private var from = 0.0
    @ObservationIgnored private var lead = 0.0

    /// Returns false when nothing was started: one is already being set up, or `stop` was called meanwhile.
    /// `playhead` is read once the microphone is running.
    func start(at playhead: @escaping () -> Double) async throws -> Bool {
        guard !opening, recorder == nil else { return false }
        opening = true
        unwanted = false
        defer { opening = false }
        guard await AVAudioApplication.requestRecordPermission() else { throw EngineError("Allow the microphone in Settings to record a voiceover.") }
        guard !unwanted else { return false }
        let r = try await Self.open()
        // The editor may have closed while the microphone was opening. It must not stay on.
        if unwanted { r.stop(); r.deleteRecording(); return false }
        recorder = r
        from = playhead()
        lead = 0
        recording = true
        return true
    }

    /// Opening the microphone can take a while, so it never happens on the main thread.
    @concurrent private static func open() async throws -> sending AVAudioRecorder {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        let url = URL.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString.prefix(8)).m4a")
        let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
        guard r.record() else { throw EngineError("Couldn't start recording.") }
        return r
    }

    /// The microphone runs about a quarter of a second before the picture moves. Measures that moment, so speech
    /// lands where it was spoken.
    func align(to playhead: @escaping () -> Double) {
        Task {
            while recording, playhead() <= from { try? await Task.sleep(for: .milliseconds(4)) }
            if recording, let r = recorder { lead = max(0, r.currentTime - (playhead() - from)) }
        }
    }

    func stop() -> (url: URL, start: Double, lead: Double)? {
        guard let r = recorder else { unwanted = opening; return nil }
        r.stop()
        recorder = nil
        recording = false
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        return (r.url, from, lead)
    }
}
