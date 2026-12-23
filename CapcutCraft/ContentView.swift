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
    @State private var tab = 0

    enum Intent { case video, photo, cutout, captions, style }
    enum CameraMode: String, Identifiable { case plain, prompter; var id: String { rawValue } }

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                HomeView(store: store, start: start, record: { camera = $0 }, showTemplates: { tab = 1 }, open: { open = $0 }, fail: { problem = $0.localizedDescription }).tabItem { Label("Create", systemImage: "film.stack") }.tag(0)
                TemplatesView { style = $0; styleTitle = $1; start(.style) }.tabItem { Label("Templates", systemImage: "square.grid.2x2") }.tag(1)
            }
            .accessibilityHidden(open != nil)
            // Part of this screen, not a cover: a cover shown while the photo picker is closing never learns
            // where the status bar and keyboard are.
            if let open {
                EditorHost(project: open, store: store) { self.open = nil }.id(open.id).transition(.move(edge: .bottom)).zIndex(1)
            }
        }
        .animation(.smooth(duration: 0.35), value: open?.id)
        .onChange(of: open?.id) { if open != nil { hideKeyboard() } }
        .tint(Theme.accent)
        .photosPicker(isPresented: $showPicker, selection: $picked, maxSelectionCount: intent == .photo || intent == .cutout ? 1 : 30, selectionBehavior: .ordered,
                      matching: intent == .photo || intent == .cutout ? .images : intent == .captions ? .videos : .any(of: [.images, .videos]))
        .onChange(of: picked) {
            guard !picked.isEmpty, let intent else { return }
            let items = picked
            picked = []
            create(intent) { try await loadPicked(items) }
        }
        .fullScreenCover(item: $camera) { m in CameraView(prompter: m == .prompter) { urls in create(.video) { urls } } }
        .overlay {
            if let working {
                ZStack { Color.black.opacity(0.55).ignoresSafeArea(); VStack(spacing: 14) { ProgressView(); Text(working).font(.subheadline) }.padding(26).background(Theme.raised, in: .rect(cornerRadius: 18)) }
            }
        }
        .alert("Something needs attention", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        .task {
            MediaKit.sweep
            // Ready before the first template list opens, without holding up launch.
            Task.detached(priority: .utility) { FontLibrary.load(); _ = (TextTemplates.all.count, EffectTemplates.all.count, VideoTemplates.all.count) }
        }
        #if DEBUG
        .task {
            await SelfTest.runIfAsked(store, open: { p in
                guard ProcessInfo.processInfo.arguments.contains("-viapicker") else { open = p; return }
                // Same order of events as picking a photo: picker up, picker closing, editor opening.
                showPicker = true
                Task { try? await Task.sleep(for: .seconds(1.5)); showPicker = false; try? await Task.sleep(for: .milliseconds(120)); open = p }
            }, tab: { tab = $0 })
        }
        #endif
    }

    private func start(_ i: Intent) { hideKeyboard(); intent = i; showPicker = true }

    /// Searching templates leaves the keyboard up. It would come back after the picker and squeeze the editor.
    private func hideKeyboard() { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }

    private func create(_ intent: Intent, _ source: @escaping () async throws -> [URL]) {
        working = intent == .style ? "Building your edit" : "Importing"
        let style = style, title = styleTitle
        Task {
            var p = Project()
            p.name = Date().formatted(.dateTime.month(.abbreviated).day().hour().minute())
            let folder = ProjectStore.folder(p.id)
            do {
                var media: [MediaRef] = []
                for u in try await source() { media.append(try await MediaKit.add(u, to: folder)) }
                if intent == .style, let style { try await style.apply(to: media, title: title, in: &p); p.name = style.name } else {
                    p.isPhoto = intent == .photo || intent == .cutout
                    p.clips = media.map { Clip(media: $0, sourceDuration: $0.kind == .image ? 3 : $0.duration) }
                    if intent == .cutout {
                        p.background.color = .white
                        let object = await PersonCutout.find(in: [try await MediaKit.picture(p.clips[0], at: 0, in: folder)])
                        p.clips[0].cutout = object != nil
                        if object == nil { problem = "No person or object stands out enough to cut out here. You can still edit the photo." }
                    }
                }
                try store.save(p)
                self.style = nil
                working = nil
                open = p
            } catch {
                try? FileManager.default.removeItem(at: folder)
                working = nil
                problem = EngineError.plain(error)
            }
        }
    }
}

/// The Create tab: what to start, and every saved project.
struct HomeView: View {
    let store: ProjectStore
    let start: (ContentView.Intent) -> Void
    let record: (ContentView.CameraMode) -> Void
    let showTemplates: () -> Void
    let open: (Project) -> Void
    let fail: (Error) -> Void
    @State private var renaming: Project?
    @State private var newName = ""
    @State private var deleting: Project?

