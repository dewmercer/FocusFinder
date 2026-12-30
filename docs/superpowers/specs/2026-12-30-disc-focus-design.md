# Focusing on the Moon, the Sun and planets

Asked for by the owner on 2026-12-30. It adds to [FocusFinder as a focusing aid](2026-12-28-focus-only-design.md), which otherwise still holds. "My call" marks choices made by Claude that the owner can overrule.

## Why

To get sharp on a large object directly, without going to a star first. (My reading; not confirmed.)

## From the owner

- The edge of the object is what focus is judged by.
- The telescope has a focal length of 2032 mm, with a focal reducer of 1.6, and the camera is a ZWO ASI678MC.
- The owner generally sees the whole Sun or Moon. By calculation the camera can't: see below.
- No warning about solar filters.

## The picture with this equipment

Read as 2032 / 1.6 = 1270 mm (f/6.25). The ASI678MC has 3840 × 2160 pixels of 2 µm, which `VideoCamera` averages 2 × 2 to 1920 × 1080 pixels of 0.65″: 20.8′ × 11.7′ of sky. The Moon is about 2870 pixels wide and the Sun about 2950, so **only an arc of the rim fits, at most 27% of it.** The whole disc would need a total focal length below about 480 mm. The design therefore has to work with an arc, and works with a whole disc too.

## What the user sees

1. A **Star / Disc** switch in the Focus section, remembered between starts. Star works exactly as before. Switching forgets the chosen object and is not possible while focusing.
2. In Disc mode, a click on the Moon, the Sun or a planet chooses it. A green line follows the part of its rim that is in the picture.
3. The picture's corner shows how wide the rim is, such as "7.4 pixels": how far the brightness takes to fall from the disc to the sky. The smaller, the sharper.
4. Focus with Motor, Focus by Hand and STOP work as with a star. Messages say "disc" and "edge" in place of "star".
5. Auto exposure goes by the disc's brightest part, so that it is not overexposed.

## How the edge is measured

- A circle is fitted to the part of the outer rim that is in the picture, so that the night side of the Moon and a cut-off part don't mislead it.
- The rim is divided into sectors. In each, the brightness is averaged along the rim, and the edge width is **the disc's brightness divided by the steepest fall at the rim**.
- Dim sectors are left out, which removes the Moon's night side. Of the others, a low one (the 25th percentile) counts, because the day/night line only ever makes an edge look wider.
- The rim is refused when neighboring sectors don't line up: the places where they fall to half their brightness, measured from the circle, then jump. This tells the rim from the day/night line and from dark plains on the Moon.
- As a ratio, the width doesn't depend on the exposure, unless the disc is overexposed. Overexposed pictures are not measured.
- Half of the width takes the place of the star's half-flux radius in `AutoFocuser`, `FocusCurve` and `KnobGuide`, as the star's width is twice its radius too.

### Tried with this equipment

A throwaway simulation drew what the app would get: the Moon from NASA's map of its surface and heights, the Sun with its darker rim and spots, the blur of an f/6.25 SCT with its central shadow, air that blurs and bends the rim, and the camera's noise at gain 200. A step of the motor was taken to change the blur's radius by 0.15 pixels. Edge widths in pixels by steps from focus, the mean of both sides, in ordinary air (2″):

| Scene | Rim measured | 0 | 20 | 40 | 80 | 150 | 300 | 500 |
|---|---|---|---|---|---|---|---|---|
| Sun | 18% | 9.4 | 12.3 | 19.6 | 32.0 | 50.0 | 78.2 | 102.7 |
| Full Moon | 12% | 4.5 | 6.2 | 10.6 | 18.4 | 32.4 | 58.3 | 85.3 |
| Half Moon | 10% | 5.0 | 6.8 | 12.1 | 19.5 | 33.6 | 58.1 | 86.5 |
| Crescent | 10% | 4.8 | 6.6 | 11.4 | 19.1 | 33.2 | 56.4 | 81.6 |

