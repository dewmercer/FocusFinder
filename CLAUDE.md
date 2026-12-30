# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

FocusFinder is a macOS app that helps to focus Celestron SCT telescopes, using a ZWO camera over USB and the focus motor through the NexStar+ hand control, also over USB. The user clicks a star, or the Moon, the Sun or a planet, sees the width of the star or of the disc's edge in pixels, and focuses on it. README.md lists the functionality.

By the owner's decision of 2026-12-28 it is only a focusing aid: **it never moves the mount.** Earlier versions centered stars and calibrated the mount; that code is in the git history up to `7ea650d`.

`docs/HARDWARE-CHECKS.md` lists what is still to be tried on a real telescope; the design is in `docs/superpowers/specs/`.

## Commands

- Build or test everything, as CI does: `.github/scripts/build.sh build` or `.github/scripts/build.sh test`
- One package: `swift test --package-path <package>`; a single test: add `--filter <TestName>`
- Regenerate the Xcode project after adding a file to `FocusFinder/` or changing `project.yml`: `xcodegen generate`
- Run without hardware: start the app with `-simulated YES`; add `-simulatedFocusMotor NO` to try focusing by hand
- Check a real hand control: `swift run --package-path Packages/FocusFinderKit hand-control-check` (moves nothing)
- Lint Swift: `swiftlint lint`
- Format Swift: `xcrun swift-format format -i <file>`
- Lint scripts and workflows: `shellcheck --severity=warning .githooks/* .github/scripts/*.sh .claude/hooks/*.sh` and `actionlint`
- License headers and secrets: `python3 scripts/check-repo.py --all` (tracked files), `--staged`, or a list of files
- Turn on the git hooks, once per clone: `git config core.hooksPath .githooks`

## Architecture

All logic is in `Packages/FocusFinderKit`; the app (`FocusFinder/`) holds only the views, ZWO's driver and sleep/quit handling. The package's targets, each using those before it:

- **FocusCore**: calculations without devices. `StarDetector` measures stars, `DiscDetector` the edge of the Moon, the Sun and planets, `FocusCurve` and `KnobGuide` judge focus.
- **HandControl**: the serial port and the NexStar+ commands.
- **Simulation**: a telescope that answers the hand control's real bytes and draws the camera's picture, so the same code runs against it and real devices.
- **Telescope**: `StarWatcher` follows the chosen star, `DiscWatcher` measures the disc, `AutoFocuser` focuses with the motor, and `TelescopeSession` ties them to the window.

Things that are easy to get wrong:

- **Every move ends with a confirmed stop**, also on errors and cancellation. Move the focus motor only through `AutoFocuser`.
- **The motor may not be calibrated.** Then it has no limits, and `AutoFocuser` keeps it within 6000 steps of where it was.
- **Positions of the motor are judged by pictures that began after it got there.** `Frame.startTime` and all waiting use one `TelescopeClock`, which camera and session must share. `VideoCamera` reads all the time so that no old picture looks new.
- **The exposure changes by itself**, also while focusing. Compare a star's light between pictures only relative to `Frame.exposure`. `VideoCamera` leaves out the pictures that may still have the old exposure.
- **The mount may not be tracking**, so stars drift by up to 15″ a second: `StarWatcher` has to look often enough to keep the star.
- **The width shown is the half-flux diameter** (`Star.width`), not the visible edge. Code measures with the half-flux radius.
- **A disc usually isn't entirely in the picture.** With a C8, a 1.6 reducer and an ASI678MC at most 27% of the Moon's rim fits. `DiscDetector` refuses edges that don't line up, such as the line between day and night.
- **The edge's width is the disc's brightness divided by the steepest fall at its rim**, not the distance between two levels: the Sun gets darker toward its rim. Focusing uses half of it, in place of the half-flux radius.
- **Scales differ a lot between telescopes.** On a C8 a step of the focus motor changes a star's radius by about 0.24 pixels. Derive step sizes from what the star does.
- Positions are always unflipped picture pixels; `PictureGeometry` converts clicks.
- Tests of the motor use `VirtualClock`, which suits one task at a time. `SessionTests` need real time, sped up.
- An unoptimized build takes over a second per picture of a real camera, so the scheme runs Release.

## Layout the tooling expects

`build.sh` and the workflows find the code by these names; anything missing is skipped silently, so code put elsewhere is not built or tested.

- Swift packages: any tracked `Package.swift`. A package is tested only if it has a `Tests` folder; otherwise it is just built.
- The app: `FocusFinder.xcodeproj` in the root, with a shared scheme `FocusFinder`. Its tests run only when a `FocusFinderTests` folder exists, and the scheme must then include them.
- XcodeGen is optional. With a `project.yml` in the root, CI generates the project, and fails if a committed `.xcodeproj` differs from the result: run `xcodegen generate` after changing `project.yml` and never edit the project by hand.
- Third-party code goes in `Vendor/`, which SwiftLint, the header check and the pre-commit size and whitespace checks skip. ZWO's library and its libusb are there; their README files name the sources.

## How the checks fit together

- `scripts/check-repo.py` is the one header and secret check, shared by `pre-commit`, the Lint workflow and the Claude Code hook (`.claude/hooks/check-header.sh`).
- Formatting is applied only by the Claude Code hook (`.claude/hooks/format-swift.sh`), which rewrites each Swift file after an edit and reports SwiftLint findings. Neither the git hooks nor CI check formatting. `.swiftlint.yml` turns off the rules that conflict with `.swift-format`.
- SwiftLint errors stop a commit and fail CI; warnings don't.
- `pre-push` runs the package tests only for pushes to `main` (skip with `SKIP_TESTS=1`).
- The macOS jobs in `ci.yml` and `codeql.yml` start only when a tracked Swift project is found. They use the `xcode-27` runner because `macos-latest` has Xcode 26.
- Actions are pinned to commit SHAs, and downloaded tools to a version plus checksum: SwiftLint and actionlint in `lint.yml`, XcodeGen in `prepare-macos.sh`. Dependabot updates only the actions.

## Conventions

- Every source, script and YAML file starts with its path, a `Purpose:` comment, `Copyright (c) 2026 David Mercer` and `SPDX-License-Identifier: MIT`. `check-repo.py` enforces all four. The path may be on the second line, after a shebang or the `swift-tools-version` line of a `Package.swift`.
- Constants, static variables and functions are documented, including valid ranges, parameters, return values and errors thrown. SwiftLint's `missing_docs` only checks that a `///` comment exists, and skips the members of types that inherit or conform to something, so the rest is up to you.
- Data from a third-party source is credited in the app.
- Commit subjects are short and imperative, at most 72 characters, without a full stop (`commit-msg` checks the length and the full stop).
