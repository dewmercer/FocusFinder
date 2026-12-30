// Packages/FocusFinderKit/Sources/Telescope/TelescopeSession.swift
//
// Purpose:
//   Ties camera, hand control and focus together: what the app's window shows and its buttons do.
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
    /// Focusing with the motor.
    case focusing
    /// Telling the user how to turn the focus knob.
    case guiding
}

/// The app's connection to the telescope.
@MainActor @Observable public final class TelescopeSession {
    /// How far from a star a click still counts as on it, as a fraction of the picture's shorter side.
    private static let clickRadius = 0.06
    /// How far the chosen star may be from where it was, as a fraction of the picture's shorter side.
    private static let markRadius = 0.1
    /// After how many pictures without it the chosen star's mark disappears.
    private static let allowedMisses = 10
    /// The latest picture, or nil before the first.
    public private(set) var frame: Frame?
    /// The stars in the latest picture, the brightest first.
    public private(set) var stars: [Star] = []
    /// The star that is being worked with, or nil.
    public private(set) var chosenStar: Star?
    /// The disc in the latest picture, or nil when no bright rim is in it or stars are focused on.
    public private(set) var disc: Disc?
    /// The disc that is being worked with, or nil.
    public private(set) var chosenDisc: Disc?
    /// The camera's state.
    public private(set) var camera = Connection.disconnected
    /// The hand control's state.
    public private(set) var hand = Connection.disconnected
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
    /// The clock of pictures and waits.
    private let clock: any TelescopeClock
    /// The hand control; stays after the connection is lost, for another try at stopping the focus motor.
    private var handControl: HandControl?
    /// Whether the focus motor may still be running, because a stop wasn't confirmed.
    private var motorMayBeMoving = false
    /// Watches the star while the camera is connected.
    private var watcher: StarWatcher?
    /// Measures the disc while the camera is connected.
    private var discWatcher: DiscWatcher?
    /// How bright the brightest place of the latest picture is, when a disc is focused on. Valid range: 0 to 1.
    private var brightest = 0.0
    /// Where the watcher last saw the star when a picture was shown, in pixels; nil before it did.
    private var lastWatched: Vector2?
    /// Reads the camera.
    private var cameraLoop: Task<Void, Never>?
    /// Connects the devices.
    private var connecting: Task<Void, Never>?
    /// Focuses.
    private var operation: Task<Void, Never>?
    /// Guides the user's hand while focusing.
    private var guide: KnobGuide?
    /// Chooses the exposure time.
    private var autoExposure = AutoExposure()
    /// How many pictures in a row were without the chosen star or disc.
    private var misses = 0

    /// How many pixels wide the chosen star is in the latest picture, or nil without one. The smaller, the better the
    /// focus.
    public var starWidth: Double? { chosenStar?.width }
    /// How many pixels wide the chosen star or the chosen disc's edge is in the latest picture, or nil without one or when
    /// the disc is overexposed. The smaller, the better the focus.
    public var width: Double? {
        switch settings.target {
        case .star: starWidth
        case .disc: chosenDisc.flatMap { $0.isSaturated ? nil : $0.edgeWidth }
        }
    }
    /// Whether a star or a disc has been chosen to focus on.
    public var hasTarget: Bool { settings.target == .star ? chosenStar != nil : chosenDisc != nil }
    /// The shorter side of the picture in pixels; 0 before the first picture.
    private var shorterSide: Double { frame.map { Double(min($0.image.width, $0.image.height)) } ?? 0 }

