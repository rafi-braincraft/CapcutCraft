import AVFoundation
import CoreImage

/// Backup preview for systems where AVPlayer refuses video compositions (the iOS 27.0 simulator rejects
/// even the stock compositor). The player keeps the sound and the clock; frames are rendered here.
nonisolated enum FramePump {
    @concurrent static func still(_ b: BuiltTimeline, _ project: Project, at t: Double) async -> CGImage? {
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.videoComposition(project, size: project.size(short: project.isPhoto ? 1080 : 720, long: 2560), fps: 30)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        return try? await g.image(at: cm(t)).image
    }

    /// Decodes ahead from `start` and shows each frame when the player's clock reaches it. Late frames are dropped.
    @concurrent static func play(_ b: BuiltTimeline, _ project: Project, from start: Double, player: AVPlayer, show: @escaping @MainActor @Sendable (CGImage) -> Void) async {
        guard let reader = try? AVAssetReader(asset: b.composition) else { return }
        reader.timeRange = CMTimeRange(start: cm(start), end: cm(b.duration))
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: b.composition.tracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.videoComposition = b.videoComposition(project, size: project.size(short: 480), fps: 24)
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { return }
        defer { reader.cancelReading() }
        while !Task.isCancelled, let sample = out.copyNextSampleBuffer() {
            let due = sample.presentationTimeStamp.seconds
            while !Task.isCancelled, player.currentTime().seconds < due - 0.01 { try? await Task.sleep(for: .milliseconds(4)) }
            if Task.isCancelled { return }
            guard player.currentTime().seconds - due < 0.15, let pixels = sample.imageBuffer else { continue }
            let image = CIImage(cvPixelBuffer: pixels)
            if let cg = SceneRenderer.context.createCGImage(image, from: image.extent) { await show(cg) }
        }
    }
}
