// FocusFinder/PictureRenderer.swift
//
// Purpose:
//   Turns the camera's 16-bit pictures into ones that show faint stars on a screen.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import CoreGraphics
import FocusCore
import Foundation

/// Prepares pictures for the screen.
enum PictureRenderer {
    /// Every how many pixels one is looked at to find the sky's brightness. A prime number, to avoid patterns.
    private static let stride = 101
    /// How many times brighter than the sky's noise a pixel is at least shown white.
    private static let contrast = 60.0

    /// Makes a picture with the sky nearly black and faint stars visible.
    /// - Parameter picture: The camera's picture.
    /// - Returns: The picture for the screen, or nil when it is empty.
    @concurrent static func image(from picture: GrayImage) async -> CGImage? {
        guard picture.width > 0, picture.height > 0 else { return nil }
        let samples = Swift.stride(from: 0, to: picture.pixels.count, by: stride).map { picture.pixels[$0] }.sorted()
        let sky = Double(samples[samples.count / 2])
        // In a normal distribution 16% of the values are more than one standard deviation below the middle.
        let noise = max(sky - Double(samples[samples.count * 16 / 100]), 1)
        let brightest = Double(picture.pixels.max() ?? 0)
        let black = sky - noise
        let range = max(contrast * noise, (brightest - sky) * 0.3)
        let table = (0...Int(UInt16.max)).map { value in
            UInt8(min(max((Double(value) - black) / range, 0), 1).squareRoot() * 255)
        }
        let data = Data(picture.pixels.map { table[Int($0)] })
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 8,
            bytesPerRow: picture.width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent)
    }
}
