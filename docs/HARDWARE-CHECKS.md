# Checks on real hardware

Everything was tested against a simulated telescope. These checks need the real one. Do them in this order; the first ones decide whether the rest can work.

Keep a hand on the mount's power switch for the first moves. If the telescope doesn't stop, switch it off.

## 1. The hand control, without the app

Plug the hand control's USB cable into the Mac, switch the telescope on, and run in the project's folder:

```sh
swift run --package-path Packages/FocusFinderKit hand-control-check
```

- [ ] It lists the port as "likely a hand control" and prints the versions of the hand control and both motors.
- [ ] With a focus motor: it prints its position and limits. With "none, not calibrated", does the motor move all the same when the app focuses? If the app says that it doesn't, Menu › Focuser › Calibration on the hand control comes first.

Then the same with `--move`, which asks before it turns the telescope right by about half an arcminute:

- [ ] It says "Moved and stopped", and the motor was heard for about half a second.

## 2. The question that decides about alignment

- [ ] Start an alignment on the hand control. When it asks you to center the star, run `hand-control-check --move` again. **Does the telescope move?** If not, the app can center stars only before or after an alignment, and the design has to change.
- [ ] At that same point, does a star stay in the camera's picture or drift out? This shows whether the mount already tracks.

## 3. The app by day, on a distant light or lamp

- [ ] Camera and hand control connect, and the names are right.
- [ ] Unplug the camera, then plug it in and press Connect. The same with the hand control.
- [ ] Calibrate. Is the backlash plausible, and nearly the same when repeated?
- [ ] When a move takes the star out of the picture while calibrating, the app says "The star left the picture. Turning back…", the star comes back and calibrating goes on.
- [ ] Does the mount go on tracking after a move? Watch a star after calibrating: if it stands still before and drifts afterwards, the stop also ended the tracking, and the app has to turn it on again.
- [ ] Press Stop during a move: the motor stops within a second.
- [ ] Quit during a move, and close the lid during a move: the motor stops.

## 4. Under the stars

- [ ] Auto exposure settles within a few seconds on a bright and on a dim star, and doesn't swing back and forth. If it does, more than two pictures still have the old exposure after a change (`outdatedPictures` in `VideoCamera.swift`).
- [ ] Press STOP while a star is being centered, then START: the same star ends in the center.
- [ ] Click a star. It ends in the center, and the last moves were right and up: afterwards pressing right or up on the hand control moves the star at once, without a delay.
- [ ] The same with the finish directions left and down. If the directions are swapped, note which axis.
- [ ] Click stars with the picture flipped each way.
- [ ] Focus with the motor from about a quarter turn on either side. Does it end at the same position both times?
- [ ] Focus by hand. Is "clockwise" right, as seen from behind the telescope?
- [ ] In which direction is it best to finish focusing? The app arrives from the lower positions; Celestron recommends ending counterclockwise, against the mirror's weight.
