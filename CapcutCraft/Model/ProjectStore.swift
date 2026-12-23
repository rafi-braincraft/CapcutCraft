import Foundation
import Observation
import UIKit

@Observable final class ProjectStore {
    private(set) var projects: [Project] = []
    static let root = URL.documentsDirectory.appendingPathComponent("Projects", isDirectory: true)

    init() { reload() }

    static func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func cover(_ id: UUID) -> URL { folder(id).appendingPathComponent("cover.jpg") }

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { d in
            (try? Data(contentsOf: d.appendingPathComponent("project.json"))).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
        }.sorted { $0.modified > $1.modified }
    }

    func save(_ project: Project) throws {
        var p = project
        p.modified = Date()
        let folder = Self.folder(p.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: folder.appendingPathComponent("project.json"), options: .atomic)
        projects.removeAll { $0.id == p.id }
        projects.insert(p, at: 0)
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

    static func makeCover(_ p: Project) async {
        guard p.duration > 0, let cg = try? await Exporter.still(p, folder: folder(p.id), at: min(0.5, p.duration / 2), short: 320) else { return }
        try? UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)?.write(to: cover(p.id))
    }
}
