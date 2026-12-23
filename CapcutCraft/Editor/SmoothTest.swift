#if DEBUG
import AVFoundation
import SwiftUI
import UIKit

/// Times every screen refresh while something moves.
@MainActor private final class FrameMeter: NSObject {
    struct Result {
        var rate = 0.0, late = 0, worst = 0.0, hitch = 0.0, main = 0.0, total = 0.0
        var text: String { String(format: "%3.0f a second, %d late, worst %.0f ms, hitch %.1f ms/s, main thread %.0f%%, app %.0f%%", rate, late, worst * 1000, hitch, main * 100, total * 100) }
    }
    private var last = 0.0, began = 0.0, length = 0.0, gaps: [Double] = [], cpu = (0.0, 0.0), link: CADisplayLink?
    private var step: (Double) -> Void = { _ in }
    private var done: CheckedContinuation<Result, Never>?

    /// Calls `step` with the elapsed time on every refresh. `main` and `total` are CPU use; `hitch` is lateness per second, where Apple calls under 5 good and over 10 bad.
    static func run(_ seconds: Double, _ step: @escaping (Double) -> Void = { _ in }) async -> Result {
        let m = FrameMeter()
        m.length = seconds; m.step = step
        return await withCheckedContinuation { c in
            m.done = c
            let l = CADisplayLink(target: m, selector: #selector(tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            m.link = l
        }
    }
    static func clocks() -> (Double, Double) { (Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9, Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9) }
    static func megabytes() -> Int {
        var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return ok == KERN_SUCCESS ? Int(i.phys_footprint / 1_048_576) : 0
    }

    @objc private func tick(_ l: CADisplayLink) {
        if last == 0 { began = l.timestamp; cpu = Self.clocks() } else { gaps.append(l.timestamp - last) }
        last = l.timestamp
        let t = last - began
        guard t < length else { return finish(t) }
        step(t)
    }
    private func finish(_ t: Double) {
        link?.invalidate(); link = nil
        let now = Self.clocks(), usual = gaps.sorted()[gaps.count / 4], late = gaps.filter { $0 > usual * 1.5 }
        done?.resume(returning: Result(rate: Double(gaps.count) / t, late: late.count, worst: gaps.max()!, hitch: late.reduce(0) { $0 + $1 - usual } / t * 1000, main: (now.0 - cpu.0) / t, total: (now.1 - cpu.1) / t))
        done = nil
    }
}

extension SelfTest {
    /// How long pressing play holds up the screen, and how long until the picture moves.
    static func playStart(_ store: ProjectStore, _ m: URL) async throws {
        var p = Project(); p.name = "Self test"
        let f = ProjectStore.folder(p.id)
        defer { try? FileManager.default.removeItem(at: f) }
        for n in ["a.mp4", "b.mp4"] { let r = try await MediaKit.add(m.appendingPathComponent(n), to: f); p.clips.append(Clip(media: r, sourceDuration: r.duration)) }
        p.texts = [TextItem(text: "Hi", start: 0)]; p.effects = [EffectItem(name: "Bloom", start: 0)]
        let e = EditorModel(project: p, store: store)
        for _ in 0..<100 where e.player.currentItem?.status != .readyToPlay { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .seconds(1))
        var held: [Double] = [], moved: [Double] = []
        for n in 0..<6 {
            // The third press comes right after an edit, the fourth right after a jump.
            if n == 2 { e.change { $0.clips[0].transform.scale = 1.2 } }
            if n == 3 { e.scrub(to: 1) }
            let from = e.playhead, t = CACurrentMediaTime()
            e.play(); held.append((CACurrentMediaTime() - t) * 1000)
            while e.playhead <= from, CACurrentMediaTime() - t < 3 { try await Task.sleep(for: .milliseconds(3)) }
            moved.append((CACurrentMediaTime() - t) * 1000)
            try await Task.sleep(for: .milliseconds(500)); e.pause(); try await Task.sleep(for: .milliseconds(400))
        }
        e.close()
        func list(_ v: [Double]) -> String { v.map { String(format: "%.0f", $0) }.joined(separator: ", ") }
        say("INFO  pressing play six times, in ms: screen held up \(list(held)); picture moves after \(list(moved))")
        check("play starts without freezing the screen", held.max()! < 25 && moved[0] < 900 && moved.dropFirst().max()! < 400)
    }

    /// Seconds since the system started this process.
    static func sinceLaunch() -> Double {
        var i = kinfo_proc(), n = MemoryLayout<kinfo_proc>.stride, mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &i, &n, nil, 0)
        let s = i.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - Double(s.tv_sec) - Double(s.tv_usec) / 1e6
    }

    private static func inside<V: UIView>(_ root: UIView, _ t: V.Type) -> [V] { root.subviews.flatMap { v in ((v as? V).map { [$0] } ?? []) + inside(v, t) } }

