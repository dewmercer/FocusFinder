// Packages/FocusFinderKit/Sources/Telescope/TelescopeSession.swift
//
// Purpose:
//   Ties camera, mount and focus together: what the app's window shows and its buttons do.
//
// Copyright (c) 2026 David Mercer
// SPDX-License-Identifier: MIT

import FocusCore
import Foundation
import HandControl
import Observation

/// The state of a connection.
public enum Connection: Sendable, Equatable {
    /// Not connected.
    case disconnected
    /// Being connected.
    case connecting
    /// Connected, with the device's name.
    case connected(String)

    /// Whether the device can be used.
    public var isConnected: Bool { if case .connected = self { true } else { false } }
}

/// What the app is doing.
public enum Activity: Sendable, Equatable {
    /// Nothing but showing pictures.
    case idle
    /// Measuring how the mount moves the stars.
    case calibrating
    /// Bringing a star to the center.
    case centering
    /// Focusing with the motor.
    case focusing
    /// Telling the user how to turn the focus knob.
    case guiding
}

/// The app's connection to the telescope.
@MainActor @Observable public final class TelescopeSession {
    /// How far from a star a click still counts as on it, as a fraction of the picture's shorter side.
    private static let clickRadius = 0.06
    /// How far from the center a star may end up: at least this many pixels, or this fraction of the shorter side.
    private static let tolerance = (pixels: 3.0, fraction: 0.005)
    /// How far the chosen star may be from where it was, as a fraction of the picture's shorter side.
    private static let markRadius = 0.1
    /// After how many pictures without it the chosen star's mark disappears.
    private static let allowedMisses = 10
    /// How long after the last press of Stop centering can go on, in seconds. Long enough that nobody who presses
    /// Stop repeatedly starts the motors again.
    private static let resumeDelay = 1.0

    /// The latest picture, or nil before the first.
    public private(set) var frame: Frame?
    /// The stars in the latest picture, the brightest first.
    public private(set) var stars: [Star] = []
    /// The star that is being worked with, or nil.
    public private(set) var chosenStar: Star?
    /// The camera's state.
    public private(set) var camera = Connection.disconnected
    /// The hand control's state.
    public private(set) var mount = Connection.disconnected
    /// What the camera can do, or nil before it was connected.
    public private(set) var cameraInfo: CameraInfo?
    /// Whether there is a focus motor.
    public private(set) var hasFocusMotor = false
    /// What the app is doing.
    public private(set) var activity = Activity.idle
    /// One line for the user: what the app is doing or what went wrong.
    public private(set) var message = "Connect the camera and the hand control."
    /// Why the automatic exposure can't make the picture better, or nil.
    public private(set) var exposureLimit: AutoExposure.Limit?
    /// How to turn the focus knob, while the app guides the user.
    public private(set) var advice: KnobGuide.Advice?
    /// The settings; changes take effect at once and are saved.
    public var settings: SessionSettings { didSet { if settings != oldValue { settings.save(to: defaults) } } }

    /// What can be connected.
    private let equipment: Equipment
    /// Where the settings are saved.
    private let defaults: UserDefaults
    /// The clock of moves and pictures.
    private let clock: any TelescopeClock
    /// The hand control while it is connected.
    private var handControl: HandControl?
    /// Moves the mount; stays after the connection is lost, because it knows whether a motor may still be running.
    private var mover: MountMover?
    /// Watches the star while the camera is connected.
    private var watcher: StarWatcher?
    /// Where the watcher last saw the star when a picture was shown, in pixels; nil before it did.
    private var lastWatched: Vector2?
    /// Reads the camera.
    private var cameraLoop: Task<Void, Never>?
    /// Connects the devices.
    private var connecting: Task<Void, Never>?
    /// Calibrates, centers or focuses.
    private var operation: Task<Void, Never>?
    /// Guides the user's hand while focusing.
    private var guide: KnobGuide?
    /// Chooses the exposure time.
    private var autoExposure = AutoExposure()
    /// Whether centering is what the user stopped last.
    private var wasCentering = false
    /// Whether the user stopped centering, has let go of Stop for a while, and hasn't started anything since.
    private var isCenteringStopped = false
    /// Counts what the user stopped and started, to notice when something came in between.
    private var turns = 0
    /// How many pictures in a row were without the chosen star.
    private var misses = 0