    var body: some View {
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
                    tool("Camera", "camera") { record(.plain) }
                    tool("Teleprompter", "text.viewfinder") { record(.prompter) }
                    tool("Video templates", "square.grid.2x2") { showTemplates() }
                }
                Text("Projects").font(.title3.bold())
                if store.projects.isEmpty {
                    Text("Your projects will show up here.").font(.subheadline).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, minHeight: 120).background(Theme.raised.opacity(0.5), in: .rect(cornerRadius: 16))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 16) { ForEach(store.projects) { card($0) } }
            }.padding(18)
        }.background(Theme.back.ignoresSafeArea())
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { if let p = renaming, !newName.isEmpty { store.rename(p, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”? This can't be undone.", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let d = deleting { store.delete(d) } }
        }
    }

    private func tool(_ t: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(height: 24)
                // Always two lines tall. A single long word shrinks to fit instead of breaking in the middle.
                Text(" ").lineLimit(2, reservesSpace: true).frame(maxWidth: .infinity)
                    .overlay(alignment: .topLeading) { Text(t).lineLimit(t.contains(" ") ? 2 : 1).minimumScaleFactor(0.7).multilineTextAlignment(.leading) }
                    .font(.footnote.weight(.medium))
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: .rect(cornerRadius: 16))
        }.buttonStyle(.plain).accessibilityLabel(t)
    }

    private func card(_ p: Project) -> some View {
        Button { open(p) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Theme.raised.aspectRatio(1, contentMode: .fit)
                    .overlay { ProjectCover(project: p, version: store.covers) }
                    .clipShape(.rect(cornerRadius: 14))
                    .overlay(alignment: .bottomTrailing) { Text(p.isPhoto ? "Photo" : clock(p.duration)).font(.caption2.monospacedDigit().weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.65), in: .capsule).padding(8) }
                Text(p.name).font(.footnote.weight(.medium)).lineLimit(1)
                Text(p.modified.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(Theme.dim)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename", systemImage: "pencil") { newName = p.name; renaming = p }
            Button("Duplicate", systemImage: "plus.square.on.square") { do { try store.duplicate(p) } catch { fail(error) } }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
        }
    }
}

/// A project's cover, read and decoded off the main thread.
private struct ProjectCover: View {
    let project: Project, version: Int
    @State private var image: UIImage?
    private static let cache: NSCache<NSUUID, UIImage> = { let c = NSCache<NSUUID, UIImage>(); c.countLimit = 120; return c }()

    var body: some View {
        Group {
            if let i = image ?? Self.cache.object(forKey: project.id as NSUUID) { Image(uiImage: i).resizable().scaledToFill() } else { Image(systemName: project.isPhoto ? "photo" : "film").font(.largeTitle).foregroundStyle(Theme.dim) }
        }
        .task(id: version) {
            await ProjectStore.freshenCover(project)
            let path = ProjectStore.cover(project.id).path
            guard let i = await Task.detached(priority: .userInitiated, operation: { UIImage(contentsOfFile: path)?.preparingForDisplay() }).value else { return }
            Self.cache.setObject(i, forKey: project.id as NSUUID)
            image = i
        }
    }
}

/// The Templates tab. Choosing one asks for clips, then builds the whole edit.
struct TemplatesView: View {
    let pick: (EditStyle, String) -> Void
    @State private var title = ""
    @State private var search = ""
    @State private var group = "All"

    var body: some View {
        let found = EditStyle.all.filter { search.isEmpty ? group == "All" || $0.category == group : "\($0.name) \($0.category) \($0.blurb)".localizedCaseInsensitiveContains(search) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Templates").font(.largeTitle.bold())
                Text("Pick one and add your clips. You get a finished cut you can still change.").font(.subheadline).foregroundStyle(Theme.dim)
                SearchField(text: $search, prompt: "Search \(EditStyle.all.count) video templates")
                if search.isEmpty { ChipRow(items: ["All"] + VideoTemplates.categories, selected: group) { group = $0 } }
                TextField("Your title (optional)", text: $title).padding(14).background(Theme.raised, in: .rect(cornerRadius: 12))
                if found.isEmpty { Text("Nothing matches “\(search)”.").font(.footnote).foregroundStyle(Theme.dim) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 16) {
                    ForEach(found) { s in Button { pick(s, title) } label: { StyleCard(style: s) }.buttonStyle(.plain) }
                }
            }.padding(18)
        }.background(Theme.back.ignoresSafeArea()).scrollDismissesKeyboard(.immediately)
    }
}
