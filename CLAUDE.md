# CapcutCraft: working notes

Read this before changing the app. Claude Code loads this file by itself in a fresh clone. What was learned the hard way is in `Notes/Lessons.md`.

- The Xcode project is `CapcutCraft.xcodeproj`. The app is in `CapcutCraft/`, the two shared engines are in `AdjustKit/` and `CraftKit/`. Paths in the tables below are relative to `CapcutCraft/`.
- Keep these notes current: when a decision, a rule or the state of the app changes, change it here in the same commit.

## What it is

An original iOS video and photo editor (SwiftUI, iPhone and iPad, iOS 17 or later) with the feature set of CapCut.

- No CapCut code, artwork, branding or text. The feature map and the research behind it stay outside this repository.
- The same goes for Prequel, Adobe, Envato and Shadertoy: ideas yes, copied material no.
- Nothing is faked. What needs a server (see "Left out") is missing, not pretended.
- PixelCraft is a separate app. The two don't depend on each other.

## Decisions the user made

- **Quality over speed**, but take every speed-up that costs no quality. Measure the picture before accepting a faster path.
- **Lots of effects, transitions and templates**, with moving previews. Effects lie over the video's length like in CapCut, and most come round every 3 seconds. The person can change that.
- **Effects can be combined:** movement, blur, exposure, light, overlays, bends and colour in one mixer.
- **The photo editor has its own screens:** the photo from edge to edge, a see-through panel over it, and every tool one tap away.
- **LumiCraft's features go into the existing tools**, not into a second set of screens.
- **Fast export** that costs no picture quality.
- **These notes live in the repository**, so that work can continue from any clone.

## Project facts

