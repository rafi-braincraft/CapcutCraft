import Foundation
import Observation
import UIKit

@Observable final class ProjectStore {
    private(set) var projects: [Project] = []
    /// Goes up when covers may have changed on disk.
    private(set) var covers = 0
    nonisolated static let root = URL.documentsDirectory.appendingPathComponent("Projects", isDirectory: true)

    init() { reload() }

    nonisolated static func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func cover(_ id: UUID) -> URL { folder(id).appendingPathComponent("cover.jpg") }

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { d in
            (try? Data(contentsOf: d.appendingPathComponent("project.json"))).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
        }.sorted { $0.modified > $1.modified }
        covers += 1
    }

    func save(_ project: Project) throws {
        var p = project
        p.modified = Date()
        // Waits for any autosave still writing, so the newest version always wins.
        try Self.disk.sync { try Self.write(p) }
        projects.removeAll { $0.id == p.id }
        projects.insert(p, at: 0)
    }

    /// Saves during editing without holding up the screen or refreshing the project list behind it.
    func autosave(_ project: Project) {
        var p = project
        p.modified = Date()
        Self.disk.async { [p] in try? Self.write(p) }
    }

    private nonisolated static let disk = DispatchQueue(label: "projects", qos: .utility)
    private nonisolated static func write(_ p: Project) throws {
        let folder = folder(p.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: folder.appendingPathComponent("project.json"), options: .atomic)
    }

    func delete(_ p: Project) {
        try? FileManager.default.removeItem(at: Self.folder(p.id))
        projects.removeAll { $0.id == p.id }
    }

    func rename(_ p: Project, to name: String) {
        var n = p
        n.name = name
        try? save(n)
    }

    func duplicate(_ p: Project) throws {
        var n = p
        n.id = UUID()
        n.name += " copy"
        n.created = Date()
        try FileManager.default.copyItem(at: Self.folder(p.id), to: Self.folder(n.id))
        try save(n)
    }

    /// Drops media no longer used. Only safe when undo history is gone.
    static func clean(_ p: Project) {
        let keep = p.mediaFiles.union(["project.json", "cover.jpg"]), folder = folder(p.id)
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }
    }

    /// Makes a cover that is missing or older than its project, one at a time. The app can be closed from the
    /// app switcher before the editor gets to make one.
    static func freshenCover(_ p: Project) async {
        guard coverIsOld(p.id) else { return }
        let before = making
        let t = Task { await before?.value; if coverIsOld(p.id) { await makeCover(p) } }
        making = t
        await t.value
    }
    private static var making: Task<Void, Never>?
    static func coverIsOld(_ id: UUID) -> Bool {
        func date(_ f: String) -> Date? { try? FileManager.default.attributesOfItem(atPath: folder(id).appendingPathComponent(f).path)[.modificationDate] as? Date }
        guard let made = date("cover.jpg") else { return true }
        return made < date("project.json") ?? .distantPast
    }

    static func makeCover(_ p: Project) async {
        guard p.duration > 0, let cg = try? await Exporter.still(p, folder: folder(p.id), at: min(0.5, p.duration / 2), short: 320) else { return }
        try? UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)?.write(to: cover(p.id))
    }
}
