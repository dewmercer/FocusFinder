// Packages/FocusFinderKit/Sources/Telescope/DiscWatcher.swift
//
// Purpose:
//   Measures the edge of the Moon, the Sun or a planet from picture to picture.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore

/// Something whose size shows how good the focus is.
public protocol SizeSource: Sendable {
    /// Measures the size in pictures begun from now on.
    /// - Parameter count: How many pictures to combine. Valid range: 1 or more.
    /// - Returns: The size in pixels: smallest in focus, and growing evenly far from it.
    /// - Throws: `TelescopeError` when it can't be measured, `CameraError`, or `CancellationError`.
    func size(frames count: Int) async throws -> Double
}

/// Measures a disc's edge. There is only one disc in a picture, so it needn't be told which one, and the disc may drift.
public struct DiscWatcher: SizeSource {
    /// How many pictures without the disc are put up with, for a passing cloud or a bump.
    private static let allowedMisses = 3
    /// How many overexposed pictures are put up with, while the automatic exposure adapts.
    private static let allowedOverexposures = 15
    /// Where the pictures come from.
    private let frames: any FrameSource
    /// The clock that the pictures are timed with.
    private let clock: any TelescopeClock

    /// A watcher.
    /// - Parameters:
    ///   - frames: Where the pictures come from.
    ///   - clock: The clock that they are timed with.
    public init(frames: any FrameSource, clock: any TelescopeClock) {
        self.frames = frames
        self.clock = clock
    }

    /// Measures the disc's edge in pictures begun from now on.
    /// - Parameter count: How many pictures to combine. Valid range: 1 or more.
    /// - Returns: Half the edge's width in pixels, the middle one of all pictures. Half, because a star's size is a
    ///   radius too.
    /// - Throws: `TelescopeError.discLost` when no rim is in the picture, `.discOverexposed`, `CameraError`, or
    ///   `CancellationError`.
    public func size(frames count: Int) async throws -> Double {
        var sizes: [Double] = []
        var misses = 0
        var overexposures = 0
        while sizes.count < count {
            try Task.checkCancellation()
            let frame = try await frames.frame(startingAfter: clock.now)
            guard let disc = await Self.disc(in: frame.image) else {
                misses += 1
                if misses > Self.allowedMisses { throw TelescopeError.discLost }
                continue
            }
            if disc.isSaturated {
                overexposures += 1
                if overexposures > Self.allowedOverexposures { throw TelescopeError.discOverexposed }
            } else {
                sizes.append(disc.edgeWidth / 2)
            }
        }
        return sizes.sorted()[sizes.count / 2]
    }

    /// Finds the disc without holding up anybody else.
    /// - Parameter image: The picture.
    /// - Returns: The disc, or nil when no rim is in the picture.
    @concurrent nonisolated private static func disc(in image: GrayImage) async -> Disc? {
        DiscDetector.look(at: image).disc
    }
}
