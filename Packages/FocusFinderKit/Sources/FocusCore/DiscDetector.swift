// Packages/FocusFinderKit/Sources/FocusCore/DiscDetector.swift
//
// Purpose:
//   Finds the rim of the Moon, the Sun or a planet in a picture and measures how sharp it is.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation

/// The Moon, the Sun or a planet in a picture.
public struct Disc: Sendable, Equatable {
    /// Its middle in pixels. It may be far outside the picture, and is then only roughly known.
    public var center: Vector2
    /// Its radius in pixels.
    public var radius: Double
    /// How far the brightness takes to fall from the disc to the sky, in pixels. The smaller, the better the focus.
    public var edgeWidth: Double
    /// Whether it is too bright for the camera, so that the width is not to be trusted.
    public var isSaturated: Bool
    /// The places on the rim where the edge was measured, in pixels, in the order of their angle.
    public var rim: [Vector2]

    /// A measured disc.
    /// - Parameters:
    ///   - center: Its middle in pixels.
    ///   - radius: Its radius in pixels. Valid range: above 0.
    ///   - edgeWidth: How far the brightness takes to fall to the sky's, in pixels. Valid range: above 0.
    ///   - isSaturated: Whether it is too bright for the camera.
    ///   - rim: The places where the edge was measured.
    public init(center: Vector2, radius: Double, edgeWidth: Double, isSaturated: Bool, rim: [Vector2]) {
        self.center = center
        self.radius = radius
        self.edgeWidth = edgeWidth
        self.isSaturated = isSaturated
        self.rim = rim
    }
}

/// Finds and measures the rim of a disc, also when only a part of it is in the picture.
///
/// It fits a circle to the border between bright and dark, and looks at the brightness across it in many places. The
/// edge's width is the disc's brightness divided by the steepest fall: unlike the distance between two levels of
/// brightness, it isn't misled by the Sun, which gets darker toward its rim.
public enum DiscDetector {
    /// The width and height of a grid cell in pixels.
    private static let cellSize = 4
    /// The brightness from which a disc counts as too bright for the camera, as a fraction of the brightest possible.
    private static let saturation = 0.99
    /// The least a disc has to be brighter than the sky, as a fraction of the brightest possible.
    private static let minimumContrast = 0.03
    /// The brightness of the border, as a fraction of the way from the sky to the brightest place.
    private static let border = 0.25
    /// How far from the rim the brightness is looked at, as a fraction of the picture's shorter side, and at most how
    /// far inside, as a fraction of the disc's radius.
    private static let depth = (picture: 0.157, disc: 0.6)
    /// The largest radius of a disc, as a multiple of the picture's shorter side. A larger one is a straight line.
    private static let largestRadius = 3.0
    /// The smallest radius of a disc in pixels.
    private static let smallestRadius = 15.0
    /// The fewest cells that a border consists of.
    private static let fewestCells = 16
    /// How many circles through three places are tried.
    private static let trials = 300
    /// How many borders are looked at, when the first ones turn out not to be a rim.
    private static let candidates = 3
    /// The length of the rim that is measured in one piece, in pixels, and the fewest pieces of a whole circle.
    private static let sector = (length: 50.0, fewest: 24)
    /// The fewest pieces that have to be in the picture.
    private static let fewestSectors = 4
    /// The step between places across the rim, in pixels.
    private static let step = 0.5
    /// The smoothing across the rim, as a standard deviation in steps.
    private static let smoothing = 2.0
    /// How bright the sky beside the rim may be, as a fraction of the way to the brightest place.
    private static let darkSky = 0.15
    /// Pieces of the rim dimmer than this fraction of the brightest one are on the night side.
    private static let daySide = 0.4
    /// How far apart the edge may be in neighboring pieces, in pixels. On a rim they line up; on the line between day and
    /// night, or at a dark plain of the Moon, they don't.
    private static let largestJump = 6.0

    /// A circle.
    private struct Circle {
        /// Its middle in pixels.
        var center: Vector2
        /// Its radius in pixels.
        var radius: Double

        /// How far a point is from the circle's line, in pixels.
        /// - Parameter point: The point.
        /// - Returns: The distance.
        func distance(to point: Vector2) -> Double { abs((point - center).length - radius) }
    }

