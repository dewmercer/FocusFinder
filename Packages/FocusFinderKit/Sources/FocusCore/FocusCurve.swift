// Packages/FocusFinderKit/Sources/FocusCore/FocusCurve.swift
//
// Purpose:
//   Finds the sharpest position of a focus motor from star sizes measured along the way.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// Star sizes at different focus positions.
///
/// Away from focus a star's size grows evenly with the distance, and near focus it levels off at the size that the
/// air allows. The square of the size is then a parabola, whose lowest point is the best focus.
public struct FocusCurve: Sendable {
    /// How many times larger than the smallest a star has to be to have clearly grown again.
    private static let clearGrowth = 1.15
    /// How many measurements in a row have to show that.
    private static let confirmations = 3

    /// The measurements in the order they were made.
    private var samples: [(position: Double, size: Double)] = []

    /// A curve without measurements.
    public init() {}

    /// Adds a measurement.
    /// - Parameters:
    ///   - position: The focus position.
    ///   - size: The star's half-flux radius there, in pixels. Valid range: above 0.
    public mutating func add(position: Double, size: Double) { samples.append((position, size)) }

    /// Whether the star has been at its smallest and has clearly grown since.
    public var hasPassedBest: Bool {
        guard let smallest = samples.dropLast(Self.confirmations).map(\.size).min() else { return false }
        return samples.suffix(Self.confirmations).allSatisfy { $0.size > Self.clearGrowth * smallest }
    }

    /// The sharpest position and the star's size there, or nil when the measurements don't lie on both sides of it.
    public var best: (position: Double, size: Double)? {
        guard let low = samples.map(\.position).min(), let high = samples.map(\.position).max(), high > low
        else { return nil }
        // Positions from -1 to 1 keep the sums well-behaved.
        let middle = (low + high) / 2
        let half = (high - low) / 2
        // Weighted least squares for size² = a·x² + b·x + c. The error of size² grows with size², hence the weight.
        var x = [Double](repeating: 0, count: 5)
        var y = [Double](repeating: 0, count: 3)
        for sample in samples {
            let square = sample.size * sample.size
            var term = 1 / (square * square)
            for power in 0..<5 {
                x[power] += term
                if power < 3 { y[power] += term * square }
                term *= (sample.position - middle) / half
            }
        }
        let determinant = Self.determinant([x[4], x[3], x[2]], [x[3], x[2], x[1]], [x[2], x[1], x[0]])
        guard determinant > 1e-12 * x[0] * x[0] * x[0] else { return nil }
        let a = Self.determinant([y[2], x[3], x[2]], [y[1], x[2], x[1]], [y[0], x[1], x[0]]) / determinant
        let b = Self.determinant([x[4], y[2], x[2]], [x[3], y[1], x[1]], [x[2], y[0], x[0]]) / determinant
        let c = Self.determinant([x[4], x[3], y[2]], [x[3], x[2], y[1]], [x[2], x[1], y[0]]) / determinant
        guard a > 0 else { return nil }
        let lowest = -b / (2 * a)
        guard abs(lowest) < 1 else { return nil }
        return (middle + lowest * half, max(c - b * b / (4 * a), 0).squareRoot())
    }

    /// The determinant of a 3×3 matrix.
    /// - Parameters:
    ///   - r: The first row; three numbers.
    ///   - s: The second row; three numbers.
    ///   - t: The third row; three numbers.
    /// - Returns: The determinant.
    private static func determinant(_ r: [Double], _ s: [Double], _ t: [Double]) -> Double {
        r[0] * (s[1] * t[2] - s[2] * t[1]) - r[1] * (s[0] * t[2] - s[2] * t[0]) + r[2] * (s[0] * t[1] - s[1] * t[0])
    }
}
