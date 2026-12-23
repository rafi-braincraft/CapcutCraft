import PhotosUI
import SwiftUI

struct ContentView: View {
    @State private var store = ProjectStore()
    @State private var open: Project?
    @State private var intent: Intent?
    @State private var showPicker = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var camera: CameraMode?
    @State private var style: EditStyle?
    @State private var styleTitle = ""
    @State private var working: String?
    @State private var problem: String?
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deleting: Project?
    @State private var tab = 0

    enum Intent { case video, photo, cutout, captions, style }
    enum CameraMode: String, Identifiable { case plain, prompter; var id: String { rawValue } }

    var body: some View {
        TabView(selection: $tab) {
            home.tabItem { Label("Create", systemImage: "film.stack") }.tag(0)
            styles.tabItem { Label("Auto edit", systemImage: "wand.and.stars") }.tag(1)
        }
        .tint(Theme.accent)
        .photosPicker(isPresented: $showPicker, selection: $picked, maxSelectionCount: intent == .photo || intent == .cutout ? 1 : 30, selectionBehavior: .ordered,
                      matching: intent == .photo || intent == .cutout ? .images : intent == .captions ? .videos : .any(of: [.images, .videos]))
        .onChange(of: picked) {
            guard !picked.isEmpty, let intent else { return }
            let items = picked
            picked = []
            create(intent) { try await loadPicked(items) }
        }
        .fullScreenCover(item: $open, onDismiss: { store.reload() }) { EditorView(project: $0, store: store) }
        .fullScreenCover(item: $camera) { m in CameraView(prompter: m == .prompter) { urls in create(.video) { urls } } }
        .overlay {
            if let working {
                ZStack { Color.black.opacity(0.55).ignoresSafeArea(); VStack(spacing: 14) { ProgressView(); Text(working).font(.subheadline) }.padding(26).background(Theme.raised, in: .rect(cornerRadius: 18)) }
            }
        }
        .alert("Something needs attention", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { if let p = renaming, !newName.isEmpty { store.rename(p, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”? This can't be undone.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let d = deleting { store.delete(d) } }
        }
        #if DEBUG
        .task { await SelfTest.runIfAsked(store) { open = $0 } }
        #endif
    }

    private func start(_ i: Intent) { intent = i; showPicker = true }

    private func create(_ intent: Intent, _ source: @escaping () async throws -> [URL]) {
        working = intent == .style ? "Building your edit" : "Importing"
        let style = style, title = styleTitle
        Task {
            var p = Project()
            p.name = Date().formatted(.dateTime.month(.abbreviated).day().hour().minute())
            let folder = ProjectStore.folder(p.id)
            do {
                var media: [MediaRef] = []
                for u in try await source() { media.append(try await MediaKit.add(u, to: folder)); try? FileManager.default.removeItem(at: u) }
                if intent == .style, let style { try await style.apply(to: media, title: title, in: &p); p.name = style.name } else {
                    p.isPhoto = intent == .photo || intent == .cutout
                    p.clips = media.map { Clip(media: $0, sourceDuration: $0.kind == .image ? 3 : $0.duration) }
                    if intent == .cutout { p.clips[0].cutout = true; p.background.color = .white }
                }
                try store.save(p)
                self.style = nil
                working = nil
                open = p
            } catch {
                try? FileManager.default.removeItem(at: folder)
                working = nil
                problem = error.localizedDescription
            }
        }
    }

    // MARK: Create tab

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Button { start(.video) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").font(.title.bold())
                        VStack(alignment: .leading, spacing: 2) { Text("New video").font(.title2.bold()); Text("Start from photos and clips").font(.footnote).opacity(0.7) }
                        Spacer()
                    }.foregroundStyle(.black).padding(22).background(Theme.accent, in: .rect(cornerRadius: 20))
                }.buttonStyle(.plain)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                    tool("Edit photo", "photo") { start(.photo) }
                    tool("Remove background", "person.and.background.dotted") { start(.cutout) }
                    tool("Caption a video", "captions.bubble") { start(.captions) }
                    tool("Camera", "camera") { camera = .plain }
                    tool("Teleprompter", "text.viewfinder") { camera = .prompter }
                    tool("Auto edit", "wand.and.stars") { tab = 1 }
                }
                Text("Projects").font(.title3.bold())
                if store.projects.isEmpty {
                    Text("Your projects will show up here.").font(.subheadline).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, minHeight: 120).background(Theme.raised.opacity(0.5), in: .rect(cornerRadius: 16))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 16) { ForEach(store.projects) { card($0) } }
            }.padding(18)
        }.background(Theme.back.ignoresSafeArea())
    }

    private func tool(_ t: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(height: 24)
                Text(t).font(.footnote.weight(.medium)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 16))
        }.buttonStyle(.plain)
    }

    private func card(_ p: Project) -> some View {
        Button { open = p } label: {
            VStack(alignment: .leading, spacing: 6) {
                Theme.raised.aspectRatio(1, contentMode: .fit)
                    .overlay { if let i = UIImage(contentsOfFile: ProjectStore.cover(p.id).path) { Image(uiImage: i).resizable().scaledToFill() } else { Image(systemName: p.isPhoto ? "photo" : "film").font(.largeTitle).foregroundStyle(Theme.dim) } }
                    .clipShape(.rect(cornerRadius: 14))
                    .overlay(alignment: .bottomTrailing) { Text(p.isPhoto ? "Photo" : clock(p.duration)).font(.caption2.monospacedDigit().weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.65), in: .capsule).padding(8) }
                Text(p.name).font(.footnote.weight(.medium)).lineLimit(1)
                Text(p.modified.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(Theme.dim)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename", systemImage: "pencil") { newName = p.name; renaming = p }
            Button("Duplicate", systemImage: "plus.square.on.square") { do { try store.duplicate(p) } catch { problem = error.localizedDescription } }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
        }
    }

    // MARK: Auto edit tab

    private var styles: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Auto edit").font(.largeTitle.bold())
                Text("Pick a style and some clips. You get a finished cut you can still change.").font(.subheadline).foregroundStyle(Theme.dim)
                TextField("Title (optional)", text: $styleTitle).padding(14).background(Theme.raised, in: .rect(cornerRadius: 12))
                ForEach(EditStyle.all) { s in
                    Button { style = s; start(.style) } label: {
                        HStack(spacing: 16) {
                            PresetSwatch(style: s.title)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.name).font(.headline)
                                Text(s.blurb).font(.footnote).foregroundStyle(Theme.dim)
                                Text("\(s.ratio.rawValue) · \(s.look)").font(.caption2).foregroundStyle(Theme.accent)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Theme.dim)
                        }.padding(12).background(Theme.raised, in: .rect(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
            }.padding(18)
        }.background(Theme.back.ignoresSafeArea()).scrollDismissesKeyboard(.immediately)
    }
}
