# FocusFinder First Version Implementation Plan

> **Superseded** on 2026-12-28 by the [focusing aid](../specs/2026-12-28-focus-only-design.md). The app no longer moves the mount.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Mac app that shows a ZWO camera's picture, centers a clicked star through the NexStar+ hand control's USB port, measures backlash and helps to focus.

**Architecture:** `Packages/FocusFinderKit` holds all logic in four modules, tested without hardware. The app holds the SwiftUI views and the driver on ZWO's SDK. The simulated telescope answers the hand control's real bytes and draws the picture, so the same code runs against it and the hardware.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, XcodeGen, POSIX serial I/O, IOKit, ZWO ASI SDK 1.42, libusb.

**Spec:** docs/superpowers/specs/2026-12-27-focusfinder-design.md

## Global Constraints

- macOS 15 or later, Swift 6 language mode. Bundle ID `org.davemercer.FocusFinder`, team `439DFSB44F`.
- Sandboxed, with `com.apple.security.device.usb` and `com.apple.security.device.serial`.
- Hand control: 9600 baud, 8N1, one command at a time, replies up to 3.5 s.
- Automatic moves use rate 1 to 5 and last at most 4 s each. Every move ends with a stop, also on error and cancellation.
- Finish directions default to azimuth positive (right) and altitude positive (up).
- Flips change the display only; positions are always in unflipped picture pixels.
- File headers, `///` comments and SwiftLint as in CLAUDE.md. Commit subjects: imperative, 72 characters or fewer.
- Collimation Buddy is read, never changed.

## Review Focus

1. A reply whose data contains `0x23` (`#`): it must not be cut short. → Task 4
2. The USB cable pulled in the middle of a move: a clear error and no hang. → Task 4, Task 6
3. A click on empty sky, or a brighter star beside the chosen one: say so, or stay with the chosen star. → Task 6, Task 8
4. Stop pressed in the middle of a move: the stop command is still sent. → Task 6
5. A star that drifts out of the picture during calibration: stop and explain, keep the old calibration. → Task 6

## Files

```
Packages/FocusFinderKit/
  Package.swift
  Sources/FocusCore/      Vector2, GrayImage, StarDetector, DriftEstimator, MountModel,
                          CenteringPlanner, FocusCurve, KnobGuide, Camera, TelescopeClock
  Sources/HandControl/    HandControlCommand, SerialTransport, SerialPort, PortFinder, HandControl
  Sources/Simulation/     SimulatedTelescope (state and motion), SimulatedTransport, SimulatedCamera
  Sources/Telescope/      StarWatcher, MountMover, Calibrator, Centerer, AutoFocuser, TelescopeSession
  Sources/HandControlCheck/main.swift
  Tests/FocusFinderKitTests/
FocusFinder/              FocusFinderApp, MainView, CameraView, ControlPanel, AboutView,
                          ASICameraDriver, Camera-Bridging-Header.h, Support/, Assets.xcassets
Vendor/ZWO, Vendor/libusb   copied unchanged from Collimation Buddy, Mac files only
project.yml
```

---

### Task 1: Package and star detection

**Files:** Create `Package.swift`, `Vector2.swift`, `GrayImage.swift`, `StarDetector.swift`, `StarDetectorTests.swift`

**Interfaces — Produces:**
```swift
public struct Vector2: Hashable, Codable, Sendable { var x, y: Double; + - * (Double); length; cross(_:) }
public struct GrayImage: Sendable { let width, height: Int; let pixels: [UInt16]
    init(width:height:pixels:); static func binned(raw16:width:height:factor:) -> GrayImage }
public struct Star: Sendable, Equatable { position: Vector2; halfFluxRadius, flux: Double; isSaturated, touchesEdge: Bool }
public enum StarDetector { static func stars(in: GrayImage) -> [Star]   // brightest first
    static func nearest(to: Vector2, in: [Star], within: Double) -> Star? }
```

