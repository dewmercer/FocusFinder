// Packages/FocusFinderKit/Sources/FocusCore/GrayImage.swift
//
// Purpose:
//   A picture from the camera in 16-bit gray.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// A picture in 16-bit gray.
public struct GrayImage: Sendable {
    /// The width in pixels.
    public let width: Int
    /// The height in pixels.
    public let height: Int
    /// The brightness of each pixel, row by row from the top left; 65535 is the brightest.
    public let pixels: [UInt16]

    /// A picture from its pixels.
    /// - Parameters:
    ///   - width: The width in pixels. Valid range: 0 or more.
    ///   - height: The height in pixels. Valid range: 0 or more.
    ///   - pixels: The brightness of each pixel, row by row. There must be `width` × `height` of them.
    public init(width: Int, height: Int, pixels: [UInt16]) {
        precondition(width >= 0 && height >= 0 && pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Makes a smaller picture from a camera's raw frame by averaging blocks of pixels. With an even factor
    /// each block covers whole groups of color filters, so a color camera's frame comes out plain gray.
    /// - Parameters:
    ///   - raw16: The raw pixels, row by row. There must be at least `width` × `height` of them.
    ///   - width: The raw frame's width. Valid range: `factor` or more.
    ///   - height: The raw frame's height. Valid range: `factor` or more.
    ///   - factor: The width and height of a block. Valid range: 1 to 16.
    /// - Returns: The picture. Rows and columns that don't fill a block are dropped.
    public static func binned(
        raw16: UnsafeBufferPointer<UInt16>, width: Int, height: Int, factor: Int
    ) -> GrayImage {
        precondition((1...16).contains(factor) && raw16.count >= width * height)
        let columns = width / factor
        let rows = height / factor
        let count = UInt32(factor * factor)
        let pixels = [UInt16](unsafeUninitializedCapacity: columns * rows) { output, initialized in
            for row in 0..<rows {
                for column in 0..<columns {
                    var sum: UInt32 = 0
                    for dy in 0..<factor {
                        let start = (row * factor + dy) * width + column * factor
                        for dx in 0..<factor { sum &+= UInt32(raw16[start + dx]) }
                    }
                    output[row * columns + column] = UInt16(sum / count)
                }
            }
            initialized = columns * rows
        }
        return GrayImage(width: columns, height: rows, pixels: pixels)
    }
}