- File-system-synchronized groups: a file put under `CapcutCraft/`, `AdjustKit/` or `CraftKit/` joins its target without editing the pbxproj, fonts included.
- Swift 5 mode, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` in the app. Engine types are `nonisolated`, heavy async engine functions are `@concurrent`.
- The app's Metal functions are Core Image kernels, compiled ahead with `-fcikernel` and `-cikernel` (compiling at run time doesn't work on every supported phone). The kits use `[[stitchable]]` kernels.
- `SceneRenderer.context` works in sRGB values. The kits expect linear light, so `Craft.linear` converts before and after them.
- Projects are folders in Documents/Projects: `project.json`, the media and a cover.

## Where things are

| Folder | What it does |
|---|---|
| Model/ | `Project` (clips, layers, keyframes, all settings), `ProjectStore`, `PhotoStyle` |
| Engine/ | `TimelineBuilder` turns a project into an AVFoundation composition, `SceneRenderer` draws every picture (preview, export, covers), `Exporter`, `FramePress` and `Gauge` write videos |
| Engine/, picture | `ColorEngine`, `Effects`, `Overlays`, `Drawings`, `Kernels` with `EffectKernels.metal`, `TextRenderer`, `EdgeFinish` (cutout edges), `Inpaint` (eraser), `Tilt` (straighten) |
| Engine/, sound | `AudioLab` (beats, silences, voices, speech), `Captioner` |
| Engine/Craft.swift | The only file that knows `AdjustKit` and `CraftKit` |
| Templates/ | Tables: one line per effect, transition, text design or video template. The top of each file explains how to read them. |
| Editor/ | `EditorModel` (state, undo, playing), the canvas, the timeline, panels, export sheet, and the self-tests (`*Test.swift`, debug builds only) |
| Editor/Photo/ | The photo editor |
| Screens/, `ContentView`, `TemplatesView` | Home, camera, templates |
| Fonts/ | 32 bundled fonts with open licences, listed in `FONT-LICENSES.txt` |

The library holds 1,062 effects, 229 transitions, 161 video templates and 225 text templates.

- **Add an effect or transition:** one line in `EffectRecipes.swift` or `TransitionRecipes.swift`. A new drawing function goes into `EffectKernels.metal` plus one line in the table of `Kernels.swift`.
- After that run the `fx` and `speed` tests: they draw every effect, compare it with the untouched picture, check that it comes round, and time it.

## AdjustKit and CraftKit

They come from LumiCraft, whose AdjustKit in turn comes from the user's project PrequelAdjust. PrequelAdjust is the source and is never changed from here.

- Taken over up to PrequelAdjust `c0a1f97` (Refocus). For a newer version compare its history from there, bring it into LumiCraft first, then here.
- The kits here leave out LumiCraft's own preview and export files. The app's renderer does that work.
- The kits were changed here in a few places. Keep these changes when a newer version comes in:
  - `DepthEffects` and `AdjustKernels`: the subject lies in one plane (`refocusSubjectRise` 0 instead of 0.18, last number of `syntheticDepthParameters` 0 instead of 0.25), so that a tap to focus keeps all of it sharp.
  - `lensShape` in `AdjustSettings`, `AdjustPipeline`, `DepthEffects` and the kernels: lens blur with five shapes of opening.
  - `AdjustAnalysis`: `focusPoint(for:)`, and `estimated(subject:size:)`, a depth from a mask that is cheap enough for every picture of a video.
  - CraftKit's exposure has the range of a photo editor (× 2 instead of × 0.5) and bends towards white, so skies keep their colour.
- Exposure, highlights and shadows run through the kits, so projects from before that look slightly different.

## Testing

| Script | What it does |
|---|---|
| `Scripts/typecheck.sh debug` and `release` | Checks all sources in under a minute. Run both. |
| `Scripts/make-media.sh` | Makes the clips and photos for the self-test |
| `Scripts/phone.sh build checks`, then `test groups` | Runs the self-test on a connected phone |

The self-test runs inside the app (debug builds only): `-selftest -media <folder in Documents> -only render,audio`. Results go to Documents/selftest.txt.

- Groups: `render`, `audio`, `editor`, `styles`, `fx`, `designs`, `units`, `craft`, `photo`, `refocus`, `preview`, `export`, `captions`, `features`, `formats`, `long`, `exportspeed`, `speed`, `start`, `record`, `layout`, `panels`, `photoscreens`, `photospeed`. Only when named: `exportparts`, `exportquality`, `away`, `smooth`.
- Run them a few at a time, with the phone unlocked and left alone. `-album` keeps a picture of every panel, `-ask` allows the question for speech recognition.
- `-demo` opens a sample project: with `-photo`, `-file name`, `-panel name`, `-design name`, `-effect name` or `-captioned`.
- Measure speed only with `phone.sh build checks` (optimised). **Always finish with a plain Release build** and leave that one on the phone.
- The phone may hold the user's own projects. Never open, change or delete them, and don't uninstall the app. `phone.sh tidy` removes only what tests left behind.
- The simulator can't cut out subjects, and the one for iOS 27.0 refuses video compositions (`FramePump` is the way round that).

## State (December 2026)

- Complete apart from "Left out". Release builds have no warnings, and all test groups passed on an iPhone 15 Pro Max.
- Measured there: an effect or a transition takes 4.5 ms per 1080p picture (median, 24 at most), the interface runs at 113 to 120 pictures a second, export writes about 240 (plain), 220 (usual) and 75 (4K) pictures a second.
- Never tested: recording with the camera, and voiceover, because the permission was never given on the test phone.
- A 4K export once stood still for no reason that was found. The exporter now notices that and starts again by itself.
- Open, for the user to decide: which service or model could run generative tools, and the app's name before an App Store release ("CapcutCraft" is close to a brand).

## Left out

Everything that needs a server: generated images and videos, avatars, voice cloning, cloud and teams, accounts, payments, a feed of other people's templates. Also stabilisation, object tracking, automatic reframing, widgets and a share extension.

## Rules

- Never commit secrets. Keep personal details out of code, notes and commits: no names, addresses, device or project ids, no paths from someone's computer.
- No screenshots or files from CapCut or other apps, and no pictures of real people.
- The repository holds the app, these notes and the scripts. Nothing else from the workflow folder belongs in it.
- `main` holds the finished state. Don't commit or push anything unless the user asks.
