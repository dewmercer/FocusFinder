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

## Development

Turn on the git hooks once per clone:

```sh
git config core.hooksPath .githooks
brew install swiftlint shellcheck actionlint
```

They check each commit for secrets, license headers, large files and lint errors, and run the Swift package tests before a push to `main`. CI repeats the secret, header, lint and test checks. Claude Code formats the Swift files it edits with Xcode's `swift-format` (rules in `.swift-format`); for your own edits, run `xcrun swift-format format -i <file>`.
