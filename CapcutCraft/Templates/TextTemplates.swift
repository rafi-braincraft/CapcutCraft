import CoreGraphics
import Foundation

/// A text design made of several lines. Each stays editable after it's added.
nonisolated struct TextTemplate: Identifiable, Sendable {
    struct Line: Sendable { var text: String; var style: TextStyle; var rotation = 0.0; var offset: CGPoint?; var nudge = 0.0; var enter: String?; var loop: String? }
    var name: String, category: String
    /// Where the block sits: t, c, b, or l for bottom left.
    var anchor: Character
    var lines: [Line]
    var id: String { name }

    /// The biggest line carries the message.
    var main: Int { lines.indices.max { lines[$0].style.size < lines[$1].style.size } ?? 0 }

    func items(in p: Project, at start: Double, length: Double, main words: String? = nil) -> [TextItem] {
        let canvas = p.size(short: 720), group = UUID(), still = p.isPhoto
        var out: [TextItem] = [], sizes: [CGSize] = []
        for (n, l) in lines.enumerated() {
            let wait = still ? 0 : min(Double(n) * 0.12, length * 0.2)
            var t = TextItem(text: n == main ? words.flatMap { $0.isEmpty ? nil : $0 } ?? l.text : l.text, start: start + wait, duration: max(length - wait, 0.3), lane: n, style: l.style)
            t.group = lines.count > 1 ? group : nil
            t.transform.rotation = l.rotation
            if !still {
                if let e = l.enter { t.animIn = AnimationRef(name: e, duration: min(0.5, length / 3)) }
                if let e = l.loop { t.animLoop = AnimationRef(name: e, duration: 1.2) }
                t.animOut = AnimationRef(name: "Fade", duration: min(0.3, length / 4))
            }
            out.append(t); sizes.append(TextRenderer.size(t, canvas: canvas))
        }
        // Stacked by measured height, so changed words or fonts can't overlap.
        let short = min(canvas.width, canvas.height)
        func height(_ n: Int) -> Double {
            let s = lines[n].style, u = s.size * short, words = sizes[n].height - TextRenderer.padding(s, u) * 2
            guard s.background.a > 0 else { return words + u * 0.06 }
            return switch s.backdrop {
            case .circle, .ring, .burst: sizes[n].height * 0.97
            case .outline, .corners: words + u * 0.14
            default: words + u * 0.38
            }
        }
        /// Empty space between the image edge and what the eye sees as the left edge.
        func inset(_ n: Int) -> Double {
            let s = lines[n].style, u = s.size * short, pad = TextRenderer.padding(s, u)
            guard s.background.a > 0 else { return pad }
            return switch s.backdrop { case .box: pad - u * 0.42; case .pill: pad - u * 0.13; case .slant: pad - u * 0.3; case .bar: pad - u * 0.07; default: pad }
        }
        let stacked = lines.indices.filter { lines[$0].offset == nil }
        let gap = short * 0.014
        let total = stacked.reduce(0.0) { $0 + height($1) + gap + lines[$1].nudge * short } - gap
        let widest = stacked.map { sizes[$0].width }.max() ?? 0
        let zoom = min(1, canvas.height * 0.84 / max(total, 1), canvas.width * 0.96 / max(widest, 1))
        let margin = canvas.height * 0.08
        let top: Double = switch anchor {
        case "t": margin
        case "b", "l": canvas.height - margin - total * zoom
        default: (canvas.height - total * zoom) / 2
        }
        let middle = top + total * zoom / 2
        var y = top
        for n in lines.indices {
            var x = canvas.width / 2, at = middle
            if let o = lines[n].offset {
                x += o.x * short * zoom; at += o.y * short * zoom
                // Badges stay on screen whatever the shape.
                let w = min(sizes[n].width * zoom / 2, canvas.width / 2), h = min(sizes[n].height * zoom / 2, canvas.height / 2)
                x = min(max(x, w), canvas.width - w); at = min(max(at, h), canvas.height - h)
            } else {
                y += lines[n].nudge * short * zoom
                at = y + height(n) * zoom / 2
                y += (height(n) + gap) * zoom
                if anchor == "l" { x = canvas.width * 0.05 + (sizes[n].width / 2 - inset(n)) * zoom }
            }
            out[n].transform.x = x / canvas.width - 0.5
            out[n].transform.y = at / canvas.height - 0.5
            out[n].transform.scale = zoom
        }
        return out
    }
}

