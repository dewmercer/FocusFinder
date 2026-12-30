# Focusing on the Moon, the Sun and planets

Asked for by the owner on 2026-12-30. It adds to [FocusFinder as a focusing aid](2026-12-28-focus-only-design.md), which otherwise still holds. "My call" marks choices made by Claude that the owner can overrule.

## Why

To get sharp on a large object directly, without going to a star first. (My reading; not confirmed.)

## From the owner

- The edge of the object is what focus is judged by.
- A focal reducer is used, so the whole Sun or Moon is generally in the picture.
- No warning about solar filters.

## What the user sees

1. A **Star / Disc** switch in the Focus section, remembered between starts. Star works exactly as before. Switching forgets the chosen object and is not possible while focusing.
2. In Disc mode, a click on the Moon, the Sun or a planet chooses it. A green circle follows its rim.
3. The picture's corner shows how wide the rim is, such as "7.4 pixels": how far the brightness takes to fall from the disc to the sky. The smaller, the sharper.
4. Focus with Motor, Focus by Hand and STOP work as with a star. Messages say "disc" and "edge" in place of "star".
5. Auto exposure goes by the disc's brightest part, so that it is not overexposed.

## How the edge is measured

- A circle is fitted to the outer rim, so that the night side of the Moon and a cut-off part don't mislead it.
- The rim is divided into sectors. In each, the brightness is averaged along the rim, and the edge width is **the disc's brightness divided by the steepest fall at the rim**.
- Dim sectors are left out, which removes the Moon's night side. Of the others, a low one (the 25th percentile) counts, because the day/night line only ever makes an edge look wider.
- As a ratio, the width doesn't depend on the exposure, unless the disc is overexposed. Overexposed pictures are not measured.
- Half of the width takes the place of the star's half-flux radius in `AutoFocuser`, `FocusCurve` and `KnobGuide`, as the star's width is twice its radius too.

This was tried in a throwaway calculation, with blur like that of an SCT, noise, and a little unrest of the air. Widths in pixels, by the radius of the blur:

| Object | 0 | 3 | 6 | 10 | 16 | 24 | 40 |
|---|---|---|---|---|---|---|---|
| Full Moon | 5.2 | 7.1 | 11.8 | 17.7 | 25.6 | 35.6 | 53.6 |
| Half Moon | 4.3 | 6.0 | 10.0 | 14.3 | 21.4 | 29.9 | 45.0 |
| Sun | 9.5 | 12.6 | 19.8 | 27.9 | 38.8 | 51.5 | 73.7 |
| Jupiter | 13.6 | 16.2 | 20.6 | 25.4 | 31.9 | 39.5 | 48.9 |
| Mars, 24 pixels wide | 5.7 | 7.2 | 9.6 | 10.3 | 13.3 | 12.6 | 12.6 |

The parabola of `FocusCurve`, fitted to blurs up to 16 pixels, had its lowest point within 0.1 pixels of blur from the true focus for each of them. Not tried: turbulence that distorts the rim, and a disc that is partly outside the picture.

## Approaches

- **Steepest fall around the whole rim (proposed).** Works in all cases above and evens out the air over the rim.
- **Distance between two brightness levels**, such as 75% and 25%. Good on the Moon, but nearly useless on the Sun near focus (37.0 against 37.1 pixels), because its disc gets darker toward the rim.
- **Contrast of the whole picture.** Would also use craters and sunspots, but doesn't tell how far away the focus is, which the motor's search and the advice for the knob rely on.

## Limits

- A planet that is small in the picture, like Mars above, only works close to focus. Far from focus, Star mode suits it better.
- At least a third of the bright rim has to be in the picture. Otherwise the app says so. (My call; the number is to be checked with the simulated telescope.)
- Saturn: its rings disturb the rim. Not supported.

## My calls

- **A switch, not detection:** a star far out of focus is a large disc too, so the app can't tell them apart safely.
- What was learned about the knob is kept separately for each mode, because the widths differ.
- Between measurements the disc is followed by its center and radius. When it is lost, focusing ends with a confirmed stop, as with a star.
- The motor is still moved only through `AutoFocuser`, with the same limits.
- The simulated telescope gets a choice of stars, a half Moon and a planet, drawn with the same blur as its stars.

## Left to the builder

Names, how the watcher and the focuser share the two kinds of target, the number of sectors and the smoothing.

## Done when

- Tests show that Star mode is unchanged.
- With the simulated telescope, the motor and the guided hand find the focus on a full Moon, a half Moon, the Sun and a Jupiter, from either side, also while they drift.
- `README.md` explains Disc mode, and `docs/HARDWARE-CHECKS.md` lists it, after the checks with a star.
