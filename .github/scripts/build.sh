#!/bin/bash
# .github/scripts/build.sh
#
# Purpose:
#   Builds, and optionally tests, everything Swift in the repository: each Swift package, then the
#   macOS app in FocusFinder.xcodeproj. Parts that do not exist yet are skipped, so the workflows
#   work from the first package on. The app is built without signing.
#   Usage: .github/scripts/build.sh build|test
#   Exits non-zero when a build or a test fails, or the argument is neither word.
#
# Copyright (c) 2026 David Mercer
# SPDX-License-Identifier: MIT
set -euo pipefail

# The Xcode project and its shared scheme. The app's unit tests live in "${APP}Tests".
APP="FocusFinder"

# What to do: "build" or "test".
action=${1:-}
case "$action" in
    build|test) ;;
    *) echo "usage: $0 build|test" >&2; exit 2 ;;
esac

while IFS= read -r manifest; do
    # The package's folder.
    package=$(dirname "$manifest")
    # 'swift test' fails on a package without tests, so such a package is only built.
    if [ "$action" = "test" ] && [ -d "$package/Tests" ]; then
        echo "== swift test: $package"
        swift test --package-path "$package"
    else
        echo "== swift build: $package"
        swift build --package-path "$package"
    fi
done < <(git ls-files -- 'Package.swift' '*/Package.swift')

if [ -d "$APP.xcodeproj" ]; then
    # A scheme without tests fails 'xcodebuild test', so the app is only built until it has some.
    app_action="build"
    if [ "$action" = "test" ] && [ -d "${APP}Tests" ]; then
        app_action="test"
    fi
    echo "== xcodebuild $app_action: $APP"
    xcodebuild "$app_action" \
        -project "$APP.xcodeproj" \
        -scheme "$APP" \
        -destination "platform=macOS" \
        CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
        -quiet
fi