    /// The latest calibration, or nil before the first.
    public var calibration: MountCalibration? { settings.calibration }
    /// The shorter side of the picture in pixels; 0 before the first picture.
    private var shorterSide: Double { frame.map { Double(min($0.image.width, $0.image.height)) } ?? 0 }

    /// A session that isn't connected yet.
    /// - Parameters:
    ///   - equipment: What can be connected.
    ///   - settings: Where settings are saved.
    ///   - clock: The clock of moves and pictures. The camera has to use the same one.
    public init(equipment: Equipment, settings: UserDefaults, clock: any TelescopeClock) {
        self.equipment = equipment
        self.clock = clock
        defaults = settings
        self.settings = SessionSettings(from: settings)
    }

    // MARK: Connecting

    /// Connects the camera and the hand control, whichever isn't connected. Problems are told in `message`.
    public func connect() async {
        if let connecting { return await connecting.value }
        let task = Task {
            var problems: [String] = []
            if !camera.isConnected { problems.append(contentsOf: await connectCamera()) }
            if !mount.isConnected { problems.append(contentsOf: await connectMount()) }
            if activity == .idle { message = problems.isEmpty ? nextStep : problems.joined(separator: "\n") }
        }
        connecting = task
        await task.value
        connecting = nil
    }

    /// Stops everything and disconnects, before the app quits or the Mac sleeps.
    /// - Returns: Whether the mount is known to stand still.
    public func shutDown() async -> Bool {
        await connecting?.value
        operation?.cancel()
        await operation?.value
        var isStopped = true
        if let mover, await !mover.mayBeMoving.isEmpty { isStopped = await mover.stopAll() }
        await handControl?.close()
        handControl = nil
        mount = .disconnected
        cameraLoop?.cancel()
        await cameraLoop?.value
        cameraLoop = nil
        message =
            isStopped ? "Disconnected. Press Connect to go on." : TelescopeError.stopNotConfirmed.localizedDescription
        return isStopped
    }

    /// Connects the camera and starts reading it.
    /// - Returns: The problems, for the user; empty when it worked.
    private func connectCamera() async -> [String] {
        camera = .connecting
        let device = equipment.makeCamera()
        do {
            let info = try await device.open()
            cameraInfo = info
            let hub = FrameHub()
            watcher = StarWatcher(frames: hub, clock: clock)
            cameraLoop = Task { await read(device, hub: hub, info: info) }
            camera = .connected(info.name)
            return []
        } catch {
            camera = .disconnected
            return [error.localizedDescription]
        }
    }

    /// Connects the hand control.
    /// - Returns: The problems, for the user; empty when it worked.
    private func connectMount() async -> [String] {
        mount = .connecting
        do {
            let control = HandControl(transport: try await equipment.openHandControl(settings.portPath))
            do {
                let info = try await control.connect()
                let mayBeMoving = await mover?.mayBeMoving.isEmpty == false
                let mover = MountMover(handControl: control, clock: clock)
                // The connection was lost during a move: now it can be ended.
                if mayBeMoving, await !mover.stopAll() { throw TelescopeError.stopNotConfirmed }
                hasFocusMotor = try await control.focuser() != nil
                self.mover = mover
                handControl = control
                mount = .connected("NexStar+ \(info.version)")
                return []
            } catch {
                await control.close()
                throw error
            }
        } catch {
            mount = .disconnected
            return [error.localizedDescription]
        }
    }

