// Packages/FocusFinderKit/Sources/Telescope/TelescopeError.swift
//
// Purpose:
//   What can go wrong while the app works with the telescope.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation

/// A reason why focusing ended early.
public enum TelescopeError: LocalizedError, Equatable, Sendable {
    /// The star that was being watched is gone.
    case starLost
    /// No bright rim of the disc that was being measured is in the picture any more.
    case discLost
    /// The disc is too bright for the camera to be measured.
    case discOverexposed
    /// The hand control didn't confirm that the focus motor stopped.
    case stopNotConfirmed
    /// The sharpest focus lies beyond the focus motor's limits.
    case focusBeyondLimits
    /// The sharpest focus is farther away than the app looks for it with a focus motor that isn't calibrated.
    case focusTooFar
    /// The focus motor stands still although it hasn't arrived.
    case focuserStuck
    /// The size of the star or of the disc's edge didn't show where the focus is.
    case focusNotFound

    /// What happened and what to do about it, for the user.
    public var errorDescription: String? {
        switch self {
        case .starLost: "The star was lost. Bring it back into the picture and try again."
        case .discLost: "The bright edge was lost. Bring it back into the picture and try again."
        case .discOverexposed: "The picture is overexposed. Switch on auto exposure or lower the gain, then try again."
        case .stopNotConfirmed:
            "The focus motor may still be moving! Stop it with the hand control, or switch off its power."
        case .focusBeyondLimits: "The sharpest focus is beyond the focus motor's limits."
        case .focusTooFar:
            "The sharpest focus is too far away. Get closer to focus with the hand control, then try again."
        case .focuserStuck: "The focus motor doesn't get on. Check that nothing blocks it."
        case .focusNotFound: "Couldn't find the sharpest focus. Wait for steadier air, or try a brighter star."
        }
    }
}
