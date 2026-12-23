import AVFoundation
import Observation

@Observable final class VoiceRecorder {
    private(set) var recording = false
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var from = 0.0

    func start(at t: Double) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw EngineError("Allow the microphone in Settings to record a voiceover.") }
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try s.setActive(true)
        let url = URL.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString.prefix(8)).m4a")
        let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
        guard r.record() else { throw EngineError("Couldn't start recording.") }
        recorder = r
        from = t
        recording = true
    }
    func stop() -> (url: URL, start: Double)? {
        guard let r = recorder else { return nil }
        r.stop()
        recorder = nil
        recording = false
        return (r.url, from)
    }
}
