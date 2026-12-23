import Foundation
import Speech

nonisolated enum Captioner {
    static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "hm", "mm", "ah"]

    static func words(in url: URL, locale: Locale) async throws -> [CaptionWord] {
        let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard status == .authorized else { throw EngineError("Allow speech recognition in Settings to create captions.") }
        guard let r = SFSpeechRecognizer(locale: locale), r.isAvailable else { throw EngineError("Captions aren't available for this language right now.") }
        // On-device recognition has no length limit and keeps the sound private. Some devices report it
        // before its language files are installed; then Apple's servers do the work, as the permission text says.
        if r.supportsOnDeviceRecognition {
            do { return try await recognise(url, r, onDevice: true) } catch { if Task.isCancelled { throw CancellationError() } }
        }
        do { return try await recognise(url, r, onDevice: false) } catch {
            if Task.isCancelled { throw CancellationError() }
            throw EngineError("Speech couldn't be recognised: \(error.localizedDescription)")
        }
    }

    private static func recognise(_ url: URL, _ r: SFSpeechRecognizer, onDevice: Bool) async throws -> [CaptionWord] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true // the only way to receive every utterance, see below
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = onDevice
        let once = Once(), running = Running()
        nonisolated(unsafe) var heard: [CaptionWord] = [] // touched only on the recogniser's serial queue
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                let task = r.recognitionTask(with: request) { result, error in
                    // Results start over after each pause, so finished utterances are collected as they close.
                    if let result, result.isFinal || result.speechRecognitionMetadata != nil {
                        let words = result.bestTranscription.segments.map { CaptionWord(text: $0.substring, start: $0.timestamp, end: $0.timestamp + max($0.duration, 0.08)) }
                        if let from = words.first?.start { heard = heard.filter { $0.start < from - 0.01 } + words }
                        if result.isFinal { let all = heard; once.run { c.resume(returning: all) } }
                    } else if let error { once.run { c.resume(throwing: error) } }
                }
                running.set(task) { once.run { c.resume(throwing: CancellationError()) } }
            }
        } onCancel: { running.cancel() }
    }

    /// Lets a cancelled job stop recognition, whichever of the two happens first.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var stop: (() -> Void)?
        private var cancelled = false
        func set(_ task: SFSpeechRecognitionTask, _ end: @escaping () -> Void) {
            let late = lock.withLock { stop = { task.cancel(); end() }; return cancelled }
            if late { cancel() }
        }
        func cancel() {
            let f = lock.withLock { cancelled = true; defer { stop = nil }; return stop }
            f?()
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func run(_ f: () -> Void) {
            let first = lock.withLock { defer { used = true }; return !used }
            if first { f() }
        }
    }

    /// Groups words into short lines, breaking at pauses and sentence ends.
    static func lines(_ words: [CaptionWord], limit: Int = 5, style: TextStyle) -> [TextItem] {
        var groups: [[CaptionWord]] = []
        for w in words {
            if let g = groups.last, let p = g.last, g.count < limit, w.start - p.end < 0.6, !".?!".contains(p.text.last ?? " ") {
                groups[groups.count - 1].append(w)
            } else { groups.append([w]) }
        }
        return groups.enumerated().map { n, g in
            let start = g[0].start, next = n + 1 < groups.count ? groups[n + 1][0].start : .infinity
            var item = TextItem(text: g.map(\.text).joined(separator: " "), start: start)
            item.duration = max(min(g.last!.end + 0.25, next) - start, 0.2)
            item.words = g.map { CaptionWord(text: $0.text, start: $0.start - start, end: $0.end - start) }
            item.style = style
            item.transform.y = 0.28
            item.isCaption = true
            return item
        }
    }
}