    /// The tallest list on screen.
    private static func list(_ w: UIWindow) -> UIScrollView? {
        func all(_ v: UIView) -> [UIScrollView] { (v is UIScrollView ? [v as! UIScrollView] : []) + v.subviews.flatMap(all) }
        return all(w).filter { !$0.isHidden && $0.window != nil && $0.contentSize.height > $0.bounds.height + 40 && $0.convert($0.bounds, to: w).intersects(w.bounds) }.max { $0.contentSize.height < $1.contentSize.height }
    }

    /// A project with a bit of everything, sixty seconds long.
    private static func busyProject(_ m: URL) async throws -> Project {
        var p = Project(); p.name = "Self test"; p.ratio = .r9x16
        let f = ProjectStore.folder(p.id)
        var media: [MediaRef] = []
        for n in ["b.mp4", "photo.jpg", "v1080x1920.mp4", "p1080x1440.jpg", "v1920x1080.mp4"] { media.append(try await MediaKit.add(m.appendingPathComponent(n), to: f)) }
        for n in 0..<30 { var c = clip(media[n % 5]); c.sourceDuration = 2; if n % 4 == 1 { c.transition = TransitionRef(name: "Dissolve", duration: 0.4) }; c.look = n % 3 == 0 ? Look.all[n % Look.all.count].name : nil; p.clips.append(c) }
        for n in 0..<3 { var c = clip(media[1]); c.start = Double(n) * 9 + 2; c.sourceDuration = 5; c.transform.scale = 0.4; p.overlays.append(c) }
        for n in 0..<20 { p.texts.append(TextItem(text: "Caption line number \(n)", start: Double(n) * 2.5, duration: 2.3)) }
        for n in 0..<5 { p.effects.append(EffectItem(name: EffectTemplates.all[n * 40].name, start: Double(n) * 10, duration: 5)) }
        let song = try await MediaKit.add(m.appendingPathComponent("long.m4a"), to: f)
        p.audios = [AudioItem(media: song, start: 0, sourceDuration: song.duration)]
        return p
    }

