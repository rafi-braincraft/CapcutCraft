import Accelerate
import AVFoundation
import Foundation

nonisolated enum AudioLab {
    // MARK: Analysis

    static func samples(_ url: URL, rate: Double) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw EngineError("There's no sound here.") }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? EngineError("Couldn't read the sound.") }
        var all: [Float] = []
        while let s = out.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(s) {
            let n = CMBlockBufferGetDataLength(block) / 4, from = all.count
            all.append(contentsOf: repeatElement(0, count: n))
            all.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress! + from * 4) }
        }
        return all
    }

    static func peaks(_ s: [Float], per n: Int) -> [Float] {
        stride(from: 0, to: s.count, by: n).map { i in
            s.withUnsafeBufferPointer { vDSP.maximumMagnitude(UnsafeBufferPointer(rebasing: $0[i..<min(i + n, s.count)])) }
        }
    }

    /// Onsets where loudness jumps well above its recent average.
    static func beats(_ url: URL) async throws -> [Double] {
        let rate = 11025.0, hop = 256
        let s = try await samples(url, rate: rate)
        guard s.count > hop * 50 else { return [] }
        var energy: [Float] = [], low: Float = 0
        for i in stride(from: 0, to: s.count - hop, by: hop) {
            var sum: Float = 0
            for k in i..<(i + hop) { low += 0.12 * (s[k] - low); sum += low * low } // keep the bass, where the beat lives
            energy.append(log(1 + 1000 * sum / Float(hop)))
        }
        let flux = zip(energy.dropFirst(), energy).map { max($0 - $1, 0) }
        let win = Int(rate / Double(hop) * 0.7), gap = 0.28
        var out: [Double] = []
        for i in 2..<max(flux.count - 2, 2) {
            let a = max(0, i - win), b = min(flux.count, i + win)
            let mean = flux[a..<b].reduce(0, +) / Float(b - a)
            let t = Double((i + 1) * hop) / rate
            if flux[i] > mean * 2.2 + 0.05, flux[i] >= flux[i - 1], flux[i] >= flux[i + 1], t - (out.last ?? -1) > gap { out.append(t) }
        }
        return out
    }

    /// Quiet stretches longer than `minimum`, with a little room kept on each side.
    static func silences(_ url: URL, minimum: Double = 0.55) async throws -> [Range<Double>] {
        let p = peaks(try await samples(url, rate: 8000), per: 400) // 50 ms windows
        guard let top = p.max(), top > 0.01 else { return [] }
        let floor = max(top * 0.06, 0.006)
        var out: [Range<Double>] = [], start: Int?
        for i in 0...p.count {
            if i < p.count, p[i] < floor { start = start ?? i } else if let s = start {
                let a = Double(s) * 0.05 + 0.12, b = Double(i) * 0.05 - 0.12
                if b - a >= minimum { out.append(a..<b) }
                start = nil
            }
        }
        return out
    }

    // MARK: Voice effects

    static let voices = ["Clear voice", "Deep", "Chipmunk", "Robot", "Radio", "Cave", "Hall", "Monster", "Whisper room", "Megaphone"]

    static func process(_ file: String, voice: String, in folder: URL, name: String) async throws -> MediaRef {
        // AVAudioFile can't open every container, so normalise to m4a first.
        let source = try await MediaKit.extractAudio(file, in: folder, name: name)
        let input = folder.appendingPathComponent(source.file)
        defer { try? FileManager.default.removeItem(at: input) }
        let out = "\(UUID().uuidString.prefix(12)).m4a"
        try await Task.detached(priority: .userInitiated) { try autoreleasepool { try render(input, voice, folder.appendingPathComponent(out)) } }.value
        return try await MediaKit.probe(out, in: folder, name: name)
    }

    private static func render(_ url: URL, _ voice: String, _ out: URL) throws {
        let file = try AVAudioFile(forReading: url), format = file.processingFormat
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        engine.attach(player)
        var chain: [AVAudioNode] = []
        func pitch(_ cents: Float) { let n = AVAudioUnitTimePitch(); n.pitch = cents; chain.append(n) }
        func reverb(_ p: AVAudioUnitReverbPreset, _ wet: Float) { let n = AVAudioUnitReverb(); n.loadFactoryPreset(p); n.wetDryMix = wet; chain.append(n) }
        func distort(_ p: AVAudioUnitDistortionPreset, _ wet: Float, _ gain: Float = -6) {
            let n = AVAudioUnitDistortion(); n.loadFactoryPreset(p); n.wetDryMix = wet; n.preGain = gain; chain.append(n)
        }
        func eq(_ bands: [(AVAudioUnitEQFilterType, Float, Float)]) {
            let n = AVAudioUnitEQ(numberOfBands: bands.count)
            for (b, v) in zip(n.bands, bands) { b.filterType = v.0; b.frequency = v.1; b.gain = v.2; b.bandwidth = 1; b.bypass = false }
            chain.append(n)
        }
        switch voice {
        case "Clear voice":
            eq([(.highPass, 90, 0), (.parametric, 260, -3), (.parametric, 3200, 4), (.highShelf, 9000, 2)])
            chain.append(AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
                componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_DynamicsProcessor,
                componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)))
        case "Deep": pitch(-450)
        case "Chipmunk": pitch(900)
        case "Robot": pitch(-120); distort(.speechGoldenPi, 45)
        case "Radio": eq([(.highPass, 480, 0), (.lowPass, 3200, 0), (.parametric, 1500, 6)]); distort(.speechRadioTower, 25)
        case "Cave": reverb(.cathedral, 55)
        case "Hall": reverb(.largeHall, 38)
        case "Monster": pitch(-900); distort(.multiBrokenSpeaker, 18); reverb(.mediumHall, 20)
        case "Whisper room": eq([(.highPass, 700, 0), (.highShelf, 5000, 7)]); reverb(.smallRoom, 35)
        default: eq([(.highPass, 600, 0), (.lowPass, 4000, 0), (.parametric, 1900, 9)]); distort(.speechWaves, 20)
        }
        var last: AVAudioNode = player
        for n in chain { engine.attach(n); engine.connect(last, to: n, format: format); last = n }
        engine.connect(last, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        player.scheduleFile(file, at: nil)
        player.play()
        let writer = try AVAudioFile(forWriting: out, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                                                 AVNumberOfChannelsKey: format.channelCount, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
        while engine.manualRenderingSampleTime < file.length {
            let n = AVAudioFrameCount(min(4096, file.length - engine.manualRenderingSampleTime))
            switch try engine.renderOffline(n, to: buffer) {
            case .success: try writer.write(from: buffer)
            case .error: throw EngineError("Couldn't apply the voice effect.")
            default: break
            }
        }
        engine.stop()
        if #available(iOS 18, *) { writer.close() }
    }

    // MARK: Text to speech

    static func speak(_ text: String, voice id: String?, rate: Float, in folder: URL) async throws -> MediaRef {
        let u = AVSpeechUtterance(string: text)
        u.voice = id.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        u.rate = rate
        let name = "\(UUID().uuidString.prefix(12)).caf", url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await SpeechWriter().write(u, to: url)
        return try await MediaKit.probe(name, in: folder, name: String(text.prefix(24)))
    }

    private final class SpeechWriter: @unchecked Sendable {
        private let synth = AVSpeechSynthesizer()
        private var file: AVAudioFile?
        private var done: CheckedContinuation<Void, Error>?

        func write(_ u: AVSpeechUtterance, to url: URL) async throws {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                done = c
                synth.write(u) { [self] buffer in
                    guard let done, let b = buffer as? AVAudioPCMBuffer else { return }
                    func finish(_ r: Result<Void, Error>) { self.done = nil; file = nil; done.resume(with: r) }
                    if b.frameLength == 0 {
                        finish(file == nil ? .failure(EngineError("This voice couldn't read the text.")) : .success(()))
                        return
                    }
                    do {
                        if file == nil { file = try AVAudioFile(forWriting: url, settings: b.format.settings, commonFormat: b.format.commonFormat, interleaved: b.format.isInterleaved) }
                        try file?.write(from: b)
                    } catch { finish(.failure(error)) }
                }
            }
        }
    }

    // MARK: Built-in sounds, synthesised so there is nothing to license

    static let sounds = ["Whoosh", "Pop", "Click", "Ding", "Riser", "Boom", "Glitch", "Shutter", "Heartbeat", "Kick beat", "Lo-fi loop"]

    static func synth(_ name: String, in folder: URL) async throws -> MediaRef {
        let rate = 44100.0
        let lengths: [String: Double] = ["Whoosh": 0.7, "Pop": 0.15, "Click": 0.06, "Ding": 1.4, "Riser": 2.5, "Boom": 1.8, "Glitch": 0.5, "Shutter": 0.25, "Heartbeat": 1.0, "Kick beat": 8.0, "Lo-fi loop": 16.0]
        let length: Double = lengths[name] ?? 1
        var low = 0.0, phase = 0.0, seed: UInt64 = 88172645463325252
        func rnd() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(seed % 20001) / 10000 - 1 }
        func tone(_ f: Double, _ t: Double) -> Double { sin(2 * .pi * f * t) }
        func kick(_ t: Double) -> Double { t < 0 ? 0 : sin(2 * .pi * (48 * t + 9 * (1 - exp(-t * 28)))) * exp(-t * 7) }
        func hat(_ t: Double) -> Double { t < 0 ? 0 : rnd() * exp(-t * 60) * 0.25 }
        let chords: [[Double]] = [[220, 261.6, 329.6, 392], [174.6, 220, 261.6, 329.6], [130.8, 196, 246.9, 329.6], [196, 246.9, 293.7, 349.2]]
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let count = Int(length * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for i in 0..<count {
            let t = Double(i) / rate, x = t / length
            var v: Double
            switch name {
            case "Whoosh":
                let swell: Double = pow(sin(x * .pi), 2)
                low += (0.02 + 0.3 * swell) * (rnd() - low)
                v = low * swell * 1.6
            case "Pop": phase += (900 - 700 * x) / rate; v = sin(2 * .pi * phase) * exp(-t * 28)
            case "Click": v = rnd() * exp(-t * 160)
            case "Ding":
                let partials: Double = tone(1318, t) + 0.5 * tone(2637, t) + 0.25 * tone(3951, t)
                v = partials * exp(-t * 3.4) * 0.5
            case "Riser":
                phase += (120 + 1400 * x * x) / rate
                low += 0.25 * (rnd() - low)
                let body: Double = sin(2 * .pi * phase) * 0.4 + low * 0.7
                v = body * x * x
            case "Boom": low += 0.04 * (rnd() - low); v = kick(t * 0.6) * 0.9 + low * exp(-t * 2.5)
            case "Glitch":
                let step = Int(t * 38), pitch = Double((step * 613) % 1800 + 200)
                v = step * 7 % 3 == 0 ? 0 : (tone(pitch, t) > 0 ? 0.4 : -0.4)
            case "Shutter":
                let second: Double = t > 0.11 ? exp(-(t - 0.11) * 70) : 0
                v = rnd() * (exp(-t * 90) + second) * 0.8
            case "Heartbeat":
                let second: Double = t > 0.28 ? 0.7 * kick((t - 0.28) * 0.8) : 0
                v = kick(t * 0.8) + second
            case "Kick beat":
                let b = t.truncatingRemainder(dividingBy: 0.5)
                v = kick(b) * 0.9 + hat(b - 0.25)
            default:
                let beat = 60.0 / 80, b = t.truncatingRemainder(dividingBy: beat * 2)
                let bar = Int(t / (beat * 4)) % 4, into = t.truncatingRemainder(dividingBy: beat * 4)
                var chord = 0.0
                for f in chords[bar] { chord += tone(f, t) + 0.3 * tone(f * 2, t) }
                let shape: Double = 0.07 * min(into * 6, 1) * exp(-into * 0.5)
                let pad: Double = chord * shape
                low += 0.12 * (rnd() - low)
                let snare: Double = b > beat ? rnd() * exp(-(b - beat) * 22) * 0.22 : 0
                let tick: Double = hat(t.truncatingRemainder(dividingBy: beat / 2)) * 0.4
                v = pad + kick(b) * 0.55 + snare + tick + low * 0.02
            }
            buffer.floatChannelData![0][i] = Float(min(max(v, -1), 1)) * 0.85
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = "\(UUID().uuidString.prefix(12)).caf"
        // The header is only complete once the file object is gone, so make that happen here.
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: folder.appendingPathComponent(out), settings: format.settings)
            try file.write(from: buffer)
            if #available(iOS 18, *) { file.close() }
        }
        return try await MediaKit.probe(out, in: folder, name: name)
    }
}
