# Lessons

Things that cost time once. Each was seen in this app or its sister apps, not read somewhere.

## Swift and SwiftUI

- **Swift 6.4 / Xcode 27 bug:** one `let` or `var` that declares two or more *properties or globals* whose values contain closures (also hidden ones: `??`, `&&`, `||`, `.map {}`) silently gives the second one the first one's closure. Declare them one by one. Inside functions it is fine.
- With `NonisolatedNonsendingByDefault` a `nonisolated async` function runs on its caller's actor. Heavy engine functions need `@concurrent`.
- `State(initialValue: Model())` runs every time the parent looks at the view, so a model's `init` must not start anything.
- View-builder closures that are stored and run later read old `@State`. Evaluate builders in `init` and keep the views.
- A `ZStack` grows to its largest child. Use `alignment: .topLeading` when children hang over the edge.
- A file-level helper named like a `View` member (`tag`, for example) calls itself without end on the phone.
- The type check doesn't catch everything. Build, and look at the screen on a phone.

## Pictures and effects

- For adding light use `CILinearDodgeBlendMode`. `CIAdditionCompositing` also adds opacity, and every later step gets too bright. That made all sparkle and snow effects drift. The `fx` test measures opacity now.
- The first use of every new chain of Core Image filters makes iOS compile it (0.1 to 0.3 s). The first run of a test over hundreds of effects takes minutes, later ones don't.
- `MTKTextureLoader` mixes up the colour channels of some library photos (black turns blue). Upload pixels from an own RGBA8 context.
- Vision finds subjects on a grid of 512 × 512, which leaves steps of several pixels along edges. `EdgeFinish` follows the photo's own edges with a guided filter, estimates the pure colour of the subject, and only works on tiles that contain an edge.
- Moving previews are strips of small pictures played by Core Animation, not live renders. Dozens fit on one screen that way.

## Export

- **Never call `AVAssetReader.cancelReading()` while another thread is in `copyNextSampleBuffer()`:** it waits for ever, and cancelling an export froze. Tell the reading thread to stop, and let that thread cancel.
- Drawing and encoding run side by side (`FramePress`). That is where the speed came from.
- HEVC with 10 bits a colour is as fast as with 8 and removes nearly all banding.
- A constant quality (`kVTCompressionPropertyKey_Quality`) keeps the worst pictures far better than an average bit rate at the same file size. `Gauge` measures which level a video needs. A step of 0.1 is about 2.3 times the data. Together with `DataRateLimits` it falls back to rate control.
- `PrioritizeEncodingSpeedOverQuality` costs quality. It is only used for ordinary footage, at a slightly higher level to make up for it. H.264 gains nothing from it.

## Refocus

- Bright spots weigh more in the blur (colours are multiplied by 1/(1 − 0.8 × luminance) before it and divided after).
- Without depth in the photo a stand-in is made from the subject's mask, with a softer edge than other tools use.

## Testing

- `drawHierarchy` pictures don't show what AVPlayer plays: a black preview in album pictures is normal.
- A phone that locks its screen suspends the app in the middle of a test.
- Installing the app again during a run cuts the test off. Look for `DONE` at the end of selftest.txt before anything else.
- Don't edit sources while `xcodebuild` compiles them.
- `devicectl` can copy files to and from the app's folder but can't delete there. That is what `-tidy` is for.
- A Mac with 8 GB can do one `xcodebuild` at a time. A freshly started simulator slows everything else down.
