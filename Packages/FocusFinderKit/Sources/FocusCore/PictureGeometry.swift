// Packages/FocusFinderKit/Sources/FocusCore/PictureGeometry.swift
//
// Purpose:
//   Where the picture is shown in the window, and which pixel a click hits.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

/// Fits a picture into a view, mirrored and enlarged if wanted, and converts between places in both.
///
/// A place in the picture is given in pixels, with (0, 0) in the middle of the top left pixel.
public struct PictureGeometry: Sendable, Equatable {
    /// The picture's size in pixels.
    public let picture: Vector2
    /// The view's size in points.
    public let view: Vector2
    /// Whether the picture is shown mirrored left to right.
    public let flipsHorizontally: Bool
    /// Whether the picture is shown upside down.
    public let flipsVertically: Bool
    /// How many times larger the picture is shown than it would fit into the view, around its center.
    public let zoom: Double

    /// A picture in a view.
    /// - Parameters:
    ///   - picture: The picture's size in pixels. Valid range: above 0.
    ///   - view: The view's size in points. Valid range: 0 or more.
    ///   - flipsHorizontally: Whether the picture is shown mirrored left to right.
    ///   - flipsVertically: Whether the picture is shown upside down.
    ///   - zoom: How many times larger it is shown than it would fit into the view. Valid range: 1 or more.
    public init(
        picture: Vector2, view: Vector2, flipsHorizontally: Bool, flipsVertically: Bool, zoom: Double = 1
    ) {
        self.picture = picture
        self.view = view
        self.flipsHorizontally = flipsHorizontally
        self.flipsVertically = flipsVertically
        self.zoom = zoom
    }

    /// How many points a pixel is wide; 0 when the view has no size.
    public var scale: Double { min(view.x / picture.x, view.y / picture.y) * zoom }

    /// The top left corner of the shown picture in the view; outside of the view when the zoom makes it larger.
    public var origin: Vector2 { (view - picture * scale) * 0.5 }

    /// Where a place in the picture is shown.
    /// - Parameter point: The place in pixels.
    /// - Returns: The place in the view, in points.
    public func viewPoint(of point: Vector2) -> Vector2 {
        origin + flipped(point + Vector2(x: 0.5, y: 0.5)) * scale
    }

    /// Which place in the picture is shown at a place in the view.
    /// - Parameter point: The place in the view, in points.
    /// - Returns: The place in pixels, or nil beside the picture.
    public func picturePoint(at point: Vector2) -> Vector2? {
        guard scale > 0 else { return nil }
        let inside = (point - origin) * (1 / scale)
        guard inside.x >= 0, inside.y >= 0, inside.x <= picture.x, inside.y <= picture.y else { return nil }
        return flipped(inside) - Vector2(x: 0.5, y: 0.5)
    }

    /// Mirrors a place as the picture is mirrored. Doing it twice changes nothing.
    /// - Parameter point: The place, from the picture's corner, in pixels.
    /// - Returns: The mirrored place.
    private func flipped(_ point: Vector2) -> Vector2 {
        Vector2(
            x: flipsHorizontally ? picture.x - point.x : point.x, y: flipsVertically ? picture.y - point.y : point.y)
    }
}
