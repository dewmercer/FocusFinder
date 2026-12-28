// Packages/FocusFinderKit/Sources/FocusCore/AutoExposure.swift
//
// Purpose:
//   Chooses the exposure time so that a star is bright but not overexposed.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// Chooses the exposure time from picture to picture. The gain stays as the user set it.
///
/// A star's brightest pixel decides, not all its light: that pixel is the first to be overexposed.
public struct AutoExposure: Sendable {
    /// Why the exposure time alone can't make the picture better.
    public enum Limit: Sendable, Equatable {
        /// Too dim even with the longest time.
        case tooDim
        /// Too bright even with the shortest time.
        case tooBright
    }

    /// The exposure times to choose from, in seconds; the camera's limits apply too. Longer ones would make
    /// centering slow.
    public static let range = 0.0001...1.0

    /// How bright a star's brightest pixel is made, as a fraction of the brightest possible.
    private static let goal = 0.5
    /// How bright it may be without a change. Wide, because the air makes stars twinkle.
    private static let accepted = 0.3...0.75
    /// From this brightness on a star counts as overexposed, so that its real brightness is unknown.
    private static let overexposed = 0.99
    /// How bright an empty sky may be without a change, and how bright it is made when it is darker.
    private static let sky = (accepted: 0.1...0.75, goal: 0.3)
    /// The most that the time is multiplied or divided by at once.
    private static let largestStep = 4.0
    /// How many pictures decide. Odd, so that a single flare or miss changes nothing.
    private static let pictures = 3

    /// Why the exposure time alone can't make the picture better; nil when it can or needn't.
    public private(set) var limit: Limit?
    /// By how much each of the latest pictures asks to multiply the time.
    private var factors: [Double] = []
    /// The exposure of those pictures.
    private var exposure: Exposure?

    /// Starts without any pictures.
    public init() {}

    /// Looks at a picture and decides whether to change the time.
    /// - Parameters:
    ///   - exposure: The exposure that the picture was taken with.
    ///   - star: The star's brightest pixel, as a fraction of the brightest possible; nil when there is no star.
    ///     Valid range: 0 to 1.
    ///   - sky: The brightness between the stars, as such a fraction. Valid range: 0 to 1.
    ///   - range: The times to choose from, in seconds.
    /// - Returns: The new time in seconds, or nil to leave it as it is.
    public mutating func seconds(
        after exposure: Exposure, star: Double?, sky: Double, range: ClosedRange<Double>
    ) -> Double? {
        if exposure != self.exposure { factors = [] }
        self.exposure = exposure
        factors.append(star.map(Self.factor(star:)) ?? Self.factor(sky: sky))
        guard factors.count >= Self.pictures else { return nil }
        let factor = factors.sorted()[factors.count / 2]
        factors.removeFirst()

        let seconds = min(max(exposure.seconds * factor, range.lowerBound), range.upperBound)
        if seconds != exposure.seconds {
            limit = nil
            return seconds
        }
        limit = factor == 1 ? nil : factor > 1 ? .tooDim : .tooBright
        return nil
    }

    /// The brightness between the stars.
    /// - Parameter image: The picture.
    /// - Returns: The middle brightness of a sample of its pixels, as a fraction of the brightest possible.
    public static func sky(of image: GrayImage) -> Double {
        /// How many pixels are looked at, more or less. A prime number, so that they don't line up in columns.
        let count = 1009
        let sample = stride(from: 0, to: image.pixels.count, by: max(image.pixels.count / count, 1))
            .map { image.pixels[$0] }.sorted()
        return sample.isEmpty ? 0 : Double(sample[sample.count / 2]) / Double(UInt16.max)
    }

    /// By how much a star asks to multiply the time.
    /// - Parameter peak: Its brightest pixel. Valid range: 0 to 1.
    /// - Returns: The factor; 1 when the star is as it should be.
    private static func factor(star peak: Double) -> Double {
        if accepted.contains(peak) { return 1 }
        return peak >= overexposed ? 1 / largestStep : limited(goal / max(peak, .leastNonzeroMagnitude))
    }

    /// By how much a picture without stars asks to multiply the time.
    /// - Parameter brightness: The sky's brightness. Valid range: 0 to 1.
    /// - Returns: The factor; 1 when the sky is as it should be.
    private static func factor(sky brightness: Double) -> Double {
        if sky.accepted.contains(brightness) { return 1 }
        return brightness >= overexposed
            ? 1 / largestStep : limited(sky.goal / max(brightness, .leastNonzeroMagnitude))
    }

    /// Keeps a factor within the largest step.
    /// - Parameter factor: The factor. Valid range: above 0.
    /// - Returns: The factor, limited.
    private static func limited(_ factor: Double) -> Double { min(max(factor, 1 / largestStep), largestStep) }
}
