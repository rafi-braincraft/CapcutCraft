//
//  EditDocument.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Everything about one edit, non-destructive and Codable. Presets reuse its colour parts.
//

import AdjustKit
import CoreMedia
import Foundation

public struct TrimRange: Hashable, Codable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
    public var duration: Double { max(end - start, 0) }
}

public struct EditDocument: Hashable, Codable, Sendable {
    public var version = 1
    public var look: LookSelection?
    public var effects: [EffectInstance] = []
    public var tune = TuneSettings()
    public var adjust = AdjustSettings()
    public var beauty = BeautySettings()
    public var canvas = CanvasSettings()
    public var overlays: [OverlayItem] = []
    // Video
    public var trim: TrimRange?
    public var muted = false

    public init() {}

    public var hasChanges: Bool { self != EditDocument() }

    /// The colour and effect parts (what a preset carries).
    public var style: EditStyle {
        EditStyle(look: look, effects: effects, tune: tune, adjust: adjust)
    }

    public mutating func apply(_ style: EditStyle) {
        look = style.look
        effects = style.effects.map { var e = $0; e.id = UUID(); return e }
        tune = style.tune
        adjust = style.adjust
    }
}

/// The reusable part of an edit: look, effects, tune and adjust.
public struct EditStyle: Hashable, Codable, Sendable {
    public var look: LookSelection?
    public var effects: [EffectInstance]
    public var tune: TuneSettings
    public var adjust: AdjustSettings
    public init(look: LookSelection?, effects: [EffectInstance], tune: TuneSettings, adjust: AdjustSettings) {
        self.look = look; self.effects = effects; self.tune = tune; self.adjust = adjust
    }
    public var isEmpty: Bool { look == nil && effects.isEmpty && tune.isNeutral && !adjust.hasChanges }
}

public struct Preset: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var name: String
    public var created = Date()
    public var style: EditStyle
    public init(name: String, style: EditStyle) { self.name = name; self.style = style }
}