- [ ] Method: background and noise from the median and MAD of 4×4 cells; connected cells above 5σ; centroid and half-flux radius on full pixels. A lone hot pixel is no star (half-flux radius under 0.7).
- [ ] Write failing tests: centroid within 0.2 px for a Gaussian star in noise; a ring-shaped star 80 px across is *one* star at its middle; two stars come out brightest first; hot pixel and pure noise give none; half-flux radius grows with blur; `binned` averages 2×2; `nearest` respects `within`.
- [ ] Run `swift test --package-path Packages/FocusFinderKit`: fails to compile.
- [ ] Implement; run again: pass.
- [ ] Commit "Add star detection".

### Task 2: Mount model, drift and centering plan

**Files:** Create `DriftEstimator.swift`, `MountModel.swift`, `CenteringPlanner.swift`, `CenteringPlannerTests.swift`

**Interfaces — Produces:**
```swift
public enum Axis: String, Codable, CaseIterable, Sendable { case azimuth, altitude }
public enum Direction: Int, Codable, Sendable { case positive = 1, negative = -1; var opposite }
public struct FinishDirections: Codable, Sendable, Equatable { var azimuth, altitude: Direction; subscript(Axis) }
public enum MoveRate { static func arcsecondsPerSecond(_ rate: Int) -> Double }  // [0,30,60,120,240,480,1080,1800,7200,14400]
public struct AxisMove: Sendable, Equatable { axis, direction, rate: Int, seconds: Double; var arcseconds: Double }
public struct MountCalibration: Codable, Sendable, Equatable {
    response: [Axis: Vector2]   // picture pixels per arcsecond of positive motion
    backlash: [Axis: Double]    // arcseconds
    date: Date; var isUsable: Bool; func motion(for: Vector2) -> [Axis: Double]? }
public struct DriftEstimator { mutating func add(time: Double, position: Vector2); var velocity: Vector2? }
public enum CenteringPlanner { static func moves(offset: Vector2, calibration:, finish:, lastDirection: [Axis: Direction], tolerance: Double) -> [AxisMove] }
```

Rules the planner follows, per axis, with `need` = signed arcseconds to go, `f` = finish direction, `B` = backlash:
- within tolerance and last moved `f` → nothing;
- `need` along `f` → move `f` by `need`, plus `B` if it last moved the other way or is unknown;
- otherwise → move against `f` by `|need| + margin` (plus `B` if it last moved `f` or is unknown), then `f` by `margin + B`, with `margin = max(20", B/2)`.

- [ ] Write failing tests: each rule above for both finish directions; a rotated, mirrored response is inverted correctly; parallel responses are not usable and give no moves; no move exceeds rate 5 or 4 s; drift from noisy positions within 5%.
- [ ] Implement; tests pass. Commit "Plan centering moves that end in the chosen directions".

### Task 3: Focus logic

**Files:** Create `FocusCurve.swift`, `KnobGuide.swift`, `FocusTests.swift`

**Interfaces — Produces:**
```swift
public struct FocusCurve: Sendable { mutating func add(position: Double, size: Double)
    var best: (position: Double, size: Double)?; var hasPassedBest: Bool }
public struct KnobGuide: Sendable {
    enum Turn { case clockwise, counterclockwise }
    enum Advice: Equatable { case trialTurn(turns: Double, Turn); case turn(Double, Turn); case inFocus; case trialTooSmall }
    init(sizePerTurn: Double?); mutating func observe(size: Double); mutating func trialDone()
    var advice: Advice; var sizePerTurn: Double? }
```
Size² is a parabola in focuser position, so `FocusCurve` fits that by least squares. `hasPassedBest` needs three samples on the far side, each above 1.15 × the smallest.

- [ ] Write failing tests: vertex within 2% with 5% noise; samples on one side only give no best; `inFocus` never appears while the size still shrinks; trial that sharpens → same way on; trial that blurs → back; trial that goes through focus → back by the right amount; a trial that changes the size by under 5% → `trialTooSmall`.
- [ ] Implement; tests pass. Commit "Add focus curve and knob guidance".

### Task 4: Hand control over USB