    static func smooth(_ store: ProjectStore, _ m: URL, open: @escaping (Project?) -> Void, tab: @escaping (Int) -> Void) async throws {
        let args = ProcessInfo.processInfo.arguments, strict = args.contains("-strict")
        // `-scenes lists,editor,panels` runs a part; `-hold 8` waits first, so a profiler can attach.
        let scenes = args.firstIndex(of: "-scenes").map { args[$0 + 1].split(separator: ",").map(String.init) } ?? ["lists", "editor", "panels"]
        if let i = args.firstIndex(of: "-hold"), let t = Double(args[i + 1]) { try await Task.sleep(for: .seconds(t)) }
        var results: [(String, FrameMeter.Result)] = []
        func note(_ n: String, _ r: FrameMeter.Result) { results.append((n, r)); say("INFO  \(n.padding(toLength: 30, withPad: " ", startingAt: 0)) \(r.text), \(FrameMeter.megabytes()) MB") }
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        func scroll(_ name: String, _ seconds: Double, speed: Double) async {
            guard let s = list(w) else { check("\(name): found the list", false); return }
            let from = s.contentOffset.y, low = -s.adjustedContentInset.top
            note(name, await FrameMeter.run(seconds) { t in s.contentOffset.y = min(max(from + speed * t, low), max(s.contentSize.height - s.bounds.height + s.adjustedContentInset.bottom, low)) })
        }
        say("INFO  idle \(FrameMeter.megabytes()) MB")

        let p = try await busyProject(m)
        try store.save(p); await ProjectStore.makeCover(p); store.reload()
        if scenes.contains("lists") {
            // Home with sixty projects.
            for _ in 0..<60 { try store.duplicate(p) }
            try await Task.sleep(for: .milliseconds(600))
            await scroll("home, down", 2, speed: 2400)
            await scroll("home, up", 2, speed: -2400)
            for q in store.projects where q.name == "Self test copy" { store.delete(q) }

            // Templates, drawn for the first time and then again.
            tab(1)
            try await Task.sleep(for: .milliseconds(800))
            await scroll("templates, first look", 4, speed: 3000)
            await scroll("templates, back up", 4, speed: -3000)
            if let field = inside(w, UITextField.self).first {
                var typed = 0
                let word = Array("travel")
                field.becomeFirstResponder()
                try await Task.sleep(for: .milliseconds(700))
                note("templates, typing a search", await FrameMeter.run(1.6) { t in if typed < word.count, t > Double(typed) * 0.2 { field.insertText(String(word[typed])); typed += 1 } })
                field.resignFirstResponder()
            }
            tab(0)
            try await Task.sleep(for: .milliseconds(500))
        }

        // The editor.
        live = nil; frames = [:]
        var ready = 0.0
        note("opening a busy project", await FrameMeter.run(2) { t in
            if t < 0.02 { open(p) }
            if ready == 0, let e = live, showing(e, w) { ready = t }
        })
        say(String(format: "INFO  busy project: picture after %.2fs", ready))
        guard let e = live else { check("busy project opened", false); return }
        try await Task.sleep(for: .milliseconds(700))
        if scenes.contains("editor") {
            note("timeline, slow scrub", await FrameMeter.run(2.5) { e.scrub(to: 1 + $0 * 2) })
            note("timeline, fast scrub", await FrameMeter.run(2.5) { e.scrub(to: 5 + $0 * 18) })
            e.scrub(to: 3)
            try await Task.sleep(for: .milliseconds(500))
            e.play()
            try await Task.sleep(for: .milliseconds(400))
            var heads = Set<Double>()
            let play = await FrameMeter.run(4) { _ in heads.insert(e.playhead) }
            note("playing", play)
            say(String(format: "INFO  timeline moved %.0f times a second while playing", Double(heads.count) / 4))
            e.pause()
            e.scrub(to: 3)
            if let t = e.project.texts.first(where: { $0.start <= 3 && $0.end > 3 }) {
                e.selection = .text(t.id)
                try await Task.sleep(for: .milliseconds(300))
                note("dragging text", await FrameMeter.run(2) { t in e.place("move") { $0.x = 0.2 * sin(t * 4); $0.y = 0.2 * cos(t * 3) } })
            }
            if let c = e.project.placed.first(where: { $0.start <= 3 && $0.end > 3 }) {
                e.selection = .clip(c.clip.id); e.panel = .adjust
                try await Task.sleep(for: .milliseconds(500))
                note("adjust slider", await FrameMeter.run(2) { t in e.editClip("exposure") { $0.adjust[.exposure] = 0.6 * sin(t * 3) } })
            }
        }
        if scenes.contains("editor") {
            // Typing into a title, then six hundred captioned words following along.
            e.panel = nil; e.scrub(to: 8); e.addText("Your text"); e.panel = .text
            try await Task.sleep(for: .milliseconds(900))
            var typed = 0
            let word = Array("A longer title")
            let field = inside(w, UITextView.self).first { $0.isFirstResponder } as (any UITextInput)? ?? inside(w, UITextField.self).first { $0.isFirstResponder }
            if let field { note("typing a title", await FrameMeter.run(2) { t in if typed < word.count, t > Double(typed) * 0.13 { field.insertText(String(word[typed])); typed += 1 } }) } else { check("title field has the keyboard", false) }
            e.deleteSelected(); e.panel = nil
            e.change { p in
                for n in 0..<120 { var c = TextItem(text: "five words in this one", start: Double(n) * 0.45, duration: 0.45); c.isCaption = true; c.words = (0..<5).map { CaptionWord(text: "word\(n * 5 + $0)", start: Double($0) * 0.09, end: Double($0) * 0.09 + 0.09) }; p.texts.append(c) }
            }
            e.scrub(to: 3); e.panel = .transcript
            try await Task.sleep(for: .milliseconds(900))
            e.play()
            try await Task.sleep(for: .milliseconds(400))
            note("playing with 600 words shown", await FrameMeter.run(2.5))
            e.pause(); e.undo()
        }
        e.panel = nil; e.selection = nil
        try await Task.sleep(for: .milliseconds(400))
        if scenes.contains("panels") {
            // Each panel opened from a rest, twice: the first time also loads fonts, symbols and pictures.
            let panels: [(String, Panel)] = [("effects", .effects), ("templates", .designs), ("looks", .looks), ("adjust", .adjust), ("canvas", .canvas), ("sounds", .sounds), ("stickers", .stickers), ("captions", .captions), ("transcript", .transcript), ("speech", .speech), ("background", .background)]
            var slow: [String] = []
            for (n, p) in panels {
                var worst: [Int] = []
                for _ in 0..<2 {
                    var stage = 0
                    let r = await FrameMeter.run(0.75) { t in
                        if stage == 0 { stage = 1; e.panel = p }
                        if stage == 1, t > 0.4 { stage = 2; e.panel = nil }
                    }
                    worst.append(Int(r.worst * 1000))
                    if worst.count == 2 { results.append(("panel \(n)", r)) }
                }
                slow.append("\(n) \(worst[0])/\(worst[1])")
            }
            say("INFO  worst frame opening a panel, first/second time in ms: " + slow.joined(separator: ", "))
        }
        e.panel = .effects
        try await Task.sleep(for: .milliseconds(900))
        note("resting with a panel open", await FrameMeter.run(1.5))
        e.panel = nil
        open(nil)
        for _ in 0..<60 where live != nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .seconds(1))
        say("INFO  after closing the editor \(FrameMeter.megabytes()) MB")
        for q in store.projects where q.name.hasPrefix("Self test") { store.delete(q) }
        let bad = results.filter { $0.1.hitch > 10 }
        if strict { check("nothing stutters", bad.isEmpty, bad.map { "\($0.0) \(Int($0.1.hitch)) ms/s" }.joined(separator: ", ")) }
    }
}
#endif
