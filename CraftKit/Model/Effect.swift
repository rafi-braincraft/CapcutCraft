//
//  Effect.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  The effect library. Effects stack in order; animated ones move with video time.
//

import Foundation

public enum EffectCategory: String, CaseIterable, Sendable, Identifiable {
    case light, retro, art, shape, weather
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .light: "Light"
        case .retro: "Retro"
        case .art: "Art"
        case .shape: "Shape"
        case .weather: "Weather"
        }
    }
    public var kinds: [EffectKind] { EffectKind.allCases.filter { $0.category == self } }
}

public enum EffectKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case lightLeak, prism, sparkle, dreamy, holo
    case vhs, oldFilm, crt, glitch
    case halftone, duotone, thermal, neon
    case mirror
    case snow

    public var id: String { rawValue }

    public var category: EffectCategory {
        switch self {
        case .lightLeak, .prism, .sparkle, .dreamy, .holo: .light
        case .vhs, .oldFilm, .crt, .glitch: .retro
        case .halftone, .duotone, .thermal, .neon: .art
        case .mirror: .shape
        case .snow: .weather
        }
    }

    public var title: String {
        switch self {
        case .lightLeak: "Light Leak"
        case .prism: "Prism"
        case .sparkle: "Sparkle"
        case .dreamy: "Dreamy"
        case .holo: "Holo"
        case .vhs: "VHS"
        case .oldFilm: "Old Film"
        case .crt: "CRT"
        case .glitch: "Glitch"
        case .halftone: "Halftone"
        case .duotone: "Duotone"
        case .thermal: "Thermal"
        case .neon: "Neon"
        case .mirror: "Mirror"
        case .snow: "Snow"
        }
    }

    public var symbol: String {
        switch self {
        case .lightLeak: "sun.haze"
        case .prism: "rainbow"
        case .sparkle: "sparkles"
        case .dreamy: "cloud"
        case .holo: "circle.hexagongrid"
        case .vhs: "videotape"
        case .oldFilm: "film"
        case .crt: "tv"
        case .glitch: "waveform.path.ecg"
        case .halftone: "circle.grid.3x3.fill"
        case .duotone: "circle.lefthalf.filled"
        case .thermal: "flame"
        case .neon: "scribble.variable"
        case .mirror: "rectangle.split.2x1"
        case .snow: "snowflake"
        }
    }

    /// Named variants; empty when the effect has one form.
    public var variants: [String] {
        switch self {
        case .lightLeak: ["Warm", "Rose", "Teal"]
        case .sparkle: ["White", "Gold", "Rainbow"]
        case .halftone: ["Mono", "Color"]
        case .duotone: ["Sunset", "Ocean", "Mint", "Noir"]
        case .mirror: ["Left", "Right", "Top", "Quad", "Kaleido"]
        default: []
        }
    }

    /// Mirror (except Kaleido) has no strength.
    public func hasAmount(variant: Int) -> Bool { self != .mirror || variant == 4 }

    public var defaultAmount: Double {
        switch self {
        case .duotone, .thermal, .halftone: 1
        case .mirror: 0
        default: 0.7
        }
    }

    /// Changes over time in a video.
    public var isAnimated: Bool {
        switch self {
        case .glitch, .vhs, .oldFilm, .snow, .lightLeak, .sparkle, .holo, .crt, .neon: true
        default: false
        }
    }
}

public struct EffectInstance: Hashable, Codable, Sendable, Identifiable {
    public var id = UUID()
    public var kind: EffectKind
    public var amount: Double
    public var variant: Int = 0
    public var seed: Int = 1

    public init(kind: EffectKind, amount: Double? = nil, variant: Int = 0, seed: Int = Int.random(in: 1...999)) {
        self.kind = kind
        self.amount = amount ?? kind.defaultAmount
        self.variant = variant
        self.seed = seed
    }
}
