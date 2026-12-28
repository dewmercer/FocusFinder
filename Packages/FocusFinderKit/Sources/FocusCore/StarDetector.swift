// Packages/FocusFinderKit/Sources/FocusCore/StarDetector.swift
//
// Purpose:
//   Finds the stars in a picture and measures where they are and how large.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// A star in a picture.
public struct Star: Sendable, Equatable {
    /// Where its light is centered, in pixels.
    public var position: Vector2
    /// The radius of the circle around `position` that holds half its light, in pixels. It is smallest when the
    /// star is in focus.
    public var halfFluxRadius: Double
    /// How many pixels wide the star is: the diameter of the circle that holds half of its light. Unlike the edge that
    /// the eye sees, it doesn't depend on the exposure. The smaller, the better the focus.
    public var width: Double { 2 * halfFluxRadius }
    /// All its light: the sum of its pixels above the background.
    public var flux: Double
    /// Its brightest pixel, as a fraction of the brightest that a picture can show. Valid range: 0 to 1.
    public var peak: Double
    /// Whether some of it is too bright for the camera.
    public var isSaturated: Bool
    /// Whether the picture's edge cuts it off, so that its position and size are not to be trusted.
    public var touchesEdge: Bool

    /// A measured star.
    /// - Parameters:
    ///   - position: Where its light is centered, in pixels.
    ///   - halfFluxRadius: The radius that holds half its light, in pixels. Valid range: 0 or more.
    ///   - flux: All its light. Valid range: above 0.
    ///   - peak: Its brightest pixel, as a fraction of the brightest possible. Valid range: 0 to 1.
    ///   - isSaturated: Whether some of it is too bright for the camera.
    ///   - touchesEdge: Whether the picture's edge cuts it off.
    public init(
        position: Vector2, halfFluxRadius: Double, flux: Double, peak: Double, isSaturated: Bool, touchesEdge: Bool
    ) {
        self.position = position
        self.halfFluxRadius = halfFluxRadius
        self.flux = flux
        self.peak = peak
        self.isSaturated = isSaturated
        self.touchesEdge = touchesEdge
    }
}

/// Finds and measures stars, both sharp ones and the wide rings of stars far out of focus.
///
/// It looks for bright areas in a coarse grid of cells, which evens out noise and keeps a dim ring in one
/// piece, and then measures each area on the full picture.
public enum StarDetector {
    /// The width and height of a grid cell in pixels.
    private static let cellSize = 4
    /// How far above the background a cell has to be, as a multiple of the noise between cells.
    private static let threshold = 5.0
    /// The least a cell has to be above the background, for pictures with next to no noise.
    private static let minimumContrast = 16.0
    /// The smallest half-flux radius of a real star, in pixels. A hot pixel is smaller.
    private static let smallestRadius = 0.7
    /// The brightness from which a pixel counts as too bright for the camera.
    private static let saturation: UInt16 = 65000
    /// The width of the rings in which light is added up to find the half-flux radius, in pixels.
    private static let ringWidth = 0.25

    /// The picture reduced to cells.
    private struct Grid {
        /// The number of cells across and down.
        let columns: Int, rows: Int
        /// The mean brightness of each cell, row by row.
        let means: [Double]
        /// The typical brightness between the stars, and the brightness from which a cell belongs to a star.
        let background: Double, limit: Double

        /// The cells next to a cell, diagonals included.
        /// - Parameter index: The cell's index in `means`.
        /// - Returns: The indices of its neighbors in the grid.
        func neighbors(of index: Int) -> [Int] {
            let column = index % columns
            let row = index / columns
            var result: [Int] = []
            result.reserveCapacity(8)
            for y in max(row - 1, 0)...min(row + 1, rows - 1) {
                for x in max(column - 1, 0)...min(column + 1, columns - 1) where x != column || y != row {
                    result.append(y * columns + x)
                }
            }
            return result
        }
    }

    /// Finds the stars in a picture.
    /// - Parameter image: The picture.
    /// - Returns: The stars, the one with the most light first; empty when there are none.
    public static func stars(in image: GrayImage) -> [Star] {
        guard let grid = grid(of: image) else { return [] }
        var isTaken = [Bool](repeating: false, count: grid.means.count)
        var stars: [Star] = []
        for start in grid.means.indices where grid.means[start] > grid.limit && !isTaken[start] {
            var area = [start]
            isTaken[start] = true
            var next = 0
            while next < area.count {
                for cell in grid.neighbors(of: area[next]) where !isTaken[cell] && grid.means[cell] > grid.limit {
                    isTaken[cell] = true
                    area.append(cell)
                }
                next += 1
            }
            if let star = measure(area, grid: grid, image: image) { stars.append(star) }
        }
        return stars.sorted { $0.flux > $1.flux }
    }

