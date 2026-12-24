import AVFoundation
import Foundation

nonisolated struct EngineError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }

    /// What to tell the person about any error.
    static func plain(_ e: Error) -> String {
        let n = e as NSError
        guard n.domain == AVFoundationErrorDomain, n.code == AVError.Code.operationInterrupted.rawValue else { return e.localizedDescription }
        return "That stopped because the app left the screen. Please try again."
    }
}

nonisolated func cm(_ seconds: Double) -> CMTime { CMTime(value: Int64((seconds * 60000).rounded()), timescale: 60000) }

nonisolated struct BuiltTimeline: @unchecked Sendable {
    var composition: AVMutableComposition
    var tracks: [UUID: CMPersistentTrackID]
    var audioTracks: [CMPersistentTrackID: [AudioSpan]]
    var duration: Double
    var folder: URL
    /// Tracks with footage that has more than eight bits a colour.
    var deep: Set<CMPersistentTrackID> = []

    struct AudioSpan: Sendable { var id: UUID; var start: Double; var duration: Double }

    /// Cheap to rebuild: carries every visual setting but no media edits.
    func videoComposition(_ project: Project, size: CGSize, fps: Int, fine: Bool = false) -> AVMutableVideoComposition {
        var scene = RenderScene(project: project, tracks: tracks, folder: folder)
        scene.fine = fine
        let v = AVMutableVideoComposition()
        v.customVideoCompositorClass = SceneCompositor.self
        v.renderSize = size
        v.frameDuration = CMTime(value: 1, timescale: Int32(fps))
        v.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        v.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        v.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        // One instruction per stretch of time that uses the same source tracks.
        var spans: [(id: CMPersistentTrackID, start: CMTime, end: CMTime)] = []
        for p in scene.placed { if let id = tracks[p.clip.id] { spans.append((id, cm(p.start), cm(p.end))) } }
        for o in project.overlays { if let id = tracks[o.id] { spans.append((id, cm(o.start), cm(o.start + o.duration))) } }
        let end = max(composition.duration, cm(duration))
        var cuts = Set([CMTime.zero, end])
        for s in spans { cuts.insert(s.start); cuts.insert(s.end) }
        let times = cuts.filter { $0 >= .zero && $0 <= end }.sorted()
        v.instructions = zip(times, times.dropFirst()).map { a, b in
            let used = Set(spans.filter { $0.start < b && $0.end > a }.map(\.id))
            return SceneInstruction(range: CMTimeRange(start: a, end: b), tracks: used.sorted(), scene: scene)
        }
        return v
    }

    func audioMix(_ project: Project) -> AVMutableAudioMix {
        struct Level { var volume, fadeIn, fadeOut: Double }
        var levels: [UUID: Level] = [:]
        for p in project.placed {
            levels[p.clip.id] = Level(volume: p.clip.volume, fadeIn: max(p.clip.fadeIn, p.overlapIn), fadeOut: max(p.clip.fadeOut, p.overlapOut))
        }
        for o in project.overlays { levels[o.id] = Level(volume: o.volume, fadeIn: o.fadeIn, fadeOut: o.fadeOut) }
        for a in project.audios { levels[a.id] = Level(volume: a.volume, fadeIn: a.fadeIn, fadeOut: a.fadeOut) }
        let mix = AVMutableAudioMix()
        mix.inputParameters = audioTracks.compactMap { id, spans in
            guard let track = composition.track(withTrackID: id) else { return nil }
            let p = AVMutableAudioMixInputParameters(track: track)
            p.audioTimePitchAlgorithm = .spectral
            for s in spans {
                guard let l = levels[s.id] else { continue }
                let v = Float(l.volume), fi = min(l.fadeIn, s.duration / 2), fo = min(l.fadeOut, s.duration / 2)
                if fi > 0.01 {
                    p.setVolumeRamp(fromStartVolume: 0, toEndVolume: v, timeRange: CMTimeRange(start: cm(s.start), duration: cm(fi)))
                } else { p.setVolume(v, at: cm(s.start)) }
                if fo > 0.01 {
                    p.setVolumeRamp(fromStartVolume: v, toEndVolume: 0, timeRange: CMTimeRange(start: cm(s.start + s.duration - fo), duration: cm(fo)))
                }
            }
            return p
        }
        return mix
    }
}

