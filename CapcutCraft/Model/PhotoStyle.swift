import Foundation

/// A complete finish under one name: a look and where the sliders stand.
nonisolated struct PhotoStyle: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var group: String
    var look: String?
    var lookAmount = 1.0
    var adjust = Adjustments()
    var id: String { group + "/" + name }

    func put(on c: inout Clip) { c.look = look; c.lookAmount = lookAmount; c.adjust = adjust }
    func matches(_ c: Clip) -> Bool { c.look == look && abs(c.lookAmount - lookAmount) < 0.005 && c.adjust == adjust }

    static let all: [PhotoStyle] = table.split(separator: "\n").map { row in
        let p = row.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        var s = PhotoStyle(name: p[1], group: p[0])
        if let colon = p[2].firstIndex(of: ":") { s.look = String(p[2][..<colon]); s.lookAmount = Double(p[2][p[2].index(after: colon)...]) ?? 1 } else if !p[2].isEmpty { s.look = p[2] }
        for (k, v) in pairs(p[3]) { if let k = AdjustKey(rawValue: k), let v { s.adjust[k] = v } }
        return s
    }
    private static func pairs(_ s: String) -> [(String, Double?)] { s.split(separator: ",").map { let w = $0.split(whereSeparator: \.isWhitespace).map(String.init); return (w[0], w.count == 2 ? Double(w[1]) : nil) } }
    #if DEBUG
    /// Sliders in the table that don't exist or have no number.
    static var unread: [String] { table.split(separator: "\n").flatMap { pairs(String($0.split(separator: "|", omittingEmptySubsequences: false)[3])).filter { AdjustKey(rawValue: $0.0) == nil || $0.1 == nil }.map(\.0) } }
    #endif
    static let groups = NSOrderedSet(array: all.map(\.group)).array as! [String]

    // Group | name | look:strength | sliders
    private static let table = """
    Everyday | Fresh | Clean:0.7 | exposure 0.06, shadows 0.2, vibrance 0.2, clarity 0.08
    Everyday | Bright air | Daylight:0.6 | exposure 0.14, highlights -0.25, shadows 0.3, dehaze 0.12
    Everyday | Warm home | Golden:0.7 | temperature 0.12, shadows 0.15, contrast -0.05, mist 0.15
    Everyday | Clear day | Crisp:0.6 | dehaze 0.3, vibrance 0.25, highlights -0.2, clarity 0.15
    Everyday | Soft morning | Linen:0.6 | exposure 0.08, contrast -0.12, mist 0.25, fade 0.15
    Everyday | Rich colour | Punchy:0.7 | colorDensity 0.4, contrast 0.1, shadows 0.1
    People | Kind light | Skin soft:0.8 | exposure 0.06, highlights -0.2, shadows 0.2, clarity -0.15
    People | Peach skin | Peach glow:0.8 | skinTone 0.15, shadows 0.15, vibrance 0.1
    People | Clean portrait | Porcelain:0.5 | exposure 0.08, contrast 0.05, clarity -0.1, vignette 0.12
    People | Studio dark | Cool porcelain:0.6 | exposure -0.1, studioFocus 0.6, contrast 0.12, vignette 0.3
    People | Window light | Soft haze:0.6 | exposure 0.08, mist 0.3, temperature 0.06
    People | Out of focus | | blurAmount 0.55, exposure 0.03, vibrance 0.1
    Food | Tasty | Vivid pop:0.4 | exposure 0.08, temperature 0.08, clarity 0.2, shadows 0.15
    Food | Bakery | Golden hour:0.35 | exposure 0.05, brilliance 0.2, clarity 0.12
    Food | Green kitchen | Clean:0.8 | tint -0.05, vibrance 0.3, exposure 0.08, midtoneDetails 0.15
    Travel | Blue coast | Lagoon:0.45 | dehaze 0.25, vibrance 0.25, highlights -0.25
    Travel | Golden walk | Golden hour:0.7 | glow 0.25, shadows 0.15, highlights -0.15
    Travel | Mountain air | Crisp:0.7 | dehaze 0.4, clarity 0.25, temperature -0.05
    Travel | Old town | Warm seventies:0.6 | contrast 0.08, clarity 0.12, fade 0.12
    Travel | Desert road | Dune:0.8 | dehaze 0.2, contrast 0.1, grain 0.12
    City | Night neon | Cyberpunk:0.7 | shadows 0.2, glow 0.35, clarity 0.12
    City | Concrete | Bleach:0.55 | clarity 0.3, contrast 0.08
    City | Rainy street | Night drive:0.7 | dehaze 0.15, saturation -0.15, vignette 0.25
    City | Late train | Night city:0.9 | grain 0.25, shadows 0.15, vignette 0.2
    Film | Summer roll | Amber 200 | grain 0.18, highlights -0.15, temperature 0.05
    Film | Faded print | Faded 800 | grain 0.25, fade 0.2
    Film | Blue hour | Cool 400 | grain 0.18, shadows 0.1, vignette 0.15
    Film | Teal cinema | Teal & ember:0.8 | cinematicSplit 0.3, contrast 0.05, grain 0.1
    Film | Party camera | Instant:0.8 | flashGlow 0.5, contrast 0.12, grain 0.3, vignette 0.3
    Film | Old lens | Expired:0.8 | vintage 0.4, dust 0.35, aberration 0.15, vignette 0.25
    Mono | Soft grey | Silver gelatin:0.9 | contrast -0.08, mist 0.2
    Mono | Hard light | Noir:0.8 | clarity 0.25, highlights -0.2
    Mono | Ink | Charcoal | contrast 0.2, blackPoint 0.3
    Mono | Newspaper | Mono | grain 0.45, fade 0.2, contrast 0.1
    Mono | Silver coast | Selenium:0.9 | dehaze 0.2, clarity 0.15
    """
}

/// The person's own styles, kept in one small file.
@Observable final class StyleShelf {
    static let shared = StyleShelf()
    static let group = "Mine"
    private(set) var mine: [PhotoStyle]
    /// Edits taken from one photo to put on another.
    var copied: PhotoStyle?
    @ObservationIgnored private let file = URL.documentsDirectory.appendingPathComponent("Styles.json")

    private init() { mine = (try? JSONDecoder().decode([PhotoStyle].self, from: Data(contentsOf: file))) ?? [] }

    func add(_ name: String, from c: Clip) {
        let plain = name.trimmingCharacters(in: .whitespacesAndNewlines), first = plain.isEmpty ? "My style" : plain
        var free = first, n = 2
        while mine.contains(where: { $0.name == free }) { free = "\(first) \(n)"; n += 1 }
        mine.insert(PhotoStyle(name: free, group: Self.group, look: c.look, lookAmount: c.lookAmount, adjust: c.adjust), at: 0)
        save()
    }
    func remove(_ s: PhotoStyle) { mine.removeAll { $0.id == s.id }; save() }
    private func save() { try? JSONEncoder().encode(mine).write(to: file, options: .atomic) }
}
