import AVFoundation
import CoreImage
import Observation
import SwiftUI

enum Selection: Hashable {
    case clip(UUID), overlay(UUID), text(UUID), audio(UUID), effect(UUID)
    var id: UUID {
        switch self { case .clip(let i), .overlay(let i), .text(let i), .audio(let i), .effect(let i): i }
    }
}

enum Panel: Hashable {
    case canvas, background, effects, looks, adjust, hsl, curves, text, textStyle, stickers, captions, transcript, speech, sounds
    case speed, volume, animate, mask, blend, chroma, crop, transform, keyframes, voice, transition(UUID), layer
}

@Observable final class EditorModel {
    struct Busy { var title: String; var progress: Double? }

    private(set) var project: Project
    var playhead = 0.0
    private(set) var playing = false
    var selection: Selection?
    var panel: Panel?
    private(set) var busy: Busy?
    var alert: String?
    private(set) var undoStack: [Project] = []
    private(set) var redoStack: [Project] = []
    let player = AVPlayer()
    /// Set when the player can't show compositions itself; `frame` then holds the picture.
    private(set) var usesPump = EditorModel.playerRejects
    private(set) var frame: CGImage?
    @ObservationIgnored private static var playerRejects = false
    @ObservationIgnored private var statusWatch: NSKeyValueObservation?
    @ObservationIgnored private var pump: Task<Void, Never>?
    @ObservationIgnored private var stillWanted = false
    @ObservationIgnored private var stillTask: Task<Void, Never>?
    let previews: MediaPreviews
    let folder: URL

    @ObservationIgnored private let store: ProjectStore
    @ObservationIgnored private var built: BuiltTimeline?
    @ObservationIgnored private var builtKey: Int?
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lastEdit: (key: String, at: Date)?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var seekingNow = false
    /// While a finger is trimming, the timeline updates but playback is rebuilt only on release.
    @ObservationIgnored var holdRefresh = false { didSet { if oldValue && !holdRefresh { refresh() } } }

