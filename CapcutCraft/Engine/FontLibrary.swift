import CoreText
import UIKit

/// Bundled open-licence fonts plus any the user imports.
nonisolated enum FontLibrary {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var mine: [String]?
    private static let folder = URL.documentsDirectory.appendingPathComponent("Fonts", isDirectory: true)

    static let bundled: [String] = {
        let urls = ["ttf", "otf"].flatMap { Bundle.main.urls(forResourcesWithExtension: $0, subdirectory: nil) ?? [] }
        return urls.flatMap(register).sorted()
    }()
    static var imported: [String] {
        lock.withLock {
            if let mine { return mine }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let names = files.flatMap(register).sorted()
            mine = names
            return names
        }
    }
    static func load() { _ = bundled; _ = imported }

    private static func register(_ url: URL) -> [String] {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return names(url)
    }
    private static func names(_ url: URL) -> [String] {
        (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []).compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
    }

    /// Copies a .ttf or .otf into the app and returns the font's name.
    static func add(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard !names(url).isEmpty else { throw EngineError("That file isn't a font the app can read.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = folder.appendingPathComponent(url.lastPathComponent)
        if !FileManager.default.fileExists(atPath: to.path) { try FileManager.default.copyItem(at: url, to: to) }
        let added = register(to)
        lock.withLock { mine = nil }
        return added[0]
    }
}
