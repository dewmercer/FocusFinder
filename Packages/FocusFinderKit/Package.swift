// swift-tools-version: 6.0
// Packages/FocusFinderKit/Package.swift
//
// Purpose:
//   The Swift package with everything FocusFinder does apart from its window and ZWO's camera library.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import PackageDescription

/// The package.
let package = Package(
    name: "FocusFinderKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FocusCore", targets: ["FocusCore"]),
        .library(name: "HandControl", targets: ["HandControl"]),
        .library(name: "Simulation", targets: ["Simulation"]),
        .library(name: "Telescope", targets: ["Telescope"]),
        .executable(name: "hand-control-check", targets: ["HandControlCheck"]),
    ],
    targets: [
        .target(name: "FocusCore"),
        .target(name: "HandControl", dependencies: ["FocusCore"]),
        .target(name: "Simulation", dependencies: ["FocusCore", "HandControl"]),
        .target(name: "Telescope", dependencies: ["FocusCore", "HandControl", "Simulation"]),
        .executableTarget(name: "HandControlCheck", dependencies: ["HandControl"]),
        .testTarget(
            name: "FocusFinderKitTests", dependencies: ["FocusCore", "HandControl", "Simulation", "Telescope"]),
    ]
)
