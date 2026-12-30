// FocusFinder/FocusFinderApp.swift
//
// Purpose:
//   The app: its windows and menus, and stopping the focus motor before quitting or sleeping.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import SwiftUI
import Telescope

/// The app.
@main struct FocusFinderApp: App {
    /// The identifier of the window about the app.
    static let aboutWindow = "about"

    /// Handles quitting and holds the model.
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    /// Opens windows.
    @Environment(\.openWindow) private var openWindow

    /// The windows and menus.
    var body: some Scene {
        Window("FocusFinder", id: "main") {
            MainView(model: delegate.model)
                .frame(minWidth: 900, minHeight: 620)
                .task { await delegate.model.connect() }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About FocusFinder") { openWindow(id: Self.aboutWindow) }
            }
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Telescope") {
                Toggle(
                    "Use Simulated Telescope",
                    isOn: Binding {
                        delegate.model.simulation != nil
                    } set: { simulated in
                        Task { await delegate.model.use(simulated: simulated) }
                    }
                )
                .disabled(delegate.model.isSwitching)
                Picker(
                    "Simulated Sky",
                    selection: Binding {
                        delegate.model.sky
                    } set: { sky in
                        Task { await delegate.model.show(sky) }
                    }
                ) {
                    ForEach(SimulatedSky.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .disabled(delegate.model.isSwitching || delegate.model.simulation == nil)
            }
        }
        Window("About FocusFinder", id: Self.aboutWindow) { AboutView() }
            .windowResizability(.contentSize)
    }
}

/// Stops the focus motor before the app quits or the Mac sleeps.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    /// What the windows show.
    let model = AppModel()
    /// Holds up sleep until the motor stands still.
    private var powerWatcher: PowerWatcher?

    /// Starts watching for sleep.
    /// - Parameter notification: Not used.
    func applicationDidFinishLaunching(_ notification: Notification) {
        powerWatcher = PowerWatcher { [model] in _ = await model.session.shutDown() }
    }

    /// Quits when the window is closed, because without it the user couldn't stop the motor.
    /// - Parameter sender: Not used.
    /// - Returns: True.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Stops the focus motor and then quits.
    /// - Parameter sender: The application.
    /// - Returns: That the answer comes later.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            if await !model.session.shutDown() {
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = "The focus motor may still be moving"
                alert.informativeText =
                    "It didn't confirm the stop. Stop it with the hand control, or switch off its power."
                alert.runModal()
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
