# FocusFinder as a focusing aid

Asked for by the owner on 2026-12-28. It replaces the [first design](2026-12-27-focusfinder-design.md), whose constraints about the focus motor and the hand control still hold. "My call" marks choices made by Claude that nobody has confirmed.

## What it does

1. Connects to a ZWO camera and to the NexStar+ hand control, both over USB.
2. A click on a star chooses it. The picture then shows its width in pixels, renewed with each picture, also while focusing.
3. Focus with Motor finds the sharpest point for the chosen star. It needs a chosen star.
4. Reticle and zoom (1, 2, 4 or 8 times).

## What it no longer does

It never moves the mount: no centering, no calibration of the mount, no backlash, no finish directions.

## My calls

- **The width is the half-flux diameter:** the circle that holds half of the star's light. The visible edge depends on the exposure, which the app changes while focusing. The number of all pixels covered does too.
- **Kept, though not mentioned:** auto exposure, exposure and gain, flipping the picture, focusing by hand when there is no motor, and the simulated telescope.
- Settings of earlier versions are read; the mount's calibration in them is ignored.
