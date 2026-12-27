// Packages/FocusFinderKit/Sources/Telescope/Equipment.swift
//
// Purpose:
//   What the app is connected to: real devices or the simulated telescope.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import HandControl
import Simulation

/// How to reach the camera and the hand control.
public struct Equipment: Sendable {
    /// Makes the camera, not yet opened.
    public let makeCamera: @Sendable () -> any Camera
    /// Opens the line to the hand control. Gets the path of the port that the user chose, or nil.
    public let openHandControl: @Sendable (String?) async throws -> any SerialTransport

    /// Equipment.
    /// - Parameters:
    ///   - makeCamera: Makes the camera, not yet opened.
    ///   - openHandControl: Opens the line to the hand control. Gets the path of the port that the user chose, or nil
    ///     to find it. Throws `HandControlError` when that fails.
    public init(
        makeCamera: @escaping @Sendable () -> any Camera,
        openHandControl: @escaping @Sendable (String?) async throws -> any SerialTransport
    ) {
        self.makeCamera = makeCamera
        self.openHandControl = openHandControl
    }

    /// A hand control on USB together with a camera.
    /// - Parameter makeCamera: Makes the camera, not yet opened.
    /// - Returns: The equipment.
    public static func usb(makeCamera: @escaping @Sendable () -> any Camera) -> Equipment {
        Equipment(makeCamera: makeCamera) { chosen in
            let ports = PortFinder.ports()
            // The chosen port may belong to an adapter that isn't plugged in today.
            let port = ports.first { $0.path == chosen } ?? ports.first(where: \.isLikelyHandControl)
            guard let port else { throw HandControlError.notFound }
            return try SerialPort(path: port.path)
        }
    }

    /// The simulated telescope.
    /// - Parameter telescope: The telescope.
    /// - Returns: The equipment.
    public static func simulated(_ telescope: SimulatedTelescope) -> Equipment {
        Equipment(makeCamera: { telescope.camera }, openHandControl: { _ in telescope.transport })
    }
}