/// One line per design: `name | anchor | words ; font size colour options // next line…`
/// Options: bg:colour sh:shape st:outline gl:glow gr:gradient sp:letter-spacing sd:shadow rot: cv:curve in: loop: at:x,y dy:
nonisolated enum TextTemplates {
    static let categories = table.map(\.0)
    static let all: [TextTemplate] = table.flatMap { category, rows in
        rows.split(separator: "\n").map { row in
            let f = row.split(separator: "|", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespaces) }
            var lines = f[2].components(separatedBy: " // ").map(line)
            if f[1] == "l" { for n in lines.indices { lines[n].style.align = .left } }
            return TextTemplate(name: f[0], category: category, anchor: Character(f[1]), lines: lines)
        }
    }
    static func named(_ n: String) -> TextTemplate? { index[n] }
    private static let index = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })

    static let fonts: [String: String] = [
        "anton": "Anton-Regular", "bebas": "BebasNeue-Regular", "pacifico": "Pacifico-Regular", "lobster": "Lobster-Regular", "marker": "PermanentMarker-Regular",
        "righteous": "Righteous-Regular", "abril": "AbrilFatface-Regular", "bangers": "Bangers-Regular", "monoton": "Monoton-Regular", "pixel": "PressStart2P-Regular",
        "archivo": "ArchivoBlack-Regular", "alfa": "AlfaSlabOne-Regular", "dm": "DMSerifDisplay-Regular", "dmi": "DMSerifDisplay-Italic", "black": "Poppins-Black",
        "semi": "Poppins-SemiBold", "light": "Poppins-Light", "vibes": "GreatVibes-Regular", "shrik": "Shrikhand-Regular", "bungee": "Bungee-Regular", "shade": "BungeeShade-Regular",
        "rubik": "RubikMonoOne-Regular", "lilita": "LilitaOne", "audio": "Audiowide-Regular", "ops": "BlackOpsOne-Regular", "sacra": "Sacramento-Regular", "lime": "Limelight-Regular",
        "vt": "VT323-Regular", "elite": "SpecialElite-Regular", "knewave": "Knewave-Regular", "ital": "Italiana-Regular", "yeseva": "YesevaOne-Regular",
    ]

    private static func line(_ s: String) -> TextTemplate.Line {
        let half = s.components(separatedBy: " ; "), o = half[1].split(separator: " ").map(String.init)
        var style = TextStyle(font: fonts[o[0]] ?? o[0], size: Double(o[1])!, color: RGBA(hex: o[2]), bold: false)
        var shaded = false
        var out = TextTemplate.Line(text: half[0].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\n", with: "\n"), style: style, enter: "Fade")
        for w in o.dropFirst(3) {
            let k = w.split(separator: ":", maxSplits: 1).map(String.init), v = k[1], pair = v.split(separator: ",").map(String.init)
            switch k[0] {
            case "bg": style.background = RGBA(hex: v)
            case "sh": style.backdrop = Backdrop(rawValue: v)!
            case "st": style.strokeColor = RGBA(hex: pair[0]); style.strokeWidth = pair.count > 1 ? Double(pair[1])! : 0.4
            case "gl": style.glowColor = RGBA(hex: v); style.glow = 0.9
            case "gr": style.gradient = RGBA(hex: v)
            case "sp": style.letterSpacing = Double(v)!
            case "sd": style.shadow = Double(v)!; shaded = true
            case "cv": style.curve = Double(v)!
            case "rot": out.rotation = Double(v)!
            case "in": out.enter = v.replacingOccurrences(of: "_", with: " ")
            case "loop": out.loop = v
            case "at": out.offset = CGPoint(x: Double(pair[0])!, y: Double(pair[1])!)
            case "dy": out.nudge = Double(v)!
            default: preconditionFailure("Unknown text option \(w)")
            }
        }
        // Plain words get a soft shadow so they read over bright footage.
        let solid: Set<Backdrop> = [.box, .pill, .circle, .burst, .ribbon, .bubble, .ticket, .slant, .brush]
        if !shaded, style.glow == 0, style.strokeWidth == 0, style.background.a == 0 || !(style.backdrop.map(solid.contains) ?? true) { style.shadow = 0.7 }
        out.style = style
        return out
    }

    private static let table: [(String, String)] = [
        ("Sale", """
        Burst percent | c | 50% ; anton .2 ffffff bg:e5162f sh:burst in:Pop loop:Pulse // OFF TODAY ; black .07 111111 bg:ffd60a sh:slant rot:-4 in:Slide_up
        Weekend slab | c | THIS ; bebas .08 ffffff sp:.3 // WEEKEND SALE ; alfa .1 ffd60a st:111111,.4 in:Zoom_in // Up to 40% off ; semi .05 111111 bg:ffffff sh:pill in:Slide_up
        Last chance | c | LAST CHANCE ; anton .15 ffffff bg:d00000 sh:slant in:Slide_left // Ends at midnight ; semi .055 ffffff sd:.6
        Price tag | c | NOW ONLY ; bebas .07 ffffff sp:.25 // $29 ; black .2 111111 bg:ffd60a sh:ticket in:Pop // was $59 ; light .05 ffffff sd:.5
        Flash bolt | c | FLASH ; bangers .2 fff200 st:111111,.5 rot:-5 in:Zoom_out // SALE ; bangers .2 ff3b30 st:ffffff,.5 rot:-5 in:Pop
        Mega sale | c | MEGA ; rubik .14 ffffff gr:ffb703 st:3a0ca3,.5 in:Drop // SALE ; rubik .17 ffffff gr:ff006e st:3a0ca3,.5 in:Drop
        Two for one | c | 2 FOR 1 ; bungee .13 ffffff bg:ff5400 sh:ribbon in:Zoom_in // All week long ; semi .05 ffffff sd:.6
        Clearance | c | CLEARANCE ; archivo .11 111111 bg:fff200 sh:box in:Slide_right // FINAL REDUCTIONS ; bebas .07 fff200 bg:111111 sh:box in:Slide_left
        Friday deal | c | BLACK ; anton .17 ffffff in:Slide_left // FRIDAY ; anton .17 111111 bg:ffffff sh:box in:Slide_right // Deals start now ; semi .05 ffd60a
        Soft sale | c | the ; dmi .08 ffffff // Summer Edit ; yeseva .11 ffffff in:Blur // 30% off selected pieces ; light .045 ffffff bg:ffffff sh:underline
        Code box | c | USE CODE ; bebas .06 ffffff sp:.3 // SAVE20 ; Mono .11 ffffff bg:ffffff sh:outline in:Typewriter // at checkout ; light .045 ffffff
        Free shipping | b | FREE SHIPPING ; black .08 ffffff bg:2a9d8f sh:pill in:Slide_up // on orders over $50 ; semi .045 ffffff sd:.7
        """),
        ("Product", """
        New collection | c | THE NEW ; dm .055 ffffff sp:.25 // COLLECTION ; abril .12 ffffff in:Blur // Shop now ; semi .045 111111 bg:ffffff sh:pill dy:.02 in:Slide_up
        Product name | b | INTRODUCING ; semi .04 ffffff sp:.3 // THE ONE ; black .13 ffffff in:Slide_up // Designed to last ; light .05 ffffff
        Tech spec | l | NEXT GEN ; audio .09 ffffff gr:5ad1ff in:Slide_right // 12 h battery ; semi .045 ffffff bg:5ad1ff sh:bar // 40% lighter ; semi .045 ffffff bg:5ad1ff sh:bar
        Drop date | c | LIMITED ; bebas .07 ffffff sp:.4 // DROP 01 ; anton .2 c6ff00 in:Pop rot:-3 // FRIDAY 10 AM ; Mono .05 111111 bg:c6ff00 sh:box
        Beauty line | c | Glow ; sacra .2 ffffff sd:.3 in:Blur // SKINCARE, SIMPLIFIED ; light .04 ffffff sp:.25
        Gold serif | c | Maison ; dm .15 f6e0a4 gr:b8862b in:Blur // PARIS · MILAN · TOKYO ; dm .04 f6e0a4 sp:.3
        Craft label | c | HANDMADE ; elite .11 3b2a1a bg:f3e3c7 sh:ticket // in small batches ; sacra .1 ffffff sd:.4
        Before and after | t | BEFORE ; archivo .08 111111 bg:ffffff sh:pill in:Slide_right // tap to see the change ; light .04 ffffff sd:.6
        Best seller | t | BEST\\nSELLER ; lilita .08 ffffff bg:ff006e sh:burst rot:-10 in:Pop loop:Swing
        New badge | c | NEW ; black .12 ffffff bg:3a86ff sh:burst in:Spin loop:Pulse
        Eco badge | c | 100% ; black .1 ffffff bg:386641 sh:circle in:Pop // natural ingredients ; semi .05 ffffff sd:.6
        Three features | l | Why you'll love it ; dm .09 ffffff // ✓ Lightweight ; semi .055 ffffff // ✓ Waterproof ; semi .055 ffffff // ✓ Two-year warranty ; semi .055 ffffff
        """),
        ("Call to action", """
        Shop now | b | SHOP NOW ; black .07 111111 bg:ffffff sh:pill in:Pop loop:Pulse // Link in bio ; semi .045 ffffff sd:.7
        App download | b | GET THE APP ; black .09 ffffff in:Slide_up // Free on iPhone ; semi .05 ffffff bg:3a86ff sh:pill in:Pop
        Swipe up | b | ︿ ; semi .08 ffffff loop:Float // Swipe up ; semi .055 ffffff bg:ffffff sh:underline
        Book today | c | Ready when you are ; dmi .08 ffffff // BOOK TODAY ; archivo .07 ffffff bg:e76f51 sh:pill dy:.02 in:Pop // 555 0100 ; light .05 ffffff
        Learn more | b | Learn more → ; semi .06 ffffff bg:111111 sh:pill in:Slide_right
        Order here | b | HUNGRY? ; bangers .15 ffd60a st:111111,.4 in:Pop // ORDER HERE ; black .06 ffffff bg:d62828 sh:pill
        Sign up | c | Join the list ; dm .11 ffffff // SIGN UP FREE ; semi .05 111111 bg:c6ff00 sh:pill dy:.02 in:Pop
        Visit us | b | VISIT US ; bebas .12 ffffff in:Slide_up // 24 Market Street ; semi .045 ffffff bg:ffffff sh:underline
        Comment below | b | COMMENT BELOW ; black .065 ffffff bg:7209b7 sh:bubble in:Pop loop:Float
        Save this post | b | SAVE THIS ; anton .11 111111 bg:ffd60a sh:brush in:Slide_left // for later ; sacra .1 ffffff sd:.5
        """),
        ("Social", """
        Question hook | t | DID YOU KNOW? ; black .085 111111 bg:ffffff sh:box in:Pop // most people get this wrong ; semi .045 ffffff bg:e5162f sh:box
        Chat bubble | t | story time! ; semi .075 111111 bg:ffffff sh:bubble in:Pop
        New post | c | NEW POST ; black .11 ffffff gr:ff8fab in:Zoom_in // tap to see ; semi .05 ffffff bg:ffffff sh:outline loop:Pulse
        Giveaway | c | GIVEAWAY ; lilita .15 ffffff st:ff006e,.6 in:Pop // Like, follow and tag a friend ; semi .045 111111 bg:ffd60a sh:slant
        Milestone | c | 10K ; bungee .22 ffffff gr:ffd60a in:Zoom_in // THANK YOU! ; black .07 ffffff in:Slide_up
        Lyric line | c | stay a little longer ; dmi .09 ffffff sd:.4 in:Blur
        Photo dump | c | photo dump ; marker .12 ffffff sd:.5 rot:-4 in:Typewriter // swipe through ; semi .045 ffffff
        Impact line | c | LET'S GO ; anton .2 ffffff st:111111,.3 in:Zoom_out loop:Shake
        Handle tag | b | @yourname ; semi .055 ffffff bg:111111aa sh:pill in:Slide_up
        Part one | t | PART 1 ; black .06 ffffff bg:e5162f sh:pill in:Pop
        Wait for it | b | wait for it… ; semi .06 ffffff st:111111,.4 in:Typewriter
        POV | t | POV: ; black .07 ffffff st:111111,.5 // you finally took the trip ; semi .055 ffffff st:111111,.4
        Link sticker | c | yourwebsite.com ; semi .05 3a86ff bg:ffffff sh:pill in:Pop
        Poll | c | Which one? ; semi .07 ffffff sd:.5 // A ; black .09 ffffff bg:ff006e sh:circle at:-.2,.18 in:Pop // B ; black .09 ffffff bg:3a86ff sh:circle at:.2,.18 in:Pop
        """),
        ("Lower thirds", """
        Lower name | l | JANE DOE ; black .06 ffffff in:Slide_right // Marine biologist ; light .042 ffffff
        Corporate bar | l | OUR COMPANY ; black .065 ffffff bg:0a2540 sh:box in:Slide_right // Building better tools ; semi .04 0a2540 bg:ffffff sh:box in:Slide_right
        Agent card | l | SARAH LEE ; dm .08 ffffff in:Slide_right // Property consultant ; semi .04 ffffff bg:c9a227 sh:box // 555 0100 ; light .042 ffffff
        Accent bar | l | Alex Morgan ; semi .065 ffffff bg:ff7a45 sh:bar in:Slide_right // Founder ; light .042 ffffff
        News strip | l | LIVE ; black .04 ffffff bg:d00000 sh:box loop:Blink // Breaking story headline ; semi .055 111111 bg:ffffff sh:box in:Slide_right
        Slant name | l | MAYA CHEN ; archivo .06 111111 bg:c6ff00 sh:slant in:Slide_right // Producer ; semi .042 ffffff bg:111111 sh:slant in:Slide_right
        Podcast guest | l | with ; dmi .06 ffffff // Sam Rivera ; dm .09 ffffff in:Blur // Episode 42 ; Mono .038 ffffff bg:ffffff sh:underline
        Minimal line | l | Elena Rossi ; light .065 ffffff in:Fade // ARCHITECT ; semi .034 ffffff sp:.35 bg:ffffff sh:underline
        Gamer tag | l | PLAYER ONE ; audio .06 00f5d4 gl:00f5d4 in:Slide_right // Level 99 ; vt .07 ffffff
        Song credit | l | Song title ; semi .055 ffffff in:Slide_right // Artist name ; light .042 ffffff
        Room label | l | LIVING ROOM ; bebas .09 ffffff bg:ffffff sh:bar in:Slide_right // 32 m² ; light .045 ffffff
        Location pin | l | 📍 Old harbour ; semi .055 ffffff bg:111111aa sh:pill in:Slide_right
        """),
        ("Titles", """
        Wide statement | c | THINK BIGGER ; black .1 ffffff in:Zoom_out // One idea at a time ; light .045 ffffff
        Trailer title | c | THIS SUMMER ; dm .045 ffffff sp:.5 // THE JOURNEY ; dm .12 ffffff sp:.12 in:Zoom_in
        Sci-fi wide | c | ORBIT ; audio .13 ffffff sp:.4 gr:6aa8ff in:Blur // CHAPTER ONE ; light .035 ffffff sp:.6
        Clean header | t | ROOM TOUR ; black .1 ffffff sd:.4 in:Slide_down
        Coordinates | c | THE NORTH ; bebas .16 ffffff sp:.1 in:Fade // 64.1° N  21.9° W ; Mono .04 ffffff
        Quiet caption | b | somewhere between ; dmi .065 ffffff in:Fade
        Tall fashion | c | RUNWAY ; anton .24 ffffff in:Slide_up
        Outline stack | c | MOTION ; archivo .13 ffffff in:Slide_left // MOTION ; archivo .13 00000000 st:ffffff,.25 in:Slide_right // MOTION ; archivo .13 00000000 st:ffffff,.25 in:Slide_left
        Chapter | c | CHAPTER ; dm .06 ffffff sp:.4 // One ; vibes .2 ffffff in:Blur
        Split colour | c | MAKE ; anton .18 ffffff in:Slide_left // SOMETHING ; anton .18 ff7a45 in:Slide_right
        Curved title | c | THE GREAT OUTDOORS ; righteous .09 ffffff cv:110 in:Zoom_in // since 1994 ; sacra .1 ffd60a
        Framed title | c | FRAMED ; bebas .15 ffffff bg:ffffff sh:corners sp:.1 in:Zoom_out
        Circle title | c | ONE\\nDAY ; dm .1 ffffff bg:ffffff sh:ring in:Zoom_in
        Sunset fill | c | SUNSET ; black .15 ffd166 gr:ef476f in:Slide_up
        """),
        ("Marketing", """
        We are hiring | c | WE'RE HIRING ; archivo .1 ffffff bg:4361ee sh:slant in:Slide_left // Designers · Engineers · Writers ; semi .042 ffffff sd:.6 // Apply today ; semi .045 4361ee bg:ffffff sh:pill dy:.01 in:Pop
        Big number | c | +120% ; black .2 c6ff00 in:Zoom_in // growth in one year ; semi .055 ffffff
        Review stars | c | ★★★★★ ; semi .08 ffd60a in:Typewriter // Loved every minute ; dmi .085 ffffff // A happy customer ; light .042 ffffff
        Webinar card | l | LIVE WEBINAR ; black .045 ffffff bg:d00000 sh:pill // Growing on a small budget ; dm .09 ffffff in:Slide_right // Thu 14 May, 6 PM ; Mono .045 ffffff
        Tip number | c | 3 TIPS ; anton .2 ffffff in:Pop // to save an hour a day ; semi .055 111111 bg:ffd60a sh:box
        Event header | c | 2027 ; bebas .08 ffffff sp:.4 // HIGHLIGHTS ; anton .16 ffffff in:Zoom_out
        Problem solution | c | TIRED OF WAITING? ; black .075 ffffff in:Blur // There's a faster way. ; dmi .08 ffd60a
        Opening night | c | GRAND ; lime .08 ffe9a8 // OPENING SOON ; lime .1 ffe9a8 gl:ffb52e in:Fade // Saturday at 7 ; light .045 ffffff
        Trust line | b | Trusted by 2,000 teams ; semi .055 ffffff bg:111111aa sh:box in:Slide_up
        Three words | c | Plan. ; black .12 ffffff in:Slide_up // Make. ; black .12 ffffff in:Slide_up // Share. ; black .12 ff7a45 in:Slide_up
        Launch day | c | LAUNCH ; rubik .12 ffffff in:Drop // DAY ; rubik .12 111111 bg:ffffff sh:box in:Drop
        Compare | c | THEM ; black .07 ffffff bg:6c757d sh:pill at:-.24,0 // US ; black .07 ffffff bg:2a9d8f sh:pill at:.24,0 in:Pop
        """),
        ("Food", """
        Recipe card | t | 15 MIN PASTA ; lilita .11 ffffff st:d62828,.5 in:Pop // Serves 2 ; semi .045 111111 bg:ffffff sh:pill
        Menu serif | c | The Menu ; dm .14 ffffff in:Blur // SPRING 2027 ; dm .045 ffffff sp:.4
        Hot stamp | c | HOT & FRESH ; alfa .1 ffffff bg:d62828 sh:brush rot:-5 in:Zoom_out
        Coffee script | c | Coffee time ; pacifico .13 fff1dc sd:.5 in:Fade // OPEN FROM 7 ; semi .04 fff1dc sp:.3
        Food price | c | BURGER ; bungee .14 ffd60a st:7f1d1d,.5 in:Drop // $9 ; black .1 ffffff bg:d62828 sh:burst at:.28,.22 rot:12 in:Pop
        Bakery badge | c | FRESH\\nBAKED ; lobster .1 5c3a1e bg:ffe8c7 sh:circle in:Pop // every morning ; sacra .1 ffffff sd:.5
        Menu list | c | TODAY ; marker .13 ffffff rot:-3 // Tomato soup   $6 ; elite .055 ffffff // Grilled cheese   $8 ; elite .055 ffffff // Lemon tart   $5 ; elite .055 ffffff
        Spicy | c | SPICY ; bangers .22 ffbe0b gr:d00000 st:ffffff,.4 in:Zoom_out loop:Shake
        Yum | c | Yum! ; shrik .2 ff477e st:ffffff,.6 rot:-8 in:Pop
        Vegan | c | 100% PLANTS ; lilita .09 ffffff bg:40916c sh:ribbon in:Zoom_in
        """),
        ("Real estate", """
        Just listed | l | JUST LISTED ; black .05 ffffff bg:1d3557 sh:box in:Slide_right // 18 Garden Lane ; dm .1 ffffff in:Slide_right // 3 bed · 2 bath · 140 m² ; light .045 ffffff
        Open house | c | OPEN HOUSE ; abril .12 ffffff in:Zoom_in // Sunday 2 to 4 PM ; semi .055 1d3557 bg:ffffff sh:box // 18 Garden Lane ; light .048 ffffff
        Estate title | c | The Residence ; ital .12 f6e0a4 in:Blur // AN EXCEPTIONAL HOME ; light .035 ffffff sp:.35
        Sold stamp | c | SOLD ; ops .2 ffffff bg:d00000 sh:outline rot:-12 in:Zoom_out
        Price drop | c | PRICE DROP ; black .09 ffffff bg:e76f51 sh:slant in:Drop // $420,000 ; dm .11 ffffff
        For rent | l | FOR RENT ; anton .14 ffd60a in:Slide_right // Available 1 June ; semi .05 ffffff
        Key facts | l | At a glance ; dm .09 ffffff // 3 bedrooms ; semi .05 ffffff bg:c9a227 sh:bar // South garden ; semi .05 ffffff bg:c9a227 sh:bar // 5 min to station ; semi .05 ffffff bg:c9a227 sh:bar
        Viewing | b | BOOK A VIEWING ; semi .055 111111 bg:f6e0a4 sh:pill in:Pop
        """),
        ("Quotes", """
        Big quote | c | “ ; abril .24 ffd60a // Start before you're ready. ; dm .1 ffffff dy:-.08 in:Blur // UNKNOWN ; semi .035 ffffff sp:.3
        Typed quote | c | One page a day\\nis a book a year. ; elite .075 ffffff in:Typewriter
        Paper quote | c | Small steps\\nstill count. ; dmi .1 3b2a1a bg:f7efdf sh:box in:Fade
        Bold quote | c | DONE BEATS\\nPERFECT ; black .1 ffffff in:Slide_up // KEEP GOING ; semi .042 111111 bg:c6ff00 sh:box
        Polaroid note | b | the year we met ; marker .06 2b2b2b bg:fbf7ee sh:box in:Fade
        Script quote | c | breathe in,\\nbreathe out ; sacra .14 ffffff sd:.4 in:Blur
        Marker quote | c | say yes\\nto new things ; marker .11 ffffff rot:-4 sd:.4 in:Typewriter
        Book quote | c | And so the story began ; yeseva .085 ffffff in:Fade // PAGE ONE ; dm .045 ffffff sp:.4
        Boxed quote | c | Less noise.\\nMore signal. ; semi .08 ffffff bg:ffffff sh:outline in:Zoom_out
        """),
        ("Travel", """
        Place name | c | LISBON ; anton .22 ffffff sd:.3 in:Slide_up // Portugal ; pacifico .08 ffd60a rot:-5 dy:-.03
        Postcard title | c | Greetings ; lobster .14 ffffff st:d62828,.5 cv:60 in:Zoom_in // FROM THE COAST ; righteous .06 ffd60a st:111111,.3
        Script place | c | Island days ; vibes .16 ffffff sd:.4 in:Blur
        Route sign | c | ROAD TRIP ; ops .11 ffffff bg:2d6a4f sh:box in:Drop // 1,200 KM ; bebas .08 ffffff
        Ticket stub | c | TOKYO ; rubik .11 111111 bg:ffffff sh:ticket in:Slide_left // SEAT 14A   GATE 7 ; Mono .042 111111 bg:ffd60a sh:box
        Passport stamp | c | ARRIVED\\n12 MAY ; elite .08 e63946 bg:e63946 sh:ring rot:-14 in:Zoom_out
        Day counter | t | DAY 1 ; bebas .14 ffffff bg:ffffff sh:underline in:Slide_down
        Compass | c | GO ; monoton .16 ffffff in:Zoom_in // FURTHER ; monoton .1 ffffff in:Zoom_in
        """),
        ("Wedding", """
        Wedding names | c | THE WEDDING OF ; dm .04 ffffff sp:.35 // Anna & Leo ; vibes .19 ffffff in:Blur // 14 June 2027 ; dm .05 ffffff
        Script and serif | c | Forever ; vibes .2 ffffff in:Blur // STARTS TODAY ; dm .05 ffffff sp:.35
        Save the date | c | SAVE THE DATE ; yeseva .09 ffffff in:Fade // 14.06.27 ; dm .075 ffffff sp:.1 // formal invitation to follow ; dmi .042 ffffff
        She said yes | c | She said yes! ; pacifico .13 ffffff st:ff8fa3,.4 in:Pop
        Photo booth | c | THE PARTY ; lilita .13 ffffff gr:ffafcc in:Pop // smile! ; marker .08 ffffff rot:-6
        Monogram | c | A & L ; dm .14 ffffff bg:ffffff sh:ring in:Zoom_in
        Years together | c | 10 years ; vibes .19 f6e0a4 in:Blur // AND COUNTING ; dm .045 ffffff sp:.4
        Thank you card | c | thank you ; sacra .2 ffffff sd:.3 in:Blur // for being here ; dmi .055 ffffff
        """),
        ("Celebration", """
        Birthday | c | HAPPY BIRTHDAY ; lilita .1 ffffff st:ff006e,.6 in:Pop loop:Swing // make a wish ; pacifico .08 ffd60a sd:.5
        New year | c | HAPPY NEW YEAR ; dm .055 f6e0a4 sp:.3 // 2027 ; monoton .2 fff0c9 gl:ff9e00 st:3a2500,.2 in:Zoom_in
        Christmas | c | Merry Christmas ; vibes .16 ffffff gl:ffcf70 in:Blur // WITH LOVE FROM US ; dm .04 ffffff sp:.3
        Halloween | c | SPOOKY NIGHT ; knewave .13 ff7a1a st:14001f,.6 rot:-4 in:Zoom_out // enter if you dare ; elite .05 ffffff
        Eid | c | Eid Mubarak ; vibes .17 fff0c9 gr:e0b04a sd:.9 in:Blur // Peace and blessings to you ; dm .05 ffffff
        Diwali | c | Happy Diwali ; lobster .14 ffe08a gr:ff8c42 st:5a1a00,.45 in:Fade // May your days be bright ; dmi .05 ffffff
        Graduation | c | CLASS OF 2027 ; alfa .105 ffffff bg:14213d sh:ribbon in:Zoom_in // We did it! ; pacifico .1 fca311
        Baby | c | Hello, little one ; sacra .15 ffffff sd:.3 in:Blur // 3.2 KG OF JOY ; semi .04 ffffff sp:.2
        Valentine | c | Be mine ; pacifico .16 ffffff st:e0123c,.5 in:Pop loop:Heartbeat
        Party time | c | PARTY ; shade .15 ffd60a in:Drop // TIME ; shade .15 ff5d8f in:Drop
        """),
        ("Sport", """
        Match day | c | MATCH DAY ; anton .19 ffffff in:Slide_left // SATURDAY 3 PM ; bebas .08 111111 bg:ffffff sh:slant in:Slide_right
        Score bug | t | HOME  2 - 1  AWAY ; archivo .055 ffffff bg:14213d sh:slant in:Slide_down // HIGHLIGHTS ; bebas .09 fca311
        Gym stencil | c | NO EXCUSES ; ops .12 ffffff in:Zoom_out loop:Shake // JUST WORK ; bebas .08 ff5a5a sp:.3
        Distance | c | 10 KM ; black .19 ffffff in:Slide_right // 52:14 ; Mono .07 c6ff00
        Brush shout | c | SKATE ; knewave .2 ffffff bg:e5162f sh:brush rot:-6 in:Slide_left
        Champion | c | CHAMPIONS ; alfa .11 f6e0a4 gr:c9952f st:111111,.3 in:Zoom_in // ONE TEAM ; bebas .07 ffffff sp:.4
        Stat stack | l | DAY 30 ; anton .18 ffffff in:Slide_right // SQUAT 100 KG ; Mono .05 ffffff bg:c6ff00 sh:bar // RUN 5 KM ; Mono .05 ffffff bg:c6ff00 sh:bar
        Versus | c | RED ; anton .15 ff4d4d in:Slide_left // VS ; knewave .09 111111 bg:ffffff sh:circle in:Pop // BLUE ; anton .15 4d9dff in:Slide_right
        """),
        ("Retro", """
        Synth logo | c | TURBO ; audio .15 ffffff gr:ff2fa0 gl:7a2fff in:Zoom_in // 1986 ; sacra .14 00e5ff rot:-6
        Pixel start | c | PRESS START ; pixel .065 ffffff loop:Blink // 1UP   009900 ; pixel .035 ffd60a
        Seventies curve | c | GROOVY ; shrik .16 ffb703 st:9d0208,.6 cv:70 in:Zoom_in
        Headline | t | THE DAILY NEWS ; abril .07 111111 bg:f4efe2 sh:box // EXTRA! ; alfa .15 111111 bg:f4efe2 sh:box in:Drop
        Disco lights | c | DISCO ; monoton .17 ffffff gl:ff2fa0 in:Fade loop:Pulse
        Tape label | b | SIDE A ; vt .13 111111 bg:f4efe2 sh:box // recorded at home ; marker .055 ffffff
        Hollywood | c | The End ; lime .13 ffffff in:Fade
        Typewriter note | b | summer, 1978 ; elite .07 ffffff in:Typewriter
        Typed evidence | c | CASE 07 ; elite .13 ffffff bg:d00000 sh:underline in:Typewriter // CONFIDENTIAL ; ops .07 ff4d4d bg:ff4d4d sh:outline rot:-6
        Western sign | c | HIGH NOON ; alfa .11 3b2a1a bg:e0b070 sh:ribbon in:Drop
        Chrome Y2K | c | ICONIC ; righteous .16 ffffff gr:8fa3ff st:ff5fd2,.4 in:Zoom_in // so 2003 ; vt .08 ffffff
        """),
        ("Neon", """
        Neon sign | c | NIGHT MARKET ; righteous .1 ffffff gl:ff2fa0 in:Fade loop:Blink
        Neon open | c | OPEN ; monoton .18 ffffff gl:00e5ff // 24 HOURS ; righteous .07 ffffff gl:ff2fa0
        Neon script | c | feel good ; sacra .2 ffffff gl:ff7a18 in:Fade
        Neon ring | c | BAR ; righteous .13 ffffff gl:7dff5a bg:7dff5a sh:ring in:Fade
        Neon stack | c | EAT ; audio .13 ffffff gl:ffd60a // SLEEP ; audio .13 ffffff gl:ff2fa0 // REPEAT ; audio .13 ffffff gl:00e5ff
        Neon box | c | VIBES ; righteous .13 ffffff gl:b04bff bg:b04bff sh:outline in:Zoom_out
        Neon arrow | c | THIS WAY → ; righteous .09 ffffff gl:00ffa3 loop:Pulse
        Neon love | c | love you ; pacifico .16 ffffff gl:ff1f4b in:Fade loop:Heartbeat
        """),
        ("Vlog", """
        Day in my life | t | day in my life ; marker .1 ffffff sd:.5 in:Typewriter // Tuesday ; semi .045 111111 bg:ffffff sh:pill
        Soft vlog | c | morning reset ; dmi .1 ffffff sd:.4 in:Blur // 7:30 AM ; light .045 ffffff
        GRWM | t | GRWM ; shrik .17 ffffff st:ff8fab,.6 in:Pop // get ready with me ; semi .045 ffffff sd:.6
        Notebook | t | study with me ; elite .075 111111 bg:fff8dc sh:box // 2 h focus ; marker .055 ffffff
        Week number | c | WEEK 12 ; bebas .2 ffffff in:Zoom_out // in one minute ; sacra .1 ffffff
        Marker note | t | what I eat ; marker .11 ffffff in:Typewriter // in a day ; marker .07 ffd60a rot:-4
        Three steps | t | UNBOXING ; lilita .13 ffffff st:3a86ff,.5 in:Pop // step 1 ; semi .05 111111 bg:ffffff sh:pill
        Clock time | t | 09:41 ; light .16 ffffff in:Fade // Monday, 4 May ; semi .042 ffffff
        Mood | b | mood: ; Mono .05 ffffff // unbothered ; dmi .1 ffffff in:Blur
        Little things | c | the little things ; vibes .14 ffffff sd:.4 in:Blur
        """),
        ("Fashion", """
        Editorial cover | t | LOOKBOOK ; abril .15 ffffff in:Fade // SPRING / SUMMER ; dm .045 ffffff sp:.35
        Street tag | c | STREET ; knewave .19 c6ff00 rot:-7 in:Slide_left // vol. 3 ; Mono .05 ffffff
        Thin elegance | c | Muse ; ital .2 ffffff in:Blur
        Magazine cover | t | ISSUE ; dm .24 ffffff in:Fade // The style special ; dmi .06 ffffff // 48 pages of new shapes ; light .04 ffffff
        Outfit check | t | OUTFIT CHECK ; bangers .13 ffffff st:111111,.5 in:Pop
        Price list | l | Coat   $120 ; semi .05 ffffff bg:ffffff sh:bar in:Slide_right // Boots   $90 ; semi .05 ffffff bg:ffffff sh:bar in:Slide_right // Bag   $60 ; semi .05 ffffff bg:ffffff sh:bar in:Slide_right
        Season mark | c | SS ; abril .2 ffffff // TWENTY SEVEN ; dm .055 ffffff sp:.4
        """),
        ("Openers and end screens", """
        Channel name | c | YOUR CHANNEL ; black .11 ffffff in:Zoom_out // new video every week ; semi .045 111111 bg:ffd60a sh:slant in:Slide_up
        End screen | t | THANKS FOR WATCHING ; black .075 ffffff in:Slide_down // Watch next ; semi .045 111111 bg:ffffff sh:pill
        Subscribe | b | SUBSCRIBE ; black .075 ffffff bg:e5162f sh:pill in:Pop loop:Pulse // 🔔 turn on alerts ; semi .045 ffffff
        Stomp words | c | READY? ; anton .26 ffffff in:Zoom_out
        Episode card | l | EPISODE 1 ; semi .04 111111 bg:ffffff sh:box // The First Day ; dm .11 ffffff in:Slide_right
        Presented by | c | A FILM BY ; dm .045 ffffff sp:.3 // Jordan Blake ; dmi .11 ffffff in:Blur
        Credits | c | Directed by ; dmi .05 ffffff // JORDAN BLAKE ; semi .06 ffffff // Music by ; dmi .05 ffffff dy:.03 // ALEX MORGAN ; semi .055 ffffff
        To be continued | b | to be continued… ; elite .065 ffffff in:Typewriter
        Next week | b | NEXT WEEK ; bebas .1 ffd60a in:Slide_left // The big reveal ; semi .05 ffffff
        """),
        ("Countdowns and dates", """
        Three two one | c | 3 ; anton .4 ffffff in:Zoom_out
        Circle count | c | 5 ; black .2 ffffff bg:ffffff sh:ring in:Zoom_in
        Days to go | c | 12 ; anton .28 ffffff in:Drop // DAYS TO GO ; semi .055 111111 bg:ffd60a sh:slant
        Date block | c | MAY ; bebas .09 ffffff bg:d62828 sh:box // 14 ; black .2 111111 bg:ffffff sh:box in:Slide_up
        Date stamp | b | 1969 ; elite .13 ffffff in:Typewriter // THE YEAR IT HAPPENED ; semi .036 ffffff sp:.25
        Time left | c | ENDS IN ; bebas .07 ffffff sp:.3 // 02:45:10 ; vt .19 ff3b30 gl:ff3b30 loop:Blink
        Save the day | c | 14.06 ; archivo .16 ffffff // mark your calendar ; semi .045 ffffff bg:ffffff sh:underline
        Starting soon | c | STARTING SOON ; audio .085 ffffff gl:7a2fff loop:Pulse // grab a drink ; light .045 ffffff
        """),
        ("Education", """
        Lesson card | t | LESSON 3 ; semi .042 ffffff bg:2a9d8f sh:pill // How tides work ; dm .1 ffffff in:Slide_down
        Word of the day | c | serendipity ; dm .13 ffffff in:Blur // /ˌsɛrənˈdɪpɪti/ ; light .045 ffffff // finding something good by chance ; dmi .05 ffd60a
        Quiz | t | QUIZ ; lilita .07 111111 bg:ffd60a sh:pill rot:-4 in:Pop // What's the capital of Peru? ; black .075 ffffff
        Fact number | c | 71% ; black .22 4cc9f0 in:Zoom_in // of the planet is water ; semi .05 ffffff
        Two languages | c | Buenos días ; yeseva .12 ffffff in:Slide_up // good morning ; dmi .07 ffd60a
        Course promo | c | LEARN TO DRAW ; archivo .1 ffffff in:Slide_left // 6 weeks · small groups ; semi .045 ffffff // Enrol now ; semi .045 111111 bg:c6ff00 sh:pill dy:.01 in:Pop
        Definition | l | noun ; dmi .05 ffd60a // wanderlust ; dm .12 ffffff // a strong wish to travel ; light .045 ffffff
        Myth or fact | c | MYTH ; black .12 ffffff bg:d00000 sh:slant rot:-4 in:Slide_left // or fact? ; dmi .08 ffffff
        Formula | c | E = mc² ; dmi .16 ffffff in:Fade
        """),
        ("Podcast and music", """
        Out now | c | MIDNIGHT ; audio .11 ffffff gr:ff2fa0 in:Zoom_in // OUT NOW ; semi .045 ffffff bg:ffffff sh:outline in:Pop
        Tour list | c | ON TOUR ; anton .17 ffffff in:Drop // Berlin 12.05 ; Mono .045 ffffff // Paris  14.05 ; Mono .045 ffffff // Madrid 17.05 ; Mono .045 ffffff
        Line-up | c | SUMMER FEST ; bungee .1 ffd60a st:d62828,.4 in:Zoom_in // NOVA · THE ECHOES · LUNA ; bebas .07 ffffff // 3 days by the lake ; semi .042 ffffff
        Now playing | b | NOW PLAYING ; semi .036 ffffff sp:.25 // Slow Morning ; dm .08 ffffff in:Slide_up // 1:24 ━━━●────── 3:50 ; Mono .036 ffffff
        Podcast title | c | THE ; bebas .08 ffffff // LATE SHOW ; shrik .13 ffb703 in:Pop // with Alex ; semi .045 ffffff
        Audio quote | c | “Nobody tells you\\nit's supposed to be fun.” ; dmi .08 ffffff in:Blur // Episode 42 ; Mono .04 ffffff
        New single | t | NEW SINGLE ; black .045 111111 bg:c6ff00 sh:pill in:Pop // Paper Moons ; lime .11 ffffff
        Vinyl | c | SIDE B ; lime .13 ffffff bg:ffffff sh:ring in:Spin
        """),
        ("Pets and family", """
        Paw badge | c | GOOD BOY ; lilita .13 ffffff bg:8d5524 sh:pill in:Pop // all day, every day ; sacra .09 ffffff
        Adopt me | b | HELLO, I'M ; semi .042 ffffff sp:.2 // MILO ; lilita .17 ffffff st:3a86ff,.5 in:Pop // 2 years old, loves naps ; semi .045 ffffff
        Family name | c | The Parkers ; vibes .16 ffffff in:Blur // EST. 2015 ; dm .045 ffffff sp:.3
        Little star | c | little star ; sacra .17 ffffff gl:ffe9a8 in:Fade // ★ ★ ★ ; semi .05 ffe9a8
        Best nine | c | BEST ; bungee .12 ffffff bg:3a0ca3 sh:box in:Slide_left // NINE ; bungee .13 3a0ca3 bg:ffffff sh:box in:Slide_right
        Growing up | t | AGE 7 ; marker .13 ffffff in:Typewriter // 122 cm ; marker .07 ffd60a
        Welcome home | c | welcome home ; pacifico .12 ffffff in:Blur
        Superhero | c | POW! ; bangers .26 fff200 st:d00000,.5 rot:-8 in:Zoom_out
        """),
    ]
}
