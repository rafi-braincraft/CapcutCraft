/// The transition library, one line each, written like effects (see `EffectTemplate`).
/// The first layer is the move from one clip to the next. The others are laid over it, strongest at the cut and gone at both ends.
/// `@` is the side the next clip comes from: 0 the right, 90 the top, 180 the left, 270 the bottom.
nonisolated enum TransitionRecipes {
    static let table: [(String, String)] = [
        ("Basic", """
        Dissolve = Dissolve
        Fade to black = Fade to black
        Fade to white = Fade to white
        Soft dissolve = Dissolve + blurLens 0.5
        Dreamy dissolve = Dissolve + blurDream 0.9
        Grainy dissolve = Dissolve + Film grain 0.9
        Bright parts first = luma:0
        Dark parts first = luma:1
        Colours one by one = colours
        """),
        ("Slide", """
        Push left = Push left
        Push right = Push right
        Push up = Push up
        Push down = Push down
        Cover = Cover
        Cover from above = slide:0 @90
        Cover from below = slide:0 @270
        Cover from the corner = slide:0 @45
        Slide off left = uncover @0
        Slide off up = uncover @270
        Slide off to the corner = uncover @225
        Soft push = slide:1 @0 + blurDirection 0.7 @0
        Soft push up = slide:1 @270 + blurDirection 0.7 @90
        Split doors = Split doors
        Bars = Bars
        Bars from the middle = bars:7
        Rows from the middle = bars:7 @90
        Stretch across = stretch @0
        Stretch down = stretch @90
        """),
        ("Camera", """
        Zoom in = Zoom in
        Zoom out = Zoom out
        Whip pan = Whip pan
        Spin = Spin
        Fly in = camera:0
        Fly out = camera:1
        Fast pan left = camera:2 @0
        Fast pan right = camera:2 @180
        Fast pan up = camera:2 @270
        Fast pan down = camera:2 @90
        Barrel roll = camera:3
        Spin zoom = camera:4
        Bulge through = camera:5
        Shake cut = camera:6
        Drop and bounce = camera:7
        Swing across = camera:8
        Snap zoom = camera:9
        Turn round = camera:10
        Tilt over = camera:11
        Crane dive = camera:12
        Hand held cut = camera:13
        Twirl = camera:14
        Diagonal dive = camera:15 @45
        """),
        ("Blur", """
        Blur = Blur
        Streaks across = Dissolve + blurDirection 1 @0
        Streaks upward = Dissolve + blurDirection 1 @90
        Slanted streaks = Dissolve + blurDirection 1 @45
        Zoom blur = Dissolve + blurZoom 1
        Spin blur = Dissolve + blurSpin 1
        Lens blur = Dissolve + blurLens:0 1
        Heart bokeh = Dissolve + blurLens:1 1
        Star bokeh = Dissolve + blurLens:2 1
        Colour streaks = Dissolve + blurColours 1
        Cross streaks = Dissolve + blurCross 1
        Dream blur = Dissolve + blurDream 1
        Blurry wipe = wipe 0.9 000000 00000000 + blurDirection 0.9 @0
        Pixels = Pixels
        Frosted glass = Dissolve + frosted 1
        Ribbed glass = glass
        Ribbed glass down = glass @90
        """),
        ("Exposure", """
        Flash = Flash
        Burn through = burn
        Warm burn = burn 0.7 ffb066
        Pink burn = burn 0.7 ff8fc0
        Bright streaks = Dissolve + exposureBlur 1 @0
        Bright streaks up = Dissolve + exposureBlur 1 @90
        Bright zoom = camera:0 + exposureZoom 0.9
        Bright spin = camera:4 + exposureSpin 0.9
        Bright push = slide:1 @0 + exposureBlur 0.9 @0
        Blinding pan = camera:2 @0 + exposureBlur 0.8 @0
        Burn out = Dissolve + burnOut 1
        Double exposure = luma:0 + doubleExposure 0.8
        Strobe cut = strobe
        Pink strobe cut = strobe 0.7 ff5fae
        """),
        ("Light", """
        Light sweep = lightSweep
        Cool light sweep = lightSweep 0.7 50c8ff 8a6bff
        Sunset sweep = lightSweep 0.8 ff6a2a ffd27a @180
        Bokeh burst = bokehBurst
        Blue bokeh burst = bokehBurst 0.7 5fa8ff 9affea
        Passing shadow = shadow
        Shadow from above = shadow @90
        Light leak = Dissolve + Light leak 1
        Film burn = Dissolve + filmBurn 1
        Blue film burn = Dissolve + filmBurn 1 6fb4ff
        Lens flare = Dissolve + lensFlare 1
        God rays = Dissolve + godRays 1
        Blue lens streaks = Dissolve + anamorphic 1
        Rainbow light = Dissolve + rainbowLight 1
        Star glints = Dissolve + starGlint 1
        Lightning strike = Flash + lightning 1
        Glowing dissolve = Dissolve + Bloom 1 + Halation 0.9
        """),
        ("Parallax", """
        Parallax left = slide:0.35 @0
        Parallax right = slide:0.35 @180
        Parallax up = slide:0.35 @270
        Parallax down = slide:0.35 @90
        Parallax strips = parallaxStrips:5
        Parallax rows = parallaxStrips:5 @90
        Slanted strips = parallaxStrips:7 @30
        Through the window = throughFrame
        Fly through layers = depthZoom
        Deep dive = depthZoom + blurZoom 0.6
        Parallax pan = slide:0.35 @0 + blurDirection 0.6 @0
        Parallax glow = slide:0.35 @270 + Bloom 1
        """),
        ("3D", """
        Cube left = cube:0 @0
        Cube up = cube:0 @270
        Inside a cube = cube:1 @0
        Flip over = flip @0
        Flip down = flip @90
        Double doors = doors
        Trapdoors = doors @90
        Fold away = foldAway
        Fold down = foldAway @90
        Flip tiles = flipTiles:5
        Small flip tiles = flipTiles:9 @45
        Blinds = blinds:7
        Upright blinds = blinds:9 @90
        Card swap = swap
        Card swap up = swap @90
        Page curl = Page curl
        """),
        ("Shape", """
        Iris = Iris
        Circle = shape:0
        Heart = shape:1 0.7 ffffff ff5d8f
        Star = shape:2 0.7 ffffff ffe066
        Diamond = shape:3
        Square = shape:4
        Circle closes = shapeClose:0
        Heart closes = shapeClose:1 0.7 ff5d8f
        Star closes = shapeClose:2 0.7 ffd84d
        Clock = Clock
        Two hands = fan:2
        Fan = fan:6
        Spiral = spiral
        """),
        ("Wipe", """
        Wipe = Wipe
        Swipe = Swipe
        Soft wipe = wipe 0.9 000000 00000000
        Diagonal wipe = wipe 0.6 000000 00000000 @45
        Neon wipe = wipe 0.15 000000 ff6ad5
        Neon wipe up = wipe 0.15 000000 5fe0ff @270
        Wavy wipe = wave
        Wavy wipe up = wave @270
        Split open = split
        Split upright = split @90
        Slash = split 0.9 000000 ffffff @35
        Red slash = split 0.9 000000 ff3040 @325
        Ink = ink:0
        White ink = ink:0 0.7 f4f1ea
        Burning paper = ink:1 0.7 ff8a30
        Blue fire = ink:1 0.7 4fb8ff
        Smoke = ink:2 0.7 d8dae0
        Dark smoke = ink:2 0.7 2a2a33
        Brush strokes = ink:3
        Brush strokes down = ink:3 @90
        """),
        ("Blocks", """
        Squares = cells:0
        Squares from the corner = cells:0 @45
        Scattered squares = cells:1
        Growing dots = cells:2
        Hexagons = cells:3
        Broken glass = cells:4
        Triangles = cells:5
        Moving blocks = mosh
        """),
        ("Bend", """
        Warp = Warp
        Melt = melt @0
        Melt down = melt @90
        Liquid = liquid
        Ripple = Ripple
        Water ripple = ripple
        Bulge = bulge
        Kaleidoscope = kaleido
        Heat haze = Dissolve + heatShimmer 1
        Under water = Dissolve + underwater 1
        """),
        ("Glitch", """
        Glitch cut = Glitch cut
        Digital glitch = glitch
        Colour split = Dissolve + RGB split 1
        Block glitch = glitch + blockGlitch 0.9
        Bad cable = glitch + badCable 0.9
        Static = static
        Tape roll = tapeRoll
        Tape rewind = tapeRoll + VHS 0.9
        Scanner = scan
        Hologram = scan 0.7 50d8ff + hologram 0.9
        Copy machine = Copy machine
        Pixel split = Pixels + RGB split 0.9
        """),
        ("Overlays", """
        Confetti = Dissolve + Confetti 1
        Hearts = Dissolve + Hearts 1
        Petals = Dissolve + Petals 1
        Bubbles = Dissolve + Bubbles 1
        Snow flurry = Dissolve + Snow 1
        Glitter = Dissolve + glitter 1
        Fireworks = Dissolve + fireworks 1
        Magic swirl = Dissolve + magicSwirl 1
        Smoke burst = ink:2 0.7 8a8894 + smoke 1
        Fog rolls in = Dissolve + fog 1
        Fire = ink:1 0.7 ff8a30 + fire 1
        Embers = ink:1 0.7 ff8a30 + Embers 1
        Speed lines = camera:0 + Speed lines 1
        Star travel = camera:0 + starTravel 1
        """),
        ("Combined", """
        Blazing zoom = camera:0 + exposureZoom 0.8 + Light leak 0.8
        Neon whip = camera:2 @0 + RGB split 0.8 + Cyberpunk 0.8
        Dream spin = camera:4 + blurDream 0.8 + glitter 0.9
        Golden parallax = slide:0.35 @0 + godRays 0.9 + Golden hour 0.8
        Film whip = camera:2 @0 + filmBurn 0.9 + Film grain 0.8
        Glitch zoom = camera:9 + blockGlitch 0.8 + RGB split 0.7
        Flash roll = camera:3 + exposureSpin 0.7 + anamorphic 0.9
        Bokeh pan = camera:2 @180 + blurLens 0.7 + Bokeh 1
        Storm dive = camera:12 + lightning 1 + blurZoom 0.5
        Party cut = camera:7 + Confetti 1 + rainbowLight 0.8
        Retro cut = tapeRoll + Faded 70s 0.9 + Film grain 0.8
        Sunset turn = camera:10 + lensFlare 0.9 + Golden hour 0.8
        Ice crash = camera:5 + frost 0.9 + RGB split 0.6
        Velvet dissolve = Dissolve + blurLens 0.8 + Halation 0.9 + glitter 0.7
        Parallax sunrise = slide:0.35 @270 + lensFlare 0.8 + Bloom 0.8
        Space jump = camera:0 + starTravel 1 + blurColours 0.7
        Hologram turn = camera:10 + hologram 0.9 + RGB split 0.6
        Smoky cube = cube:0 @0 + smoke 0.9 + godRays 0.6
        Heart flash = shape:1 0.7 ffffff ff5d8f + Hearts 1 + Bloom 0.8
        Fire whip = camera:2 @0 + fire 0.8 + exposureBlur 0.6 @0
        Shock wave = ripple + RGB split 0.8 + blurZoom 0.5
        Rush = camera:0 + Speed lines 0.8 + blurZoom 0.7
        Parallax storm = slide:0.35 @270 + storm 0.9 + Night drive 0.8
        Strobe spin = camera:14 + exposureBlur 0.7 + colourStrobe 0.7
        Candy push = slide:1 @0 + Bubblegum 0.9 + Hearts 0.9 + blurDirection 0.5 @0
        """),
    ]
}

nonisolated enum TransitionTemplates {
    static let all = EffectTemplate.read(TransitionRecipes.table)
    static let categories = TransitionRecipes.table.map(\.0)
    static let index = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

    /// The move, then what is laid over the cut.
    static func steps(_ r: TransitionRef) -> [EffectTemplate.Step] {
        guard let mix = r.layers, let first = mix.first else { return index[r.name]?.steps ?? [.init(name: r.name)] }
        var move = index[first.name]?.steps.first ?? .init(name: first.name)
        move.amount = min(move.amount * first.amount / 0.7, 1)
        return [move] + EffectTemplates.steps("", mix: Array(mix.dropFirst()))
    }

    /// What someone can change; see `Kernels.Info`. Every layer over the cut has a strength.
    static func uses(_ r: TransitionRef) -> Set<Character> {
        let s = steps(r)
        guard let move = s.first else { return [] }
        let own = move.isDrawn ? Kernels.info[Kernels.key(move.name)]?.uses ?? [] : []
        return s.dropFirst().reduce(into: own) { $0.formUnion(EffectTemplates.uses($1.name).intersection(["k", "d", "a", "b"])) }
    }
}
