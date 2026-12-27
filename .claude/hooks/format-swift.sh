#!/bin/bash
# .claude/hooks/format-swift.sh
#
# Purpose:
#   Claude Code PostToolUse hook for Write and Edit: formats the Swift file Claude just wrote with
#   Xcode's swift-format (rules in .swift-format), then runs SwiftLint on it (rules in .swiftlint.yml).
#   Reads the hook's JSON on stdin. Exit status: 0 when the file is clean or is not a Swift file
#   of this project; 2 when something needs fixing, which hands the messages on stderr to Claude.
#
# Copyright (c) 2026 David Mercer
# SPDX-License-Identifier: MIT
set -uo pipefail

# The file Claude wrote; empty when the payload names none.
file=$(jq -r '.tool_input.file_path // .tool_response.filePath // empty')
case "$file" in
    "$CLAUDE_PROJECT_DIR"/*.swift) ;;
    *) exit 0 ;;
esac
[ -f "$file" ] || exit 0

# The configuration files are found from the project's root.
cd "$CLAUDE_PROJECT_DIR" || exit 0

# swift-format fails only on code it cannot parse, which Claude should hear about.
if ! output=$(xcrun swift-format format --in-place "$file" 2>&1); then
    printf 'swift-format could not format %s:\n%s\n' "$file" "$output" >&2
    exit 2
fi

if command -v swiftlint >/dev/null 2>&1; then
    # SwiftLint exits 0 when it finds only warnings, so go by its output.
    output=$(swiftlint lint --quiet --force-exclude "$file" 2>&1)
    if [ -n "$output" ]; then
        printf 'SwiftLint found problems (the file was also reformatted; re-read it before editing):\n%s\n' "$output" >&2
        exit 2
    fi
fi
exit 0
