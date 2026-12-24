//
//  AdjustGroup.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import Foundation

/// The tool sheets, in the order the editor shows them.
public enum AdjustGroup: String, CaseIterable, Codable, Sendable, Identifiable {
    case blur, light, color, details, stylize, depth, refocus, optical

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blur: "Blur"
        case .light: "Light"
        case .color: "Color"
        case .details: "Details"
        case .stylize: "Stylize"
        case .depth: "Depth"
        case .refocus: "Refocus"
        case .optical: "Optical"
        }
    }

    /// The group's tools, in display order.
    public var tools: [AdjustTool] { AdjustTool.allCases.filter { $0.group == self } }

    /// Depth and Refocus need the subject mask and depth map from `AdjustAnalyzer`.
    public var needsAnalysis: Bool { self == .depth || self == .refocus }
}
