// FocusFinder/CameraView.swift
//
// Purpose:
//   Shows the camera's picture with the reticle and the chosen star, and takes clicks on stars.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import SwiftUI
import Telescope

/// The camera's picture.
struct CameraView: View {
    /// The radii of the reticle's circles, as fractions of the picture's shorter side.
    private static let circles = [0.04, 0.12, 0.3]

    /// The session that the picture comes from.
    let session: TelescopeSession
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
            flipsVertically: session.settings.flipsVertically)
        return ZStack {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .scaleEffect(x: geometry.flipsHorizontally ? -1 : 1, y: geometry.flipsVertically ? -1 : 1)
            Canvas { context, _ in
                if session.settings.showsReticle { drawReticle(context, geometry) }
                drawMark(context, geometry)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .local) { place in
            if let point = geometry.picturePoint(at: Vector2(x: place.x, y: place.y)) { session.click(at: point) }
        }
        .accessibilityLabel("Camera picture. Click a star to center it.")
    }

    /// Draws the reticle around the picture's center.
    /// - Parameters:
    ///   - context: Where to draw.
    ///   - geometry: Where the picture is shown.
    private func drawReticle(_ context: GraphicsContext, _ geometry: PictureGeometry) {
        let center = geometry.view * 0.5
        let shown = geometry.picture * geometry.scale
        let side = min(shown.x, shown.y)
        let gap = side * 0.012
        var path = Path()
        for sign in [-1.0, 1.0] {
            path.move(to: CGPoint(x: center.x + sign * gap, y: center.y))
            path.addLine(to: CGPoint(x: center.x + sign * shown.x / 2, y: center.y))
            path.move(to: CGPoint(x: center.x, y: center.y + sign * gap))
            path.addLine(to: CGPoint(x: center.x, y: center.y + sign * shown.y / 2))
        }
        for circle in Self.circles { path.addPath(ring(center, radius: circle * side)) }
        context.stroke(path, with: .color(.red.opacity(0.75)), lineWidth: 1)
    }

    /// Draws a ring around the chosen star.
    /// - Parameters:
    ///   - context: Where to draw.
    ///   - geometry: Where the picture is shown.
    private func drawMark(_ context: GraphicsContext, _ geometry: PictureGeometry) {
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
