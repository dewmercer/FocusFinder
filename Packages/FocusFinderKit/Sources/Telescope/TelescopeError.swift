// Packages/FocusFinderKit/Sources/Telescope/TelescopeError.swift
//
// Purpose:
//   What can go wrong while the app works with the telescope.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// A reason why calibrating, centering or focusing ended early.
public enum TelescopeError: LocalizedError, Equatable, Sendable {
    /// There is no star in the picture.
    case noStar
    /// The star that was being watched is gone.
    case starLost
    /// The star hardly moved although the motor of an axis ran.
    case barelyMoved(Axis)
    /// Both axes moved the star along the same line.
    case sameDirection
    /// The star doesn't get any closer to the center.
    case notConverging
    /// The hand control didn't confirm that the motors stopped.
    case stopNotConfirmed
    /// The sharpest focus lies beyond the focus motor's limits.
    case focusBeyondLimits
    /// The sharpest focus is farther away than the app looks for it with a focus motor that isn't calibrated.
    case focusTooFar
    /// The focus motor stands still although it hasn't arrived.
    case focuserStuck
    /// The star's size didn't show where the focus is.
    case focusNotFound

    /// What happened and what to do about it, for the user.
    public var errorDescription: String? {
        switch self {
        case .noStar: "No star in the picture. Point the telescope at one, or raise the exposure or the gain."
        case .starLost: "The star was lost. Bring it back into the picture and try again."
        case .barelyMoved(let axis):
            "The star didn't move when the \(axis == .azimuth ? "left-right" : "up-down") motor ran. "
                + "Check that the telescope is on and its clutches are tight."
        case .sameDirection: "Both motors moved the star along the same line. Try again with another star."
        case .notConverging: "The star doesn't get closer to the center. Calibrate again."
        case .stopNotConfirmed:
            "The telescope may still be moving! Stop it with the hand control, or switch off its power."
        case .focusBeyondLimits: "The sharpest focus is beyond the focus motor's limits."
        case .focusTooFar:
            "The sharpest focus is too far away. Bring the star closer to focus with the hand control, then try again."
        case .focuserStuck: "The focus motor doesn't get on. Check that nothing blocks it."
        case .focusNotFound: "Couldn't find the sharpest focus. Try a brighter star, or wait for steadier air."
        }
    }
}