nonisolated enum TimelineBuilder {
    /// Changes only when media has to be laid out again. Everything else is a cheap visual update.
    static func structure(_ p: Project) -> Int {
        var h = Hasher()
        for c in p.placed { layout(c.clip, c.start, &h) }
        for o in p.overlays { layout(o, o.start, &h) }
        for a in p.audios {
            h.combine(a.id); h.combine(a.media.file); h.combine(a.start); h.combine(a.sourceStart)
            h.combine(a.sourceDuration); h.combine(a.speed)
        }
        h.combine(p.duration)
        return h.finalize()
    }
    private static func layout(_ c: Clip, _ start: Double, _ h: inout Hasher) {
        h.combine(c.id); h.combine(c.media.file); h.combine(start); h.combine(c.sourceStart)
        h.combine(c.sourceDuration); h.combine(c.speed); h.combine(c.speedCurve)
    }

    private struct Pool {
        let type: AVMediaType
        let composition: AVMutableComposition
        var ends: [(track: AVMutableCompositionTrack, end: Double)] = []
        mutating func take(from start: Double, to end: Double) throws -> AVMutableCompositionTrack {
            if let i = ends.firstIndex(where: { $0.end <= start + 0.0001 }) { ends[i].end = end; return ends[i].track }
            guard let t = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw EngineError("Too many layers play at the same time.")
            }
            ends.append((t, end))
            return t
        }
    }

    @concurrent static func build(_ project: Project, folder: URL) async throws -> BuiltTimeline {
        let comp = AVMutableComposition(), total = max(project.duration, 0.1)
        // A blank track keeps the compositor running where only stills or text are on screen.
        let blank = AVURLAsset(url: try await MediaKit.blankVideo())
        if let source = try await blank.loadTracks(withMediaType: .video).first,
           let base = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let r = try await source.load(.timeRange)
            try base.insertTimeRange(r, of: source, at: .zero)
            base.scaleTimeRange(CMTimeRange(start: .zero, duration: r.duration), toDuration: cm(total))
        }
        var video = Pool(type: .video, composition: comp), audio = Pool(type: .audio, composition: comp)
        var map: [UUID: CMPersistentTrackID] = [:], sound: [CMPersistentTrackID: [BuiltTimeline.AudioSpan]] = [:]
        var loaded: [String: (video: (AVAssetTrack, CMTimeRange)?, audio: (AVAssetTrack, CMTimeRange)?)] = [:]
        var assets: [AVURLAsset] = []

        func source(_ file: String) async throws -> (video: (AVAssetTrack, CMTimeRange)?, audio: (AVAssetTrack, CMTimeRange)?) {
            if let hit = loaded[file] { return hit }
            let asset = AVURLAsset(url: folder.appendingPathComponent(file), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            assets.append(asset)
            var out: (video: (AVAssetTrack, CMTimeRange)?, audio: (AVAssetTrack, CMTimeRange)?) = (nil, nil)
            if let v = try await asset.loadTracks(withMediaType: .video).first { out.video = (v, try await v.load(.timeRange)) }
            if let a = try await asset.loadTracks(withMediaType: .audio).first { out.audio = (a, try await a.load(.timeRange)) }
            loaded[file] = out
            return out
        }

        func insert(_ pieces: [(source: Double, length: Double, plays: Double)], _ s: (AVAssetTrack, CMTimeRange),
                    into track: AVMutableCompositionTrack, at start: Double) throws {
            var at = start
            for p in pieces {
                let from = cm(at), to = cm(at + p.plays)
                at += p.plays
                let want = CMTimeRange(start: s.1.start + cm(p.source), duration: cm(p.length))
                let have = want.intersection(s.1)
                guard to > from, have.duration > .zero else { continue }
                try track.insertTimeRange(have, of: s.0, at: from)
                let target = CMTimeMultiplyByFloat64(to - from, multiplier: have.duration.seconds / max(want.duration.seconds, 0.0001))
                if target != have.duration { track.scaleTimeRange(CMTimeRange(start: from, duration: have.duration), toDuration: target) }
            }
        }

        let clips = (project.placed.map { ($0.clip, $0.start, $0.duration) } + project.overlays.map { ($0, $0.start, $0.duration) })
            .filter { !$0.0.isImage }.sorted { $0.1 < $1.1 }
        var audible: [(id: UUID, start: Double, duration: Double, pieces: [(source: Double, length: Double, plays: Double)], track: (AVAssetTrack, CMTimeRange))] = []
        for (clip, start, length) in clips {
            let s = try await source(clip.media.file)
            if let v = s.video {
                let track = try video.take(from: start, to: start + length)
                try insert(clip.pieces, v, into: track, at: start)
                map[clip.id] = track.trackID
            }
            if let a = s.audio { audible.append((clip.id, start, length, clip.pieces, a)) }
        }
        for item in project.audios where item.start < total {
            guard let a = try await source(item.media.file).audio else { continue }
            // Stop at the end of the picture.
            let length = min(item.duration, total - item.start)
            audible.append((item.id, item.start, length, [(item.sourceStart, length * item.speed, length)], a))
        }
        for a in audible.sorted(by: { $0.start < $1.start }) {
            let track = try audio.take(from: a.start, to: a.start + a.duration)
            try insert(a.pieces, a.track, into: track, at: a.start)
            sound[track.trackID, default: []].append(.init(id: a.id, start: a.start, duration: a.duration))
        }
        withExtendedLifetime(assets) {}
        var deep: Set<CMPersistentTrackID> = []
        for t in comp.tracks(withMediaType: .video) where FrameFeed.deep(try await t.load(.formatDescriptions)) { deep.insert(t.trackID) }
        return BuiltTimeline(composition: comp, tracks: map, audioTracks: sound, duration: total, folder: folder, deep: deep)
    }
}
