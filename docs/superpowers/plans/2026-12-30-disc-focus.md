# Disc Focus Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Focus on the Moon, the Sun and planets by the width of their edge, with the motor or by hand.

**Architecture:** `DiscDetector` finds the rim and measures its width. `DiscWatcher` measures it in new pictures, behind a protocol that `StarWatcher` shares, so `AutoFocuser` and `KnobGuide` work with either. `TelescopeSession` has a target, star or disc, which the app shows as a switch.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing.

**Spec:** docs/superpowers/specs/2026-12-30-disc-focus-design.md

## Global Constraints

- Star mode behaves as before; its tests are not changed.
- The motor is moved only through `AutoFocuser`, whose limits and confirmed stops stay as they are.
- Half of the edge's width takes the place of the half-flux radius.
- No warning about solar filters.
- 10% of the rim is enough. Neighboring sectors whose steepest places jump by more than 35 pixels in a picture 1080 pixels high (75th percentile) are refused; the limit scales with the picture's shorter side.
- Headers, `///` comments, SwiftLint and commit subjects as in CLAUDE.md.

## Review Focus

1. The disc is overexposed, with the exposure set by hand: say so, don't focus on a wrong width. → Task 3
2. The disc drifts out of the picture or a cloud covers it while focusing: the motor stops, and the user is told that the disc was lost. → Task 3
3. Disc mode with only stars or empty sky in the picture: the click says that there is no bright edge. → Task 4
4. A planet with its whole disc in a mostly dark picture: auto exposure goes by the planet, not by the sky. → Task 4
5. Settings saved by an earlier version, without a target: Star mode, and nothing else is lost. → Task 4

---

### Task 1: A disc in the simulated telescope

**Files:** Create `Sources/Simulation/SkyDisc.swift`; modify `SimulatedTelescope.swift`, `SimulatedCamera.swift`; test `SimulationTests.swift`

**Interfaces — Produces:**
```swift
public struct SkyDisc: Sendable {
    public enum Surface: Sendable { case fullMoon, halfMoon, sun, planet }
    public init(center: Vector2, radius: Double, brightness: Double, surface: Surface)
}
SimulatedTelescope.Setup.disc: SkyDisc?   // nil unless set
```
The brightness is that of the brightest pixels at the usual exposure. The rim's profile is blurred with the line spread of the same ring as the stars. The half Moon's sunlit side is on the right, and its day/night line is uneven.

- [ ] Test `drawsDisc`: inside is bright, outside is sky, and the fall at the rim takes more pixels out of focus.
- [ ] Test fails to compile; implement; test passes; commit "Add a disc to the simulated telescope".

### Task 2: Finding and measuring the rim

**Files:** Create `Sources/FocusCore/DiscDetector.swift`, `Tests/.../DiscDetectorTests.swift`

**Interfaces — Produces:**
```swift
public struct Disc: Sendable, Equatable {
    var center: Vector2, radius: Double
    var edgeWidth: Double        // pixels
    var isSaturated: Bool
    var rim: [Vector2]           // where the edge was measured, for the mark
}
public enum DiscDetector { static func look(at image: GrayImage) -> (disc: Disc?, brightest: Double) }
```
Steps: means of 4 × 4 cells; sky is their 0.5th percentile; cells above 25% of the brightest are the disc; a circle through the border by random triples with a fixed seed, then least squares; sectors of about 50 pixels; in each the mean profile across the rim, its width being the top divided by the steepest fall; the 25th percentile of the sectors brighter than 40% of the brightest one. When a circle is refused, its border is left out and the next best is tried, three times at most.

- [ ] Tests: `findsRim` (all four surfaces, whole and cut off: center direction and radius within 5%), `widensOutOfFocus` (width grows with each of 0, 5, 10, 20, 40 pixels of blur), `ignoresExposure` (half the light changes the width by less than 5%), `refusesPicturesWithoutRim` (day/night line alone, picture filled by the disc, empty sky, a single star).
- [ ] Tests fail; implement; tests pass; check also against the simulated pictures of the design study; commit "Find and measure the rim of a disc".

### Task 3: Focusing on a disc

**Files:** Create `Sources/Telescope/DiscWatcher.swift`; modify `StarWatcher.swift` (conformance), `AutoFocuser.swift` (watcher's type), `TelescopeError.swift`; test `DiscFocusTests.swift`

**Interfaces — Produces:**
```swift
public protocol SizeSource: Sendable { func size(frames count: Int) async throws -> Double }
public actor DiscWatcher: SizeSource { init(frames: any FrameSource, clock: any TelescopeClock) }
AutoFocuser.init(handControl: HandControl, watcher: any SizeSource, clock: any TelescopeClock)
TelescopeError.discLost, .discOverexposed
```

- [ ] Tests: `findsBestFocus` (each surface, from both sides, with and without drift: within 10 steps at 0.24 pixels of blur per step), `reportsLostDisc` (drifts out; motor stands still), `reportsOverexposedDisc`.
- [ ] Tests fail; implement; all tests pass; commit "Focus on discs with the motor".

### Task 4: The session's target

**Files:** Modify `SessionSettings.swift`, `TelescopeSession.swift`; test `DiscSessionTests.swift`

**Interfaces — Produces:**
```swift
public enum FocusTarget: String, Codable, Sendable { case star, disc }
SessionSettings.target: FocusTarget = .star; SessionSettings.edgePerTurn: Double?
TelescopeSession.use(_ target: FocusTarget)      // ignored unless idle; forgets the chosen object
TelescopeSession.chosenDisc: Disc?; .width: Double?; .hasTarget: Bool
```

- [ ] Tests: `choosesDisc`, `reportsMissingEdge`, `focusesOnDisc`, `guidesHandOnDisc`, `setsExposureForPlanet`, `switchesTarget` (forgets, remembered in the next session, ignored while focusing), `readsSettingsWithoutTarget`.
- [ ] Tests fail; implement; all tests pass; commit "Let the session work with a disc".

### Task 5: The app and the documents

**Files:** Modify `ControlPanel.swift`, `CameraView.swift`, `AppModel.swift`, `FocusFinderApp.swift`, `README.md`, `docs/HARDWARE-CHECKS.md`, `CLAUDE.md`

- [ ] A segmented Star / Disc picker at the top of the Focus section, off unless idle; labels "Star size" or "Edge width".
- [ ] A green line along `Disc.rim`; the width in the corner from `session.width`.
- [ ] Telescope menu › Simulated Sky: Stars, Half Moon, Sun, Planet.
- [ ] Documents: how to use Disc mode, what to check on the telescope after the checks with a star.
- [ ] SwiftLint and `check-repo.py` pass; commit "Add the Star and Disc switch".