    /// A session that isn't connected yet.
    /// - Parameters:
    ///   - equipment: What can be connected.
    ///   - settings: Where settings are saved.
    ///   - clock: The clock of pictures and waits. The camera has to use the same one.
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
            if !hand.isConnected { problems.append(contentsOf: await connectHandControl()) }
            if activity == .idle { message = problems.isEmpty ? nextStep : problems.joined(separator: "\n") }
        }
        connecting = task
        await task.value
        connecting = nil
    }

    /// Stops everything and disconnects, before the app quits or the Mac sleeps.
    /// - Returns: Whether the focus motor is known to stand still.
    public func shutDown() async -> Bool {
        await connecting?.value
        operation?.cancel()
        await operation?.value
        if motorMayBeMoving, let handControl { motorMayBeMoving = await !AutoFocuser.stop(handControl) }
        let isStopped = !motorMayBeMoving
        await handControl?.close()
        handControl = nil
        hand = .disconnected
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
            discWatcher = DiscWatcher(frames: hub, clock: clock)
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
    private func connectHandControl() async -> [String] {
        hand = .connecting
        // After a lost connection the old line may still hold the port.
        await handControl?.close()
        handControl = nil
        do {
            let control = HandControl(transport: try await equipment.openHandControl(settings.portPath))
            do {
                let version = try await control.connect()
                hasFocusMotor = try await control.focuser() != nil
                if motorMayBeMoving {
                    // The connection was lost while focusing: now the motor can be stopped.
                    guard await AutoFocuser.stop(control) else { throw TelescopeError.stopNotConfirmed }
                    motorMayBeMoving = false
                }
                handControl = control
                hand = .connected("NexStar+ \(version)")
                return []
            } catch {
                await control.close()
                throw error
            }
        } catch {
            hand = .disconnected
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
                switch settings.target {
                case .star:
                    let stars = await Self.stars(in: frame.image)
                    try Task.checkCancellation()
                    // The user may have switched in the meantime.
                    guard settings.target == .star else { continue }
                    await show(frame, stars)
                case .disc:
                    let look = await Self.look(at: frame.image)
                    try Task.checkCancellation()
                    guard settings.target == .disc else { continue }
                    show(frame, look.disc, brightest: look.brightest)
                }
                adjustExposure(after: frame, info: info)
            }
        } catch {
            await hub.finish(error)
            await device.close()
            camera = .disconnected
            watcher = nil
            discWatcher = nil
            if !(error is CancellationError) { message = error.localizedDescription }
        }
    }

    /// Finds the stars without holding up the window.
    /// - Parameter image: The picture.
    /// - Returns: The stars, the brightest first.
    @concurrent nonisolated private static func stars(in image: GrayImage) async -> [Star] {
        StarDetector.stars(in: image)
    }

    /// Looks for a disc without holding up the window.
    /// - Parameter image: The picture.
    /// - Returns: The disc, or nil without one, and the brightness of the brightest place.
    @concurrent nonisolated private static func look(at image: GrayImage) async -> (disc: Disc?, brightest: Double) {
        DiscDetector.look(at: image)
    }

    /// Shows a picture and keeps the mark on the chosen disc.
    /// - Parameters:
    ///   - frame: The picture.
    ///   - disc: The disc in it, or nil.
    ///   - brightest: The brightness of its brightest place. Valid range: 0 to 1.
    private func show(_ frame: Frame, _ disc: Disc?, brightest: Double) {
        self.frame = frame
        self.disc = disc
        self.brightest = brightest
        guard chosenDisc != nil || activity != .idle else { return }
        if let disc {
            chosenDisc = disc
            misses = 0
        } else {
            misses += 1
            if misses > Self.allowedMisses { chosenDisc = nil }
        }
    }

    /// Shows a picture and keeps the mark on the chosen star.
    /// - Parameters:
    ///   - frame: The picture.
    ///   - stars: The stars in it.
    private func show(_ frame: Frame, _ stars: [Star]) async {
        // While the motor turns, the watcher doesn't look: then the mark follows the star from picture to picture.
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
        // Without the chosen star or disc there is nothing to go by.
        guard misses == 0 && hasTarget || activity == .idle && !hasTarget else { return }
        let peak: Double?
        switch settings.target {
        case .star: peak = (chosenStar ?? stars.first { !$0.touchesEdge } ?? stars.first)?.peak
        // Also without a rim in the picture: the disc may be too dim or too bright to be found.
        case .disc: peak = brightest
        }
        let range = AutoExposure.range.clamped(to: info.exposureRange)
        let sky = AutoExposure.sky(of: frame.image)
        if let seconds = autoExposure.seconds(after: frame.exposure, star: peak, sky: sky, range: range) {
            settings.exposure = seconds
        }
        if exposureLimit != autoExposure.limit { exposureLimit = autoExposure.limit }
    }

    // MARK: Working

    /// Changes between focusing on stars and on discs, and forgets what was chosen. Does nothing while focusing.
    /// - Parameter target: What to focus on.
    public func use(_ target: FocusTarget) {
        guard activity == .idle, target != settings.target else { return }
        settings.target = target
        chosenStar = nil
        chosenDisc = nil
        stars = []
        disc = nil
        misses = 0
        autoExposure = AutoExposure()
        exposureLimit = nil
        if camera.isConnected { message = nextStep }
    }

    /// Chooses the star or the disc at a place in the picture, to show its width and to focus on it.
    /// - Parameter position: The place in unflipped picture pixels.
    public func click(at position: Vector2) {
        guard activity == .idle, frame != nil else { return }
        if settings.target == .disc { return clickDisc(at: position) }
        guard let star = StarDetector.nearest(to: position, in: stars, within: Self.clickRadius * shorterSide) else {
            message = "No star there. Click on a star."
            return
        }
        chosenStar = star
        misses = 0
        message = usesMotor ? "Press Focus with Motor." : "Press Focus by Hand, or watch the star's size."
    }

    /// Chooses the disc if it is at a place in the picture.
    /// - Parameter position: The place in unflipped picture pixels.
    private func clickDisc(at position: Vector2) {
        guard let disc else {
            message = "No bright edge found. Bring the bright edge of the Moon, the Sun or a planet into the picture."
            return
        }
        guard (position - disc.center).length <= disc.radius + Self.clickRadius * shorterSide else {
            message = "Click on the Moon, the Sun or the planet."
            return
        }
        chosenDisc = disc
        misses = 0
        message = usesMotor ? "Press Focus with Motor." : "Press Focus by Hand, or watch the edge's width."
    }

    /// Whether focusing uses the motor. Otherwise the app guides the user's hand.
    public var usesMotor: Bool { hasFocusMotor && hand.isConnected }

    /// Focuses on the chosen star or disc with the motor, or guides the user's hand when there is none.
    public func focus() {
        guard activity == .idle else { return }
        guard let watcher, let discWatcher, let frame else {
            message = "Connect the camera to focus."
            return
        }
        guard hasTarget else {
            message = settings.target == .star ? "Click a star first." : "Click the Moon, the Sun or a planet first."
            return
        }
        let star = settings.target == .star ? chosenStar : nil
        let source: any SizeSource = star == nil ? discWatcher : watcher
        let name = star == nil ? "edge" : "star"
        if let handControl, usesMotor {
            let clock = clock
            start(.focusing, "Focusing…") {
                if let star { await watcher.follow(star, exposure: frame.exposure) }
                let radius = try await AutoFocuser(handControl: handControl, watcher: source, clock: clock)
                    .run { await self.tell($0) }
                return "In focus. The \(name) is \(Self.text(pixels: 2 * radius)) wide."
            }
        } else {
            start(.guiding, "Looking at the \(name)…") {
                if let star { await watcher.follow(star, exposure: frame.exposure) }
                return try await self.guideHand(source)
            }
        }
    }

    /// Tells the guide that the user has made the trial turn.
    public func trialDone() {
        guide?.trialDone()
        showAdvice()
    }

    /// Stops whatever is going on, and the focus motor in any case.
    public func stop() {
        let operation = activity == .idle ? nil : operation
        operation?.cancel()
        guard let handControl, usesMotor else { return }
        Task {
            // An operation stops the motor itself, but its command may still be waiting for an answer.
            motorMayBeMoving = await !AutoFocuser.stop(handControl)
            await operation?.value
            if motorMayBeMoving {
                message = TelescopeError.stopNotConfirmed.localizedDescription
            } else if operation == nil {
                message = "Stopped."
            }
        }
    }

    /// Starts something that takes a while.
    /// - Parameters:
    ///   - activity: What it is.
    ///   - message: What the user is told at the start.
    ///   - body: Does it and returns what the user is told at the end.
    private func start(_ activity: Activity, _ message: String, _ body: @escaping () async throws -> String) {
        self.activity = activity
        self.message = message
        operation = Task {
            // Keeps macOS from slowing the app down in the background.
            let assertion = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Working with the telescope")
            defer { ProcessInfo.processInfo.endActivity(assertion) }
            do {
                self.message = try await body()
            } catch is CancellationError {
                self.message = advice == .inFocus ? "In focus." : "Stopped."
            } catch {
                self.message = error.localizedDescription
                if error as? TelescopeError == .stopNotConfirmed { motorMayBeMoving = true }
                if error as? HandControlError == .disconnected || motorMayBeMoving { hand = .disconnected }
            }
            guide = nil
            advice = nil
            self.activity = .idle
        }
    }

    /// Guides the user's hand until the task is cancelled.
    /// - Parameter watcher: Measures the star or the disc.
    /// - Returns: Never.
    /// - Throws: `TelescopeError` when the star or the disc is lost, `CameraError`, or `CancellationError`.
    private func guideHand(_ watcher: any SizeSource) async throws -> String {
        guide = KnobGuide(sizePerTurn: settings.target == .star ? settings.sizePerTurn : settings.edgePerTurn)
        while true {
            let size = try await watcher.size(frames: 1)
            try Task.checkCancellation()
            guide?.observe(size: size)
            showAdvice()
        }
    }

    /// Shows what the guide advises.
    private func showAdvice() {
        guard let guide else { return }
        switch settings.target {
        case .star: settings.sizePerTurn = guide.sizePerTurn
        case .disc: settings.edgePerTurn = guide.sizePerTurn
        }
        advice = guide.advice
        message = Self.text(guide.advice, settings.target)
    }

    /// Shows a line while something is going on.
    /// - Parameter text: The line.
    private func tell(_ text: String) { message = text }

    /// What the user can do next, once connected.
    private var nextStep: String {
        if hasTarget { return "Press Focus." }
        return settings.target == .star
            ? "Click a star to focus on it." : "Click the Moon, the Sun or a planet to focus on it."
    }

    /// Advice in words.
    /// - Parameters:
    ///   - advice: The advice.
    ///   - target: What is focused on.
    /// - Returns: One line for the user.
    private static func text(_ advice: KnobGuide.Advice, _ target: FocusTarget) -> String {
        switch advice {
        case .trialTurn(let turns, let way): "Turn the focus knob \(text(turns)) \(text(way)), then press Done."
        case .trialTooSmall:
            "The \(target == .star ? "star" : "edge") hardly changed. Turn the knob by the same amount again, "
                + "then press Done."
        case .turn(let turns, let way): "Turn the focus knob \(text(turns)) \(text(way))."
        case .inFocus: "In focus. Leave the knob alone."
        }
    }

    /// A width in words.
    /// - Parameter pixels: The width in pixels. Valid range: 0 or more.
    /// - Returns: The words, such as "14.2 pixels".
    public static func text(pixels: Double) -> String {
        "\(pixels.formatted(.number.precision(.fractionLength(1)))) pixels"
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
