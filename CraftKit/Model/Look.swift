//
//  Look.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Looks (filters): parametric colour grades, each with its own name and recipe.
//

import Foundation

public enum LookCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case film, portrait, mood, cinema, vivid, retro, mono
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .film: "Film"
        case .portrait: "Portrait"
        case .mood: "Mood"
        case .cinema: "Cinema"
        case .vivid: "Vivid"
        case .retro: "Retro"
        case .mono: "Mono"
        }
    }
}

/// An sRGB colour plus how strongly it is applied.
public struct TintColor: Hashable, Sendable {
    public var r: Double, g: Double, b: Double, amount: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ amount: Double) {
        self.r = r; self.g = g; self.b = b; self.amount = amount
    }
    public static let none = TintColor(0.5, 0.5, 0.5, 0)
}

public struct LookParameters: Hashable, Sendable {
    public var exposure = 0.0          // EV
    public var contrast = 0.0          // −0.5…0.5 S-curve
    public var blackLift = 0.0         // 0…0.25
    public var whitePoint = 1.0        // 0.75…1
    public var saturation = 1.0        // ×
    public var vibrance = 0.0
    public var temperature = 0.0
    public var tint = 0.0
    public var shadowTint = TintColor.none
    public var highlightTint = TintColor.none
    public var balance = 0.0
    public var hueShift = 0.0          // fraction of a turn
    public var mono = TintColor.none   // rgb tint, amount 0…1
    public var grain = 0.0
    public var vignette = 0.0
    public var halation = 0.0
    public init() {}
}

public struct Look: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let category: LookCategory
    public let params: LookParameters
}

public struct LookSelection: Hashable, Codable, Sendable {
    public var id: String
    public var amount: Double = 1
    public init(id: String, amount: Double = 1) { self.id = id; self.amount = amount }
}

public enum LookLibrary {
    public static func look(id: String) -> Look? { byID[id] }
    public static func looks(in category: LookCategory) -> [Look] { all.filter { $0.category == category } }

    private static let byID: [String: Look] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static func make(_ id: String, _ name: String, _ c: LookCategory, _ build: (inout LookParameters) -> Void) -> Look {
        var p = LookParameters()
        build(&p)
        return Look(id: id, name: name, category: c, params: p)
    }

