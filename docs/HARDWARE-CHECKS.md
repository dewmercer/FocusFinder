# Checks on real hardware

Everything was tested against a simulated telescope. These checks need the real one. Do them in this order; the first ones decide whether the rest can work.

Watch the focus motor when it moves for the first time. If it doesn't stop, switch the telescope off.

## 1. The hand control, without the app

Plug the hand control's USB cable into the Mac, switch the telescope on, and run in the project's folder:

```sh
swift run --package-path Packages/FocusFinderKit hand-control-check
```

- [ ] It lists the port as "likely a hand control" and prints the hand control's version.
- [ ] With a focus motor: it prints its position and limits. With "none, not calibrated", does the motor move all the same when the app focuses? If the app says that it doesn't, Menu › Focuser › Calibration on the hand control comes first.

## 2. The app by day, on a distant light or lamp

- [ ] Camera and hand control connect, and the names are right.
- [ ] Unplug the camera, then plug it in and press Connect. The same with the hand control.
- [ ] Click the light: the circle and its size appear, and the size changes when the focus does.
- [ ] Press Stop while the motor focuses: it stops within a second.
- [ ] Quit while it focuses, and close the lid while it focuses: the motor stops.

## 3. Under the stars

- [ ] Auto exposure settles within a few seconds on a bright and on a dim star, and doesn't swing back and forth. If it does, more than two pictures still have the old exposure after a change (`outdatedPictures` in `VideoCamera.swift`).
- [ ] Click stars with the picture flipped each way.
- [ ] Focus with the motor from about a quarter turn on either side. Does it end at the same position both times?
- [ ] Focus by hand. Is "clockwise" right, as seen from behind the telescope?
- [ ] In which direction is it best to finish focusing? The app arrives from the lower positions; Celestron recommends ending counterclockwise, against the mirror's weight.

## 4. On the Moon or the Sun

After the checks with a star, because focusing is the same there. Choose Disc in the Focus section.

- [ ] Click on the disc: the green line lies on its edge, and the width changes when the focus does.
- [ ] Point at the inside of the disc, and at the Moon's line between day and night: a click says that there is no bright edge.
- [ ] Auto exposure settles, and the disc isn't overexposed.
- [ ] Focus with the motor from about a quarter turn on either side. Does it end at the same position both times, and at the same as with a star?
- [ ] Focus by hand.
