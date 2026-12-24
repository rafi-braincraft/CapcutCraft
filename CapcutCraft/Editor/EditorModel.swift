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
    /// Lists of moving pictures take more room, and the timeline makes way so the preview stays large.
    var isLibrary: Bool { switch self { case .effects, .transition: true; default: false } }
    case canvas, background, effects, styles, looks, adjust, retouch, text, textStyle, stickers, captions, transcript, speech, sounds, designs
    case speed, volume, animate, mask, blend, chroma, crop, transform, keyframes, voice, transition(UUID), layer
}

@Observable final class EditorModel {
    struct Busy { var title: String; var progress: Double? }

    private(set) var project: Project
    /// Kept beside the project so views that need only these aren't refreshed by every edit.
    private(set) var outline: Project
    private(set) var duration: Double
    private(set) var mainDuration: Double
    var playhead = 0.0
    private(set) var playing = false
    var selection: Selection?
    var panel: Panel?
    private(set) var busy: Busy?
    var alert: String?
    /// The group of effects that was open last.
    var lastEffects = "Camera"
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
    @ObservationIgnored private var swapping = false
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lastEdit: (key: String, at: Date)?
    @ObservationIgnored private let clockwork = Ticker()
    /// Photo and video editors never turn into each other, so views can read this without watching the project.
    let isPhoto: Bool
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var seekingNow = false
    @ObservationIgnored private var presses = 0
    @ObservationIgnored private var part: (start: Double, end: Double)?
    /// While a finger is trimming, the timeline updates but playback is rebuilt only on release.
    @ObservationIgnored var holdRefresh = false { didSet { if oldValue && !holdRefresh { refresh() } } }

    init(project: Project, store: ProjectStore) {
        self.project = project
        self.store = store
        isPhoto = project.isPhoto
        outline = project.outline
        duration = project.duration
        mainDuration = project.mainDuration
        folder = ProjectStore.folder(project.id)
        previews = MediaPreviews(folder: folder)
        player.actionAtItemEnd = .pause
        if project.isPhoto, let c = project.clips.first { selection = .clip(c.id) }
        refresh()
    }

