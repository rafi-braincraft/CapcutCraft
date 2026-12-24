import CoreImage
import Foundation
import os

/// The app's own drawing functions. They live in EffectKernels.metal and are compiled into the app.
nonisolated enum Kernels {
    /// What a function reads, so only controls that change something are offered:
    /// `t` it moves, `L` it can run once over the whole length, `k` strength, `d` direction, `p` focus point, `s` size, `a` `b` colours, `m` needs to know where people are.
    struct Info: Sendable { var uses: Set<Character>, a = RGBA.white, b = RGBA.white }

    static let info: [String: Info] = Dictionary(uniqueKeysWithValues: (effects + "\n" + transitions).split(whereSeparator: { ";\n".contains($0) }).filter { !$0.allSatisfy(\.isWhitespace) }.map { row in
        let w = row.split(whereSeparator: \.isWhitespace).map(String.init), first = w.count > 2 ? RGBA(hex: w[2]) : .white
        let plain = w[0].hasPrefix("tx") || ["flipCard", "tumble", "cube", "popArt", "stampEdge", "notebook", "open", "close"].contains(w[0])
        return (w[0], Info(uses: Set(w[1]).subtracting("-").union(plain ? [] : ["k"]), a: first, b: w.count > 3 ? RGBA(hex: w[3]) : first))
    })

    /// The table's name for a transition's move.
    static func key(_ move: String) -> String { "tx" + move.prefix(1).uppercased() + move.dropFirst() }

    struct Setting {
        /// Seconds, or progress from 0 to 1 for openings, closings and transitions.
        var time = 0.0
        var amount = 0.7
        /// The function's own number. What it means is written beside each function.
        var variant = 0.0
        /// Degrees, anticlockwise from the right.
        var angle = 0.0
        /// From the centre of the picture, in lengths of its short side, y up.
        var point = CGPoint.zero
        /// Seconds until the motion comes round. Negative: made once in that time.
        var loop = 3.0
        var a = RGBA.white, b = RGBA.white
    }

    private static let library = Bundle.main.url(forResource: "default", withExtension: "metallib").flatMap { try? Data(contentsOf: $0) } ?? Data()
    private static let made = OSAllocatedUnfairLock(uncheckedState: [String: CIKernel]())

    private static func kernel(_ name: String) -> CIKernel? {
        made.withLockUnchecked { store in
            if let hit = store[name] { return hit }
            guard let k = try? CIKernel(functionName: name, fromMetalLibraryData: library) else { return nil }
            store[name] = k
            return k
        }
    }

    /// Runs one function over `images`, which all cover `e`. Nil when there is no such function.
    static func draw(_ name: String, _ images: [CIImage], in e: CGRect, _ s: Setting) -> CIImage? {
        let function = name.hasPrefix("tx") ? name : "fx" + (name == "open" || name == "close" ? "Gate" : name.prefix(1).uppercased() + name.dropFirst())
        return kernel(function)?.apply(extent: e, roiCallback: { _, _ in e }, arguments: images + [
            CIVector(cgRect: e), CIVector(x: s.time, y: s.amount, z: min(e.width, e.height), w: s.variant),
            CIVector(x: s.angle * .pi / 180, y: s.point.x, z: s.point.y, w: s.loop), s.a.ci, s.b.ci])
    }

    private static let effects = """
        quake t; thump tp; bounce t; spin t; quarterTurns t; flipCard t; tumble t; tilt t; floatCard t; cube td; fold t; ribbon t; filmRoll t; whipLoop td
        vertigo tp; stomp t; zoomSteps t; crashZoom tp; orbit t; rollingShutter t; elastic t; sway t; breathe t; doubleVision t; shiver t; timeWarp t; ripple tp
        dropRings t; water t; poolLight ta 7fd8ff; pinch tp; bulgePulse tp; vortex tp; blackHole tpab ffb45a ff5a8a; planet t; tunnel t; endlessZoom ta ffffff
        glassBlocks -; ribbedGlass d; frosted -; shattered t; rainGlass t; stretch td; liquid t; flag t; zigzag t; magnifier t; crystalBall t; facets t; prism t
        wobble tp; passingWave t; woodGrain t; mirrorBall ta ffffff; twoRows ta ffffff; threeStrips ta ffffff; diagonalSplit ta ffffff; lake ta 2a4d7a
        quadMirror t; mirrorWalk td; kaleido tp; hexagons ta 101018; rings tp; flipTiles tab 26115c ff9f6b; blinds td; photoBooth t; photoMosaic -; slices td
        panes t; shapeWindow tpab ff5d8f ffffff; comicPanels ta ffffff; nested tp; videoWall t; anamorphic ta 7fb4ff; starGlint tda fff1c4; godRays tpa ffe2a8
        lensFlare tpa ffe0b0; rainbowLight td; filmBurn ta ffffff; aurora tab 4dffb0 9a5cff; sirens tab ff2030 2050ff; disco t; lasers tab 30ff7a ff30d0
        neonFrame tab ff3fd0 35d8ff; candle ta ffb05a; colourStrobe t; windowLight ta ffe0b0; leafShadows ta fff0d0; spotlight tdpa fff2d8
        halo tpab ffd06a ff5fae; lightning ta d8e4ff; paparazzi ta ffffff; lightRibbons tab 41d8ff ff5fd0; neonOutline tab ff3fd0 35d8ff; sunCorner ta ffc070
        glitter ta ffffff; sparkle ta ffffff; softSnow ta ffffff; fireflies ta e8ff8a; fireworks t; meteors tda bfe0ff; magicSwirl tpab ffe08a ff8ad8; starTravel tdpa a8d0ff; snowCrystals ta ffffff
        fog ta e6e9f0; smoke ta 8a8894; cloudShadow t; fire ta ffffff; storm t; sandWind ta d9b27c; underwater t; rainbow t; frost t; heatShimmer t
        windLines ta ffffff; blockGlitch t; pixelDrip t; verticalRoll t; codeRain ta 40ff70; static t; interlace t; tubeScreen t; ledWall -; letters a 50ff90
        dither ab 1a1030 ffd9a0; blockColours -; scanner ta 40e0ff; badCable t; columns t; hologram ta 50d8ff; lockOn ta 60ff90; infrared ta ff6fa8
        glitchZoom t; pixelPop t; radarSweep tpa 40ff70; colourBars t; oilPaint d; crossHatch ab 20202a f4efe4; stainedGlass t; pointillism b ffffff f5efe0
        lowPoly -; knitted -; toyBricks -; crossStitch b ffffff f1e8d6; blueprint a 1c4f9c; chalk ta 24382f; emboss d; acid t; cartoon -
        paperCut ab 2b1b4d ffcf9f; contours tab 1f3a4d f2ead8; woodcut ab 1b1b1b f0e6d2; mosaicTiles -; movingSketch tab 25252d f7f3ea; watercolour -; popArt t
        crayon b ffffff fbf8f0; liquidMetal tab 0c0c14 eef2ff; scratches t; developing t; oldTelevision ta dfe8f0; burntEdges t; tapeCrease t; flicker ta ffb35a
        tornPaper a 2f6f8f; stampEdge ab 7a4b8c f7f2e6; notebook ab ffd56a f6f3ec; open tdpa 000000; close tdpa 000000; blurDirection d; blurZoom p; blurSpin p
        blurLens -; blurAround ps; blurBand dps; blurCentre ps; blurSweep td; blurRack t; blurColours p; blurEcho td; blurDream ta ffd9e8; blurCross d
        exposureBlur td; exposureZoom p; exposureSpin p; exposureShake t; exposurePulse t; exposureRamp t; exposureSteps t; doubleExposure ta ffffff
        burnOut tpa ffd9a0; shutter t; camera tLdp; camera3D tL; parallax tLdpm; parallaxCard t; parallaxStrips td; parallaxLayers t; bodyGlow tma 7fe7ff
        bodyNeon tmab ff3fd0 35d8ff; bodySticker mab ff7eb6 ffffff; bodyRainbow tm; bodyFire tma ffffff; bodyElectric tma 7fc8ff; bodyBlurBehind m
        bodyMonoBehind mab 000000 ffffff; bodySpotlight ma fff0c8; bodyZoomBehind pm; bodyNeonRoom tmab 21d4fd ff3f9b; bodyColourBehind tmab ff5f6d ffc371
        bodyClones tmab ff5fae 5fd8ff; bodyTrail tdm; bodyGiant tma ffffff; bodyShadow tma 1a0a40; bodySilhouette tmab 000000 000000
        bodyGlitch tmab ff2050 20e0ff; bodyHologram tma 50d8ff; bodyRays tmab ffe9b0 ff8a3d; bodyRings tmab ff5fd0 5fd8ff; bodySparkle tma ffe7a0
        bodyPixelBehind m; bodyInkBehind tmab 1a1a2e f5efe0; bodyMetal tmab 1a1a22 e8ecf4; bodyDust tdm
        """
    private static let transitions = """
        txCamera dpk; txSlide d; txUncover d; txParallaxStrips d; txThroughFrame p; txDepthZoom k; txCube d; txFlip da 101018; txDoors d; txFoldAway d
        txFlipTiles da 101018; txBlinds da 101018; txSwap da 1a1a2e; txShape pbk ffffff ffffff; txShapeClose pa 000000; txWipe dbk 7fe7ff ff6ad5; txFan p
        txBars dk; txCells d; txInk da 101018; txSplit dbk ffffff ffffff; txWave dbk ffffff ffffff; txSpiral p; txMelt dk; txLiquid k; txRipple pk; txStretch dk
        txGlass dk; txKaleido -; txBulge pk; txGlitch k; txMosh k; txTapeRoll k; txStatic k; txColours dk; txScan dak 40e0ff; txLuma k; txBurn ak ffffff
        txLightSweep dabk ffb060 ff4f7a; txStrobe ak ffffff; txShadow da 000000; txBokehBurst abk ffb060 ff6fb0
        """
}
