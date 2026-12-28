// FocusFinder/ControlPanel.swift
//
// Purpose:
//   The controls beside the picture: connections, exposure, focus, calibration, finish directions and Stop.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import SwiftUI
import Telescope

/// The controls.
struct ControlPanel: View {
    /// The exposure times that the slider offers, in seconds; the camera's limits apply too. Longer ones would make
    /// centering slow.
    private static let exposures = AutoExposure.range.lowerBound...4.0

    /// The turns that the buttons for the simulated focus knob make.
    private static let knobTurns = [(name: "1/8 turn", size: 1.0 / 8), (name: "1/50 turn", size: 1.0 / 50)]

    /// The app's model.
    let model: AppModel

    /// The session that the controls work on.
    private var session: TelescopeSession { model.session }
    /// Whether nothing is going on.
    private var isIdle: Bool { session.activity == .idle }

    /// All controls, with Stop always visible at the bottom.
    var body: some View {
        VStack(spacing: 0) {
            Form {
                connections
                if session.cameraInfo != nil { exposure }
                focus
                centering
                if let simulation = model.simulation, !session.hasFocusMotor {
                    Section("Simulated knob") {
                        ForEach(Self.knobTurns, id: \.name) { turn in
                            HStack {
                                Button("\(turn.name) ↺") { simulation.turnKnob(-turn.size) }
                                Button("\(turn.name) ↻") { simulation.turnKnob(turn.size) }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            stopOrStart
        }
    }

    /// Stop, or Start after centering was stopped. Esc stops in both cases.
    private var stopOrStart: some View {
        let canResume = session.canResumeCentering
        return Button {
            if canResume { session.resumeCentering() } else { session.stop() }
        } label: {
            Text(canResume ? "START" : "STOP").font(.title2.bold()).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(canResume ? .green : .red)
        .controlSize(.large)
        .help(canResume ? "Goes on centering the star" : "Stops all motors (Esc)")
        .padding()
        .background {
            Button("Stop all motors") { session.stop() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    /// The camera and the hand control.
    @ViewBuilder private var connections: some View {
        @Bindable var session = session
        Section("Connections") {
            LabeledContent("Camera") { state(session.camera) }
            LabeledContent("Hand control") { state(session.mount) }
            if model.simulation == nil, model.ports.contains(where: { !$0.isLikelyHandControl }) {
                Picker("Port", selection: $session.settings.portPath) {
                    Text("Automatic").tag(String?.none)
                    ForEach(model.ports, id: \.path) { Text($0.name).tag(String?.some($0.path)) }
                }
            }
            if !session.camera.isConnected || !session.mount.isConnected {
                Button("Connect") { Task { await model.connect() } }
                    .disabled(session.camera == .connecting || session.mount == .connecting || model.isSwitching)
            }
        }
    }

    /// Exposure time and gain.
    @ViewBuilder private var exposure: some View {
        @Bindable var session = session
        if let info = session.cameraInfo {
            let times = info.exposureRange.clamped(to: Self.exposures)
            Section("Picture") {
                Toggle("Auto exposure", isOn: $session.settings.setsExposure)
                    .help("Keeps the star bright but not overexposed. Holds still while the mount moves.")
                LabeledContent("Exposure") { Text(Self.text(seconds: session.settings.exposure)).monospacedDigit() }
                // Each step of the slider multiplies the time, because it covers a wide range.
                Slider(
                    value: Binding {
                        log(min(max(session.settings.exposure, times.lowerBound), times.upperBound))
                    } set: {
                        session.settings.exposure = exp($0)
                    }, in: log(times.lowerBound)...log(times.upperBound)
                )
                .labelsHidden()
                .disabled(session.settings.setsExposure)
                .accessibilityLabel("Exposure")
                .accessibilityValue(Self.text(seconds: session.settings.exposure))
                LabeledContent("Gain") { Text("\(session.settings.gain)").monospacedDigit() }
                Slider(
                    value: Binding {
                        Double(session.settings.gain)
                    } set: {
                        session.settings.gain = Int($0)
                    }, in: Double(info.gainRange.lowerBound)...Double(max(info.gainRange.upperBound, 1))
                )
                .labelsHidden()
                .accessibilityLabel("Gain")
                if let limit = session.exposureLimit {
                    Text(limit == .tooBright ? "Too bright: lower the gain." : "Dim: focus first, or raise the gain.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Focusing, with the motor or by hand.
    private var focus: some View {
        Section("Focus") {
            if session.activity == .guiding {
                Button("Done") { session.trialDone() }
                    .disabled(!isTrial)
                    .help("Press this after the turn that the app asked for")
                Button("Finish") { session.stop() }
            } else {
                Button(session.hasFocusMotor ? "Focus with Motor" : "Focus by Hand") { session.focus() }
                    .disabled(!isIdle || !session.camera.isConnected)
            }
        }
    }

    /// Whether the app is waiting for the user to make a trial turn.
    private var isTrial: Bool {
        switch session.advice {
        case .trialTurn, .trialTooSmall: true
        default: false
        }
    }

    /// Calibrating, and the directions that centering ends in.
    @ViewBuilder private var centering: some View {
        @Bindable var session = session
        Section("Centering") {
            Button("Calibrate") { session.calibrate() }
                .disabled(!isIdle || !session.camera.isConnected || !session.mount.isConnected)
                .help("Learns how the mount moves the stars and how much backlash it has")
            if let calibration = session.calibration {
                LabeledContent("Backlash ↔ ↕") {
                    Text(
                        "\(Int(calibration.backlash.azimuth.rounded()))″, \(Int(calibration.backlash.altitude.rounded()))″"
                    )
                }
                LabeledContent("Calibrated") { Text(calibration.date, format: .dateTime.day().month().hour().minute()) }
            }
            Picker("Finish ↔", selection: $session.settings.finish.azimuth) {
                Text("Right").tag(Direction.positive)
                Text("Left").tag(Direction.negative)
            }
            .disabled(!isIdle)
            Picker("Finish ↕", selection: $session.settings.finish.altitude) {
                Text("Up").tag(Direction.positive)
                Text("Down").tag(Direction.negative)
            }
            .disabled(!isIdle)
        }
        .help("The last move goes in these directions of the hand control's arrow keys")
    }

    /// A connection's state in words.
    /// - Parameter connection: The state.
    /// - Returns: The text.
    private func state(_ connection: Connection) -> some View {
        switch connection {
        case .disconnected: Text("Not connected").foregroundStyle(.secondary)
        case .connecting: Text("Connecting…").foregroundStyle(.secondary)
        case .connected(let name): Text(name).foregroundStyle(.primary)
        }
    }

    /// An exposure time in words.
    /// - Parameter seconds: The time in seconds. Valid range: above 0.
    /// - Returns: The time in milliseconds, or in seconds from one second on.
    private static func text(seconds: Double) -> String {
        seconds < 1
            ? "\((seconds * 1000).formatted(.number.precision(.significantDigits(1...3)))) ms"
            : "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
    }
}