    /// Writes a waiting edit straight away, before the system can suspend the app.
    func saveNow() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        store.autosave(project)
    }

    func close() {
        player.pause()
        playing = false
        pump?.cancel()
        statusWatch = nil
        work?.cancel()
        saving?.cancel()
        clockwork.stop()
        player.replaceCurrentItem(with: nil)
        try? store.save(project)
        let p = project
        takes.removeAll()
        MovingPreview.forget()
        ProjectStore.clean(p)
        Task { await ProjectStore.makeCover(p); store.reload(); SceneRenderer.forget() }
    }

    // MARK: Editing and undo

    /// Edits sharing a `key` in quick succession become one undo step, so a slider drag undoes in one tap.
    func change(_ key: String? = nil, _ edit: (inout Project) -> Void) {
        var next = project
        edit(&next)
        keepTogether(&next)
        stretch(&next)
        guard next != project else { return }
        let now = Date()
        if key == nil || lastEdit?.key != key || now.timeIntervalSince(lastEdit!.at) > 1 {
            undoStack.append(project)
            if undoStack.count > 80 { undoStack.removeFirst() }
        }
        lastEdit = key.map { ($0, now) }
        if !redoStack.isEmpty { redoStack = [] }
        commit(next)
    }

    /// Lines of one text design start, end and move along the timeline as a unit.
    private func keepTogether(_ p: inout Project) {
        guard p.texts.contains(where: { $0.group != nil }) else { return }
        let old = Dictionary(project.texts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let moved = p.texts.filter { t in t.group != nil && old[t.id].map { $0.group == t.group && ($0.start != t.start || $0.duration != t.duration) } ?? false }
        for g in Set(moved.compactMap(\.group)) {
            let mine = moved.filter { $0.group == g }
            guard mine.count < p.texts.filter({ $0.group == g }).count, let a = mine.first, let b = old[a.id] else { continue }
            let from = a.start - b.start, to = a.end - b.end
            for i in p.texts.indices where p.texts[i].group == g && !mine.contains(where: { $0.id == p.texts[i].id }) {
                let end = p.texts[i].end + to
                p.texts[i].start = max(0, min(p.texts[i].start + from, end - 0.1))
                p.texts[i].duration = max(end - p.texts[i].start, 0.1)
            }
        }
    }

    /// Effects over the whole video follow its length, until someone trims or moves them.
    private func stretch(_ p: inout Project) {
        guard p.effects.contains(where: { $0.whole == true }) else { return }
        let length = max(p.duration, 0.1)
        for i in p.effects.indices where p.effects[i].whole == true {
            let e = p.effects[i]
            if let old = project.effects.first(where: { $0.id == e.id }), old.whole == true, old.start != e.start || old.duration != e.duration { p.effects[i].whole = nil; continue }
            p.effects[i].start = 0
            p.effects[i].duration = length
        }
    }

    func undo() { guard let p = undoStack.popLast() else { return }; redoStack.append(project); lastEdit = nil; commit(p) }
    func redo() { guard let p = redoStack.popLast() else { return }; undoStack.append(project); lastEdit = nil; commit(p) }

    private func commit(_ p: Project) {
        project = p
        let shape = p.outline
        if shape != outline { outline = shape; duration = p.duration; mainDuration = p.mainDuration }
        if let s = selection, !exists(s) { selection = isPhoto ? baseSelection : nil; panel = nil }
        if playhead > duration { playhead = duration }
        refresh()
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            store.autosave(project)
            saving = nil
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
        // A photo is drawn by its own stage, which needs no timeline.
        guard !isPhoto else { return }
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

    private var previewSize: CGSize { project.size(short: project.isPhoto ? 1080 : 720, long: 2560) }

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
                swapping = true
                player.replaceCurrentItem(with: item)
                await player.seek(to: cm(min(playhead, max(p.duration - 0.02, 0))), toleranceBefore: .zero, toleranceAfter: .zero)
                swapping = false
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
    /// Plays a short part once, then goes back to where it began. Used to show what was just chosen.
    func sample(from start: Double, for length: Double) {
        guard !isPhoto, duration > 0 else { return }
        let a = min(max(start, 0), max(duration - 0.2, 0))
        playhead = a
        play()
        part = (a, min(a + length, duration))
    }
    func pause() {
        player.pause()
        guard playing else { return }
        playing = false
        pump?.cancel()
        showStill()
    }
    func play() {
        guard duration > 0 else { return }
        part = nil
        if playhead >= duration - 0.05 { playhead = 0 }
        playing = true
        presses += 1
        let from = playhead, press = presses
        Task {
            await Self.soundOn()
            guard playing, press == presses else { return }
            await player.seek(to: cm(from), toleranceBefore: .zero, toleranceAfter: .zero)
            guard playing, press == presses else { return }
            player.play()
            startPump()
            follow()
        }
    }

    /// Turning sound on can take a while, so it never happens on the main thread.
    @concurrent private static func soundOn() async {
        let s = AVAudioSession.sharedInstance()
        // A voiceover plays the project while recording; plain playback mode would cut the microphone.
        if s.category != .playAndRecord { try? s.setCategory(.playback) }
        try? s.setActive(true)
    }

    /// Moves the playhead with the player on every other refresh of a 120 Hz screen.
    private func follow() {
        clockwork.start(rate: 60) { [weak self] _ in
            guard let self, playing else { return false }
            // A rebuilt timeline starts at zero until its first seek lands.
            guard !swapping else { return true }
            let t = min(max(player.currentTime().seconds, 0), duration)
            if t != playhead { playhead = t }
            if let part, t >= part.end - 0.03 { scrub(to: part.start); return false }
            if player.rate == 0, playhead >= duration - 0.06 { playing = false; return false }
            return true
        }
    }

    /// Only the newest position is decoded, so scrubbing stays responsive on long clips.
    func scrub(to t: Double) {
        if playing { pause() }
        part = nil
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
    func editText(_ key: String? = nil, of item: UUID? = nil, _ f: (inout TextItem) -> Void) {
        guard let id = item ?? selection?.id else { return }
        change(key.map { $0 + id.uuidString }) { p in
            guard let i = p.texts.firstIndex(where: { $0.id == id }) else { return }
            let old = p.texts[i]
            f(&p.texts[i])
            let new = p.texts[i]
            // A line that grew or shrank pushes the rest of its design, so lines never overlap.
            guard let g = new.group, old.text != new.text || old.style != new.style else { return }
            let canvas = p.size(short: 720), a = TextRenderer.size(old, canvas: canvas), b = TextRenderer.size(new, canvas: canvas)
            let push = (b.height - a.height) / canvas.height * new.transform.scale / 2
            if new.style.align == .left, old.style.align == .left {
                let d = (b.width - a.width) / canvas.width * new.transform.scale / 2
                p.texts[i].transform.x += d
                for k in p.texts[i].keyframes.indices { p.texts[i].keyframes[k].value.x += d }
            }
            for n in p.texts.indices where n != i && p.texts[n].group == g && abs(p.texts[n].transform.y - new.transform.y) > 0.001 {
                let d = p.texts[n].transform.y > new.transform.y ? push : -push
                p.texts[n].transform.y += d
                for k in p.texts[n].keyframes.indices { p.texts[n].keyframes[k].value.y += d }
            }
        }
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
        if let item = selectedText {
            change(key + item.id.uuidString) { p in
                let a = item.transform(at: t)
                var b = a
                f(&b)
                let canvas = p.size(short: 720), k = b.scale / max(a.scale, 0.001), turn = (b.rotation - a.rotation) * .pi / 180, now = playhead
                for i in p.texts.indices where p.texts[i].id == item.id || (item.group != nil && p.texts[i].group == item.group) {
                    if p.texts[i].id == item.id { p.texts[i].setTransform(b, at: t); continue }
                    let local = now - p.texts[i].start
                    var o = p.texts[i].transform(at: local)
                    let dx = (o.x - a.x) * canvas.width * k, dy = (o.y - a.y) * canvas.height * k
                    o.x = b.x + (dx * cos(turn) - dy * sin(turn)) / canvas.width
                    o.y = b.y + (dx * sin(turn) + dy * cos(turn)) / canvas.height
                    o.scale *= k; o.rotation += b.rotation - a.rotation
                    o.opacity = min(max(o.opacity + b.opacity - a.opacity, 0), 1)
                    p.texts[i].setTransform(o, at: local)
                }
            }
        }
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

    func importMedia(_ urls: [URL], asOverlay: Bool) { run("Importing") { try await self.bringIn(urls, asOverlay: asOverlay) } }
    func bringIn(_ urls: [URL], asOverlay: Bool) async throws {
        var refs: [MediaRef] = []
        for u in urls { refs.append(try await MediaKit.add(u, to: folder)) }
        insert(refs.filter { $0.kind != .audio }, asOverlay: asOverlay)
        for r in refs where r.kind == .audio { addAudio(r) }
    }

    /// Looks for a person first, then for any object, and says so when there is neither.
    func toggleCutout() {
        guard let c = selectedClip else { return }
        guard !c.cutout else { return editClip { $0.cutout = false } }
        let main = if case .clip = selection { true } else { false }
        run("Finding the subject") { [folder] in
            var frames: [CGImage] = []
            for k in c.isImage ? [0] : [0.1, 0.5, 0.9] { frames.append(try await MediaKit.picture(c, at: c.sourceStart + c.sourceDuration * k, in: folder)) }
            guard let object = await PersonCutout.find(in: frames) else { throw EngineError("No person or object stands out enough to cut out here.") }
            self.editClip { $0.cutout = true; $0.cutoutObject = object }
            // The next step is nearly always choosing what goes behind.
            if main { self.panel = .background }
        }
    }

    /// Measures the picture on show and sets sensible corrections, all editable afterwards.
    func autoEnhance() async {
        guard let c = selectedClip else { return }
        let t = c.sourceStart + c.sourceOffset(at: min(max(localTime, 0), c.duration))
        do {
            let s = AutoTone.measure(try await MediaKit.picture(c, at: t, in: folder))
            editClip { c in
                c.adjust[.exposure] = s.exposure; c.adjust[.contrast] = s.contrast; c.adjust[.temperature] = s.temperature
                c.adjust[.vibrance] = s.vibrance; c.adjust[.shadows] = s.shadows; c.adjust[.sharpen] = 0.15
            }
        } catch { alert = EngineError.plain(error) }
    }

    /// Puts an added photo over the others.
    func toFront() { let top = (project.overlays.map(\.lane).max() ?? 0) + 1; editClip { $0.lane = top } }

    /// `lead` is how much of the beginning to leave out. It can be brought back by trimming.
    func addAudio(_ m: MediaRef, at time: Double? = nil, skipping lead: Double = 0) {
        var a = AudioItem(media: m, start: time ?? playhead, sourceDuration: m.duration)
        a.sourceStart = max(0, min(lead, m.duration - 0.1))
        a.sourceDuration -= a.sourceStart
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

    /// Adds every line of a design in one undo step. With a design already selected, swaps it and keeps the main words.
    func addDesign(_ d: TextTemplate) {
        let old = selectedText.flatMap { t in t.group.map { g in project.texts.filter { $0.group == g } } ?? (t.isCaption || t.isSticker ? nil : [t]) }
        let start = old?.map(\.start).min() ?? (project.isPhoto ? 0 : playhead)
        let length = old.map { ($0.map(\.end).max() ?? 0) - start } ?? (project.isPhoto ? duration : min(4, max(duration - playhead, 1)))
        let words = old?.count == 1 && old?[0].text != "Your text" ? old?[0].text : nil
        var main: UUID?
        change { p in
            if let old { let ids = Set(old.map(\.id)); p.texts.removeAll { ids.contains($0.id) } }
            let items = d.items(in: p, at: start, length: length, main: words)
            main = items[d.main].id
            for var t in items {
                t.lane = free(p, t.start, t.duration, p.texts.map { ($0.lane, $0.start, $0.duration) })
                p.texts.append(t)
            }
        }
        if let main { selection = .text(main) }
        // Show the finished design, not the first frame of its entrance.
        if !project.isPhoto, !playing { scrub(to: min(start + min(1.2, length * 0.6), duration)) }
    }

    func ungroup() { if let g = selectedText?.group { change { p in for i in p.texts.indices where p.texts[i].group == g { p.texts[i].group = nil } } } }
    func deleteDesign() { if let g = selectedText?.group { change { p in p.texts.removeAll { $0.group == g } } }; panel = nil }

    /// Swaps the selected layer, or adds one over the whole project. Its bar on the timeline can be trimmed.
    func addLayer(_ kind: LayerKind, _ name: String, layers: [EffectLayer]? = nil) {
        if case .effect = selection, let e = selectedEffect, e.kind == kind {
            editEffect { e in
                // Directions, colours and points were chosen for the effect that goes. Its speed stays.
                e.tuning = e.tuning.map { EffectTuning(loop: $0.loop, layers: layers) } ?? layers.map { EffectTuning(layers: $0) }
                e.name = name
            }
            return
        }
        var e = EffectItem(kind: kind, name: name, start: 0, duration: duration, tuning: layers.map { EffectTuning(layers: $0) }, whole: true)
        change { p in
            e.lane = free(p, e.start, e.duration, p.effects.map { ($0.lane, $0.start, $0.duration) })
            p.effects.append(e)
        }
        selection = .effect(e.id)
    }

    enum Reach { case whole, clip, short }
    /// How much of the video the selected layer covers.
    func setReach(_ r: Reach) {
        let at = min(playhead, max(duration - 0.5, 0)), under = project.placed.last { at >= $0.start - 0.001 }
        editEffect { e in
            e.whole = r == .whole ? true : nil
            switch r {
            case .whole: e.start = 0; e.duration = duration
            case .clip: if let under { e.start = under.start; e.duration = under.duration }
            case .short: e.start = at; e.duration = min(3, duration - at)
            }
        }
    }

    /// Plays one round of the selected effect in the preview.
    func showEffect() {
        guard let e = selectedEffect else { return }
        let t = e.tuning ?? EffectTuning(), length = min(t.once ? e.duration : max(t.loop, 1.5), e.duration, 8)
        // An ending is only there at the end.
        let ends = EffectTemplates.steps(e.name, mix: t.layers).contains { $0.name == "close" }
        sample(from: ends ? e.end - length : playhead >= e.start && playhead < e.end - 0.5 ? playhead : e.start, for: length)
    }

    // MARK: Moving previews

    @ObservationIgnored private var takes: [String: Task<MovingPreview.Source, Never>] = [:]

    private func take(_ c: Clip, from: Double, length: Double) -> Task<MovingPreview.Source, Never> {
        let key = "\(c.media.file)|\(c.sourceStart)|\(c.sourceDuration)|\(c.speed)|\(c.flipH)|\(c.flipV)|\(from)|\(length)"
        if let t = takes[key] { return t }
        if takes.count > 24 { takes.removeAll() }
        let t = Task { [folder] in await MovingPreview.load(c, from: from, length: length, folder: folder) ?? MovingPreview.sample }
        takes[key] = t
        return t
    }

    /// Three seconds of the clip under the playhead, for the effect tiles.
    func previewSource() async -> MovingPreview.Source {
        guard let p = project.placed.last(where: { playhead >= $0.start - 0.001 }) ?? project.placed.first else { return MovingPreview.sample }
        // Steps of two seconds, so moving the playhead a little doesn't redraw every tile.
        let into = isPhoto ? 0 : max(min(((playhead - p.start) / 2).rounded(.down) * 2, p.duration - MovingPreview.seconds), 0)
        return await take(p.clip, from: into, length: MovingPreview.seconds).value
    }

    /// The end of one clip and the start of the next, for the transition tiles.
    func previewSources(cut id: UUID) async -> (MovingPreview.Source, MovingPreview.Source) {
        let p = project.placed
        guard let n = p.firstIndex(where: { $0.clip.id == id }), n + 1 < p.count else { return (MovingPreview.sample, MovingPreview.sampleNext) }
        let a = take(p[n].clip, from: max(p[n].duration - MovingPreview.cutSeconds, 0), length: MovingPreview.cutSeconds), b = take(p[n + 1].clip, from: 0, length: MovingPreview.cutSeconds)
        return (await a.value, await b.value)
    }

    /// Opens the transitions of the cut nearest the playhead.
    func openTransitions() {
        let cuts = project.placed.dropLast()
        guard let near = cuts.min(by: { abs($0.end - playhead) < abs($1.end - playhead) }) else {
            alert = "Transitions go between two clips. Add another clip, or split this one."
            return
        }
        selection = nil
        panel = .transition(near.clip.id)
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
                let next = UUID()
                guard let first = p.texts.first(where: { $0.id == id }) else { return }
                for i in p.texts.indices where p.texts[i].id == id || (first.group != nil && p.texts[i].group == first.group && p.texts[i].start < t - 0.05 && p.texts[i].end > t + 0.05) {
                    var a = p.texts[i], b = a
                    b.group = first.group.map { _ in next }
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
                }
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
                b.id = UUID(); b.start = t; b.duration = p.effects[i].end - t; b.whole = nil
                p.effects[i].duration = t - p.effects[i].start; p.effects[i].whole = nil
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
                guard let first = p.texts.first(where: { $0.id == i }) else { return }
                let group = first.group.map { _ in UUID() }
                for var c in p.texts where c.id == i || (first.group != nil && c.group == first.group) {
                    c.id = c.id == i ? id : UUID(); c.group = group; c.transform.y += 0.06
                    c.lane = free(p, c.start, c.duration, p.texts.map { ($0.lane, $0.start, $0.duration) }); p.texts.append(c)
                }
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
                c.media = m; c.sourceStart = 0; c.crop = [0, 0, 1, 1]; c.forward = nil; c.turns = nil; c.straighten = nil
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
        outline.audios.flatMap { a in a.beats.compactMap { b in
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
            do { try await job() } catch is CancellationError {} catch { alert = EngineError.plain(error) }
            busy = nil
        }
    }
    func cancelWork() { work?.cancel() }
    func report(_ p: Double) { busy?.progress = p }
}
