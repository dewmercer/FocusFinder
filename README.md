# FocusFinder
Facilitates focusing and alignment of Celestron SCTs.

## Functionality

* Runs on a Mac.
* Connects to the Celestron Nextstar+ via usb to the telescopes handset.
* Connects to a ZWO camera over USB.
* Uses the motorized focuser, if available, to focus the scope.
* If no focuser is present it tells the user which way and how much to turn the focus know.
* Shows a button called Calebrate.  When clicked it observes the stars in the cameras view and moves the alt/az motors observing when the image changes and saving the backlash associated with the scope.
* Allows the user to click on or near a star and the app will move the motors to being that star to the center of the view.
* Shows a reticle overlaid on the camera image
* Presents the user with an option to specify which directions centering should finish in so that the gears are engaged.  The default is up and to the right.
* Allows the camera image to be flipeped vertically and horizontally.  

## Status

First version. It works with a simulated telescope; it has not yet been tried on a real one. [docs/HARDWARE-CHECKS.md](docs/HARDWARE-CHECKS.md) lists what to check, and which questions are open.

## Using the app

You need macOS 15 or later. Connect the ZWO camera to the Mac by USB, and the NexStar+ hand control by the USB socket at its bottom. If the hand control isn't found, install *PL2303 Serial* from the App Store, which contains the driver for its USB chip.

1. **Connect.** The app connects when it starts; press Connect after plugging something in later.
2. **Focus.** With a Celestron focus motor, the app finds the sharpest point by itself. The motor needn't be calibrated: without calibration, the app searches about 6 turns of the knob in each direction. If the motor refuses to move, calibrate it once with the hand control (Menu › Focuser › Calibration). Without a motor, the app asks for a small trial turn of the knob and then says which way and how far to turn. Focusing is most exact when the star isn't overexposed; *Auto exposure* takes care of that.
3. **Calibrate** with a star in the picture. The app moves the telescope a little in each direction and measures the backlash. This takes about a minute, so the star has to stay in the picture: do it while the mount tracks, or by day on a distant light. If a move takes the star out of the picture, the app turns back until it sees the star again and goes on with shorter moves. Do it again after turning the camera or changing the optics.
4. **Click a star** to center it. During an alignment on the hand control, press Align when the app says that the star is centered.

**Auto exposure** sets the exposure time so that the chosen star, or else the brightest one, is bright but not overexposed. It holds still while the mount moves. The gain stays yours: the app says when it should be higher or lower. Switch it off to set the exposure time yourself.

**Zoom** shows the middle of the picture 2, 4 or 8 times larger, for example to judge the focus of a centered star. Clicking on stars works as usual.

**STOP** (Esc) stops all motors. After centering was stopped, the button changes to **START**, which goes on with the same star; Esc still stops. If the app ever says that the telescope may still be moving, use the hand control or switch off the telescope.

To try the app without a telescope, choose Telescope › Use Simulated Telescope.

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

The app contains ZWO's ASI Camera SDK (MIT-style license) and libusb (LGPL 2.1); see [Vendor](Vendor). The hand control's motor commands were learned from [INDI](https://github.com/indilib/indi)'s Celestron driver.
