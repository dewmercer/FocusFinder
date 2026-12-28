// FocusFinder/PowerWatcher.swift
//
// Purpose:
//   Holds up the Mac's sleep until the focus motor has been stopped.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import Foundation
import IOKit
import IOKit.pwr_mgt

/// Tells when the Mac is about to sleep, and lets it wait for a moment.
@MainActor final class PowerWatcher {
    /// IOKit's message that asks whether sleep is all right (`kIOMessageCanSystemSleep`, a macro in C).
    private static let canSleep: UInt32 = 0xE000_0270
    /// IOKit's message that sleep is coming (`kIOMessageSystemWillSleep`, a macro in C).
    private static let willSleep: UInt32 = 0xE000_0280

    /// The connection to the power management, or 0.
    private var connection: io_connect_t = 0
    /// What delivers the messages.
    private var port: IONotificationPortRef?
    /// The registration, or 0.
    private var notifier: io_object_t = 0
    /// Prepares for sleep.
    private let prepare: @MainActor () async -> Void

    /// Starts watching, for as long as the app runs.
    /// - Parameter prepare: Runs before the Mac sleeps. The Mac waits for it, but for 30 seconds at most.
    init(prepare: @escaping @MainActor () async -> Void) {
        self.prepare = prepare
        // The app keeps this object until it quits, so the callback may use an unretained pointer.
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        connection = IORegisterForSystemPower(
            pointer, &port,
            { pointer, _, message, argument in
                guard let pointer else { return }
                let notification = Int(bitPattern: argument)
                // The messages come on the main queue.
                MainActor.assumeIsolated {
                    Unmanaged<PowerWatcher>.fromOpaque(pointer).takeUnretainedValue().receive(message, notification)
                }
            }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, .main) }
    }

    /// Handles a message.
    /// - Parameters:
    ///   - message: The message's type.
    ///   - notification: Identifies the message in the answer.
    private func receive(_ message: UInt32, _ notification: Int) {
        switch message {
        case Self.canSleep: IOAllowPowerChange(connection, notification)
        case Self.willSleep:
            Task {
                await prepare()
                IOAllowPowerChange(connection, notification)
            }
        default: break
        }
    }
}
