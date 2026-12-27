#!/bin/bash
# .github/scripts/prepare-macos.sh
#
# Purpose:
#   Gets a GitHub macOS runner ready to build: selects the newest installed Xcode and, when the
#   repository has a project.yml, installs XcodeGen and generates the Xcode project.
#   Takes no arguments; needs RUNNER_TEMP, which GitHub sets. Exits non-zero when no Xcode is
#   installed, the XcodeGen download does not match its checksum, or a committed Xcode project
#   differs from what project.yml generates.
#
# Copyright (c) 2026 David Mercer
# SPDX-License-Identifier: MIT
set -euo pipefail

# The XcodeGen release to use; keep it in step with the one used locally.
XCODEGEN_VERSION="2.49.1"
# SHA-256 of that version's xcodegen.zip, as GitHub shows it on the release page. Change both together.
XCODEGEN_SHA256="85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b"

# Newest Xcode by version number (Xcode_27.2.app sorts after Xcode_26.4.app).
newest=$(find /Applications -maxdepth 1 -name 'Xcode_*.app' | sort -V | tail -1)
if [ -z "$newest" ]; then
    echo "::error::No Xcode found in /Applications" >&2
    exit 1
fi
sudo xcode-select -s "$newest"
xcodebuild -version

[ -f project.yml ] || exit 0

curl -fsSL -o "$RUNNER_TEMP/xcodegen.zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"
echo "${XCODEGEN_SHA256}  $RUNNER_TEMP/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$RUNNER_TEMP/xcodegen.zip" -d "$RUNNER_TEMP"
"$RUNNER_TEMP/xcodegen/bin/xcodegen" generate

# Only a committed project can be out of date; an ignored one is always generated fresh.
if ! git diff --exit-code -- '*.xcodeproj'; then
    echo "::error::The Xcode project is out of date. Run 'xcodegen generate' and commit the result." >&2
    exit 1
fi
