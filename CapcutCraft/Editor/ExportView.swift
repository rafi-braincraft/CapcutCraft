import Photos
import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    let project: Project
    let folder: URL
    let at: Double
    @Environment(\.dismiss) private var dismiss
    @State private var settings = ExportSettings()
    @State private var gif = false
    @State private var jpeg = true
    @State private var progress: Double?
    @State private var again = false
    @State private var result: URL?
    @State private var saved = false
    @State private var error: String?
    @State private var cover: CGImage?
    @State private var exporter: Exporter?
    @State private var job: Task<Void, Never>?
    /// How large the video gets with the settings it was worked out for.
    @State private var gauge: (of: ExportSettings, is: Gauge)?

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text(result == nil ? "Export" : "Ready").font(.title3.bold())
                Spacer()
                Button { job?.cancel(); exporter?.cancel(); dismiss() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Close")
            }
            Group {
                if let cover { Image(decorative: cover, scale: 1).resizable().scaledToFit().clipShape(.rect(cornerRadius: 12)) } else { RoundedRectangle(cornerRadius: 12).fill(Theme.raised).aspectRatio(project.aspect, contentMode: .fit) }
            }.frame(maxHeight: 220)
            if let p = progress {
                VStack(spacing: 10) {
                    ProgressView(value: p)
                    Text("\(Int(p * 100))%").font(.title2.monospacedDigit().bold())
                    Text(again ? "This started over because the app left the screen. Keep it open until it finishes." : "Keep the app open until this finishes.").font(.footnote).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                    Button("Cancel") { job?.cancel(); exporter?.cancel() }.frame(minHeight: 44)
                }
            } else if let result {
                VStack(spacing: 12) {
                    big(saved ? "Saved to Photos" : "Save to Photos", saved ? "checkmark" : "square.and.arrow.down", filled: true) { save(result) }.disabled(saved)
                    ShareLink(item: result) { Label("Share", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 52).background(Theme.raised, in: .rect(cornerRadius: 14)) }.buttonStyle(.plain)
                    Text(ByteCountFormatter.string(fromByteCount: Int64((try? result.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0), countStyle: .file)).font(.footnote).foregroundStyle(Theme.dim)
                }
            } else {
                if project.isPhoto {
                    row("Format") { Picker("Format", selection: $jpeg) { Text("JPEG").tag(true); Text("PNG").tag(false) }.pickerStyle(.segmented) }
                    row("Size") { Picker("Size", selection: $settings.shortSide) { let full = project.photoSide; if let full { Text("Full").tag(full) }; ForEach([1080, 1440, 2160].filter { $0 != full }, id: \.self) { (n: Int) in Text(verbatim: "\(n)").tag(n) } }.pickerStyle(.segmented) }
                } else {
                    row("Format") { Picker("Format", selection: $gif) { Text("Video").tag(false); Text("GIF").tag(true) }.pickerStyle(.segmented) }
                    if !gif {
                        row("Resolution") { Picker("Resolution", selection: $settings.shortSide) { ForEach(ExportSettings.sides, id: \.self) { Text(verbatim: $0 == 1440 ? "2K" : $0 == 2160 ? "4K" : "\($0)p").tag($0) } }.pickerStyle(.segmented) }
                        row("Frame rate") { Picker("Frame rate", selection: $settings.fps) { ForEach(ExportSettings.rates, id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.segmented) }
                        row("Quality") { Picker("Quality", selection: $settings.quality) { ForEach(ExportSettings.Quality.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented) }
                        row("Codec") { Picker("Codec", selection: $settings.hevc) { Text("HEVC").tag(true); Text("H.264").tag(false) }.pickerStyle(.segmented) }
                        Text(gauge.map { "About \(ByteCountFormatter.string(fromByteCount: Int64(($0.is.rate + 256_000) * project.duration / 8), countStyle: .file)) for \(clock(project.duration))" } ?? "Working out the size…").font(.footnote).foregroundStyle(Theme.dim)
                    } else { Text("GIFs are 360p at 12 frames a second, up to 15 seconds.").font(.footnote).foregroundStyle(Theme.dim) }
                }
                big("Export", "square.and.arrow.up", filled: true, start)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(Theme.back.ignoresSafeArea())
        .tint(Theme.accent)
        .interactiveDismissDisabled(progress != nil)
        .onAppear { if let full = project.photoSide { settings.shortSide = full } }
        .task { cover = try? await Exporter.still(project, folder: folder, at: at, short: 360) }
        .task(id: progress == nil && result == nil && !gif && !project.isPhoto ? settings : nil) {
            guard progress == nil, result == nil, !gif, !project.isPhoto else { return }
            gauge = nil
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let g = try? await Gauge.read(project, folder: folder, settings: settings), !Task.isCancelled else { return }
            gauge = (settings, g)
        }
        .onDisappear {
            // Whatever it was shared with gets a minute to take its copy.
            if let result { Task { try? await Task.sleep(for: .seconds(60)); try? FileManager.default.removeItem(at: result) } }
        }
    }

    private func row<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack { Text(t).font(.footnote).foregroundStyle(Theme.dim).frame(width: 82, alignment: .leading); v() }
    }
    private func big(_ t: String, _ icon: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Label(t, systemImage: icon).font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 52).background(Theme.accent, in: .rect(cornerRadius: 14)) }.buttonStyle(.plain)
    }

    private func start() {
        error = nil
        again = false
        progress = 0
        let e = Exporter()
        exporter = e
        UIApplication.shared.isIdleTimerDisabled = true
        job = Task {
            do {
                let report: @Sendable (Double) -> Void = { p in Task { @MainActor in if let old = progress { if p == 0, old > 0.01 { again = true }; progress = p } } }
                if project.isPhoto {
                    result = try await Exporter.photo(project, folder: folder, short: settings.shortSide, jpeg: jpeg)
                } else if gif { result = try await e.gif(project, folder: folder, progress: report) } else { result = try await e.video(project, folder: folder, settings: settings, gauge: gauge?.of == settings ? gauge?.is : nil, progress: report) }
            } catch is CancellationError {} catch { self.error = EngineError.plain(error) }
            progress = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func save(_ url: URL) {
        Task {
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { error = "Allow adding to Photos in Settings, or use Share."; return }
            do {
                try await PHPhotoLibrary.shared().performChanges { @Sendable in
                    PHAssetCreationRequest.forAsset().addResource(with: url.pathExtension == "mp4" ? .video : .photo, fileURL: url, options: nil)
                }
                saved = true
            } catch { self.error = error.localizedDescription }
        }
    }
}
