# FocusFinder: design of the first version

> **Superseded** on 2026-12-28 by the [focusing aid](2026-12-28-focus-only-design.md). The app no longer moves the mount.

Approved in conversation on 2026-12-27. "My call" marks choices made by Claude that nobody has confirmed.

## Intent

A Mac app that shows the live view of a ZWO camera on a Celestron SCT and drives the mount through the NexStar+ hand control's USB port. While the user runs a star alignment on the hand control, the app centers each star exactly; the user presses Align. It also helps to focus, with or without a focus motor, and measures the mount's backlash.

Success: click a star, it goes to the center and the gears are left engaged in the chosen directions; focus ends at the sharpest point, not just the sharpest seen so far.

## Goals

1. Connect to the hand control over USB and to a ZWO camera over USB.
2. **Calibrate:** nudge each axis both ways while watching a star; learn how the picture moves and how much backlash each axis has; save both.
3. **Click to center:** a click on or near a star brings that star to the center. The last move on each axis is in the chosen finish direction, up and right by default.
4. **Focus:** with a Celestron focus motor, sweep and return to the sharpest point. Without one, say which way and how far to turn the knob.
5. Reticle, horizontal and vertical flip, exposure and gain.
6. A **Stop** button that is always visible.
7. A simulated telescope, so everything can be tried without hardware.

## Non-goals

- Running the alignment: choosing stars, pointing the scope, pressing Align.
- Collimation, other camera makers, WiFi, iPhone or iPad, taking pictures.
- Calibrating the focus motor's travel. That is done from the hand control's menu.

## Anti-goals

- A motor left running after an error, a lost star, or quitting.
- Saying "in focus" while the star is still shrinking.
- Changing Collimation Buddy.

## Constraints

- Hand control: 9600 baud, 8N1, one command at a time. A reply ends in `#` and can take 3.5 s.
- Motor commands go through the pass-through command: `0x50, 1 + payload length, device, command, 3 payload bytes, reply length`. Devices: azimuth `0x10`, altitude `0x11`, focuser `0x12`. Commands: position `0x01`, go to `0x02`, move done `0x13`, move `0x24` / `0x25` with a rate from 0 (stop) to 9, focuser limits `0x2C`, version `0xFE`. Source: INDI's `celestrondriver.cpp`, read on 2026-12-27.
- The hand control's USB chip is a Prolific PL2303; macOS may need Prolific's app for it.
- A focuser that isn't calibrated shows limits of 0. It may refuse to move; the app tries it all the same.
- A blurred star looks the same on both sides of focus, so direction can only be learned by moving.
- The mount may not be tracking during alignment, so stars can drift about 15 arcseconds a second. At 2000 mm that is some 75 camera pixels a second on a 2 µm sensor. Measurements and moves have to allow for it.

## Approaches

1. **New app, with copies of Collimation Buddy's camera and star code (chosen).** The two apps stay independent; a fix may have to be made twice.
2. **A package shared by both apps.** No duplication, but Collimation Buddy would have to be reworked and released first, and either app could break the other.
3. **Add it to Collimation Buddy.** Least code, but it mixes two jobs in one app and drags in the iPhone, remote and Windows versions.

## What the user sees

One window: the picture on the left; on the right the connections, exposure and gain, Focus, Calibrate, the finish directions and Stop. Below the picture are the zoom (1, 2, 4 or 8 times, around the center) and switches for the reticle and the flips. One line says what the app is doing or what went wrong, in plain words.

- Moving buttons are off until they can work, and the line says why ("Calibrate first").
- Finish directions are the hand control's arrows. Flipping the picture changes only the picture.
- If no hand control or camera is found, the app says what to check, including the PL2303 app.

## Behavior

**Calibrate.** Uses the star nearest the center. It measures the drift first. For each axis it moves in the positive direction to take up the slack, moves again to measure the speed, then reverses in short steps until the star moves. The backlash is the reversing time minus the time the star really moved. Afterwards it brings the star back. When a move takes the star out of the picture, that move is taken back until the star is there again, and the axis is calibrated anew with moves half as long.

**Center.** It works out how far each axis must go, allowing for drift and for backlash when an axis reverses. An axis that must go against its finish direction goes past the target and comes back. It repeats until the star is within tolerance *and* each axis last moved in its finish direction. It gives up with a message if the star is lost or the error stops shrinking.

**Focus with a motor.** Steps in the direction that shrinks the star until it has clearly grown again, takes finer steps across the smallest point, fits a curve, and goes to its minimum, always arriving from the same side. Stays within the focuser's limits, or within 6000 steps of where it was when the focuser isn't calibrated.

**Focus by hand.** Asks for a quarter turn clockwise and a click on Done. From the change it works out the direction and the distance, then updates as the user turns. It says "in focus" only once the star has been seen to pass its smallest size and return to it. It remembers the size change per turn.

**Safety.** Every timed move ends with a stop, also when it fails or is cancelled, and a stop is tried several times. Quitting, sleep and Stop stop both axes and the focuser. Moves use at most rate 2, by the owner's decision; long ways are split into several moves. If a stop can't be confirmed, the app says to use the hand control or switch off the mount. A crash in the middle of a move can't be covered; moves are kept to a few seconds for that reason.

## My calls

- macOS 15 or later, Swift 6, SwiftUI, XcodeGen, sandboxed with the USB and serial entitlements.
- One package for the logic, tested without hardware; the app holds the views and ZWO's SDK.
- The simulated telescope answers the same bytes as a real hand control, so the protocol code is tested too.
- "Right" is a positive azimuth move and "up" a positive altitude move.
- A small command-line tool checks a real hand control: versions, focuser and, only when asked, a tiny move. It answers the question below before the rest depends on it.
- ZWO's SDK and libusb are credited in the app.

## To find out on real hardware

1. Does the hand control accept moves during its own alignment? If not, centering works only before or after it, and we have to talk again.
2. Is the mount tracking while an alignment waits for a star?
3. Which focuser direction is counterclockwise, and which is best to finish in?
4. Are the rates and the arrow directions as assumed?