    /// The picture reduced to cells.
    private struct Grid {
        /// The number of cells across and down.
        let columns: Int, rows: Int
        /// The brightness of each cell and its neighbors together, row by row.
        let means: [Double]
        /// The brightness of the sky and of the brightest cell.
        let sky: Double, brightest: Double
    }

    /// One piece of the rim.
    private struct Sector {
        /// How far the brightness takes to fall, in pixels.
        let width: Double
        /// The brightness of the disc above the sky's.
        let top: Double
        /// How far outside the circle the brightness falls to half, in pixels.
        let place: Double
        /// Where the piece's edge is seen, in pixels.
        let point: Vector2
    }

    /// Looks for a disc in a picture.
    /// - Parameter image: The picture.
    /// - Returns: The disc, or nil when no bright rim is in the picture, and the brightness of the picture's brightest
    ///   place, as a fraction of the brightest possible.
    public static func look(at image: GrayImage) -> (disc: Disc?, brightest: Double) {
        guard let grid = grid(of: image) else { return (nil, 0) }
        let full = Double(UInt16.max)
        let brightest = grid.brightest / full
        guard grid.brightest - grid.sky > minimumContrast * full else { return (nil, brightest) }
        var points = borderPoints(grid)
        for _ in 0..<candidates {
            guard let circle = circle(through: points, image: image) else { break }
            if let disc = measure(circle, grid: grid, image: image) {
                return (
                    Disc(
                        center: circle.center, radius: circle.radius, edgeWidth: disc.width,
                        isSaturated: brightest >= saturation, rim: disc.rim), brightest
                )
            }
            points.removeAll { circle.distance(to: $0) < 2 * tolerance(circle.radius) }
        }
        return (nil, brightest)
    }

