#!/usr/bin/env python3
# .claude/hooks/check-license-header.py
#
# Purpose:
#   Claude Code PostToolUse hook for Write and Edit: warns when a source file Claude wrote lacks the SPDX
#   license identifier or the copyright notice near its top. It never blocks the write.
#
# Copyright (c) 2026 David Mercer
# SPDX-License-Identifier: MIT

import json
import os
import sys

# The extensions of files that carry the header (data, resource and project files are left out).
SOURCE_EXTENSIONS = {".swift", ".h", ".c", ".m", ".mm", ".metal", ".py", ".sh", ".yml", ".yaml"}
# How many lines from the top the header must start within (a shebang or XML declaration may come first).
HEADER_LINES = 25


def main():
    """Reads the hook payload on stdin and prints a warning as hook JSON when the header is incomplete.

    Returns:
        0 always, so a missing header warns but never blocks.
    """
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    path = (payload.get("tool_input") or {}).get("file_path") or (payload.get("tool_response") or {}).get("filePath")
    if not path or os.path.splitext(path)[1] not in SOURCE_EXTENSIONS or not os.path.isfile(path):
        return 0
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            head = "".join(handle.readline() for _ in range(HEADER_LINES))
    except OSError:
        return 0
    missing = []
    if "SPDX-License-Identifier:" not in head:
        missing.append("an SPDX-License-Identifier line")
    if "Copyright (c)" not in head:
        missing.append("a copyright notice")
    if not missing:
        return 0
    message = (f"{os.path.basename(path)} lacks {' and '.join(missing)} in its header "
               "(expected: path, Purpose:, 'Copyright (c) 2026 David Mercer', 'SPDX-License-Identifier: MIT').")
    print(json.dumps({
        "systemMessage": message,
        "hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": message},
    }))
    return 0


if __name__ == "__main__":
    sys.exit(main())