    public static let all: [Look] = [
        // Film
        make("film.amber", "Amber 200", .film) {
            $0.temperature = 0.25; $0.contrast = 0.12; $0.blackLift = 0.04; $0.saturation = 0.95
            $0.shadowTint = TintColor(0.35, 0.55, 0.6, 0.08); $0.highlightTint = TintColor(1, 0.85, 0.6, 0.12)
            $0.grain = 0.25; $0.halation = 0.2
        },
        make("film.cool", "Cool 400", .film) {
            $0.temperature = -0.15; $0.tint = -0.05; $0.contrast = 0.15; $0.saturation = 0.9
            $0.shadowTint = TintColor(0.3, 0.55, 0.5, 0.12); $0.grain = 0.35
        },
        make("film.faded", "Faded 800", .film) {
            $0.blackLift = 0.1; $0.whitePoint = 0.94; $0.contrast = 0.05; $0.saturation = 0.8
            $0.highlightTint = TintColor(1, 0.88, 0.7, 0.1); $0.grain = 0.4
        },
        make("film.expired", "Expired", .film) {
            $0.temperature = 0.1; $0.tint = 0.15; $0.blackLift = 0.08; $0.saturation = 1.1
            $0.highlightTint = TintColor(1, 0.7, 0.8, 0.15); $0.shadowTint = TintColor(0.3, 0.6, 0.4, 0.15)
            $0.grain = 0.45; $0.vignette = 0.2
        },
        // Portrait
        make("portrait.peach", "Peach", .portrait) {
            $0.exposure = 0.1; $0.temperature = 0.12; $0.tint = 0.04; $0.contrast = -0.05; $0.saturation = 0.95
            $0.highlightTint = TintColor(1, 0.82, 0.72, 0.12); $0.halation = 0.1
        },
        make("portrait.porcelain", "Porcelain", .portrait) {
            $0.exposure = 0.15; $0.contrast = -0.08; $0.saturation = 0.8; $0.temperature = -0.05; $0.blackLift = 0.03
            $0.highlightTint = TintColor(0.85, 0.9, 1, 0.08)
        },
        make("portrait.rosy", "Rosy", .portrait) {
            $0.tint = 0.12; $0.temperature = 0.05; $0.contrast = 0.05
            $0.highlightTint = TintColor(1, 0.75, 0.8, 0.12)
        },
        make("portrait.golden", "Golden", .portrait) {
            $0.temperature = 0.35; $0.contrast = 0.1; $0.saturation = 1.05
            $0.highlightTint = TintColor(1, 0.8, 0.45, 0.18); $0.vignette = 0.15
        },
        // Mood
        make("mood.dusk", "Dusk", .mood) {
            $0.exposure = -0.15; $0.temperature = -0.05; $0.contrast = 0.15; $0.saturation = 0.85
            $0.shadowTint = TintColor(0.25, 0.3, 0.6, 0.18); $0.highlightTint = TintColor(1, 0.7, 0.5, 0.12); $0.vignette = 0.3
        },
        make("mood.haze", "Haze", .mood) {
            $0.blackLift = 0.12; $0.whitePoint = 0.95; $0.contrast = -0.1; $0.saturation = 0.75; $0.temperature = 0.05
            $0.halation = 0.25
        },
        make("mood.velvet", "Velvet", .mood) {
            $0.contrast = 0.2; $0.saturation = 1.1
            $0.shadowTint = TintColor(0.45, 0.2, 0.5, 0.15); $0.highlightTint = TintColor(1, 0.8, 0.7, 0.08); $0.vignette = 0.25
        },
        make("mood.moss", "Moss", .mood) {
            $0.temperature = -0.05; $0.tint = -0.15; $0.saturation = 0.85; $0.contrast = 0.1; $0.blackLift = 0.04
            $0.shadowTint = TintColor(0.3, 0.5, 0.35, 0.15)
        },
        // Cinema
        make("cinema.ember", "Teal & Ember", .cinema) {
            $0.contrast = 0.18; $0.saturation = 1.05
            $0.shadowTint = TintColor(0.15, 0.55, 0.65, 0.25); $0.highlightTint = TintColor(1, 0.68, 0.4, 0.2)
        },
        make("cinema.night", "Night City", .cinema) {
            $0.exposure = -0.1; $0.temperature = -0.2; $0.contrast = 0.2
            $0.shadowTint = TintColor(0.2, 0.45, 0.75, 0.2); $0.highlightTint = TintColor(1, 0.55, 0.7, 0.12); $0.halation = 0.3
        },
        make("cinema.desert", "Desert", .cinema) {
            $0.temperature = 0.3; $0.tint = 0.03; $0.saturation = 0.85; $0.contrast = 0.15; $0.blackLift = 0.03
            $0.highlightTint = TintColor(1, 0.75, 0.5, 0.15)
        },
        make("cinema.bleach", "Bleach", .cinema) {
            $0.saturation = 0.55; $0.contrast = 0.3; $0.exposure = 0.05
        },
        // Vivid
        make("vivid.pop", "Pop", .vivid) { $0.saturation = 1.3; $0.vibrance = 0.3; $0.contrast = 0.15 },
        make("vivid.tropic", "Tropic", .vivid) {
            $0.saturation = 1.2; $0.vibrance = 0.3; $0.temperature = 0.08; $0.tint = -0.05; $0.hueShift = -0.01
            $0.highlightTint = TintColor(1, 0.95, 0.6, 0.08)
        },
        make("vivid.crisp", "Crisp", .vivid) { $0.contrast = 0.22; $0.saturation = 1.1; $0.exposure = 0.05; $0.temperature = -0.04 },
        make("vivid.candy", "Candy", .vivid) {
            $0.tint = 0.1; $0.saturation = 1.25; $0.blackLift = 0.05
            $0.highlightTint = TintColor(1, 0.7, 0.9, 0.12); $0.shadowTint = TintColor(0.4, 0.5, 0.9, 0.1)
        },
        // Retro
        make("retro.instant", "Instant", .retro) {
            $0.blackLift = 0.08; $0.whitePoint = 0.93; $0.temperature = 0.08; $0.saturation = 0.9; $0.contrast = 0.05
            $0.shadowTint = TintColor(0.3, 0.5, 0.55, 0.12); $0.highlightTint = TintColor(1, 0.9, 0.7, 0.1); $0.vignette = 0.25
        },
        make("retro.seventies", "Seventies", .retro) {
            $0.temperature = 0.25; $0.tint = 0.06; $0.saturation = 0.85; $0.blackLift = 0.06
            $0.highlightTint = TintColor(1, 0.7, 0.35, 0.15); $0.shadowTint = TintColor(0.45, 0.3, 0.15, 0.12); $0.grain = 0.3
        },
        make("retro.sunwashed", "Sun-Washed", .retro) {
            $0.exposure = 0.12; $0.blackLift = 0.1; $0.saturation = 0.8; $0.temperature = 0.15; $0.contrast = -0.1
            $0.halation = 0.15
        },
        make("retro.cross", "Cross", .retro) {
            $0.contrast = 0.25; $0.saturation = 1.15; $0.tint = -0.05
            $0.shadowTint = TintColor(0.2, 0.35, 0.7, 0.2); $0.highlightTint = TintColor(1, 1, 0.5, 0.2)
        },
        // Mono
        make("mono.silver", "Silver", .mono) { $0.mono = TintColor(1, 1, 1, 1); $0.contrast = 0.15 },
        make("mono.charcoal", "Charcoal", .mono) {
            $0.mono = TintColor(1, 1, 1, 1); $0.contrast = 0.32; $0.exposure = -0.08; $0.grain = 0.35; $0.vignette = 0.3
        },
        make("mono.sepia", "Sepia", .mono) { $0.mono = TintColor(1, 0.85, 0.65, 1); $0.contrast = 0.08; $0.blackLift = 0.05 },
        make("mono.highkey", "High Key", .mono) {
            $0.mono = TintColor(1, 1, 1, 1); $0.exposure = 0.3; $0.contrast = -0.05; $0.blackLift = 0.06
        },
        make("mono.selenium", "Selenium", .mono) { $0.mono = TintColor(0.85, 0.9, 1, 1); $0.contrast = 0.2 },
    ]
}
