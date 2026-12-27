# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

FocusFinder is a macOS app that helps focus and align Celestron SCT telescopes, using a ZWO camera over USB and the mount through its NexStar+ hand controller, also over USB. README.md lists the intended functionality.

**There is no app code yet**, only the hooks, lint rules and CI. When the first Swift package or Xcode project is added, update this file with the real architecture and drop this paragraph.

## Commands

- Build or test everything, as CI does: `.github/scripts/build.sh build` or `.github/scripts/build.sh test`
- One package: `swift test --package-path <package>`; a single test: add `--filter <TestName>`
- Lint Swift: `swiftlint lint` (it fails with "no lintable files" while there is no Swift)
- Format Swift: `xcrun swift-format format -i <file>`
- Lint scripts and workflows: `shellcheck --severity=warning .githooks/* .github/scripts/*.sh .claude/hooks/*.sh` and `actionlint`
- License headers and secrets: `python3 scripts/check-repo.py --all` (tracked files), `--staged`, or a list of files
- Turn on the git hooks, once per clone: `git config core.hooksPath .githooks`

## Layout the tooling expects

`build.sh` and the workflows find the code by these names; anything missing is skipped silently, so code put elsewhere is not built or tested.

- Swift packages: any tracked `Package.swift`. A package is tested only if it has a `Tests` folder; otherwise it is just built.
- The app: `FocusFinder.xcodeproj` in the root, with a shared scheme `FocusFinder`. Its tests run only when a `FocusFinderTests` folder exists, and the scheme must then include them.
- XcodeGen is optional. With a `project.yml` in the root, CI generates the project, and fails if a committed `.xcodeproj` differs from the result: run `xcodegen generate` after changing `project.yml` and never edit the project by hand.
- Third-party code goes in `Vendor/`, which SwiftLint and the header check skip. The 2 MB limit on committed files still applies there.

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
