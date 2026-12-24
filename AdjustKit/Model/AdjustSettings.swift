//
//  AdjustSettings.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import Foundation

/// The complete state of an edit: one value per tool.
/// A value type, so undo/redo is just keeping old copies.
public struct AdjustSettings: Hashable, Codable, Sendable {
    /// Only tools that differ from their default are stored.
    public private(set) var values: [AdjustTool: Double] = [:]

    /// Seed for Dust's random specks, kept so the preview and the export match.
    public var seed: Int = 1

    /// CapcutCraft: the shape of the lens opening for Refocus (see adjApertureReach). 0 is a circle.
    public var lensShape: Int = 0

    public init() {}

    public subscript(tool: AdjustTool) -> Double {
        get { values[tool] ?? tool.defaultValue }
        set {
            let clamped = min(max(newValue, tool.range.lowerBound), tool.range.upperBound)
            values[tool] = abs(clamped - tool.defaultValue) < 0.0005 ? nil : clamped
        }
    }

    /// The user changed this tool from its default.
    public func isModified(_ tool: AdjustTool) -> Bool { values[tool] != nil }

    public func isModified(_ group: AdjustGroup) -> Bool {
        group == .refocus ? isActive(.blurAmount) : group.tools.contains { isModified($0) }
    }

    /// The tool changes the rendered image. Focus point and range only matter with a blur amount.
    public func isActive(_ tool: AdjustTool) -> Bool {
        switch tool {
        case .focusPoint, .focusRange: false
        default: values[tool] != nil
        }
    }

    /// Nothing to render: the output equals the input.
    public var isNeutral: Bool { !AdjustTool.allCases.contains { isActive($0) } }

    public var hasChanges: Bool { !values.isEmpty }

    public mutating func reset(_ tool: AdjustTool) { values[tool] = nil }

    public mutating func reset(group: AdjustGroup) {
        group.tools.forEach { reset($0) }
    }

    public mutating func resetAll() {
        let keptSeed = seed
        self = AdjustSettings()
        seed = keptSeed
    }
}
