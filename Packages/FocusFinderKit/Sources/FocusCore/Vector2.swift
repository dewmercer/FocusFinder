// Packages/FocusFinderKit/Sources/FocusCore/Vector2.swift
//
// Purpose:
//   A point or a movement in the picture.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// A point or a movement in the picture, in pixels. x grows to the right and y grows downward.
public struct Vector2: Hashable, Codable, Sendable {
    /// The horizontal part.
    public var x: Double
    /// The vertical part.
    public var y: Double

    /// No movement, or the picture's top left corner.
    public static let zero = Vector2(x: 0, y: 0)

    /// A point or a movement.
    /// - Parameters:
    ///   - x: The horizontal part.
    ///   - y: The vertical part.
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// The distance from zero.
    public var length: Double { (x * x + y * y).squareRoot() }

    /// How far another vector is from being parallel to this one.
    /// - Parameter other: The other vector.
    /// - Returns: The product of both lengths and the sine of the angle between them.
    public func cross(_ other: Vector2) -> Double { x * other.y - y * other.x }

    /// Adds two vectors.
    /// - Parameters:
    ///   - a: The first.
    ///   - b: The second.
    /// - Returns: Their sum.
    public static func + (a: Vector2, b: Vector2) -> Vector2 { Vector2(x: a.x + b.x, y: a.y + b.y) }

    /// Adds a vector to another in place.
    /// - Parameters:
    ///   - a: The vector to change.
    ///   - b: The vector to add.
    public static func += (a: inout Vector2, b: Vector2) {
        a.x += b.x
        a.y += b.y
    }

    /// The way from one point to another.
    /// - Parameters:
    ///   - a: The end.
    ///   - b: The start.
    /// - Returns: The difference.
    public static func - (a: Vector2, b: Vector2) -> Vector2 { Vector2(x: a.x - b.x, y: a.y - b.y) }

    /// Makes a vector longer or shorter.
    /// - Parameters:
    ///   - vector: The vector.
    ///   - factor: How many times longer.
    /// - Returns: The scaled vector.
    public static func * (vector: Vector2, factor: Double) -> Vector2 {
        Vector2(x: vector.x * factor, y: vector.y * factor)
    }
}
