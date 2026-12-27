// FocusFinder/AboutView.swift
//
// Purpose:
//   The window about the app, with credit to the software and documentation of others.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import SwiftUI

/// The window about the app.
struct AboutView: View {
    /// Something in the app that others made.
    private struct Credit: Identifiable {
        /// Its name.
        let name: String
        /// What the app uses it for, and under which terms.
        let text: String
        /// Where to find it.
        let website: String
        /// The name and extension of its license in the app, or nil.
        var license: (name: String, type: String)?

        /// The name identifies it.
        var id: String { name }
    }

    /// Everything in the app that others made.
    private static let credits = [
        Credit(
            name: "ZWO ASI Camera SDK", text: "Drives the camera. Copyright (c) 2015, ZWO Company. MIT-style license.",
            website: "https://www.zwoastro.com", license: ("LICENSE", "txt")),
        Credit(
            name: "libusb",
            text: """
                Lets ZWO's library talk to the camera. Copyright (c) 2001 Johannes Erdfelt, (c) 2007-2009 Daniel Drake \
                and the other libusb authors. GNU Lesser General Public License 2.1. It is unmodified and a separate \
                library inside the app that you can replace.
                """,
            website: "https://github.com/libusb/libusb/releases/tag/v1.0.30", license: ("COPYING", "")),
        Credit(
            name: "INDI",
            text:
                "The hand control's commands for the motors were learned from its Celestron driver. No code was taken.",
            website: "https://github.com/indilib/indi"),
    ]

    /// The app's version, such as "Version 0.1.0 (1)".
    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    /// Name, version, and the credits.
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading) {
                    Text("FocusFinder").font(.title.bold())
                    Text(version).foregroundStyle(.secondary)
                    Text("Copyright © 2026 David Mercer. MIT License.").foregroundStyle(.secondary)
                }
            }
            Text("Helps to focus and align Celestron SCTs. Not affiliated with Celestron or ZWO.")
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(Self.credits) { credit in
                VStack(alignment: .leading, spacing: 4) {
                    Text(credit.name).font(.headline)
                    Text(credit.text).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        if let url = URL(string: credit.website) { Link("Website", destination: url) }
                        if let license = credit.license,
                            let url = Bundle.main.url(forResource: license.name, withExtension: license.type)
                        {
                            Button("License") { NSWorkspace.shared.open(url) }.buttonStyle(.link)
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 480)
    }
}