**Files:** Create the five `HandControl/` files, `HandControlCheck/main.swift`, `HandControlTests.swift`

**Interfaces — Produces:**
```swift
public protocol SerialTransport: Sendable { func exchange(_ command: [UInt8], replyLength: Int, timeout: Double) async throws -> [UInt8]; func close() async }
public enum HandControlError: LocalizedError, Equatable { case notFound, cannotOpen(String), timeout, badReply, disconnected, focuserNotCalibrated }
public final class SerialPort: SerialTransport { init(path: String) throws }
public enum PortFinder { static func ports() -> [SerialPortInfo] }   // path, name; Prolific (0x067B) first
public actor HandControl { init(transport:); func connect() async throws -> HandControlInfo
    func move(_: Axis, _: Direction, rate: Int) async throws; func stop(_: Axis) async throws
    func focuser() async throws -> FocuserInfo?   // position, limits
    func focuserMove(to: Int) async throws; func focuserIsMoving() async throws -> Bool; func focuserStop() async throws }
```
`replyLength` leaves out the final `#`; the transport reads exactly `replyLength + 1` bytes and checks the last one. After a failed exchange it discards input until the line has been quiet for 0.2 s.

- [ ] Write failing tests, `SerialPort` through a pseudo-terminal (`openpty`): exact bytes `50 02 10 24 03 00 00 00` for azimuth positive at rate 3; focuser go to 0x012345 is `50 04 12 02 01 23 45 00`; data containing `0x23` is read whole; late reply after a timeout isn't taken as the next one; closed line throws `disconnected` within the timeout; limits 0/0 give `focuserNotCalibrated` on a move; two callers never interleave.
- [ ] Implement; tests pass.
- [ ] `hand-control-check`: lists ports, prints versions, alignment state and focuser; `--move` nudges azimuth at rate 2 for 0.5 s after a typed "yes". Run it without hardware: says that none was found, exit 1.
- [ ] Commit "Talk to the hand control over USB".

### Task 5: Simulated telescope

**Files:** Create `FocusCore/Camera.swift`, `FocusCore/TelescopeClock.swift`, the three `Simulation/` files, `SimulationTests.swift`

**Interfaces — Produces:**
```swift
public struct Frame: Sendable { image: GrayImage; startTime: Double }   // on the session's clock
public struct CameraInfo: Sendable, Equatable { name: String; exposureRange: ClosedRange<Double>; gainRange: ClosedRange<Int> }
public protocol Camera: Sendable { func open() async throws -> CameraInfo; func setExposure(seconds: Double, gain: Int) async throws
    func nextFrame() async throws -> Frame; func close() async }
public protocol TelescopeClock: Sendable { var now: Double { get }; func sleep(_ seconds: Double) async throws }
public struct SystemClock, public final class VirtualClock
public final class SimulatedTelescope: Sendable { struct Setup { stars, backlash, drift, focuserPosition?, bestFocus, rotation, mirrored, noise, seed }
    var transport: SerialTransport; var camera: Camera; func turnKnob(_ turns: Double); func unplug(); var isMoving: Bool }
```

- [ ] Write failing tests: a star moves by rate × time after backlash is used up, and not before; drift; blur grows away from best focus; no focuser → version request times out; `HandControl.connect()` works against it.
- [ ] Implement; tests pass. Commit "Add a simulated telescope".

### Task 6: Calibrate and center

**Files:** Create `StarWatcher.swift`, `MountMover.swift`, `Calibrator.swift`, `Centerer.swift`, `MountTests.swift`

**Interfaces — Produces:**
```swift
public actor StarWatcher { init(camera:clock:); func follow(_: Star); func measure(frames: Int) async throws -> Star  // only frames begun after the call
    func drift(seconds: Double) async throws -> Vector2 }
public actor MountMover { init(handControl:clock:); func perform(_: AxisMove) async throws; func stopAll() async -> Bool; var lastDirection: [Axis: Direction] }
public struct Calibrator { func run(progress:) async throws -> MountCalibration }
public struct Centerer { func center(finish: FinishDirections, tolerance: Double) async throws }
public enum TelescopeError: LocalizedError { case starLost, noStar, notCalibrated, barelyMoved(Axis), sameDirection, notConverging, stopNotConfirmed }
```

