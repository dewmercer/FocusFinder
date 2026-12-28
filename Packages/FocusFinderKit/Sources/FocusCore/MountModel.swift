// Packages/FocusFinderKit/Sources/FocusCore/MountModel.swift
//
// Purpose:
//   What is known about the mount: its axes, speeds and calibration.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation

/// One of the mount's two axes.
public enum Axis: String, Codable, CaseIterable, Sendable {
    /// Turns the telescope left and right.
    case azimuth
    /// Tilts the telescope up and down.
    case altitude
}

/// Which way an axis turns.
public enum Direction: Int, Codable, CaseIterable, Sendable {
    /// Right for azimuth, up for altitude, as on the hand control's arrow buttons.
    case positive = 1
    /// Left for azimuth, down for altitude.
    case negative = -1

    /// The other way.
    public var opposite: Direction { self == .positive ? .negative : .positive }
}

/// A value for each axis.
public struct PerAxis<Value> {
    /// The azimuth axis's value.
    public var azimuth: Value
    /// The altitude axis's value.
    public var altitude: Value

    /// Values for both axes.
    /// - Parameters:
    ///   - azimuth: The azimuth axis's value.
    ///   - altitude: The altitude axis's value.
    public init(azimuth: Value, altitude: Value) {
        self.azimuth = azimuth
        self.altitude = altitude
    }

    /// The value of an axis.
    /// - Parameter axis: The axis.
    public subscript(axis: Axis) -> Value {
        get { axis == .azimuth ? azimuth : altitude }
        set { if axis == .azimuth { azimuth = newValue } else { altitude = newValue } }
    }
}

extension PerAxis: Sendable where Value: Sendable {}
extension PerAxis: Equatable where Value: Equatable {}
extension PerAxis: Encodable where Value: Encodable {}
extension PerAxis: Decodable where Value: Decodable {}

/// The hand control's speeds, from 1 (slowest) to 9 (fastest).
public enum MoveRate {
    /// The approximate speed of each rate in arcseconds per second; the first entry is a standstill.
    private static let speeds: [Double] = [0, 30, 60, 120, 240, 480, 1080, 1800, 7200, 14400]
    /// The rates that the app uses. Never faster: at more than rate 2 a star is soon out of the picture.
    public static let allowed = 1...2

    /// The speed of a rate.
    /// - Parameter rate: The rate. Valid range: 0 to 9.
    /// - Returns: The speed in arcseconds per second.
    public static func arcsecondsPerSecond(_ rate: Int) -> Double { speeds[rate] }
}

/// A timed move of one axis.
public struct AxisMove: Sendable, Equatable {
    /// The longest that a motor runs without a stop, in seconds.
    public static let longest = 4.0
    /// The farthest that an axis turns before the app looks at the star again, in arcseconds.
    public static let farthest = 1920.0
    /// The shortest move that is still timed well, in seconds. A smaller distance gets a slower rate.
    private static let shortest = 0.5

    /// The axis that moves.
    public var axis: Axis
    /// Which way it turns.
    public var direction: Direction
    /// How fast. Valid range: `MoveRate.allowed`.
    public var rate: Int
    /// How long, in seconds. Valid range: above 0.
    public var seconds: Double

    /// A move with a given rate and time.
    /// - Parameters:
    ///   - axis: The axis that moves.
    ///   - direction: Which way it turns.
    ///   - rate: How fast. Valid range: `MoveRate.allowed`.
    ///   - seconds: How long. Valid range: above 0.
    public init(axis: Axis, direction: Direction, rate: Int, seconds: Double) {
        self.axis = axis
        self.direction = direction
        self.rate = rate
        self.seconds = seconds
    }

    /// A move over a distance, at the fastest allowed rate that doesn't make it too short to time well.
    /// - Parameters:
    ///   - axis: The axis that moves.
    ///   - direction: Which way it turns.
    ///   - arcseconds: How far. Valid range: above 0. A distance that takes too long is cut short.
    public init(axis: Axis, direction: Direction, arcseconds: Double) {
        let rate =
            MoveRate.allowed.last { arcseconds / MoveRate.arcsecondsPerSecond($0) >= Self.shortest }
            ?? MoveRate.allowed.lowerBound
        let seconds = min(arcseconds / MoveRate.arcsecondsPerSecond(rate), Self.longest)
        self.init(axis: axis, direction: direction, rate: rate, seconds: seconds)
    }

    /// The moves over a distance that may be too long for a single one.
    /// - Parameters:
    ///   - axis: The axis that moves.
    ///   - direction: Which way it turns.
    ///   - arcseconds: How far. Valid range: above 0. Not more than `farthest` is covered.
    /// - Returns: Equal moves in the same direction, one or more.
    public static func moves(axis: Axis, direction: Direction, arcseconds: Double) -> [AxisMove] {
        let distance = min(arcseconds, farthest)
        let longestMove = MoveRate.arcsecondsPerSecond(MoveRate.allowed.upperBound) * longest
        let count = max((distance / longestMove).rounded(.up), 1)
        let part = AxisMove(axis: axis, direction: direction, arcseconds: distance / count)
        return Array(repeating: part, count: Int(count))
    }

    /// How far the motor turns the axis.
    public var arcseconds: Double { MoveRate.arcsecondsPerSecond(rate) * seconds }
}

/// What a calibration learned: how each axis moves the stars in the picture, and its backlash.
public struct MountCalibration: Codable, Sendable, Equatable {
    /// How far a star moves in the picture for each arcsecond that an axis turns in the positive direction, in
    /// pixels.
    public var response: PerAxis<Vector2>
    /// How far the motor turns after a change of direction before the telescope follows, in arcseconds.
    public var backlash: PerAxis<Double>
    /// When it was measured.
    public var date: Date

    /// The smallest sine of the angle between the axes' movements in the picture that still tells them apart.
    private static let smallestSine = 0.3

    /// A calibration.
    /// - Parameters:
    ///   - response: How far a star moves for each arcsecond of positive motion, in pixels.
    ///   - backlash: Each axis's backlash in arcseconds. Valid range: 0 or more.
    ///   - date: When it was measured.
    public init(response: PerAxis<Vector2>, backlash: PerAxis<Double>, date: Date = Date()) {
        self.response = response
        self.backlash = backlash
        self.date = date
    }

    /// Whether the axes move the star in different enough directions to bring it anywhere.
    public var isUsable: Bool {
        let lengths = response.azimuth.length * response.altitude.length
        return lengths > 0 && abs(response.azimuth.cross(response.altitude)) / lengths >= Self.smallestSine
    }

    /// The motion that shifts the stars in the picture.
    /// - Parameter shift: How the stars should move, in pixels.
    /// - Returns: How far each axis has to turn in arcseconds, or nil when the calibration isn't usable.
    public func motion(for shift: Vector2) -> PerAxis<Double>? {
        guard isUsable else { return nil }
        let determinant = response.azimuth.cross(response.altitude)
        return PerAxis(
            azimuth: shift.cross(response.altitude) / determinant,
            altitude: response.azimuth.cross(shift) / determinant)
    }
}
