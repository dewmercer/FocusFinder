// FocusFinder/MainView.swift
//
// Purpose:
//   The main window: the picture with its switches, the message line and the controls.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import SwiftUI
import Telescope

/// The main window's content.
struct MainView: View {
    /// How many times the picture can be enlarged.
    private static let zooms = [1, 2, 4, 8]

    /// The app's model.
    let model: AppModel
    /// How many times the picture is enlarged. Not saved: a star is found most easily in the whole picture.
    @State private var zoom = 1

    /// The picture on the left, the controls on the right, the message below.
    var body: some View {
        @Bindable var session = model.session
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                CameraView(session: session, zoom: Double(zoom))
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    if session.activity != .idle { ProgressView().controlSize(.small) }
                    Text(session.message)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("message")
                    Picker("Zoom", selection: $zoom) {
                        ForEach(Self.zooms, id: \.self) { Text(verbatim: "\($0)×") }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help("Enlarges the middle of the picture")
                    Toggle("Reticle", isOn: $session.settings.showsReticle)
                    Toggle("Flip ↔", isOn: $session.settings.flipsHorizontally)
                        .accessibilityLabel("Flip horizontally")
                    Toggle("Flip ↕", isOn: $session.settings.flipsVertically)
                        .accessibilityLabel("Flip vertically")
                }
                .padding(12)
            }
            Divider()
            ControlPanel(model: model).frame(width: 290)
        }
    }
}