- [ ] Write failing tests in virtual time: calibration recovers the response within 5% and backlash of 0″, 40″ and 120″ within 10″, with and without 15″/s drift, rotated and mirrored; centering ends within tolerance with both axes last moved in the finish direction, for all four choices; cancelling mid-move leaves `isMoving == false`; unplugging mid-move throws and doesn't hang; a brighter neighbor isn't taken for the chosen star; a star that leaves the picture throws `starLost`.
- [ ] Implement; tests pass. Commit "Calibrate the mount and center a star".

### Task 7: Autofocus

**Files:** Create `AutoFocuser.swift`, `AutoFocuserTests.swift`

**Interfaces — Produces:** `public struct AutoFocuser { func run(progress:) async throws -> Double }` (the final size in pixels). Coarse step 200, fine step 50, approach always from the lower position, 5 frames for each measurement.

- [ ] Write failing tests: from 1500 steps either side it ends within 25 steps of best; focuser backlash doesn't shift the result; best focus outside the limits → a message and no move beyond them; cancelling stops the focuser.
- [ ] Implement; tests pass. Commit "Focus with the motor".

### Task 8: Session

**Files:** Create `TelescopeSession.swift`, `SessionTests.swift`

**Interfaces — Produces:**
```swift
@MainActor @Observable public final class TelescopeSession {
    enum Activity { case idle, calibrating, centering, focusing }
    var frame: Frame?; stars: [Star]; chosenStar: Star?; activity; message: String; calibration: MountCalibration?
    var finish: FinishDirections; showsReticle, flipsHorizontally, flipsVertically: Bool; exposure: Double; gain: Int; knobGuide: KnobGuide?
    init(settings: UserDefaults, clock:); func connect(simulated: Bool) async; func click(at: Vector2); func calibrate(); func focus(); func trialDone(); func stop(); func shutDown() async }
```
One loop reads the camera and hands frames to the display and to `StarWatcher`. Settings, calibration and size per turn are saved.

- [ ] Write failing tests: click before calibration → "Calibrate first" and no move; click on empty sky → "No star there"; click centers; Stop during centering stops the motors; `shutDown` stops everything; settings survive a new session; a failed calibration keeps the old one.
- [ ] Implement; tests pass. Commit "Tie camera, mount and focus together".

### Task 9: The app

**Files:** Create `project.yml`, `FocusFinder/`, `Vendor/ZWO`, `Vendor/libusb`; modify `.githooks/pre-commit` (skip `Vendor/` for size and whitespace), `CLAUDE.md`

- [ ] Copy the vendored files and compare their SHA-256 with Collimation Buddy's.
- [ ] `ASICameraDriver: Camera`, adapted from Collimation Buddy: RAW16, 2×2 average, whole sensor, reading on its own thread, `CAMERA_REMOVED` or three timeouts in a row means unplugged.
- [ ] Views as in the spec's window. Clicks go through the inverse of scaling and flips; put that in `FocusCore/PictureGeometry.swift` with tests: a click on a star maps to the same star under all four flips and any window size.
- [ ] Quitting and sleep wait for `shutDown()`. The About box credits ZWO and libusb with their licenses.
- [ ] `xcodegen generate`, `.github/scripts/build.sh test`: passes. Start the app with `-simulated YES`, look at it, calibrate, click a star, focus.
- [ ] Commit "Add the app".

### Task 10: Documents and CI

- [ ] README: how to connect, use and build; the README's feature list stays the owner's, with spelling untouched. CLAUDE.md: the real architecture, and drop "There is no app code yet".
- [ ] Hardware checklist from the spec's last section in `docs/HARDWARE-CHECKS.md`.
- [ ] `swiftlint lint`, `python3 scripts/check-repo.py --all`, `build.sh test`: clean. Commit "Document the app".