    /// Reads the camera until it is unplugged or the session ends.
    /// - Parameters:
    ///   - device: The camera, opened.
    ///   - hub: Gets the pictures.
    ///   - info: The camera's limits.
    private func read(_ device: any Camera, hub: FrameHub, info: CameraInfo) async {
        var applied: (seconds: Double, gain: Int)?
        do {
            while true {
                let seconds = min(max(settings.exposure, info.exposureRange.lowerBound), info.exposureRange.upperBound)
                let gain = min(max(settings.gain, info.gainRange.lowerBound), info.gainRange.upperBound)
                if applied?.seconds != seconds || applied?.gain != gain {
                    try await device.setExposure(seconds: seconds, gain: gain)
                    applied = (seconds, gain)
                }
                let frame = try await device.nextFrame()
                await hub.publish(frame)
                let stars = await Self.stars(in: frame.image)
                try Task.checkCancellation()
                await show(frame, stars)
                adjustExposure(after: frame, info: info)
            }
        } catch {
            await hub.finish(error)
            await device.close()
            camera = .disconnected
            watcher = nil
            if !(error is CancellationError) { message = error.localizedDescription }
        }
    }

    /// Finds the stars without holding up the window.
    /// - Parameter image: The picture.
    /// - Returns: The stars, the brightest first.
    @concurrent nonisolated private static func stars(in image: GrayImage) async -> [Star] {
        StarDetector.stars(in: image)
    }

    /// Shows a picture and keeps the mark on the chosen star.
    /// - Parameters:
    ///   - frame: The picture.
    ///   - stars: The stars in it.
    private func show(_ frame: Frame, _ stars: [Star]) async {
        // While the mount moves, the watcher doesn't look: then the mark follows the star from picture to picture.
        var expected = chosenStar?.position
        if activity != .idle, let watched = await watcher?.position, watched != lastWatched || expected == nil {
            expected = watched
            lastWatched = watched
        }
        self.frame = frame
        self.stars = stars
        guard let expected else { return }
        if let star = StarDetector.nearest(to: expected, in: stars, within: Self.markRadius * shorterSide) {
            chosenStar = star
            misses = 0
        } else {
            misses += 1
            if misses > Self.allowedMisses { chosenStar = nil }
        }
    }

    /// Chooses the exposure time for the next pictures, if the user leaves that to the app.
    /// - Parameters:
    ///   - frame: The latest picture, already shown.
    ///   - info: The camera's limits.
    private func adjustExposure(after frame: Frame, info: CameraInfo) {
        guard settings.setsExposure else {
            autoExposure = AutoExposure()
            exposureLimit = nil
            return
        }
        var star = chosenStar
        switch activity {
        case .calibrating, .centering:
            // Moves are timed by the pictures, and a star doesn't get brighter by moving.
            autoExposure = AutoExposure()
            return
        case .focusing, .guiding:
            // Without the star there is nothing to go by.
            guard star != nil, misses == 0 else { return }
        case .idle:
            guard misses == 0 || star == nil else { return }
            star = star ?? stars.first { !$0.touchesEdge } ?? stars.first
        }
        let range = AutoExposure.range.clamped(to: info.exposureRange)
        let sky = AutoExposure.sky(of: frame.image)
        if let seconds = autoExposure.seconds(after: frame.exposure, star: star?.peak, sky: sky, range: range) {
            settings.exposure = seconds
        }
        if exposureLimit != autoExposure.limit { exposureLimit = autoExposure.limit }
    }

    // MARK: Working

    /// Chooses the star at a place in the picture and centers it.
    /// - Parameter position: The place in unflipped picture pixels.
    public func click(at position: Vector2) {
        guard activity == .idle, let frame else { return }
        guard let star = StarDetector.nearest(to: position, in: stars, within: Self.clickRadius * shorterSide) else {
            message = "No star there. Click on a star."
            return
        }
        chosenStar = star
        misses = 0
        center(star, exposure: frame.exposure)
    }

