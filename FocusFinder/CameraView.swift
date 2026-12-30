// FocusFinder/CameraView.swift
//
// Purpose:
//   Shows the camera's picture with the reticle and the chosen star or disc, and takes clicks on them.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import SwiftUI
import Telescope

/// The camera's picture.
struct CameraView: View {
    /// The radius of the reticle's circle, as a fraction of the picture's shorter side.
    private static let circle = 0.04

    /// Places on a disc's rim further apart than this aren't connected by a line, in picture pixels. Neighbors are about
    /// 50 apart.
    private static let rimGap = 75.0

    /// The session that the picture comes from.
    let session: TelescopeSession
    /// How many times larger the picture is shown, around its center. Valid range: 1 or more.
    let zoom: Double
    /// The latest picture, ready to be drawn.
    @State private var image: CGImage?

    /// The picture, or what is missing, on black.
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let image {
                    picture(image, in: proxy.size)
                } else {
                    ContentUnavailableView(
                        "No Picture", systemImage: "camera", description: Text("Connect a ZWO camera."))
                }
                if session.activity == .guiding { advice }
                if image != nil, let width = session.width { size(width) }
            }
        }
        .clipped()
        .task(id: session.frame?.startTime) {
            // Without a camera the last picture would only mislead.
            guard let frame = session.frame, session.camera.isConnected else {
                image = nil
                return
            }
            image = await PictureRenderer.image(from: frame.image)
        }
        .onChange(of: session.camera.isConnected) { _, isConnected in if !isConnected { image = nil } }
    }

    /// The picture with what is drawn over it.
    /// - Parameters:
    ///   - image: The picture.
    ///   - size: The view's size.
    /// - Returns: The view.
    private func picture(_ image: CGImage, in size: CGSize) -> some View {
        let geometry = PictureGeometry(
            picture: Vector2(x: Double(image.width), y: Double(image.height)),
            view: Vector2(x: size.width, y: size.height), flipsHorizontally: session.settings.flipsHorizontally,
            flipsVertically: session.settings.flipsVertically, zoom: zoom)
        return ZStack {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .scaleEffect(x: geometry.flipsHorizontally ? -zoom : zoom, y: geometry.flipsVertically ? -zoom : zoom)
            Canvas { context, _ in
                if session.settings.showsReticle { drawReticle(context, geometry) }
                drawMark(context, geometry)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .local) { place in
            if let point = geometry.picturePoint(at: Vector2(x: place.x, y: place.y)) { session.click(at: point) }
        }
        .accessibilityLabel("Camera picture. Click a star or a disc to focus on it.")
    }

    /// Draws the reticle: a cross through the picture's center with a circle around it.
    /// - Parameters:
    ///   - context: Where to draw.
    ///   - geometry: Where the picture is shown.
    private func drawReticle(_ context: GraphicsContext, _ geometry: PictureGeometry) {
        let center = geometry.view * 0.5
        let shown = geometry.picture * geometry.scale
        var path = ring(center, radius: Self.circle * min(shown.x, shown.y))
        path.move(to: CGPoint(x: center.x - shown.x / 2, y: center.y))
        path.addLine(to: CGPoint(x: center.x + shown.x / 2, y: center.y))
        path.move(to: CGPoint(x: center.x, y: center.y - shown.y / 2))
        path.addLine(to: CGPoint(x: center.x, y: center.y + shown.y / 2))
        context.stroke(path, with: .color(.red.opacity(0.75)), lineWidth: 1)
    }

    /// Draws a ring around the chosen star, or a line along the rim of the chosen disc.
    /// - Parameters:
    ///   - context: Where to draw.
    ///   - geometry: Where the picture is shown.
    private func drawMark(_ context: GraphicsContext, _ geometry: PictureGeometry) {
        if let disc = session.chosenDisc {
            var path = Path()
            for (index, point) in disc.rim.enumerated() {
                let place = geometry.viewPoint(of: point)
                let end = CGPoint(x: place.x, y: place.y)
                // The rim may leave the picture and come back: then the places aren't neighbors.
                let isNeighbor = index > 0 && (point - disc.rim[index - 1]).length < Self.rimGap
                if isNeighbor { path.addLine(to: end) } else { path.move(to: end) }
            }
            context.stroke(path, with: .color(.green), lineWidth: 1.5)
        }
        guard let star = session.chosenStar else { return }
        let radius = (1.6 * star.halfFluxRadius + 3) * geometry.scale + 6
        context.stroke(
            ring(geometry.viewPoint(of: star.position), radius: radius), with: .color(.green), lineWidth: 1.5)
    }

    /// A circle.
    /// - Parameters:
    ///   - center: Its center in the view.
    ///   - radius: Its radius in points.
    /// - Returns: Its path.
    private func ring(_ center: Vector2, radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
    }

    /// The chosen star's size or the width of the chosen disc's edge, large enough to read from the telescope.
    /// - Parameter width: Its width in pixels. Valid range: 0 or more.
    /// - Returns: The view, in the picture's lower left corner.
    private func size(_ width: Double) -> some View {
        Text(TelescopeSession.text(pixels: width))
            .font(.system(size: 34, weight: .bold).monospacedDigit())
            .foregroundStyle(.green)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: .rect(cornerRadius: 10))
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .allowsHitTesting(false)
            .accessibilityLabel(session.settings.target == .star ? "Star size" : "Edge width")
            .accessibilityValue(TelescopeSession.text(pixels: width))
    }

    /// What to do with the focus knob, large enough to read from the telescope.
    private var advice: some View {
        HStack(spacing: 20) {
            if let symbol { Image(systemName: symbol).font(.system(size: 64, weight: .bold)) }
            Text(session.message).font(.largeTitle.bold())
        }
        .foregroundStyle(session.advice == .inFocus ? .green : .white)
        .padding(20)
        .background(.black.opacity(0.6), in: .rect(cornerRadius: 14))
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }

    /// The symbol that goes with the advice, or nil.
    private var symbol: String? {
        switch session.advice {
        case .trialTurn(_, let way), .turn(_, let way):
            way == .clockwise ? "arrow.clockwise" : "arrow.counterclockwise"
        case .trialTooSmall: "arrow.clockwise"
        case .inFocus: "checkmark.circle"
        case nil: nil
        }
    }
}
