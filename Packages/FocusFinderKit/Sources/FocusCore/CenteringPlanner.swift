// Packages/FocusFinderKit/Sources/FocusCore/CenteringPlanner.swift
//
// Purpose:
//   Plans the moves that center a star and leave the gears engaged in the finish directions.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// Plans how to center a star so that the last move of each axis is in its finish direction. The gears then
/// press against the same side as when the hand control centers a star, and its alignment isn't off by the
/// backlash.
public enum CenteringPlanner {
    /// The least an axis goes past the target before it comes back, in arcseconds.
    private static let smallestMargin = 20.0

    /// Plans the next moves. Speeds are only roughly known, so measure again afterwards and plan again until
    /// nothing is left to do.
    /// - Parameters:
    ///   - offset: Where the star is, measured from the center, in pixels.
    ///   - calibration: The mount's calibration.
    ///   - finish: The direction of each axis's last move.
    ///   - lastDirection: Which way each axis moved last, or nil when that isn't known.
    ///   - tolerance: How far from the center the star may end up, in pixels. Valid range: above 0.
    /// - Returns: The moves in order; empty when the star is centered with the gears engaged, or when the
    ///   calibration isn't usable.
    public static func moves(
        offset: Vector2, calibration: MountCalibration, finish: PerAxis<Direction>,
        lastDirection: PerAxis<Direction?>, tolerance: Double
    ) -> [AxisMove] {
        guard let motion = calibration.motion(for: offset * -1) else { return [] }
        return Axis.allCases.flatMap { axis in
            // Each axis may use its share of the tolerance; together they stay within it.
            let isClose = abs(motion[axis]) * calibration.response[axis].length <= tolerance / 2
            return moves(
                axis, distance: motion[axis], isClose: isClose, backlash: calibration.backlash[axis],
                finish: finish[axis], last: lastDirection[axis])
        }
    }

    /// Plans the moves of one axis.
    /// - Parameters:
    ///   - axis: The axis.
    ///   - distance: How far it has to turn, in arcseconds; negative for the negative direction.
    ///   - isClose: Whether that is little enough to leave as it is.
    ///   - backlash: Its backlash in arcseconds. Valid range: 0 or more.
    ///   - finish: The direction of its last move.
    ///   - last: Which way it moved last, or nil when that isn't known.
    /// - Returns: No, one or two moves.
    private static func moves(
        _ axis: Axis, distance: Double, isClose: Bool, backlash: Double, finish: Direction, last: Direction?
    ) -> [AxisMove] {
        if isClose, last == finish { return [] }
        // Positive when the star is reached by moving in the finish direction.
        let ahead = distance * Double(finish.rawValue)
        if ahead > 0, !isClose {
            let slack = last == finish ? 0 : backlash
            return [AxisMove(axis: axis, direction: finish, arcseconds: ahead + slack)]
        }
        let margin = max(smallestMargin, backlash / 2)
        let slack = last == finish.opposite ? 0 : backlash
        let back = AxisMove(axis: axis, direction: finish.opposite, arcseconds: max(-ahead, 0) + margin + slack)
        // A move cut short by the time limit has not reached the far side yet.
        guard back.seconds < AxisMove.longest else { return [back] }
        return [back, AxisMove(axis: axis, direction: finish, arcseconds: margin + backlash)]
    }
}
