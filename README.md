# FocusFinder
Helps to focus Celestron SCTs.

## Functionality

* Runs on a Mac.
* Connects to a ZWO camera over USB and shows its picture.
* Connects to the Celestron NexStar+ hand control over USB, to reach the telescope's focus motor.
* Click a star: the app shows how many pixels wide it is, and keeps the number up to date.
* For the Moon, the Sun and planets: shows how wide the edge is instead, also when only a part of the disc is in the picture.
* Focuses on that star or edge with the focus motor. The number changes along with the focus.
* If there is no focus motor, it tells which way and how much to turn the focus knob.
* Shows a reticle, zooms 1, 2, 4 or 8 times, and flips the picture.

The app never moves the telescope itself, only its focus motor.

## Status

First version. The camera and the connection to the hand control work with a real telescope; focusing has only been tried with the simulated one. [docs/HARDWARE-CHECKS.md](docs/HARDWARE-CHECKS.md) lists what to check.

## Using the app

You need macOS 15 or later. Connect the ZWO camera to the Mac by USB, and the NexStar+ hand control by the USB socket at its bottom. If the hand control isn't found, install *PL2303 Serial* from the App Store, which contains the driver for its USB chip.

1. **Connect.** The app connects when it starts; press Connect after plugging something in later.
2. **Click a star.** A green circle marks it, and its size appears in the picture's corner: how many pixels wide the circle is that holds half of the star's light. The smaller, the sharper. Unlike the star's visible edge, this doesn't depend on the exposure.
3. **Focus with Motor.** The app moves the focus motor, watches the star get smaller and larger again, and returns to the sharpest point. The motor needn't be calibrated: without calibration, the app searches about 6 turns of the knob in each direction. If the motor refuses to move, calibrate it once with the hand control (Menu › Focuser › Calibration).

Without a motor the button is called **Focus by Hand**: the app asks for a small trial turn of the knob and then says which way and how far to turn.

### The Moon, the Sun and planets

Choose **Disc** in the Focus section, bring the bright edge into the picture, and click on the disc. A green line marks the edge that is measured. Its width appears in the picture's corner: how many pixels the brightness takes to fall from the disc to the sky. The smaller, the sharper. Focusing works as with a star.

* The whole disc needn't be in the picture: a tenth of its edge is enough, with dark sky beside it.
* The line between day and night on the Moon is not an edge. If the app finds no bright edge, move the telescope to the Moon's sunlit side.
* For Saturn, and for planets smaller than about 30 pixels, use a star nearby.

### Exposure, zoom and Stop

**Auto exposure** sets the exposure time so that the chosen star, or else the brightest one, or the disc is bright but not overexposed. The gain stays yours: the app says when it should be higher or lower. Switch it off to set the exposure time yourself.

**Zoom** shows the middle of the picture 2, 4 or 8 times larger, for example to judge the focus of a star near the center. Clicking on stars works as usual.

**STOP** (Esc) stops the focus motor. If the app ever says that the motor may still be moving, use the hand control or switch off the telescope.

To try the app without a telescope, choose Telescope › Use Simulated Telescope. Telescope › Simulated Sky changes what it points at.

## Building

Open `FocusFinder.xcodeproj` in Xcode 27 or later and run it. The project is generated: after changing `project.yml`, run `xcodegen generate`. To check a hand control without the app, run `swift run --package-path Packages/FocusFinderKit hand-control-check`.

## Development

Turn on the git hooks once per clone:

```sh
git config core.hooksPath .githooks
brew install swiftlint shellcheck actionlint
```

They check each commit for secrets, license headers, large files and lint errors, and run the Swift package tests before a push to `main`. CI repeats the secret, header, lint and test checks. Claude Code formats the Swift files it edits with Xcode's `swift-format` (rules in `.swift-format`); for your own edits, run `xcrun swift-format format -i <file>`.

## Credits

The app contains ZWO's ASI Camera SDK (MIT-style license) and libusb (LGPL 2.1); see [Vendor](Vendor). The commands for the focus motor were learned from [INDI](https://github.com/indilib/indi)'s Celestron driver.
