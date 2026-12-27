#!/bin/bash
# .claude/hooks/check-header.sh
#
# Purpose:
#   Claude Code PostToolUse hook for Write and Edit: runs scripts/check-repo.py on the file Claude
#   just wrote, so a missing header or a secret is fixed at once rather than at the commit.
#   Reads the hook's JSON on stdin. Exit status: 0 when the file passes or lies outside this
#   project; 2 when it does not, which hands the problems on stderr to Claude.
#
# Copyright (c) 2026 David Mercer
# SPDX-License-Identifier: MIT
set -uo pipefail

# The file Claude wrote; empty when the payload names none.
file=$(jq -r '.tool_input.file_path // .tool_response.filePath // empty')
case "$file" in
    "$CLAUDE_PROJECT_DIR"/*) ;;
    *) exit 0 ;;
esac
[ -f "$file" ] || exit 0

python3 "$CLAUDE_PROJECT_DIR/scripts/check-repo.py" "$file" >/dev/null || exit 2
