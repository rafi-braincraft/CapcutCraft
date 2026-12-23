import CoreImage

/// Ready-made effects. Each line is `name = layer amount colours`, layers joined with `+`.
/// `~2` makes a layer hit twice a second and fade between hits.
nonisolated struct EffectTemplate: Identifiable, Sendable {
    struct Step: Sendable { var name: String; var amount: Double; var beat: Double?; var color: RGBA?; var second: RGBA? }
    var name: String, category: String, steps: [Step]
    var id: String { name }
}

nonisolated enum EffectTemplates {
    static let all: [EffectTemplate] = table.flatMap { category, lines in
        lines.split(separator: "\n").map { line in
            let half = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return EffectTemplate(name: half[0], category: category, steps: half[1].split(separator: "+").map(step))
        }
    }
    static let categories = table.map(\.0)
    private static let index = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    private static let looks = Set(Look.all.map(\.name))
    static let known = looks.union(Effects.groups.flatMap(\.1)).union(Overlays.particles + Overlays.frames + Overlays.washes)

    private static func step(_ s: Substring) -> EffectTemplate.Step {
        let words = s.split(separator: " ").map(String.init)
        let n = words.firstIndex { Double($0) != nil } ?? words.count
        let rest = words.dropFirst(n + 1), colors = rest.filter { !$0.hasPrefix("~") }.map { RGBA(hex: $0) }
        return .init(name: words[..<n].joined(separator: " "), amount: n < words.count ? Double(words[n])! : 0.7,
                     beat: rest.first { $0.hasPrefix("~") }.flatMap { Double($0.dropFirst()) }, color: colors.first, second: colors.dropFirst().first)
    }

    static func apply(_ name: String, to i: CIImage, time t: Double, amount k: Double) -> CIImage {
        guard let e = index[name] else { return Overlays.apply(name, to: i, time: t, amount: k, color: nil, second: nil) ?? i }
        return e.steps.reduce(i) { image, s in
            // 0.7 is the default amount, so a template looks as designed until the slider moves.
            var a = min(s.amount * k / 0.7, 1)
            if let b = s.beat { a *= pow(1 - (t * b).truncatingRemainder(dividingBy: 1), 2) }
            guard a > 0.02 else { return image }
            if looks.contains(s.name) { return ColorEngine.look(image, s.name, a) }
            return Overlays.apply(s.name, to: image, time: t, amount: a, color: s.color, second: s.second) ?? Effects.apply(s.name, to: image, time: t, amount: a)
        }.cropped(to: i.extent)
    }

    private static let table: [(String, String)] = [
        ("Light leaks", """
        Amber leak = Light leak .8 + Golden hour .5
        Summer burn = Light leak .7 + Wash .35 ff7a18 ffd200
        Rose leak = Light leak .5 + Wash .45 ff5f8f ffc3a0
        Teal leak = Light leak .5 + Wash .4 00c2b8 ffb36b
        Sunset ray = Sun rays .8 ffb46b + Golden hour .6
        Morning ray = Sun rays .6 fff0cc + Daylight .7
        Cathedral = Sun rays .9 cfe0ff + Vignette .7
        Passing beam = Beam .8 ffe2b0 + Bloom .3
        Blue sweep = Beam .9 6aa8ff + Night drive .5
        Magenta edge = Edge light .8 ff2fa0
        Gold edge = Edge light .8 ffb52e + Bloom .3
        Two tone edge = Edge light .6 2f7bff + Wash .3 ff2f7b 2f7bff
        """),
        ("Particles", """
        First snow = Snow .7 + Lagoon .3
        Blizzard = Snow 1 + Motion blur .2 + Bleach .4
        Rainy day = Rain .8 + Bleach .5 + Vignette .4
        Midnight rain = Rain .9 9fc3ff + Night drive .7
        Party confetti = Confetti .8
        Gold confetti = Confetti .8 ffcf4a + Bloom .3
        Silver confetti = Confetti .8 dfe6ee + Silver .4
        Warm bokeh = Bokeh .8 ffc98a
        City bokeh = Bokeh .9 + Night drive .5
        Pink bokeh = Bokeh .8 ff9ecb + Dreamy .3
        Golden dust = Dust .9 ffdf9a + Golden hour .5
        Attic dust = Dust .7 + Sun rays .5 + Linen .5
        Campfire = Embers .9 + Desert .4
        Forge = Embers 1 ff5a1f + Vignette .8 + Shake .1
        Fairy dust = Twinkle .9 ffe9a8 + Dreamy .4
        Starfall = Twinkle 1 cfe0ff + Night drive .6
        Bubble bath = Bubbles .8 + Lagoon .3
        Cherry blossom = Petals .8 + Peach .5
        Autumn fall = Petals .9 d9822b + Desert .5
        Rose petals = Petals .8 c2183c + Dreamy .3
        """),
        ("Romance", """
        Floating hearts = Hearts .8
        Soft crush = Hearts .5 ffb3c6 + Dreamy .6 + Peach .5
        Red love = Hearts .9 e0123c + Vignette .5
        Wedding glow = Dreamy .6 + Bokeh .5 fff2dc + Linen .5
        First dance = Bokeh .7 ffd9a0 + Spotlight .5
        Blush film = Porcelain .8 + Film grain .3 + Light leak .3
        Valentine frame = Border .6 ff8fa3 + Hearts .5 ff4d6d
        Vow = Rounded frame .5 fffaf2 + Linen .7
        Candlelight = Golden hour .7 + Vignette .7 + Embers .3
        Heartbeat = Zoom pulse .5 + Edge light .7 ff1f4b
        """),
        ("Film", """
        Super 8 = Film frame .6 + Old film .5 + Faded 70s .7
        Black film strip = Film frame .7 + Mono .9 + Film grain .5
        Projector = Frame jitter .5 + Film grain .5 + Vignette .8 + Sepia .4
        Silent movie = Old film .7 + Mono 1 + Frame jitter .4
        Festival cut = Letterbox .6 + Teal & ember .8 + Film grain .3
        French new wave = Mono .9 + Film grain .5 + Letterbox .4
        Western = Desert .9 + Letterbox .6 + Dust .6
        Halation night = Halation .8 + Night drive .7
        Fogged roll = Faded 70s .8 + Light leak .6 + Film grain .5
        Bleached reel = Bleach .9 + Film grain .5 + Vignette .5
        Slide show = Slide film .9 + Rounded frame .4 f7f1e3
        Blockbuster trailer = Blockbuster .9 + Letterbox .7 + Push in .5
        """),
        ("VHS and tape", """
        Home video = Camcorder .7 + VHS .4 + Faded 70s .4
        Rewind = VHS .9 + Slices .6 + Camcorder .6
        Bad tracking = VHS .8 + Wave .4
        Rental tape = VHS .5 + Scan lines .5 + Vignette .6
        Night camcorder = Camcorder .7 + Night vision .8
        Tape stop = Motion blur .5 ~1 + VHS .6
        CRT = Scan lines .8 + RGB split .3 + Fisheye .2
        Late night TV = Scan lines .6 + Bloom .4 + Lagoon .5
        Security cam = Viewfinder .6 + Mono .9 + Scan lines .5
        Lost signal = VHS .9 + Glitch .9 ~1.5
        """),
        ("Glitch", """
        Data burst = Glitch 1 ~2
        Broken lens = RGB split .7 + Slices .5 ~2
        Corrupt = Pixelate .5 ~2 + Glitch .6
        Static hit = RGB split 1 ~1 + Flash .4 ~1
        Cyber slip = Glitch .5 + Cyberpunk .8
        Matrix = Duotone .8 001a08 3dff7a + Scan lines .5
        System error = Slices .8 ~3 + Edge light .5 ff2020
        Datamosh = Wave .6 + RGB split .6
        Hologram = Duotone .7 031a3a 7af0ff + Scan lines .6 + Bloom .4
        Neon tear = Slices .5 + Edge light .8 b04bff
        Signal loss = Scan lines .8 + Glitch .8 ~2 + Bleach .8
        Chroma drift = RGB split .5 + Drift .7
        """),
        ("Beat", """
        Bass hit = Zoom pulse .8 + Shake .5 ~2
        Drop shake = Shake 1 ~2 + RGB split .8 ~2
        Pulse glow = Bloom .9 ~2 + Zoom pulse .4
        Double time = Zoom pulse .6 + Flash .3 ~4
        Kick blur = Zoom blur 1 ~2
        Swing beat = Swing .6 + Zoom pulse .4
        Strobe party = Strobe .6 + Colour cycle .8
        Impact lines = Speed lines .7 ~2 + Shake .4 ~2
        Invert hit = Invert 1 ~1
        Spin hit = Spin blur 1 ~1 + Zoom pulse .4
        Colour thump = Colour cycle .6 + Zoom pulse .6
        Mirror beat = Mirror .7 + Zoom pulse .5
        """),
        ("Neon", """
        Miami = Wash .5 ff2fa0 00d5ff + Bloom .4
        Tokyo = Cyberpunk .9 + Rain .6 ff9ad5 + Bloom .4
        Synth sunset = Duotone .8 2b0a5e ff7a59
        Laser room = Neon edges .8 + Edge light .5 00ffd0
        Club = Colour cycle .5 + Edge light .8 7a2fff
        Arcade = Pixelate .25 + Edge light .7 00e5ff + Scan lines .4
        Ultraviolet = Duotone .8 12002e c77dff + Bloom .4
        Acid = Duotone .8 10240a d4ff3a
        Electric blue = Duotone .8 020b2e 4cc9ff + Bloom .3
        Hot wire = Neon edges .7 + Embers .5
        """),
        ("Duotone", """
        Ink and peach = Duotone .8 1b0b4b ff9a62
        Navy and mint = Duotone .8 0a1f44 a8ffd8
        Wine and cream = Duotone .8 3d0c1f ffe8cf
        Forest and gold = Duotone .8 0c2618 ffd36b
        Plum and pink = Duotone .8 2e0f3d ffb0d9
        Cobalt and lemon = Duotone .8 0b2a9c fff27a
        Coffee and milk = Duotone .8 2a1810 f8ecdc
        Slate and coral = Duotone .8 1f2b38 ff7f6b
        Teal and sand = Duotone .8 00363a f3d9a4
        Black and red = Duotone .9 0a0a0a ff3b3b
        """),
        ("Frames", """
        Instant photo = Polaroid .6 + Instant .7
        Cream polaroid = Polaroid .7 fbf3e4 + Linen .5
        Gallery = Border .5 + Clean .4
        Black mat = Border .7 0c0c0c
        Gold line = Double border .6 e8c26a
        Fine line = Double border .5
        Soft corners = Rounded frame .5
        Dark corners = Rounded frame .5 0c0c0c
        Recording = Viewfinder .7
        Focus = Corners .7 ffd23f
        Web page = Browser .7
        Story = Story bars .7
        Mint card = Rounded frame .6 b8f2dc
        Lilac card = Rounded frame .6 d9c8ff
        """),
        ("Cinematic", """
        Epic wide = Letterbox .8 + Blockbuster .7 + Push in .4
        Slow push = Push in .7 + Teal & ember .6
        Handheld = Drift .7 + Film grain .3
        Nightfall = Night drive .9 + Letterbox .6 + Halation .4
        Dream scene = Dreamy .8 + Drift .5 + Porcelain .5
        Flashback = Sepia .6 + Dreamy .6 + Vignette .7
        Thriller = Bleach .8 + Vignette .9 + Drift .4
        Desert epic = Desert .9 + Letterbox .7 + Sun rays .4
        Deep forest = Forest .9 + Vignette .6 + Dust .5
        Interrogation = Noir .9 + Spotlight .8
        Miniature = Tilt shift .8 + Daylight .7
        Underwater = Lagoon .9 + Wave .3 + Bubbles .5
        """),
        ("Dream", """
        Cloud nine = Dreamy .9 + Porcelain .7
        Haze = Bloom .6 + Linen .8
        Pastel wash = Wash .5 ffc8dd bde0fe
        Candy sky = Wash .6 ff99c8 a9def9 + Twinkle .5
        Lucid = Swirl .25 + Dreamy .6
        Moonlit = Night drive .6 + Twinkle .6 + Bloom .4
        Angel light = Sun rays .7 ffffff + Dreamy .6
        Soft focus = Blur .15 + Bloom .5
        Peach fuzz = Peach .9 + Film grain .3 + Bloom .3
        Aurora = Wash .6 00ffa3 7a5cff + Drift .5
        """),
        ("Print and comic", """
        Newsprint = Halftone .7 1a1a1a f4efe2
        Red press = Halftone .7 c1121f fdf0d5
        Blue press = Halftone .7 1d3557 f1faee
        Riso pink = Halftone .7 5f0f40 ffc2d1
        Banknote = Line print .8 0b3d2e e9f5db
        Engraving = Line print .8
        Comic panel = Comic .8 + Border .5
        Manga = Mono 1 + Dots .6 + Speed lines .5 0a0a0a
        Pop art = Posterize .7 + Halftone .4 + Bubblegum .6
        Pencil test = Sketch .9
        Blueprint = Sketch .8 + Duotone .9 0b3d91 ffffff
        Cutting mat = Posterize .6 + Border .5 2a9d8f
        """),
        ("Split and mirror", """
        Triple stack = Thirds .8
        Nine up = Tiles .8
        Nine up mono = Tiles .8 + Mono .9
        Four corners = Quad .8 + Zoom pulse .3
        Twin = Mirror .8
        Kaleido glow = Kaleidoscope .8 + Bloom .4
        Kaleido neon = Kaleidoscope .8 + Neon edges .6
        Triple pulse = Thirds .8 + Zoom pulse .5
        Mirror dream = Mirror .8 + Dreamy .6
        Tile party = Tiles .8 + Colour cycle .7
        """),
        ("Lens", """
        Peephole = Fisheye .8 + Vignette .9
        Skate lens = Fisheye .7 + Slide film .6 + Vignette .6
        Whirlpool = Swirl .7 + Lagoon .4
        Glass = Crystal .4 + Bloom .3
        Rack focus = Blur .7 ~.5
        Speed zoom = Zoom blur .7 + Speed lines .5
        Tunnel = Zoom blur .8 + Vignette .9
        Dizzy = Spin blur .4 + Swing .5
        Macro = Tilt shift .9 + Crisp .6
        Heat haze = Wave .25 + Desert .6
        """),
        ("Seasonal", """
        Christmas snow = Snow .8 + Bokeh .5 ff6b4a + Golden hour .3
        New year = Confetti .7 ffd76a + Twinkle .7 + Bloom .3
        Halloween = Duotone .5 14001f ff7a1a + Embers .5 + Vignette .8
        Spring = Petals .7 + Daylight .7
        High summer = Sun rays .8 ffe08a + Wash .3 ffd23f ff8a3d
        Autumn light = Petals .6 c8642a + Golden hour .8
        Winter blue = Snow .5 + Lagoon .7 + Bleach .3
        Birthday = Confetti .7 + Bubbles .5
        Festival of lights = Bokeh .9 ffb347 + Twinkle .7 ffd76a
        Moon festival = Bokeh .6 ffd76a + Night drive .6 + Twinkle .4
        """),
        ("Product", """
        Studio clean = Clean 1 + Spotlight .3 + Bloom .2
        Showroom = Spotlight .7 + Crisp .6
        Gloss = Beam .7 + Crisp .7
        Unboxing = Push in .5 + Clean .7
        Luxury gold = Beam .6 ffd98a + Double border .5 e8c26a + Vignette .5
        Flash sale = Flash .4 ~2 + Border .5 ff3b30
        New arrival = Twinkle .5 + Clean .7
        Tech reveal = Beam .8 5ab0ff + Vignette .7 + Crisp .5
        Beauty = Skin soft .9 + Bloom .35
        Fresh food = Daylight .9 + Crisp .5
        """),
        ("Sport", """
        Game day = Crisp .8 + Speed lines .5 + Vignette .5
        Slam = Shake .8 ~1 + Flash .5 ~1
        Highlight reel = Crisp .7 + Zoom pulse .4 + Viewfinder .5
        Sprint = Motion blur .5 + Speed lines .6
        Knockout = Shake 1 ~1 + Edge light .8 ff2020
        Gym grit = Bleach .8 + Film grain .5 + Vignette .7
        Stadium = Bokeh .6 ffffff + Crisp .6
        Replay = Scan lines .4 + Camcorder .6
        Victory = Confetti .9 ffd23f + Zoom pulse .3
        Thermal cam = Thermal .9 + Viewfinder .6
        """),
        ("Retro", """
        Seventies = Faded 70s .9 + Rounded frame .4 e9c46a
        Eighties = Wash .5 ff5fa2 5f6bff + Scan lines .4
        Nineties = Instant .8 + Camcorder .6
        Y2K = Bubblegum .8 + Twinkle .7 + Bloom .4
        Eight bit = Pixelate .5 + Posterize .6
        Old postcard = Sepia .7 + Border .5 f3e6cc
        Cross roll = Cross process .9 + Film grain .4
        Disco = Colour cycle .6 + Bokeh .8 + Twinkle .6
        Drive in = Slide film .8 + Film frame .6
        Teletext = Pixelate .4 + Duotone .7 000033 ffff66
        """),
        ("Spooky and sci-fi", """
        Haunted = Night vision .5 + Frame jitter .6 + Vignette .9
        Nightmare = Swirl .3 + Bleach .9 + Vignette .9
        Red alert = Duotone .8 120000 ff4030 + Strobe .3
        X-ray = Invert .9 + Mono .8 + Bloom .3
        Visor = Night vision .9 + Viewfinder .6
        Warp speed = Speed lines .9 aee3ff + Zoom blur .6
        Alien sky = Colour cycle .4 + Bloom .5 + Twinkle .4
        Time freeze = Lagoon .8 + Dust .8 dff3ff + Vignette .6
        Portal = Swirl .6 + Edge light .8 7a4dff
        Radar = Duotone .8 001505 4dff88 + Corners .6 4dff88
        """),
        ("Black and white", """
        Soft mono = Mono .9 + Bloom .4
        Street mono = Noir .8 + Film grain .5
        Silver screen = Silver .9 + Letterbox .6
        Mono rain = Mono .9 + Rain .9
        High key = Mono .8 + Daylight .6 + Bloom .7
        Low key = Noir 1 + Vignette 1
        Mono beam = Mono 1 + Beam .9
        Mono glitch = Mono 1 + Glitch .9 ~1
        """),
        ("Weather", """
        Drizzle = Rain .5 + Linen .6
        Thunder = Rain 1 + Night drive .8 + Flash .9 ~.7
        Fog = Blur .1 + Wash .5 dfe6ea f4f6f7 + Dust .4
        Sandstorm = Desert 1 + Dust 1 d9a35c + Motion blur .3
        Blowing leaves = Petals 1 8a9a3b + Drift .5
        Frost = Lagoon .6 + Crystal .15 + Snow .4
        Heatwave = Wave .3 + Golden hour .9 + Sun rays .6
        Golden rain = Rain .9 ffd27a + Golden hour .6
        """),
        ("Social", """
        Like storm = Hearts 1 ff3040 + Zoom pulse .3
        Live now = Viewfinder .5 + Edge light .6 ff2d55
        Selfie glow = Skin soft 1 + Bloom .4 + Rounded frame .3
        Screen share = Browser .6 + Clean .8
        Countdown pulse = Zoom pulse .7 + Vignette .6 + Edge light .5 ff9500
        Soft launch = Instant .8 + Dreamy .3 + Double border .4
        Reaction zoom = Zoom blur .8 ~1 + Zoom pulse .6
        Deep fried = Posterize .6 + Crisp 1 + RGB split .4
        """),
    ]
}