    /// Brings a star to the center, or says what is missing for that.
    /// - Parameters:
    ///   - star: The star, as in the latest picture.
    ///   - exposure: That picture's exposure.
    private func center(_ star: Star, exposure: Exposure) {
        guard let mover, let watcher, mount.isConnected else {
            message = "Connect the hand control to center the star."
            return
        }
        guard let calibration else {
            message = "Calibrate first, then click the star again."
            return
        }
        let finish = settings.finish
        let tolerance = max(Self.tolerance.pixels, Self.tolerance.fraction * shorterSide)
        start(.centering, "Centering the star…") {
            await watcher.follow(star, exposure: exposure)
            try await Centerer(mover: mover, watcher: watcher, calibration: calibration)
                .center(finish: finish, tolerance: tolerance)
            return "Centered. During an alignment, press Align on the hand control now."
        }
    }

    /// Measures how the mount moves the stars and its backlash.
    public func calibrate() {
        guard activity == .idle else { return }
        guard let mover, let watcher, mount.isConnected else {
            message = "Connect the camera and the hand control to calibrate."
            return
        }
        start(.calibrating, "Calibrating…") {
            let calibration = try await Calibrator(mover: mover, watcher: watcher).run { await self.tell($0) }
            self.settings.calibration = calibration
            let backlash = Axis.allCases.map { Int(calibration.backlash[$0].rounded()) }
            return
                "Calibrated. Backlash: \(backlash[0])″ left-right, \(backlash[1])″ up-down. Click a star to center it."
        }
    }

    /// Focuses with the motor, or guides the user's hand when there is none.
    public func focus() {
        guard activity == .idle else { return }
        guard let watcher, let frame else {
            message = "Connect the camera to focus."
            return
        }
        let star = chosenStar
        /// Follows the star that the user chose, or else the one nearest the center.
        /// - Throws: `TelescopeError.noStar`, `CameraError`, or `CancellationError`.
        @Sendable func follow() async throws {
            if let star {
                await watcher.follow(star, exposure: frame.exposure)
            } else {
                try await watcher.followStarNearestCenter()
            }
        }
        if let handControl, hasFocusMotor, mount.isConnected {
            let clock = clock
            start(.focusing, "Focusing…") {
                try await follow()
                let size = try await AutoFocuser(handControl: handControl, watcher: watcher, clock: clock)
                    .run { await self.tell($0) }
                return "In focus. Star size: \(size.formatted(.number.precision(.fractionLength(1)))) pixels."
            }
        } else {
            start(.guiding, "Looking at the star…") {
                try await follow()
                return try await self.guideHand(watcher)
            }
        }
    }

    /// Tells the guide that the user has made the trial turn.
    public func trialDone() {
        guide?.trialDone()
        showAdvice()
    }

    /// Whether centering was stopped and can go on: the star is still there, and the motors stand still for sure.
    public var canResumeCentering: Bool {
        isCenteringStopped && activity == .idle && chosenStar != nil && mount.isConnected && camera.isConnected
    }

    /// Goes on with the centering that was stopped, with the same star.
    public func resumeCentering() {
        guard canResumeCentering, let chosenStar, let frame else { return }
        center(chosenStar, exposure: frame.exposure)
    }

    /// Stops whatever is moving.
    public func stop() {
        let operation = activity == .idle ? nil : operation
        // Pressing Stop again puts off going on, but doesn't rule it out.
        wasCentering = activity == .centering || (activity == .idle && wasCentering)
        isCenteringStopped = false
        turns += 1
        let turn = turns
        operation?.cancel()
        guard let mover, let handControl, mount.isConnected else { return }
        let stopsFocuser = hasFocusMotor
        Task {
            let isStopped = await mover.stopAll()
            if stopsFocuser { _ = await AutoFocuser.stop(handControl) }
            await operation?.value
            // A cancelled operation has already said how it ended.
            if !isStopped {
                message = TelescopeError.stopNotConfirmed.localizedDescription
            } else if operation == nil {
                message = "Stopped."
            }
            guard isStopped, wasCentering, turn == turns, let watcher else { return }
            let star = try? await watcher.findAgain()
            guard turn == turns else { return }
            chosenStar = star
            misses = 0
            guard (try? await clock.sleep(Self.resumeDelay)) != nil, turn == turns else { return }
            isCenteringStopped = true
        }
    }

