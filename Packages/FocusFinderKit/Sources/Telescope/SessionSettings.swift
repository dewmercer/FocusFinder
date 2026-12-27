// Packages/FocusFinderKit/Sources/Telescope/SessionSettings.swift
//
// Purpose:
//   What the app remembers from one start to the next.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// The user's settings and what was learned about the telescope.
public struct SessionSettings: Codable, Sendable, Equatable {
    /// The key that the settings are saved under.
    private static let key = "session"

    /// The direction of each axis's last move when centering; right and up unless the user changes it.
    public var finish = PerAxis<Direction>(azimuth: .positive, altitude: .positive)
    /// Whether the reticle is shown.
    public var showsReticle = true
    /// Whether the picture is shown mirrored left to right.
    public var flipsHorizontally = false
    /// Whether the picture is shown upside down.
    public var flipsVertically = false
    /// The exposure time in seconds. Valid range: above 0; the camera's limits are applied when it is used.
    public var exposure = 0.2
    /// The gain in the camera's steps. Valid range: 0 or more; the camera's limits are applied when it is used.
    public var gain = 200
    /// The serial port that the user chose, or nil to find the hand control automatically.
    public var portPath: String?
    /// The latest calibration, or nil before the first.
    public var calibration: MountCalibration?
    /// How much a star grows for each turn of the focus knob, in pixels; nil until it is learned.
    public var sizePerTurn: Double?

    /// The settings of a first start.
    public init() {}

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