    init(project: Project, store: ProjectStore) {
        self.project = project
        self.store = store
        folder = ProjectStore.folder(project.id)
        previews = MediaPreviews(folder: folder)
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.playing else { return }
                self.playhead = min(max(t.seconds, 0), self.duration)
                if self.player.rate == 0, self.playhead >= self.duration - 0.06 { self.playing = false }
            }
        }
        if project.isPhoto, let c = project.clips.first { selection = .clip(c.id) }
        refresh()
    }

    var duration: Double { project.duration }

    func close() {
        player.pause()
        playing = false
        pump?.cancel()
        statusWatch = nil
        work?.cancel()
        saving?.cancel()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        player.replaceCurrentItem(with: nil)
        try? store.save(project)
        let p = project
        ProjectStore.clean(p)
        Task { await ProjectStore.makeCover(p); store.reload() }
    }

    // MARK: Editing and undo

    /// Edits sharing a `key` in quick succession become one undo step, so a slider drag undoes in one tap.
    func change(_ key: String? = nil, _ edit: (inout Project) -> Void) {
        var next = project
        edit(&next)
        guard next != project else { return }
        let now = Date()
        if key == nil || lastEdit?.key != key || now.timeIntervalSince(lastEdit!.at) > 1 {
            undoStack.append(project)
            if undoStack.count > 80 { undoStack.removeFirst() }
        }
        lastEdit = key.map { ($0, now) }
        redoStack = []
        commit(next)
    }

    func undo() { guard let p = undoStack.popLast() else { return }; redoStack.append(project); lastEdit = nil; commit(p) }
    func redo() { guard let p = redoStack.popLast() else { return }; undoStack.append(project); lastEdit = nil; commit(p) }

    private func commit(_ p: Project) {
        project = p
        if let s = selection, !exists(s) { selection = nil; panel = nil }
        if playhead > duration { playhead = duration }
        refresh()
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            try? store.save(project)
        }
    }

    private func exists(_ s: Selection) -> Bool {
        switch s {
        case .clip(let i): project.clips.contains { $0.id == i }
        case .overlay(let i): project.overlays.contains { $0.id == i }
        case .text(let i): project.texts.contains { $0.id == i }
        case .audio(let i): project.audios.contains { $0.id == i }
        case .effect(let i): project.effects.contains { $0.id == i }
        }
    }

    // MARK: Playback

    private func refresh() {
        stale = true
        guard refreshing == nil, !holdRefresh else { return }
        refreshing = Task {
            while stale {
                stale = false
                await apply()
            }
            refreshing = nil
        }
    }

    private var previewSize: CGSize { project.size(short: project.isPhoto ? 1080 : 720) }

    private func apply() async {
        let p = project
        guard p.duration > 0 else { player.replaceCurrentItem(with: nil); built = nil; builtKey = nil; return }
        let key = TimelineBuilder.structure(p)
        if key != builtKey || built == nil || player.currentItem == nil {
            do {
                let b = try await TimelineBuilder.build(p, folder: folder)
                built = b
                builtKey = key
                let item = AVPlayerItem(asset: b.composition.copy() as! AVComposition)
                item.audioTimePitchAlgorithm = .spectral
                if !usesPump { item.videoComposition = b.videoComposition(p, size: previewSize, fps: 30); watch(item) }
                item.audioMix = b.audioMix(p)
                player.replaceCurrentItem(with: item)
                await player.seek(to: cm(min(playhead, max(p.duration - 0.02, 0))), toleranceBefore: .zero, toleranceAfter: .zero)
                if playing { player.play() }
            } catch { alert = error.localizedDescription }
        } else if let b = built, let item = player.currentItem {
            if !usesPump { item.videoComposition = b.videoComposition(p, size: previewSize, fps: 30) }
            item.audioMix = b.audioMix(p)
            if !playing { await player.seek(to: cm(min(playhead, max(p.duration - 0.02, 0))), toleranceBefore: .zero, toleranceAfter: .zero) }
        }
        if playing { startPump() } else { showStill() }
    }

    private func watch(_ item: AVPlayerItem) {
        statusWatch = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.usesPump, self.player.currentItem === item else { return }
                Self.playerRejects = true
                self.usesPump = true
                self.builtKey = nil
                self.refresh()
            }
        }
    }

    private func showStill() {
        guard usesPump else { return }
        stillWanted = true
        guard stillTask == nil else { return }
        stillTask = Task {
            while stillWanted, let b = built {
                stillWanted = false
                let image = await FramePump.still(b, project, at: min(playhead, max(duration - 0.04, 0)))
                if !playing, let image { frame = image }
            }
            stillTask = nil
        }
    }

    private func startPump() {
        pump?.cancel()
        guard usesPump, playing, let b = built else { return }
        let p = project, from = min(max(player.currentTime().seconds, 0), max(b.duration - 0.05, 0))
        let show: @MainActor @Sendable (CGImage) -> Void = { [weak self] in if self?.playing == true { self?.frame = $0 } }
        pump = Task { [player] in await FramePump.play(b, p, from: from, player: player, show: show) }
    }

    func togglePlay() { playing ? pause() : play() }
    func pause() {
        player.pause()
        guard playing else { return }
        playing = false
        pump?.cancel()
        showStill()
    }
    func play() {
        guard duration > 0 else { return }
        if playhead >= duration - 0.05 { playhead = 0 }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        playing = true
        let from = playhead
        Task {
            await player.seek(to: cm(from), toleranceBefore: .zero, toleranceAfter: .zero)
            guard playing else { return }
            player.play()
            startPump()
        }
    }

    /// Only the newest position is decoded, so scrubbing stays responsive on long clips.
    func scrub(to t: Double) {
        if playing { pause() }
        playhead = min(max(t, 0), duration)
        seekTarget = min(playhead, max(duration - 0.02, 0))
        showStill()
        guard !seekingNow else { return }
        seekingNow = true
        Task {
            while let t = seekTarget {
                seekTarget = nil
                await player.seek(to: cm(t), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            seekingNow = false
        }
    }

    // MARK: Selected item

    func clip(_ id: UUID) -> Clip? { project.clips.first { $0.id == id } ?? project.overlays.first { $0.id == id } }
    var selectedClip: Clip? {
        switch selection { case .clip(let i), .overlay(let i): clip(i); default: nil }
    }
    var selectedText: TextItem? { if case .text(let i) = selection { project.texts.first { $0.id == i } } else { nil } }
    var selectedAudio: AudioItem? { if case .audio(let i) = selection { project.audios.first { $0.id == i } } else { nil } }
    var selectedEffect: EffectItem? { if case .effect(let i) = selection { project.effects.first { $0.id == i } } else { nil } }

    func start(of id: UUID) -> Double {
        project.placed.first { $0.clip.id == id }?.start ?? project.overlays.first { $0.id == id }?.start
            ?? project.texts.first { $0.id == id }?.start ?? project.audios.first { $0.id == id }?.start
            ?? project.effects.first { $0.id == id }?.start ?? 0
    }

    func editClip(_ key: String? = nil, _ f: (inout Clip) -> Void) {
        guard let id = selection?.id else { return }
        change(key.map { $0 + id.uuidString }) { p in
            if let i = p.clips.firstIndex(where: { $0.id == id }) { f(&p.clips[i]) }
            else if let i = p.overlays.firstIndex(where: { $0.id == id }) { f(&p.overlays[i]) }
        }
    }
    func editText(_ key: String? = nil, _ f: (inout TextItem) -> Void) {
        guard let id = selection?.id else { return }
        change(key.map { $0 + id.uuidString }) { p in if let i = p.texts.firstIndex(where: { $0.id == id }) { f(&p.texts[i]) } }
    }
    func editAudio(_ key: String? = nil, _ f: (inout AudioItem) -> Void) {
        guard let id = selection?.id else { return }
        change(key.map { $0 + id.uuidString }) { p in if let i = p.audios.firstIndex(where: { $0.id == id }) { f(&p.audios[i]) } }
    }
    func editEffect(_ key: String? = nil, _ f: (inout EffectItem) -> Void) {
        guard let id = selection?.id else { return }
        change(key.map { $0 + id.uuidString }) { p in if let i = p.effects.firstIndex(where: { $0.id == id }) { f(&p.effects[i]) } }
    }

    /// Position controls work the same for clips and text.
    var placeable: (any Placeable)? { selectedClip ?? selectedText }
    var localTime: Double { selection.map { playhead - start(of: $0.id) } ?? 0 }
    func place(_ key: String, _ f: (inout Transform2D) -> Void) {
        let t = localTime
        if selectedText != nil { editText(key) { var v = $0.transform(at: t); f(&v); $0.setTransform(v, at: t) } }
        else { editClip(key) { var v = $0.transform(at: t); f(&v); $0.setTransform(v, at: t) } }
    }
    func editPlaceable(_ key: String? = nil, _ f: (inout any Placeable) -> Void) {
        if selectedText != nil { editText(key) { var p: any Placeable = $0; f(&p); $0 = p as! TextItem } }
        else { editClip(key) { var p: any Placeable = $0; f(&p); $0 = p as! Clip } }
    }
    func toggleKeyframe() {
        let t = localTime
        editPlaceable { p in
            if let i = p.keyframes.firstIndex(where: { abs($0.t - t) < 0.08 }) {
                let last = p.keyframes.count == 1 ? p.keyframes[i].value : nil
                p.keyframes.remove(at: i)
                if let last { p.transform = last }
            } else { p.addKeyframe(p.transform(at: t), at: t) }
        }
    }

    // MARK: Adding

    private func free(_ p: Project, _ start: Double, _ length: Double, _ used: [(Int, Double, Double)]) -> Int {
        Project.freeLane(start..<(start + max(length, 0.05)), in: used.map { ($0.0, $0.1..<($0.1 + max($0.2, 0.05))) })
    }

    func insert(_ media: [MediaRef], asOverlay: Bool) {
        let clips = media.filter { $0.kind != .audio }.map { Clip(media: $0, sourceDuration: $0.kind == .image ? 3 : $0.duration) }
        guard !clips.isEmpty else { return }
        change { p in
            if asOverlay {
                var at = playhead
                for var c in clips {
                    c.start = at
                    c.transform.scale = 0.5
                    if c.isImage == false { c.sourceDuration = min(c.sourceDuration, max(p.duration - at, 1)) }
                    c.lane = free(p, at, c.duration, p.overlays.map { ($0.lane, $0.start, $0.duration) })
                    p.overlays.append(c)
                    at += c.duration
                }
            } else {
                let i = p.placed.first { playhead < $0.start + $0.duration / 2 }?.index ?? p.clips.count
                p.clips.insert(contentsOf: clips, at: i)
            }
        }
        if asOverlay, let id = clips.last?.id { selection = .overlay(id) }
    }

    func importMedia(_ urls: [URL], asOverlay: Bool) {
        run("Importing") { [folder] in
            var refs: [MediaRef] = []
            for u in urls { refs.append(try await MediaKit.add(u, to: folder)) }
            self.insert(refs.filter { $0.kind != .audio }, asOverlay: asOverlay)
            for r in refs where r.kind == .audio { self.addAudio(r) }
        }
    }

    func addAudio(_ m: MediaRef, at time: Double? = nil) {
        var a = AudioItem(media: m, start: time ?? playhead, sourceDuration: m.duration)
        change { p in
            a.lane = free(p, a.start, a.duration, p.audios.map { ($0.lane, $0.start, $0.duration) })
            p.audios.append(a)
        }
        selection = .audio(a.id)
    }

    func addText(_ text: String, style: TextStyle = TextStyle(), sticker: Bool = false) {
        var t = TextItem(text: text, start: project.isPhoto ? 0 : playhead, style: style)
        t.isSticker = sticker
        t.duration = project.isPhoto ? duration : min(3, max(duration - playhead, 1))
        change { p in
            t.lane = free(p, t.start, t.duration, p.texts.map { ($0.lane, $0.start, $0.duration) })
            p.texts.append(t)
        }
        selection = .text(t.id)
    }

    func addLayer(_ kind: LayerKind, _ name: String) {
        if case .effect = selection, let e = selectedEffect, e.kind == kind {
            editEffect { $0.name = name }
            return
        }
        var e = EffectItem(kind: kind, name: name, start: project.isPhoto ? 0 : playhead)
        e.duration = project.isPhoto ? duration : min(3, max(duration - playhead, 0.5))
        change { p in
            e.lane = free(p, e.start, e.duration, p.effects.map { ($0.lane, $0.start, $0.duration) })
            p.effects.append(e)
        }
        selection = .effect(e.id)
    }

    // MARK: Clip operations

    var canSplit: Bool {
        guard let s = selection else { return project.placed.contains { playhead > $0.start + 0.08 && playhead < $0.end - 0.08 } }
        let t = localTime
        let d: Double = switch s {
        case .clip, .overlay: selectedClip?.duration ?? 0
        case .text: selectedText?.duration ?? 0
        case .audio: selectedAudio?.duration ?? 0
        case .effect: selectedEffect?.duration ?? 0
        }
        return t > 0.08 && t < d - 0.08
    }

    func split() {
        guard canSplit else { return }
        let t = playhead
        change { p in
            switch selection {
            case .overlay(let id):
                guard let i = p.overlays.firstIndex(where: { $0.id == id }) else { return }
                let o = p.overlays[i], a = t - o.start
                var tail = o.sliced(from: a, to: o.duration)
                tail.id = UUID()
                tail.start = t
                p.overlays[i] = o.sliced(from: 0, to: a)
                p.overlays.append(tail)
            case .text(let id):
                guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
                var a = p.texts[i], b = a
                let cut = t - a.start
                b.id = UUID(); b.start = t; b.duration = a.end - t; b.animIn = nil
                a.duration = cut; a.animOut = nil
                a.sliceKeyframes(from: 0, to: cut)
                b.sliceKeyframes(from: cut, to: cut + b.duration)
                if !a.words.isEmpty {
                    b.words = a.words.filter { $0.start >= cut }.map { CaptionWord(text: $0.text, start: $0.start - cut, end: $0.end - cut) }
                    a.words = a.words.filter { $0.start < cut }
                    if !a.words.isEmpty, !b.words.isEmpty {
                        a.text = a.words.map(\.text).joined(separator: " ")
                        b.text = b.words.map(\.text).joined(separator: " ")
                    }
                }
                p.texts[i] = a
                p.texts.append(b)
            case .audio(let id):
                guard let i = p.audios.firstIndex(where: { $0.id == id }) else { return }
                var a = p.audios[i], b = a
                let used = (t - a.start) * a.speed
                b.id = UUID(); b.start = t; b.sourceStart += used; b.sourceDuration -= used; b.fadeIn = 0
                a.sourceDuration = used; a.fadeOut = 0
                p.audios[i] = a
                p.audios.append(b)
            case .effect(let id):
                guard let i = p.effects.firstIndex(where: { $0.id == id }) else { return }
                var b = p.effects[i]
                b.id = UUID(); b.start = t; b.duration = p.effects[i].end - t
                p.effects[i].duration = t - p.effects[i].start
                p.effects.append(b)
            default:
                guard let hit = p.placed.last(where: { t > $0.start + 0.08 && t < $0.end - 0.08 }) else { return }
                var tail = hit.clip.sliced(from: t - hit.start, to: hit.duration)
                tail.id = UUID()
                p.clips[hit.index] = hit.clip.sliced(from: 0, to: t - hit.start)
                p.clips.insert(tail, at: hit.index + 1)
            }
        }
    }

    func deleteSelected() {
        guard let id = selection?.id, !(project.isPhoto && project.clips.first?.id == id) else { return }
        change { p in
            p.clips.removeAll { $0.id == id }
            p.overlays.removeAll { $0.id == id }
            p.texts.removeAll { $0.id == id }
            p.audios.removeAll { $0.id == id }
            p.effects.removeAll { $0.id == id }
        }
        panel = nil
    }

    func duplicateSelected() {
        guard let s = selection else { return }
        let id = UUID()
        change { p in
            switch s {
            case .clip(let i):
                guard let n = p.clips.firstIndex(where: { $0.id == i }) else { return }
                var c = p.clips[n]; c.id = id; p.clips.insert(c, at: n + 1)
            case .overlay(let i):
                guard var c = p.overlays.first(where: { $0.id == i }) else { return }
                c.id = id; c.lane = free(p, c.start, c.duration, p.overlays.map { ($0.lane, $0.start, $0.duration) }); p.overlays.append(c)
            case .text(let i):
                guard var c = p.texts.first(where: { $0.id == i }) else { return }
                c.id = id; c.transform.y += 0.06; c.lane = free(p, c.start, c.duration, p.texts.map { ($0.lane, $0.start, $0.duration) }); p.texts.append(c)
            case .audio(let i):
                guard var c = p.audios.first(where: { $0.id == i }) else { return }
                c.id = id; c.lane = free(p, c.start, c.duration, p.audios.map { ($0.lane, $0.start, $0.duration) }); p.audios.append(c)
            case .effect(let i):
                guard var c = p.effects.first(where: { $0.id == i }) else { return }
                c.id = id; c.lane = free(p, c.start, c.duration, p.effects.map { ($0.lane, $0.start, $0.duration) }); p.effects.append(c)
            }
        }
        switch s {
        case .clip: selection = .clip(id)
        case .overlay: selection = .overlay(id)
        case .text: selection = .text(id)
        case .audio: selection = .audio(id)
        case .effect: selection = .effect(id)
        }
    }

    func switchTrack() {
        guard let s = selection else { return }
        let at = start(of: s.id)
        switch s {
        case .clip(let id) where project.clips.count > 1:
            change { p in
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                var c = p.clips.remove(at: i)
                c.start = at; c.transition = nil
                c.lane = free(p, at, c.duration, p.overlays.map { ($0.lane, $0.start, $0.duration) })
                p.overlays.append(c)
            }
            selection = .overlay(id)
        case .overlay(let id):
            change { p in
                guard let i = p.overlays.firstIndex(where: { $0.id == id }) else { return }
                var c = p.overlays.remove(at: i)
                c.transform = Transform2D(); c.keyframes = []; c.lane = 0
                p.clips.insert(c, at: p.placed.first { at < $0.start + $0.duration / 2 }?.index ?? p.clips.count)
            }
            selection = .clip(id)
        default: alert = "Keep at least one clip on the main track."
        }
    }

    func moveMain(_ id: UUID, to index: Int) {
        change { p in
            guard let from = p.clips.firstIndex(where: { $0.id == id }) else { return }
            let c = p.clips.remove(at: from)
            p.clips.insert(c, at: min(max(index > from ? index - 1 : index, 0), p.clips.count))
        }
    }

    func toggleReverse() {
        guard let c = selectedClip, !c.isImage else { return }
        if let f = c.forward {
            editClip { $0.sourceStart = f.start + (f.media.duration > 0 ? max(0, $0.media.duration - $0.sourceStart - $0.sourceDuration) : 0); $0.media = f.media; $0.forward = nil }
            return
        }
        run("Reversing") { [folder] in
            let m = try await MediaKit.reverse(c.media, from: c.sourceStart, length: c.sourceDuration, in: folder) { p in Task { @MainActor in self.report(p) } }
            self.editClip { $0.forward = ForwardSource(media: c.media, start: c.sourceStart); $0.media = m; $0.sourceStart = 0; $0.sourceDuration = min(c.sourceDuration, m.duration) }
        }
    }

    func freeze() {
        guard let c = selectedClip, !c.isImage, case .clip(let id) = selection, canSplit else { alert = "Move the playhead inside a main-track video clip first."; return }
        let local = localTime
        run("Freezing frame") { [folder] in
            let cg = try await MediaKit.frame(c.media, at: c.sourceStart + c.sourceOffset(at: local), in: folder)
            let m = try MediaKit.add(cg, to: folder, name: "Freeze frame")
            self.change { p in
                guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
                var still = p.clips[i]
                still.id = UUID(); still.media = m; still.sourceStart = 0; still.sourceDuration = 2; still.speedCurve = nil; still.speed = 1
                still.animIn = nil; still.animOut = nil; still.transition = nil
                still.transform = still.transform(at: local); still.keyframes = []; still.forward = nil
                var tail = p.clips[i].sliced(from: local, to: p.clips[i].duration)
                tail.id = UUID()
                p.clips[i] = p.clips[i].sliced(from: 0, to: local)
                p.clips.insert(contentsOf: [still, tail], at: i + 1)
            }
        }
    }

    func replaceSelected(_ url: URL) {
        run("Replacing") { [folder] in
            let m = try await MediaKit.add(url, to: folder)
            guard m.kind != .audio else { throw EngineError("Choose a photo or video.") }
            self.editClip { c in
                let length = c.duration
                c.media = m; c.sourceStart = 0; c.crop = [0, 0, 1, 1]; c.forward = nil
                c.speedCurve = nil
                if m.kind == .image { c.speed = 1; c.sourceDuration = length } else { c.sourceDuration = min(length * c.speed, m.duration) }
            }
        }
    }

    func extractAudio() {
        guard let c = selectedClip, c.media.hasAudio else { alert = "This clip has no sound."; return }
        let at = start(of: c.id)
        run("Extracting sound") { [folder] in
            let m = try await MediaKit.extractAudio(c.media.file, in: folder, name: c.media.name)
            var a = AudioItem(media: m, start: at, sourceStart: c.sourceStart, sourceDuration: c.sourceDuration)
            a.speed = c.sourceDuration / max(c.duration, 0.01)
            self.change { p in
                if let i = p.clips.firstIndex(where: { $0.id == c.id }) { p.clips[i].volume = 0 }
                if let i = p.overlays.firstIndex(where: { $0.id == c.id }) { p.overlays[i].volume = 0 }
                a.lane = self.free(p, at, a.duration, p.audios.map { ($0.lane, $0.start, $0.duration) })
                p.audios.append(a)
            }
            self.selection = .audio(a.id)
        }
    }

    func applyVoice(_ name: String?) {
        guard let a = selectedAudio else { return }
        guard let name else { return }
        run("Applying \(name)") { [folder] in
            let m = try await AudioLab.process(a.media.file, voice: name, in: folder, name: a.media.name)
            self.editAudio { $0.media = m; $0.voice = name }
        }
    }

    func detectBeats() {
        guard let a = selectedAudio else { return }
        run("Finding beats") { [folder] in
            let b = try await AudioLab.beats(folder.appendingPathComponent(a.media.file))
            guard !b.isEmpty else { throw EngineError("No clear beat found in this sound.") }
            self.editAudio { $0.beats = b }
        }
    }

    /// Beat positions on the timeline, for snapping.
    var beats: [Double] {
        project.audios.flatMap { a in a.beats.compactMap { b in
            b >= a.sourceStart && b <= a.sourceStart + a.sourceDuration ? a.start + (b - a.sourceStart) / a.speed : nil
        } }
    }

    /// Trims each main clip so cuts land on beats.
    func cutToBeats() {
        let marks = beats.sorted()
        guard marks.count > 1 else { alert = "Add music and find its beats first."; return }
        change { p in
            var at = 0.0
            for i in p.clips.indices {
                p.clips[i].transition = nil
                let d = p.clips[i].duration
                let end = marks.last { $0 <= at + d && $0 > at + 0.35 } ?? at + d
                if end - at < d - 0.01 { p.clips[i] = p.clips[i].sliced(from: 0, to: end - at) }
                at = end
            }
        }
    }

    // MARK: Speech

    func makeCaptions(locale: Locale, style: TextStyle, replacing: Bool = true) {
        let p = project
        run("Listening for speech") { [folder] in
            let url = try await Exporter.soundtrack(p, folder: folder)
            defer { try? FileManager.default.removeItem(at: url) }
            let words = try await Captioner.words(in: url, locale: locale)
            guard !words.isEmpty else { throw EngineError("No speech found.") }
            let lines = Captioner.lines(words, style: style)
            self.change { q in
                if replacing { q.texts.removeAll(where: \.isCaption) }
                let lane = (q.texts.map(\.lane).max() ?? -1) + 1
                q.texts += lines.map { var l = $0; l.lane = lane; return l }
            }
            self.panel = .captions
        }
    }

    var transcript: [CaptionWord] {
        project.texts.filter(\.isCaption).sorted { $0.start < $1.start }.flatMap { c in
            c.words.map { CaptionWord(text: $0.text, start: c.start + $0.start, end: c.start + $0.end) }
        }
    }

    /// Deleting words deletes the video under them.
    func removeWords(_ gone: Set<Int>) {
        let words = transcript
        guard !gone.isEmpty, let first = project.texts.first(where: \.isCaption) else { return }
        var cuts: [Range<Double>] = []
        for i in gone.sorted() where words.indices.contains(i) {
            // Run to the next word so the pause goes too.
            let end = i + 1 < words.count ? min(words[i + 1].start, words[i].end + 0.35) : words[i].end
            guard end > words[i].start else { continue }
            if let l = cuts.last, words[i].start <= l.upperBound + 0.01 { cuts[cuts.count - 1] = l.lowerBound..<max(l.upperBound, end) }
            else { cuts.append(words[i].start..<end) }
        }
        func shifted(_ t: Double) -> Double { t - cuts.reduce(0) { $0 + max(0, min(t, $1.upperBound) - $1.lowerBound) } }
        let kept = words.enumerated().filter { !gone.contains($0.offset) }.map { CaptionWord(text: $0.element.text, start: shifted($0.element.start), end: shifted($0.element.end)) }
        change { p in
            p.texts.removeAll(where: \.isCaption)
            for c in cuts.reversed() { p.rippleDelete(from: c.lowerBound, to: c.upperBound) }
            p.texts += Captioner.lines(kept, style: first.style).map { var l = $0; l.lane = first.lane; l.transform = first.transform; l.animIn = first.animIn; return l }
        }
    }

    func removeSilences() {
        let p = project
        run("Finding pauses") { [folder] in
            let url = try await Exporter.soundtrack(p, folder: folder)
            defer { try? FileManager.default.removeItem(at: url) }
            let quiet = try await AudioLab.silences(url)
            guard !quiet.isEmpty else { throw EngineError("No long pauses found.") }
            self.change { q in for r in quiet.reversed() { q.rippleDelete(from: r.lowerBound, to: min(r.upperBound, q.duration)) } }
        }
    }

    func speak(_ text: String, voice: String?, rate: Float) {
        run("Creating speech") { [folder] in
            self.addAudio(try await AudioLab.speak(text, voice: voice, rate: rate, in: folder))
        }
    }

    func addSound(_ name: String) {
        run("Adding \(name)") { [folder] in self.addAudio(try await AudioLab.synth(name, in: folder)) }
    }

    // MARK: Long work

    func run(_ title: String, _ job: @escaping () async throws -> Void) {
        guard busy == nil else { return }
        pause()
        busy = Busy(title: title)
        work = Task {
            do { try await job() } catch is CancellationError {} catch { alert = error.localizedDescription }
            busy = nil
        }
    }
    func cancelWork() { work?.cancel() }
    func report(_ p: Double) { busy?.progress = p }
}