- The final search of `AutoFocuser` (15 positions, 5 pictures each) was imitated 8 times, 3 of them in poor air (4″). It ended at most 1 step from the true focus, and no picture went unmeasured.
- Without the rule about sectors that don't line up, the day/night line alone was accepted, and sometimes the inside of the full Moon. The typical jump (75th percentile) was at most 22 pixels on real rims and at least 49 on false ones, so a limit of about 35 separates them. It was found afterwards on these same scenes, and not in poor air.
- **Found while building:** the steepest place is no good for that rule. Far out of focus the telescope's ring makes two of them, and a real rim is refused. Where the brightness falls to half, the jump was at most 4.5 pixels on 60 pictures of real rims, up to 1000 steps from focus and in poor air too, and at least 7.5 on nearly all false ones. The limit is 6 pixels. The rest was noise in the empty sky, so a sector also has to have a quarter of the brightest place's light. The app's own code then measured all 60 and refused all 36 false ones.
- Not tried in these pictures: drift, clouds, the coarse search from far away, and the real telescope. The simulated telescope covers drift and the coarse search.

### Tried first, with a whole disc

This was tried in a throwaway calculation, with blur like that of an SCT, noise, and a little unrest of the air. Widths in pixels, by the radius of the blur:

| Object | 0 | 3 | 6 | 10 | 16 | 24 | 40 |
|---|---|---|---|---|---|---|---|
| Full Moon | 5.2 | 7.1 | 11.8 | 17.7 | 25.6 | 35.6 | 53.6 |
| Half Moon | 4.3 | 6.0 | 10.0 | 14.3 | 21.4 | 29.9 | 45.0 |
| Sun | 9.5 | 12.6 | 19.8 | 27.9 | 38.8 | 51.5 | 73.7 |
| Jupiter | 13.6 | 16.2 | 20.6 | 25.4 | 31.9 | 39.5 | 48.9 |
| Mars, 24 pixels wide | 5.7 | 7.2 | 9.6 | 10.3 | 13.3 | 12.6 | 12.6 |

The parabola of `FocusCurve`, fitted to blurs up to 16 pixels, had its lowest point within 0.1 pixels of blur from the true focus for each of them.

## Approaches

- **Steepest fall around the whole rim (proposed).** Works in all cases above and evens out the air over the rim.
- **Distance between two brightness levels**, such as 75% and 25%. Good on the Moon, but nearly useless on the Sun near focus (37.0 against 37.1 pixels), because its disc gets darker toward the rim.
- **Contrast of the whole picture.** Would also use craters and sunspots, but doesn't tell how far away the focus is, which the motor's search and the advice for the knob rely on.

## Limits

- A planet that is small in the picture, like Mars above, only works close to focus. Far from focus, Star mode suits it better.
- Some bright rim has to be in the picture, with sky beside it. 10% of the rim was enough. With too little, or only the day/night line, the app says to bring the bright edge into the picture. (My call; it replaces "at least a third", which would always have refused with this equipment.)
- Saturn: its rings disturb the rim. Not supported.

## My calls

- **A switch, not detection:** a star far out of focus is a large disc too, so the app can't tell them apart safely.
- What was learned about the knob is kept separately for each mode, because the widths differ.
- Between measurements the disc is followed by its rim, whose center is usually outside the picture. When it is lost, focusing ends with a confirmed stop, as with a star.
- The motor is still moved only through `AutoFocuser`, with the same limits.
- The simulated telescope gets a choice of stars, a half Moon and the Sun, larger than the picture, and a planet, drawn with the same blur as its stars.

## Left to the builder

Names, how the watcher and the focuser share the two kinds of target, the number of sectors and the smoothing.

## Done when

- Tests show that Star mode is unchanged.
- The day/night line alone, and a picture filled by the disc, are refused.
- With the simulated telescope, the motor and the guided hand find the focus on a full Moon, a half Moon, the Sun and a Jupiter, from either side, also while they drift.
- `README.md` explains Disc mode, and `docs/HARDWARE-CHECKS.md` lists it, after the checks with a star.