    /// Reduces a picture to cells.
    /// - Parameter image: The picture.
    /// - Returns: The grid, or nil when the picture is too small.
    private static func grid(of image: GrayImage) -> Grid? {
        let columns = image.width / cellSize
        let rows = image.height / cellSize
        guard columns > 2, rows > 2 else { return nil }
        var cells = [Double](repeating: 0, count: columns * rows)
        image.pixels.withUnsafeBufferPointer { pixels in
            for row in 0..<rows {
                for column in 0..<columns {
                    var sum = 0
                    for dy in 0..<cellSize {
                        let start = (row * cellSize + dy) * image.width + column * cellSize
                        for dx in 0..<cellSize { sum &+= Int(pixels[start + dx]) }
                    }
                    cells[row * columns + column] = Double(sum) / Double(cellSize * cellSize)
                }
            }
        }
        // The mean with the neighbors evens out noise and hot pixels. At the picture's edge the edge counts again.
        var means = cells
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = 0.0
                for y in row - 1...row + 1 {
                    let start = min(max(y, 0), rows - 1) * columns
                    for x in column - 1...column + 1 { sum += cells[start + min(max(x, 0), columns - 1)] }
                }
                means[row * columns + column] = sum / 9
            }
        }
        let sorted = means.sorted()
        return Grid(
            columns: columns, rows: rows, means: means, sky: sorted[sorted.count / 200],
            brightest: sorted[sorted.count - 1])
    }

    /// The places where bright and dark meet.
    /// - Parameter grid: The picture's grid.
    /// - Returns: The places in pixels.
    private static func borderPoints(_ grid: Grid) -> [Vector2] {
        let limit = grid.sky + border * (grid.brightest - grid.sky)
        var points: [Vector2] = []
        /// Adds the place between two neighboring cells where the limit is crossed, if it is.
        /// - Parameters:
        ///   - column: The first cell's column.
        ///   - row: The first cell's row.
        ///   - dx: 1 for the neighbor on the right, else 0.
        ///   - dy: 1 for the neighbor below, else 0.
        func add(_ column: Int, _ row: Int, _ dx: Int, _ dy: Int) {
            guard column + dx < grid.columns, row + dy < grid.rows else { return }
            let first = grid.means[row * grid.columns + column]
            let second = grid.means[(row + dy) * grid.columns + column + dx]
            guard (first > limit) != (second > limit) else { return }
            let part = (limit - first) / (second - first)
            let place = Vector2(x: Double(column) + part * Double(dx), y: Double(row) + part * Double(dy))
            let half = Double(cellSize - 1) / 2
            points.append(place * Double(cellSize) + Vector2(x: half, y: half))
        }
        for row in 0..<grid.rows {
            for column in 0..<grid.columns {
                add(column, row, 1, 0)
                add(column, row, 0, 1)
            }
        }
        return points
    }

    /// How far from a circle its border may be, in pixels.
    /// - Parameter radius: The circle's radius.
    /// - Returns: The distance.
    private static func tolerance(_ radius: Double) -> Double { min(max(0.05 * radius, 3), 8) }

    /// The circle that most of the border lies on.
    /// - Parameters:
    ///   - points: The places of the border.
    ///   - image: The picture.
    /// - Returns: The circle, or nil when there is none.
    private static func circle(through points: [Vector2], image: GrayImage) -> Circle? {
        guard points.count >= fewestCells else { return nil }
        let radii = smallestRadius...max(largestRadius * Double(min(image.width, image.height)), smallestRadius)
        // The same random numbers each time, so that the same picture always gives the same result.
        var seed: UInt64 = 1
        /// A random place of the border.
        /// - Returns: The place.
        func random() -> Vector2 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return points[Int((seed >> 33) % UInt64(points.count))]
        }
        var best: (circle: Circle, count: Int)?
        for _ in 0..<trials {
            guard let circle = fit([random(), random(), random()]), radii.contains(circle.radius) else { continue }
            let limit = tolerance(circle.radius)
            let count = points.reduce(0) { $0 + (circle.distance(to: $1) < limit ? 1 : 0) }
            if count > best?.count ?? 0 { best = (circle, count) }
        }
        guard let best, best.count >= fewestCells else { return nil }
        let limit = tolerance(best.circle.radius)
        guard let circle = fit(points.filter { best.circle.distance(to: $0) < limit }), radii.contains(circle.radius)
        else { return nil }
        return circle
    }

    /// Fits a circle to points by least squares.
    /// - Parameter points: The points, at least one.
    /// - Returns: The circle, or nil when the points are on a line.
    private static func fit(_ points: [Vector2]) -> Circle? {
        // Relative to their middle, the sums of x and y are 0, and two equations for the circle's middle remain.
        let middle = points.reduce(Vector2.zero, +) * (1 / Double(points.count))
        var (xx, xy, yy, xz, yz, z) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        for point in points {
            let place = point - middle
            let square = place.x * place.x + place.y * place.y
            xx += place.x * place.x
            xy += place.x * place.y
            yy += place.y * place.y
            xz += place.x * square
            yz += place.y * square
            z += square
        }
        let determinant = xx * yy - xy * xy
        guard determinant > 1e-9 * (xx + yy) * (xx + yy) else { return nil }
        let center = Vector2(x: (xz * yy - yz * xy) / (2 * determinant), y: (yz * xx - xz * xy) / (2 * determinant))
        let radius = (center.x * center.x + center.y * center.y + z / Double(points.count)).squareRoot()
        return Circle(center: center + middle, radius: radius)
    }

    /// Measures the edge along a circle.
    /// - Parameters:
    ///   - circle: The circle.
    ///   - grid: The picture's grid.
    ///   - image: The picture.
    /// - Returns: The edge's width and the places where it was measured, or nil when the circle isn't a bright rim.
    private static func measure(_ circle: Circle, grid: Grid, image: GrayImage) -> (width: Double, rim: [Vector2])? {
        let outside = depth.picture * Double(min(image.width, image.height))
        let inside = min(outside, depth.disc * circle.radius)
        let count = max(Int(2 * .pi * circle.radius / sector.length), sector.fewest)
        /// The pieces, with the numbers of those that are measured.
        var sectors: [(number: Int, sector: Sector)] = []
        for number in 0..<count {
            let angles = (number: number, count: count)
            if let sector = measure(angles, circle, from: -inside, to: outside, grid: grid, image: image) {
                sectors.append((number, sector))
            }
        }
        let brightest = sectors.map(\.sector.top).max() ?? 0
        sectors.removeAll { $0.sector.top < daySide * brightest }
        guard sectors.count >= fewestSectors else { return nil }
        let jumps = zip(sectors, sectors.dropFirst()).filter { $1.number == $0.number + 1 }
            .map { abs($1.sector.place - $0.sector.place) }.sorted()
        guard jumps.count >= fewestSectors - 1,
            jumps[jumps.count * 3 / 4] <= largestJump
        else { return nil }
        // The line between day and night only ever makes an edge look wider, so a low value counts.
        let widths = sectors.map(\.sector.width).sorted()
        return (widths[widths.count / 4], sectors.map(\.sector.point))
    }

    /// Measures one piece of the rim.
    /// - Parameters:
    ///   - angles: The piece's number, and into how many the circle is divided.
    ///   - circle: The circle.
    ///   - start: How far outside the circle to begin, in pixels; negative for inside.
    ///   - end: How far outside to end. Valid range: above `start`.
    ///   - grid: The picture's grid.
    ///   - image: The picture.
    /// - Returns: The piece, or nil when it isn't entirely in the picture or no dark sky is beside it.
    private static func measure(
        _ angles: (number: Int, count: Int), _ circle: Circle, from start: Double, to end: Double, grid: Grid,
        image: GrayImage
    ) -> Sector? {
        let size = 2 * .pi / Double(angles.count)
        let lines = min(max(Int(circle.radius * size / 2), 8), 25)
        let steps = Int((end - start) / step)
        /// The direction of a line across the rim.
        /// - Parameter part: Its place in the piece. Valid range: 0 to 1.
        /// - Returns: The direction, with a length of 1.
        func direction(_ part: Double) -> Vector2 {
            let angle = (Double(angles.number) + part) * size
            return Vector2(x: cos(angle), y: sin(angle))
        }
        let right = Double(image.width - 1)
        let bottom = Double(image.height - 1)
        let directions = (0..<lines).map { direction((Double($0) + 0.5) / Double(lines)) }
        let isInside = directions.allSatisfy { direction in
            [start, end].allSatisfy {
                let place = circle.center + direction * (circle.radius + $0)
                return place.x >= 0 && place.x < right && place.y >= 0 && place.y < bottom
            }
        }
        guard isInside else { return nil }

        var profile = [Double](repeating: 0, count: steps)
        image.pixels.withUnsafeBufferPointer { pixels in
            for direction in directions {
                for index in 0..<steps {
                    let place = circle.center + direction * (circle.radius + start + Double(index) * step)
                    let (column, row) = (Int(place.x), Int(place.y))
                    let (x, y) = (place.x - Double(column), place.y - Double(row))
                    let first = row * image.width + column
                    let upper = Double(pixels[first]) * (1 - x) + Double(pixels[first + 1]) * x
                    let next = first + image.width
                    let lower = Double(pixels[next]) * (1 - x) + Double(pixels[next + 1]) * x
                    profile[index] += (upper * (1 - y) + lower * y) / Double(lines)
                }
            }
        }
        profile = smoothed(profile)
        guard steps > 20 else { return nil }
        let dark = profile.suffix(20).reduce(0, +) / 20 - grid.sky
        guard dark < darkSky * (grid.brightest - grid.sky) else { return nil }
        var steepest = 0.0
        for index in 1..<steps - 1 {
            steepest = max(steepest, (profile[index - 1] - profile[index + 1]) / (2 * step))
        }
        let top = (profile.max() ?? 0) - grid.sky
        // Otherwise it is empty sky or the night side.
        guard steepest > 0, top > border * (grid.brightest - grid.sky) else { return nil }
        /// Where the brightness falls below a level for the last time.
        /// - Parameter part: The level, as a fraction of the way from the sky to the brightest place of the piece.
        /// - Returns: How far outside the circle that is, in pixels.
        func place(_ part: Double) -> Double {
            start + Double(profile.lastIndex { $0 > grid.sky + part * top } ?? 0) * step
        }
        // The steepest place would do in focus, but the ring of a star out of focus makes two of them.
        return Sector(
            width: top / steepest, top: top, place: place(0.5),
            point: circle.center + direction(0.5) * (circle.radius + place(border)))
    }

    /// Evens out noise.
    /// - Parameter values: The values, at least one.
    /// - Returns: The means of neighboring values, those at the ends counting on beyond them.
    private static func smoothed(_ values: [Double]) -> [Double] {
        let reach = Int(4 * smoothing)
        let weights = (-reach...reach).map { exp(-Double($0 * $0) / (2 * smoothing * smoothing)) }
        let total = weights.reduce(0, +)
        return values.indices.map { index in
            weights.indices.reduce(0) { sum, other in
                sum + weights[other] * values[min(max(index + other - reach, 0), values.count - 1)]
            } / total
        }
    }
}