    /// The star closest to a point.
    /// - Parameters:
    ///   - point: The point.
    ///   - stars: The stars to choose from.
    ///   - distance: How far away the star may be, in pixels. Valid range: 0 or more.
    /// - Returns: The closest star, or nil when none is near enough.
    public static func nearest(to point: Vector2, in stars: [Star], within distance: Double) -> Star? {
        stars.map { (star: $0, distance: ($0.position - point).length) }
            .filter { $0.distance <= distance }
            .min { $0.distance < $1.distance }?.star
    }

    /// Reduces a picture to cells and works out what counts as bright.
    /// - Parameter image: The picture.
    /// - Returns: The grid, or nil when the picture is smaller than a cell.
    private static func grid(of image: GrayImage) -> Grid? {
        let columns = image.width / cellSize
        let rows = image.height / cellSize
        guard columns > 0, rows > 0 else { return nil }
        var means = [Double](repeating: 0, count: columns * rows)
        image.pixels.withUnsafeBufferPointer { pixels in
            for row in 0..<rows {
                for column in 0..<columns {
                    var sum = 0
                    for dy in 0..<cellSize {
                        let start = (row * cellSize + dy) * image.width + column * cellSize
                        for dx in 0..<cellSize { sum &+= Int(pixels[start + dx]) }
                    }
                    means[row * columns + column] = Double(sum) / Double(cellSize * cellSize)
                }
            }
        }
        let background = median(means)
        // For normally distributed noise, the standard deviation is 1.4826 times the median deviation.
        let noise = 1.4826 * median(means.map { abs($0 - background) })
        let limit = background + max(threshold * noise, minimumContrast)
        return Grid(columns: columns, rows: rows, means: means, background: background, limit: limit)
    }

    /// The middle value.
    /// - Parameter values: The values; at least one.
    /// - Returns: The value that half of them are below.
    private static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    /// Measures the star in a bright area.
    /// - Parameters:
    ///   - area: The indices of the area's cells.
    ///   - grid: The grid the cells are in.
    ///   - image: The picture.
    /// - Returns: The star, or nil when the area is a hot pixel or noise.
    private static func measure(_ area: [Int], grid: Grid, image: GrayImage) -> Star? {
        // One cell more all around, for the star's faint rim, but nothing that belongs to another star.
        var cells = Set(area)
        for cell in area {
            for neighbor in grid.neighbors(of: cell) where grid.means[neighbor] <= grid.limit { cells.insert(neighbor) }
        }
        var flux = 0.0
        var moment = Vector2.zero
        var peak: UInt16 = 0
        forEachPixel(in: cells, grid: grid, image: image) { x, y, value in
            let light = Double(value) - grid.background
            flux += light
            moment += Vector2(x: x, y: y) * light
            peak = max(peak, value)
        }
        guard flux > 0 else { return nil }
        let position = moment * (1 / flux)

        var rings: [Double] = []
        forEachPixel(in: cells, grid: grid, image: image) { x, y, value in
            let ring = Int((Vector2(x: x, y: y) - position).length / ringWidth)
            if ring >= rings.count { rings.append(contentsOf: repeatElement(0, count: ring + 1 - rings.count)) }
            rings[ring] += Double(value) - grid.background
        }
        let radius = halfFluxRadius(rings: rings, flux: flux)
        guard radius >= smallestRadius else { return nil }

        let touchesEdge = area.contains { cell in
            let column = cell % grid.columns
            let row = cell / grid.columns
            return column == 0 || row == 0 || column == grid.columns - 1 || row == grid.rows - 1
        }
        return Star(
            position: position, halfFluxRadius: radius, flux: flux, peak: Double(peak) / Double(UInt16.max),
            isSaturated: peak >= saturation, touchesEdge: touchesEdge
        )
    }

    /// The radius that holds half of a star's light.
    /// - Parameters:
    ///   - rings: The light in each ring of `ringWidth` around the star's middle, from the inside out.
    ///   - flux: The light in all rings together. Valid range: above 0.
    /// - Returns: The radius in pixels.
    private static func halfFluxRadius(rings: [Double], flux: Double) -> Double {
        var sum = 0.0
        for (index, light) in rings.enumerated() {
            if light > 0, sum + light >= flux / 2 {
                return (Double(index) + (flux / 2 - sum) / light) * ringWidth
            }
            sum += light
        }
        return Double(rings.count) * ringWidth
    }

    /// Goes through the pixels of some cells.
    /// - Parameters:
    ///   - cells: The indices of the cells.
    ///   - grid: The grid the cells are in.
    ///   - image: The picture.
    ///   - body: Gets each pixel's column, row and brightness.
    private static func forEachPixel(
        in cells: Set<Int>, grid: Grid, image: GrayImage, _ body: (Double, Double, UInt16) -> Void
    ) {
        image.pixels.withUnsafeBufferPointer { pixels in
            for cell in cells {
                let left = cell % grid.columns * cellSize
                let top = cell / grid.columns * cellSize
                for y in top..<(top + cellSize) {
                    for x in left..<(left + cellSize) { body(Double(x), Double(y), pixels[y * image.width + x]) }
                }
            }
        }
    }
}
