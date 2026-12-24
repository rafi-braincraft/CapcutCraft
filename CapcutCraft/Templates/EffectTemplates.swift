import CoreImage

/// A ready-made effect: one or more layers drawn in order. In the tables each is one line,
/// `Name = layer:variant amount colours ~beat @angle + next layer`.
/// - A layer that starts with a small letter is a function in EffectKernels.metal, any other is in `Effects`, `Overlays` or `Look`.
/// - `:2` picks one of a function's variants, `~2` makes a layer hit twice a second and fade between hits, `@90` points it up.
/// - Everything but the name can be left out; 0.7 is the usual amount.
nonisolated struct EffectTemplate: Identifiable, Sendable {
    struct Step: Sendable {
        var name: String, amount = 0.7, variant = 0.0
        var beat: Double?, angle: Double?, color: RGBA?, second: RGBA?
        /// Drawn by a function in EffectKernels.metal.
        var isDrawn: Bool { name.first?.isLowercase == true }
    }
    var name: String, category: String, steps: [Step]
    var id: String { name }

    static func read(_ table: [(String, String)]) -> [EffectTemplate] {
        table.flatMap { category, lines in
            lines.split(separator: "\n").map { line in
                let half = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return EffectTemplate(name: half[0], category: category, steps: half[1].split(separator: "+").map(step))
            }
        }
    }

    private static func step(_ s: Substring) -> Step {
        let words = s.split(separator: " ").map(String.init)
        let n = words.firstIndex { Double($0) != nil || $0.hasPrefix("~") || $0.hasPrefix("@") } ?? words.count
        let label = words[..<n].joined(separator: " ").split(separator: ":").map(String.init)
        var made = Step(name: label[0], variant: label.count > 1 ? Double(label[1]) ?? 0 : 0), colors: [RGBA] = []
        for (at, w) in words[n...].enumerated() {
            if w.hasPrefix("~") { made.beat = Double(w.dropFirst()) } else if w.hasPrefix("@") { made.angle = Double(w.dropFirst()) } else if at == 0, let v = Double(w) { made.amount = v } else { colors.append(RGBA(hex: w)) }
        }
        made.color = colors.first; made.second = colors.dropFirst().first
        return made
    }
}

nonisolated enum EffectTemplates {
    static let all = EffectTemplate.read(EffectRecipes.table)
    static let categories = EffectRecipes.table.map(\.0)
    static let index = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    /// Every name a layer can have.
    static let known = Set(Look.all.map(\.name)).union(Effects.groups.flatMap(\.1)).union(Overlays.all).union(Kernels.info.keys).union(Craft.effectNames)

    /// The layers of an effect. A layer of someone's own mix can be any ready-made effect.
    static func steps(_ name: String, mix: [EffectLayer]? = nil) -> [EffectTemplate.Step] {
        if let mix { return mix.flatMap { l in steps(l.name).map { var s = $0; s.amount *= l.amount / 0.7; return s } } }
        return index[name]?.steps ?? [.init(name: name)]
    }

    /// What a layer reads; see `Kernels.Info`. `k` is its strength.
    static func uses(_ layer: String) -> Set<Character> {
        if let i = Kernels.info[layer] { return i.uses }
        return simple[layer] ?? ["k"]
    }
    /// What someone can change about a whole effect.
    static func uses(_ steps: [EffectTemplate.Step]) -> Set<Character> { steps.reduce(into: []) { $0.formUnion(uses($1.name)) } }

    private static let simple: [String: Set<Character>] = {
        var u: [String: Set<Character>] = ["Motion blur": ["k", "d"], "Mirror": [], "Quad": [], "Tiles": [], "Thirds": [], "Wash": ["k", "a", "b"], "Duotone": ["k", "a", "b"],
                                           "Halftone": ["k", "a", "b"], "Line print": ["k", "a", "b"], "Sun rays": ["k", "t", "a"], "Edge light": ["k", "t", "a"], "Beam": ["k", "t", "a"]]
        for n in ["Zoom blur", "Fisheye"] { u[n] = ["k", "p"] }
        for n in ["Swirl", "Kaleidoscope"] { u[n] = ["k", "p", "t"] }
        for n in ["Shake", "Zoom pulse", "Swing", "Strobe", "Glitch", "Slices", "RGB split", "VHS", "Light leak", "Flash", "Film grain", "Old film", "Frame jitter", "Night vision", "Colour cycle", "Wave", "Push in", "Drift"] { u[n] = ["k", "t"] }
        for n in Overlays.particles + Drawings.names { u[n] = ["k", "t", "a"] }
        for n in ["Emoji rain", "Date stamp"] { u[n] = ["k", "t"] }
        for n in Craft.effectNames where Craft.moves(n) { u[n] = ["k", "t"] }
        for n in Overlays.frames { u[n] = ["k", "a"] }
        return u
    }()
}
