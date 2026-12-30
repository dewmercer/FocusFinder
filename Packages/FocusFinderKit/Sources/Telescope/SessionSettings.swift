// Packages/FocusFinderKit/Sources/Telescope/SessionSettings.swift
//
// Purpose:
//   What the app remembers from one start to the next.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// What the user focuses on.
public enum FocusTarget: String, Codable, Sendable, CaseIterable {
    /// A star, by its size.
    case star
    /// The Moon, the Sun or a planet, by the width of its edge.
    case disc
}

/// The user's settings and what was learned about the telescope.
public struct SessionSettings: Codable, Sendable, Equatable {
    /// The key that the settings are saved under.
    private static let key = "session"

    /// Whether the reticle is shown.
    public var showsReticle = true
    /// Whether the picture is shown mirrored left to right.
    public var flipsHorizontally = false
    /// Whether the picture is shown upside down.
    public var flipsVertically = false
    /// Whether the app chooses the exposure time itself.
    public var setsExposure = true
    /// The exposure time in seconds. Valid range: above 0; the camera's limits are applied when it is used.
    public var exposure = 0.2
    /// The gain in the camera's steps. Valid range: 0 or more; the camera's limits are applied when it is used.
    public var gain = 200
    /// The serial port that the user chose, or nil to find the hand control automatically.
    public var portPath: String?
    /// What the user focuses on.
    public var target = FocusTarget.star
    /// How much a star grows for each turn of the focus knob, in pixels; nil until it is learned.
    public var sizePerTurn: Double?
    /// How much half the width of a disc's edge grows for each turn of the focus knob, in pixels; nil until it is learned.
    public var edgePerTurn: Double?

    /// The settings of a first start.
    public init() {}

    /// Reads saved settings. Those that an older version of the app didn't know keep the value of a first start, so
    /// that a new setting doesn't cost the user the others.
    /// - Parameter decoder: What to read from.
    /// - Throws: `DecodingError` when a setting has a value that can't be read.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        showsReticle = try saved.decodeIfPresent(Bool.self, forKey: .showsReticle) ?? showsReticle
        flipsHorizontally = try saved.decodeIfPresent(Bool.self, forKey: .flipsHorizontally) ?? flipsHorizontally
        flipsVertically = try saved.decodeIfPresent(Bool.self, forKey: .flipsVertically) ?? flipsVertically
        setsExposure = try saved.decodeIfPresent(Bool.self, forKey: .setsExposure) ?? setsExposure
        exposure = try saved.decodeIfPresent(Double.self, forKey: .exposure) ?? exposure
        gain = try saved.decodeIfPresent(Int.self, forKey: .gain) ?? gain
        portPath = try saved.decodeIfPresent(String.self, forKey: .portPath)
        target = try saved.decodeIfPresent(FocusTarget.self, forKey: .target) ?? target
        sizePerTurn = try saved.decodeIfPresent(Double.self, forKey: .sizePerTurn)
        edgePerTurn = try saved.decodeIfPresent(Double.self, forKey: .edgePerTurn)
    }

    /// The saved settings, or those of a first start when there are none that can be read.
    /// - Parameter defaults: Where they are saved.
    public init(from defaults: UserDefaults) {
        let data = defaults.data(forKey: Self.key)
        self = data.flatMap { try? JSONDecoder().decode(SessionSettings.self, from: $0) } ?? SessionSettings()
    }

    /// Saves the settings.
    /// - Parameter defaults: Where to save them.
    public func save(to defaults: UserDefaults) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}
