import Foundation

/// `name | what it does | clip lengths | look | cuts | effect | shape | music | title design | title words`
nonisolated enum VideoTemplates {
    static let categories = ["Original"] + table.map(\.0)
    static let all: [EditStyle] = EditStyle.originals + table.flatMap { category, lines in
        lines.split(separator: "\n").map { line in
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            precondition(f.count == 10, "Bad template line: \(line)")
            return EditStyle(name: f[0], blurb: f[1], pace: f[2].split(separator: " ").compactMap { Double($0) }, look: f[3],
                             transitions: f[4].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }, effect: f[5].isEmpty ? nil : f[5],
                             motion: true, ratio: CanvasRatio(rawValue: f[6])!, music: f[7].isEmpty ? nil : f[7], title: TextStyle(),
                             category: category, design: f[8], words: f[9])
        }
    }
    private static let table: [(String, String)] = [
        ("Promo", """
        Flash deal | Quick hits for a one-day offer | .8 .8 1.2 | Crisp | Flash, Whip pan | Flash sale | 9:16 | House | Burst percent | 50%
        Weekend sale | Bold pushes and big type | 1.5 1 | Clean | Push left, Push up | | 9:16 | Upbeat promo | Weekend slab | WEEKEND SALE
        Season launch | Bright reveal for a new range | 2 1.5 | Daylight | Cover, Dissolve | High summer | 4:5 | Upbeat promo | New collection | NEW SEASON
        App spot | Clean cards for app screens | 2 | Clean | Push up, Cover | Soft corners | 9:16 | House | App download | GET THE APP
        Countdown offer | Builds urgency toward the end | 1.5 1.2 1 .8 | Crisp | Zoom in, Flash | Double time | 9:16 | Trap | Last chance | LAST CHANCE
        Opening soon | Teaser for a new place | 2.5 2 | Night drive | Split doors, Fade to black | Passing beam | 9:16 | Cinematic pulse | Opening night | OPENING SOON
        Brand film | Measured, confident pacing | 3 2.5 | Teal & ember | Dissolve, Wipe | Slow push | 16:9 | Cinematic pulse | Wide statement | MADE WITH CARE
        Bundle offer | Square layout for feeds | 1.4 | Clean | Cover, Swipe | | 1:1 | Funk | Price tag | $29
        """),
        ("Product", """
        Spin and shine | Light sweeps over each shot | 1.8 1.5 | Crisp | Cover, Iris | Gloss | 1:1 | House | Product name | THE ONE
        Luxury reveal | Gold line frame and slow holds | 3 | Night drive | Fade to black | Luxury gold | 4:5 | Ambient | Gold serif | Maison
        Unbox | Step by step unboxing | 1.5 2 | Clean | Push up, Zoom in | Unboxing | 9:16 | Funk | Three steps | UNBOXING
        Beauty close-up | Soft skin and gentle glow | 2.5 2 | Skin soft | Dissolve, Blur | Beauty | 4:5 | Lo-fi loop | Beauty line | Glow
        Tech drop | Cool light and hard cuts | 1.2 1 .8 | Crisp | Glitch cut, Zoom in | Tech reveal | 16:9 | Synthwave | Tech spec | NEXT GEN
        Sneaker drop | Street energy | .8 .6 1 | Slide film | Whip pan, Spin | Bass hit | 9:16 | Trap | Drop date | DROP 01
        Before after | Two beats per idea | 2 2 | Clean | Wipe, Split doors | | 4:5 | Upbeat promo | Before and after | BEFORE
        Handmade | Warm and tactile | 2.5 | Linen | Dissolve, Push left | Golden dust | 4:5 | Music box | Craft label | HANDMADE
        """),
        ("Travel", """
        City break | Fast streets, big place name | 1.2 1 1.5 | Teal & ember | Whip pan, Push left | | 9:16 | House | Place name | LISBON
        Postcard | Paper frame and soft pushes | 2.5 | Faded 70s | Push right, Dissolve | Old postcard | 4:3 | Music box | Postcard title | Greetings
        Island days | Blue water and slow drift | 2.5 2 | Lagoon | Ripple, Dissolve | High summer | 9:16 | Ambient | Script place | Island days
        Road trip | Film strip on the move | 1.5 1.5 2 | Desert | Push left, Wipe | Drive in | 16:9 | Funk | Route sign | ROAD TRIP
        Mountain air | Wide and calm | 3 2.5 | Forest | Dissolve, Fade to white | Epic wide | 16:9 | Cinematic pulse | Coordinates | THE NORTH
        Night market | Lights, food and colour | 1 1.2 | Night drive | Zoom in, Blur | City bokeh | 9:16 | Lo-fi loop | Neon sign | NIGHT MARKET
        Train window | Drifting views | 3 | Linen | Push left | Handheld | 16:9 | Lo-fi loop | Quiet caption | somewhere between
        Boarding pass | Trip recap with ticket title | 1.8 | Daylight | Page curl, Push up | | 9:16 | Upbeat promo | Ticket stub | TOKYO
        """),
        ("Wedding", """
        The vows | Slow dissolves in soft light | 4 3.5 | Linen | Dissolve, Fade to white | Wedding glow | 16:9 | Ambient | Wedding names | Anna & Leo
        First dance | Warm lights and long holds | 3.5 | Golden hour | Dissolve, Blur | First dance | 9:16 | Music box | Script and serif | Forever
        Save the date | Short invitation clip | 2.5 | Porcelain | Fade to white | Cream polaroid | 9:16 | Music box | Save the date | SAVE THE DATE
        Engagement | Petals and pink light | 2.5 2 | Peach | Dissolve, Iris | Rose petals | 4:5 | Ambient | She said yes | She said yes!
        Guest book | Quick portraits | 1.5 | Instant | Cover, Push up | Instant photo | 1:1 | Funk | Photo booth | THE PARTY
        Golden vows | Sunlit film | 3 | Golden hour | Dissolve | Golden dust | 16:9 | Cinematic pulse | Gold serif | Always
        Black tie | Monochrome and elegant | 3 2.5 | Silver | Fade to black | Fine line | 4:5 | Ambient | Monogram | A & L
        Anniversary | Memories in order | 2.5 | Faded 70s | Page curl, Dissolve | Blush film | 9:16 | Lo-fi loop | Years together | 10 years
        """),
        ("Vlog", """
        Day in my life | Easy chapters | 2 1.5 | Daylight | Push up, Dissolve | | 9:16 | Lo-fi loop | Day in my life | day in my life
        Morning routine | Soft light, soft cuts | 2 | Porcelain | Dissolve, Push left | Morning ray | 9:16 | Lo-fi loop | Soft vlog | morning reset
        Get ready with me | Mirror light and quick steps | 1.2 1.5 | Skin soft | Swipe, Cover | Beauty | 9:16 | Funk | GRWM | GRWM
        Study with me | Quiet and steady | 3.5 | Linen | Dissolve | | 16:9 | Lo-fi loop | Notebook | study with me
        Weekly recap | One second per moment | 1 | Instant | Push up, Flash | Home video | 9:16 | Funk | Week number | WEEK 12
        Camcorder diary | Tape look from start to end | 2 1.5 | Faded 70s | Glitch cut | Home video | 4:3 | Synthwave | Tape label | MY DIARY
        What I eat | Close and bright | 1.5 | Daylight | Cover, Push up | Fresh food | 9:16 | Funk | Marker note | what I eat
        Room tour | Smooth pushes through a space | 2.5 2 | Clean | Push left, Zoom in | Unboxing | 9:16 | House | Clean header | ROOM TOUR
        """),
        ("Fashion", """
        Lookbook | Editorial type and clean cuts | 1.5 1.5 2 | Crisp | Wipe, Cover | Gallery | 4:5 | House | Editorial cover | LOOKBOOK
        Runway | Strobes on the beat | .6 .6 1 | Silver | Flash, Whip pan | Strobe party | 9:16 | House | Tall fashion | RUNWAY
        Street style | Gritty and quick | .8 1 | Slide film | Whip pan, Glitch cut | Skate lens | 9:16 | Trap | Street tag | STREET
        Soft muse | Haze and slow turns | 3 | Porcelain | Blur, Dissolve | Haze | 4:5 | Ambient | Thin elegance | Muse
        Magazine | Cover lines on a portrait | 2.5 | Crisp | Page curl, Cover | | 3:4 | Funk | Magazine cover | ISSUE
        Outfit check | Four looks, four beats | 1 1 1 1 | Clean | Swipe, Spin | Triple pulse | 9:16 | Trap | Outfit check | OUTFIT CHECK
        Y2K | Sparkle and bubblegum | 1 .8 | Bubblegum | Iris, Spin | Y2K | 9:16 | Drum & bass | Chrome Y2K | ICONIC
        Vintage find | Thrifted colour | 2 | Faded 70s | Wipe, Dissolve | Fogged roll | 4:5 | Funk | Seventies curve | VINTAGE
        """),
        ("Food", """
        Recipe steps | One step per shot | 2.5 | Daylight | Push up, Cover | Fresh food | 9:16 | Funk | Recipe card | 15 MIN PASTA
        Chef's table | Dark plates and slow light | 3 | Night drive | Dissolve, Fade to black | Passing beam | 4:5 | Lo-fi loop | Menu serif | The Menu
        Street food | Smoke, sparks and speed | 1 .8 | Desert | Whip pan, Zoom in | Campfire | 9:16 | Trap | Hot stamp | HOT & FRESH
        Coffee break | Creamy and calm | 2.5 | Linen | Dissolve, Blur | Coffee and milk | 1:1 | Lo-fi loop | Coffee script | Coffee time
        Burger drop | Big type, big bites | .8 1 | Crisp | Zoom in, Flash | Bass hit | 9:16 | Trap | Food price | BURGER
        Bake day | Flour and sunlight | 2 | Golden hour | Push left, Dissolve | Attic dust | 4:5 | Music box | Bakery badge | FRESH BAKED
        Menu board | Items slide in | 1.8 | Clean | Push up | | 9:16 | Upbeat promo | Menu list | TODAY
        Cocktail hour | Neon bar mood | 1.5 | Cyberpunk | Blur, Iris | City bokeh | 9:16 | House | Neon sign | HAPPY HOUR
        """),
        ("Real estate", """
        Just listed | Walk through with details | 2.5 | Clean | Push left, Dissolve | | 9:16 | Upbeat promo | Just listed | 18 Garden Lane
        Open house | Invite with date and time | 2.2 | Daylight | Split doors, Push up | | 4:5 | Upbeat promo | Open house | OPEN HOUSE
        Luxury home | Slow and golden | 3.5 | Golden hour | Dissolve, Fade to black | Luxury gold | 16:9 | Cinematic pulse | Estate title | The Residence
        Just sold | Short celebration | 1.5 | Clean | Zoom in, Cover | Party confetti | 1:1 | Funk | Sold stamp | SOLD
        Room by room | Label each room | 2.5 | Daylight | Push left | Slow push | 9:16 | Ambient | Room label | LIVING ROOM
        Neighbourhood | Streets and places nearby | 1.8 | Teal & ember | Push right, Wipe | | 9:16 | Funk | Place name | OLD TOWN
        Agent intro | Name and contact up front | 2.5 | Clean | Dissolve | | 9:16 | Upbeat promo | Agent card | SARAH LEE
        Architecture | Lines and light | 3 2.5 | Bleach | Wipe, Bars | Epic wide | 16:9 | Ambient | Coordinates | FORM
        """),
        ("Business", """
        Company intro | Clear titles, steady pace | 2.5 | Clean | Wipe, Push left | | 16:9 | Upbeat promo | Corporate bar | OUR COMPANY
        We are hiring | Team clips and a call to action | 2 1.5 | Daylight | Cover, Push up | | 4:5 | Upbeat promo | We are hiring | WE'RE HIRING
        Client review | Quote over calm footage | 3.5 | Linen | Dissolve | | 1:1 | Ambient | Review stars | Loved every minute
        Event recap | Moments in quick order | 1 1.2 | Crisp | Push left, Zoom in | | 16:9 | House | Event header | HIGHLIGHTS
        Webinar | Topic, date and speaker | 2.5 | Clean | Dissolve, Bars | | 16:9 | Ambient | Webinar card | Growing on a small budget
        Case study | Big number first | 2.5 | Bleach | Wipe, Push up | | 16:9 | Cinematic pulse | Big number | +120%
        Three tips | Numbered advice | 2.5 | Clean | Push up | | 9:16 | Funk | Tip number | 3 TIPS
        Startup pitch | Sharp and modern | 1.5 1.2 | Lagoon | Cover, Zoom in | Tech reveal | 16:9 | Synthwave | Wide statement | THINK BIGGER
        """),
        ("Social", """
        Hook first | Question, then the answer | 1.5 1 1 | Crisp | Zoom in, Push up | | 9:16 | Trap | Question hook | DID YOU KNOW?
        Photo dump | Paper prints on a beat | .8 | Instant | Cover, Flash | Instant photo | 9:16 | Lo-fi loop | Photo dump | photo dump
        Beat sync | Cuts on every half beat | .5 .5 .5 1 | Slide film | Flash, Zoom in | Pulse glow | 9:16 | House | Impact line | LET'S GO
        Story time | Bubble captions | 2.5 | Daylight | Push left | | 9:16 | Lo-fi loop | Chat bubble | story time!
        New post | Point people to your feed | 1.5 | Clean | Swipe, Cover | Story | 9:16 | Funk | New post | NEW POST
        Giveaway | Rules and a big badge | 1.5 | Bubblegum | Iris, Spin | Party confetti | 4:5 | Upbeat promo | Giveaway | GIVEAWAY
        Thank you | Follower milestone | 1.8 | Peach | Dissolve, Zoom in | Gold confetti | 1:1 | Funk | Milestone | 10K
        Lyric mood | Words over slow footage | 3 | Night drive | Blur, Dissolve | Moonlit | 9:16 | Lo-fi loop | Lyric line | stay a little longer
        """),
        ("Sport", """
        Match day | Heavy type, hard cuts | .8 .8 1.2 | Crisp | Whip pan, Flash | Game day | 9:16 | Drum & bass | Match day | MATCH DAY
        Highlights | Best plays in a row | 1.5 1 | Crisp | Zoom in, Whip pan | Highlight reel | 16:9 | Trap | Score bug | HIGHLIGHTS
        Gym reel | Grit and shake | .8 .6 | Bleach | Glitch cut, Flash | Gym grit | 9:16 | Trap | Gym stencil | NO EXCUSES
        Run club | Early light and steady pace | 1.5 | Golden hour | Push left, Dissolve | Sunset ray | 9:16 | House | Distance | 10 KM
        Skate day | Wide lens and tape | 1 1.2 | Slide film | Whip pan, Spin | Skate lens | 4:3 | Drum & bass | Brush shout | SKATE
        Yoga flow | Slow breath pacing | 4 | Linen | Dissolve | Haze | 9:16 | Ambient | Thin elegance | Breathe
        Champion | Slow motion win | 2.5 2 | Teal & ember | Fade to white, Zoom in | Victory | 16:9 | Cinematic pulse | Champion | CHAMPIONS
        Training log | Sets, reps and dates | 1.5 | Bleach | Push up | Recording | 9:16 | Drum & bass | Stat stack | DAY 30
        """),
        ("Cinematic", """
        Movie trailer | Build, black, title | 2.5 1.5 1 | Blockbuster | Fade to black, Zoom in | Blockbuster trailer | 2.35:1 | Cinematic pulse | Trailer title | THE JOURNEY
        Old Hollywood | Silver light | 3 | Silver | Iris, Fade to black | Black film strip | 4:3 | Music box | Hollywood | The End
        Art house | Quiet frames | 4 3 | Mono | Dissolve | French new wave | 4:3 | Ambient | Quiet caption | chapter one
        Sci-fi | Cold light and glitches | 2 1.5 | Cyberpunk | Warp, Glitch cut | Hologram | 2.35:1 | Synthwave | Sci-fi wide | ORBIT
        Western | Dust and wide skies | 3 2.5 | Desert | Wipe, Fade to black | Western | 2.35:1 | Cinematic pulse | Western sign | HIGH NOON
        Thriller | Uneasy drift | 2.5 2 | Bleach | Fade to black, Glitch cut | Thriller | 2.35:1 | Cinematic pulse | Typed evidence | CASE 07
        Documentary | Honest and still | 4 | Linen | Dissolve | | 16:9 | Ambient | Lower name | JANE DOE
        Romance | Golden close-ups | 3.5 | Golden hour | Dissolve, Blur | Dream scene | 2.35:1 | Music box | Script and serif | Us
        """),
        ("Retro", """
        Super 8 memories | Sprockets and grain | 2 | Faded 70s | Dissolve, Flash | Super 8 | 4:3 | Music box | Typewriter note | summer, 1978
        Eighties | Grid colours and synths | 1.5 1 | Bubblegum | Bars, Spin | Eighties | 4:3 | Synthwave | Synth logo | TURBO
        Arcade | Pixels and high scores | 1 .8 | Cyberpunk | Pixels, Glitch cut | Eight bit | 1:1 | Synthwave | Pixel start | PRESS START
        Seventies | Warm stripes and curves | 2 | Faded 70s | Push left, Iris | Seventies | 4:5 | Funk | Seventies curve | GROOVY
        Newspaper | Ink dots and headlines | 2.5 | Mono | Page curl, Cover | Newsprint | 3:4 | Funk | Headline | EXTRA!
        Disco | Lights in motion | .8 | Bubblegum | Spin, Flash | Disco | 1:1 | House | Disco lights | DISCO
        Mixtape | Tape hiss and labels | 2 1.5 | Instant | Glitch cut, Push left | Rental tape | 4:3 | Lo-fi loop | Tape label | SIDE A
        Silent film | Cards and flicker | 3 | Sepia | Iris, Fade to black | Silent movie | 4:3 | Music box | Hollywood | Once upon a time
        """),
        ("Celebration", """
        Birthday | Confetti from the first cut | 1.5 1 | Bubblegum | Iris, Zoom in | Birthday | 9:16 | Upbeat promo | Birthday | HAPPY BIRTHDAY
        New year | Gold sparks and a count | 1 1 1 1.5 | Night drive | Flash, Zoom in | New year | 9:16 | House | New year | 2027
        Christmas | Snow and warm lights | 2.5 | Golden hour | Dissolve, Iris | Christmas snow | 4:5 | Music box | Christmas | Merry Christmas
        Halloween | Shadows and embers | 1.5 1 | Bleach | Glitch cut, Fade to black | Halloween | 9:16 | Cinematic pulse | Halloween | SPOOKY NIGHT
        Eid | Lanterns and gold | 2.5 | Golden hour | Dissolve, Iris | Festival of lights | 4:5 | Ambient | Eid | Eid Mubarak
        Diwali | Rows of light | 2 | Golden hour | Iris, Dissolve | Festival of lights | 9:16 | Upbeat promo | Diwali | Happy Diwali
        Graduation | Proud and bright | 2 | Daylight | Push up, Zoom in | Gold confetti | 4:5 | Upbeat promo | Graduation | CLASS OF 2027
        Baby shower | Soft and small | 2.5 | Porcelain | Dissolve, Cover | Bubble bath | 1:1 | Music box | Baby | Hello, little one
        Valentine | Hearts and pink light | 2.5 | Peach | Dissolve, Iris | Soft crush | 9:16 | Music box | Valentine | Be mine
        """),
        ("Intros and outros", """
        Channel intro | A few seconds of name and energy | .6 .6 .8 1.5 | Crisp | Zoom in, Whip pan | Bass hit | 16:9 | House | Channel name | YOUR CHANNEL
        Stomp opener | One word, cuts on every hit | .5 .5 .5 .5 1 | Slide film | Flash, Zoom in | Impact lines | 16:9 | Trap | Stomp words | READY?
        Soft opener | Slow light and a thin title | 3.5 | Porcelain | Dissolve, Fade to white | Haze | 16:9 | Ambient | Thin elegance | Welcome
        Name on black | Clips fade down to your name | 1.5 1.5 2.5 | Noir | Fade to black | Slow push | 16:9 | Cinematic pulse | Framed title | STUDIO NAME
        Episode title | Number, name and a quick tease | 2 1.5 | Teal & ember | Wipe, Cover | | 16:9 | Synthwave | Episode card | The First Day
        News open | Strip, headline and quick cuts | 1 1 1.5 | Crisp | Bars, Push left | | 16:9 | Cinematic pulse | News strip | Top stories tonight
        End screen | A calm close with room for your next video | 4 | Night drive | Dissolve | Dark corners | 16:9 | Lo-fi loop | End screen | THANKS FOR WATCHING
        Subscribe outro | Ends on a button | 2 | Clean | Push up, Cover | | 9:16 | Upbeat promo | Subscribe | SUBSCRIBE
        """),
        ("Slideshow", """
        Photo album | Cream frames and page turns | 3 | Linen | Page curl, Dissolve | Cream polaroid | 4:3 | Music box | Polaroid note | the year we met
        Gallery walk | White mats and slow pushes | 3.5 | Clean | Push left, Dissolve | Gallery | 16:9 | Ambient | Presented by | The Collection
        Memory film | Grain and warm fades | 3 2.5 | Faded 70s | Dissolve, Flash | Fogged roll | 4:3 | Lo-fi loop | Paper quote | remember this?
        Quick stack | One second per photo | 1 | Crisp | Cover, Push up | | 9:16 | House | Photo dump | quick stack
        Split screens | Three views of each shot | 2 | Slide film | Split doors, Bars | Triple stack | 9:16 | Funk | Wide statement | THREE OF US
        Family year | Soft colour, soft corners | 3 | Peach | Dissolve, Push left | Soft corners | 16:9 | Music box | Family name | The Parkers
        Mono portraits | Faces in black and white | 3 | Silver | Dissolve, Fade to black | Soft mono | 4:5 | Ambient | Thin elegance | Faces
        Best nine | A grid to finish the year | 2 | Clean | Zoom out, Dissolve | Nine up | 1:1 | Funk | Best nine | NINE
        """),
        ("Education", """
        Quick lesson | One idea at a time | 2.5 | Clean | Push left, Cover | | 9:16 | Lo-fi loop | Lesson card | How tides work
        Word of the day | A word and what it means | 4 | Linen | Dissolve | | 4:5 | Ambient | Word of the day | serendipity
        Quiz time | Question, pause, answer | 3 2 | Bubblegum | Zoom in, Spin | | 9:16 | Funk | Quiz | What's the capital of Peru?
        Science facts | Cool light and big numbers | 2.5 | Lagoon | Iris, Ripple | Teal and sand | 16:9 | Synthwave | Fact number | 71%
        History moment | Old paper and dates | 3.5 | Sepia | Page curl, Dissolve | Old postcard | 4:3 | Music box | Date stamp | 1969
        Language tip | Two lines, two languages | 2.5 | Daylight | Swipe, Push left | | 9:16 | Funk | Two languages | Buenos días
        How it's made | Step labels over process shots | 2 2 1.5 | Crisp | Push up, Wipe | | 16:9 | House | Three steps | HOW IT'S MADE
        Class promo | Dates and a sign-up line | 2 | Daylight | Cover, Push up | | 4:5 | Upbeat promo | Course promo | LEARN TO DRAW
        """),
        ("Podcast and music", """
        Podcast clip | Guest name over a quiet shot | 4 | Night drive | Dissolve | | 1:1 | Lo-fi loop | Podcast guest | Sam Rivera
        New episode | Title card with a soft pulse | 2.5 | Crisp | Cover, Dissolve | Pulse glow | 4:5 | Lo-fi loop | Episode card | Letting go
        Single out now | Cover art energy | 1 1 1.5 | Cyberpunk | Flash, Zoom in | Club | 1:1 | House | Out now | MIDNIGHT
        Tour dates | Cities in a list | 1.5 | Slide film | Whip pan, Glitch cut | Stadium | 9:16 | Drum & bass | Tour list | ON TOUR
        Lo-fi session | Warm, slow and rainy | 4 | Linen | Dissolve | Drizzle | 16:9 | Lo-fi loop | Now playing | Rainy Sunday
        Festival | Lights and a line-up | .8 .8 1 | Bubblegum | Flash, Spin | Disco | 9:16 | House | Line-up | SUMMER FEST
        Unplugged | Candlelight and one name | 3.5 | Golden hour | Dissolve, Fade to black | Candlelight | 4:5 | Music box | Script and serif | Unplugged
        DJ night | Strobe and neon | .5 .5 1 | Cyberpunk | Glitch cut, Flash | Strobe party | 9:16 | House | Neon ring | DJ
        """),
        ("Pets and family", """
        Good boy | Bouncy cuts for a dog | 1.2 1 | Daylight | Iris, Cover | | 9:16 | Funk | Paw badge | GOOD BOY
        Cat diary | Dry captions, soft light | 2.5 | Linen | Dissolve, Push left | | 9:16 | Lo-fi loop | Mood | unbothered
        First steps | A small big moment | 3 | Peach | Dissolve, Fade to white | Soft focus | 4:5 | Music box | Baby | First steps
        Family trip | Everyone in one minute | 1.8 | Golden hour | Push left, Iris | | 16:9 | Upbeat promo | Postcard title | Off we go
        Adopt me | A name, an age, a heart | 2.5 | Daylight | Cover, Dissolve | Floating hearts | 1:1 | Music box | Adopt me | MILO
        Grandma's recipes | Warm kitchen notes | 2.5 | Golden hour | Page curl, Dissolve | Attic dust | 4:3 | Music box | Recipe card | APPLE PIE
        School play | Curtains and captions | 2 | Slide film | Split doors, Dissolve | | 16:9 | Upbeat promo | Hollywood | Act One
        Height chart | Same spot, every year | 1.5 | Instant | Dissolve, Push up | Instant photo | 4:5 | Music box | Growing up | AGE 7
        """),
    ]
}