    /// Starts something that takes a while.
    /// - Parameters:
    ///   - activity: What it is.
    ///   - message: What the user is told at the start.
    ///   - body: Does it and returns what the user is told at the end.
    private func start(_ activity: Activity, _ message: String, _ body: @escaping () async throws -> String) {
        turns += 1
        wasCentering = false
        isCenteringStopped = false
        self.activity = activity
        self.message = message
        operation = Task {
            // Keeps macOS from slowing the app down in the background: moves are timed.
            let assertion = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Working with the telescope")
            defer { ProcessInfo.processInfo.endActivity(assertion) }
            do {
                self.message = try await body()
            } catch is CancellationError {
                self.message = advice == .inFocus ? "In focus." : "Stopped."
            } catch {
                self.message = error.localizedDescription
                if error as? HandControlError == .disconnected || error as? TelescopeError == .stopNotConfirmed {
                    mount = .disconnected
                }
            }
            guide = nil
            advice = nil
            self.activity = .idle
        }
    }

    /// Guides the user's hand until the task is cancelled.
    /// - Parameter watcher: Watches the star.
    /// - Returns: Never.
    /// - Throws: `TelescopeError.starLost`, `CameraError`, or `CancellationError`.
    private func guideHand(_ watcher: StarWatcher) async throws -> String {
        guide = KnobGuide(sizePerTurn: settings.sizePerTurn)
        while true {
            let size = try await watcher.measure(frames: 1).size
            try Task.checkCancellation()
            guide?.observe(size: size)
            showAdvice()
        }
    }

    /// Shows what the guide advises.
    private func showAdvice() {
        guard let guide else { return }
        settings.sizePerTurn = guide.sizePerTurn
        advice = guide.advice
        message = Self.text(guide.advice)
    }

    /// Shows a line while something is going on.
    /// - Parameter text: The line.
    private func tell(_ text: String) { message = text }

    /// What the user can do next, once connected.
    private var nextStep: String {
        calibration == nil
            ? "Bring a star into the picture, then press Calibrate." : "Click a star to center it."
    }

    /// Advice in words.
    /// - Parameter advice: The advice.
    /// - Returns: One line for the user.
    private static func text(_ advice: KnobGuide.Advice) -> String {
        switch advice {
        case .trialTurn(let turns, let way): "Turn the focus knob \(text(turns)) \(text(way)), then press Done."
        case .trialTooSmall: "The star hardly changed. Turn the knob by the same amount again, then press Done."
        case .turn(let turns, let way): "Turn the focus knob \(text(turns)) \(text(way))."
        case .inFocus: "In focus. Leave the knob alone."
        }
    }

    /// A number of turns in words.
    /// - Parameter turns: The turns. Valid range: 0 or more.
    /// - Returns: The words.
    private static func text(_ turns: Double) -> String {
        switch turns {
        case ..<0.015: "just a hair"
        case ..<0.045: "a tiny bit"
        case ..<0.09: "a sixteenth of a turn"
        case ..<0.19: "an eighth of a turn"
        case ..<0.38: "a quarter turn"
        case ..<0.75: "half a turn"
        case ..<1.5: "one turn"
        default: "about \(turns.formatted(.number.precision(.fractionLength(0)))) turns"
        }
    }

    /// A direction in words.
    /// - Parameter way: The direction.
    /// - Returns: The word.
    private static func text(_ way: KnobGuide.Turn) -> String { way == .clockwise ? "clockwise" : "counterclockwise" }
}
