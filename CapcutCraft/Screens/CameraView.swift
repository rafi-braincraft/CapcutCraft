import AVFoundation
import SwiftUI

nonisolated final class CameraEngine: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "camera")
    private var done: (@Sendable (URL?) -> Void)?
    private var level: AVCaptureDevice.RotationCoordinator?

    @discardableResult func start(front: Bool) async throws -> AVCaptureDevice {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw EngineError("Allow the camera in Settings to record.") }
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<AVCaptureDevice, Error>) in
            queue.async { [self] in
                session.beginConfiguration()
                session.sessionPreset = .high
                session.inputs.forEach(session.removeInput)
                guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back), let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) else {
                    session.commitConfiguration()
                    return c.resume(throwing: EngineError("There's no camera on this device."))
                }
                session.addInput(input)
                if mic, let m = AVCaptureDevice.default(for: .audio), let i = try? AVCaptureDeviceInput(device: m), session.canAddInput(i) { session.addInput(i) }
                if session.outputs.isEmpty, session.canAddOutput(movie) { session.addOutput(movie) }
                if let v = movie.connection(with: .video) {
                    if v.isVideoRotationAngleSupported(90) { v.videoRotationAngle = 90 }
                    if v.isVideoStabilizationSupported { v.preferredVideoStabilizationMode = .auto }
                    if v.isVideoMirroringSupported { v.automaticallyAdjustsVideoMirroring = false; v.isVideoMirrored = front }
                }
                session.commitConfiguration()
                session.startRunning()
                level = AVCaptureDevice.RotationCoordinator(device: cam, previewLayer: nil)
                c.resume(returning: cam)
            }
        }
    }
    func stop() { queue.async { [self] in session.stopRunning() } }
    func record(_ finished: @escaping @Sendable (URL?) -> Void) {
        done = finished
        // The screen stays upright, but the clip should be level however the phone is held.
        if let v = movie.connection(with: .video), let a = level?.videoRotationAngleForHorizonLevelCapture, v.isVideoRotationAngleSupported(a) { v.videoRotationAngle = a }
        movie.startRecording(to: URL.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString.prefix(8)).mov"), recordingDelegate: self)
    }
    func finish() { movie.stopRecording() }
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        let ok = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        done?(ok ? url : nil)
        done = nil
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
    final class V: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private var level: AVCaptureDevice.RotationCoordinator?, watch: NSKeyValueObservation?
        /// Keeps the preview upright on iPad, where the screen itself can turn.
        func follow(_ device: AVCaptureDevice?) {
            guard let device, level?.device !== device else { return }
            let l = layer as! AVCaptureVideoPreviewLayer, c = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: l)
            level = c
            watch = c.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] c, _ in
                let angle = c.videoRotationAngleForHorizonLevelPreview
                Task { @MainActor [weak self] in if let k = (self?.layer as? AVCaptureVideoPreviewLayer)?.connection, k.isVideoRotationAngleSupported(angle) { k.videoRotationAngle = angle } }
            }
        }
    }
    func makeUIView(context: Context) -> V {
        let v = V(), l = v.layer as! AVCaptureVideoPreviewLayer
        l.session = session
        l.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v: V, context: Context) { v.follow(device) }
}

struct CameraView: View {
    var prompter: Bool
    var finish: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var engine = CameraEngine()
    @State private var front = false
    @State private var device: AVCaptureDevice?
    @State private var ready = false
    @State private var problem: String?
    @State private var takes: [URL] = []
    @State private var recording = false
    @State private var began = Date()
    @State private var script = ""
    @State private var writing = false
    @State private var pace = 34.0
    @State private var size = 28.0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if ready { CameraPreview(session: engine.session, device: device).ignoresSafeArea() }
            if let problem { ContentUnavailableView("Camera unavailable", systemImage: "camera.badge.ellipsis", description: Text(problem)) }
            VStack {
                HStack {
                    button("xmark", "Close") { dismiss() }
                    Spacer()
                    if recording { SwiftUI.TimelineView(.periodic(from: began, by: 0.1)) { t in Text(clock(t.date.timeIntervalSince(began))).font(.headline.monospacedDigit()).padding(.horizontal, 12).padding(.vertical, 6).background(.red, in: .capsule) } }
                    Spacer()
                    button("arrow.triangle.2.circlepath.camera", "Switch camera") { front.toggle(); Task { await open() } }.disabled(recording)
                }
                if prompter {
                    SwiftUI.TimelineView(.animation(paused: !recording)) { t in
                        let y = recording ? t.date.timeIntervalSince(began) * pace : 0
                        Text(script.isEmpty ? "Tap to write your script" : script).font(.system(size: size, weight: .semibold)).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true).offset(y: -y).frame(height: 200, alignment: .top).clipped()
                    }
                    .padding(12).background(.black.opacity(0.5), in: .rect(cornerRadius: 14)).onTapGesture { if !recording { writing = true } }
                    if !recording {
                        SliderRow(title: "Scroll", value: pace, range: 10...120, format: { "\(Int($0))" }) { pace = $0 }
                        SliderRow(title: "Text size", value: size, range: 18...48, format: { "\(Int($0))" }) { size = $0 }
                    }
                }
                Spacer()
                HStack {
                    Text(takes.isEmpty ? "" : "\(takes.count) clip\(takes.count == 1 ? "" : "s")").frame(maxWidth: .infinity)
                    Button(action: record) {
                        ZStack {
                            Circle().strokeBorder(.white, lineWidth: 4).frame(width: 76, height: 76)
                            RoundedRectangle(cornerRadius: recording ? 7 : 31).fill(.red).frame(width: recording ? 32 : 62, height: recording ? 32 : 62)
                        }
                    }.buttonStyle(.plain).disabled(!ready).accessibilityLabel(recording ? "Stop" : "Record")
                    Group { if !takes.isEmpty, !recording { Button("Next") { let t = takes; dismiss(); finish(t) }.font(.headline).tint(Theme.accent).frame(minHeight: 44) } else { Color.clear.frame(height: 1) } }.frame(maxWidth: .infinity)
                }
            }.padding()
        }
        .tint(Theme.accent)
        .animation(.snappy, value: recording)
        .task { await open() }
        .onDisappear { engine.stop() }
        .sheet(isPresented: $writing) {
            NavigationStack {
                TextEditor(text: $script).padding().navigationTitle("Script").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { writing = false } }
            }.presentationDetents([.medium, .large])
        }
    }

    private func button(_ icon: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.title3).frame(width: 44, height: 44).background(.black.opacity(0.4), in: .circle) }.buttonStyle(.plain).accessibilityLabel(label)
    }
    private func open() async { do { device = try await engine.start(front: front); ready = true; problem = nil } catch { problem = error.localizedDescription } }
    private func record() {
        if recording { engine.finish(); return }
        began = Date()
        recording = true
        engine.record { url in Task { @MainActor in recording = false; if let url { takes.append(url) } else { problem = "That take couldn't be saved." } } }
    }
}
