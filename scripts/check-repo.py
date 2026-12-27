#!/usr/bin/env python3
# scripts/check-repo.py
#
# Purpose:
#   Repository hygiene checks shared by the git hook, the Claude Code hook and CI: source files must start with their
#   path and carry a Purpose comment, the MIT copyright and the SPDX identifier, and no secret (signing keys, API tokens, private keys) may be committed.
#
# Copyright (c) 2026 David Mercer
# SPDX-License-Identifier: MIT

"""Check source headers and look for secrets.

Usage:
    scripts/check-repo.py --staged     # the files staged for commit, as staged (the pre-commit hook)
    scripts/check-repo.py --all        # every tracked file, as checked out (CI)
    scripts/check-repo.py FILE...      # the named files, as on disk

Exits 1 and lists each problem when a check fails, 0 otherwise.
"""

import os
import re
import subprocess
import sys

# The repository's root folder: the parent of this script's folder.
ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
# The extensions of files that must carry the header (data, resource and project files are left out).
SOURCE_EXTENSIONS = {".swift", ".h", ".c", ".m", ".mm", ".metal", ".py", ".sh", ".yml", ".yaml"}
# How many lines from the top the header must appear within (a shebang or XML declaration may come first).
HEADER_LINES = 25
# The header's required markers, besides the path.
HEADER_MARKERS = ("Purpose:", "Copyright (c)", "SPDX-License-Identifier:")
# How many lines from the top the file's path must appear within: a shebang or Swift's "swift-tools-version" line,
# which must come first, may precede it.
PATH_LINES = 2

# File names that hold secrets and must never be committed, matched against the path's last component.
FORBIDDEN_NAMES = re.compile(
    r"^(\.env(\..+)?|settings\.local\.json|credentials\.json"
    r"|.+\.local\.xcconfig|AuthKey_.+\.p8|.+\.(p8|p12|pfx|pem|key|mobileprovision|provisionprofile|cer))$",
    re.IGNORECASE,
)
# Secret-looking content, as (description, pattern). The patterns are split so this file doesn't match itself.
FORBIDDEN_CONTENT = [
    ("a private key", re.compile("-----BEGIN ([A-Z]+ )?" + "PRIVATE KEY-----")),
    ("an AWS access key", re.compile(r"\b" + "AKIA" + r"[0-9A-Z]{16}\b")),
    ("a GitHub token", re.compile(r"\b(" + "gh" + r"[pousr]_[A-Za-z0-9]{36,}|" + "github" + r"_pat_[A-Za-z0-9_]{40,})")),
    ("an Anthropic API key", re.compile(r"\b" + "sk-" + r"ant-[A-Za-z0-9_-]{20,}")),
    ("a Slack token", re.compile(r"\b" + "xox" + r"[abprs]-[A-Za-z0-9-]{10,}")),
    ("a Google API key", re.compile(r"\b" + "AI" + r"za[0-9A-Za-z_-]{35}\b")),
]


def needs_header(path):
    """Tells whether a file must carry the license header.

    Args:
        path: The file's repository-relative path.

    Returns:
        True for source, script and CI files (by extension), apart from third-party code in Vendor/.
    """
    return os.path.splitext(path)[1] in SOURCE_EXTENSIONS and not path.startswith("Vendor/")


def check_text(path, text):
    """Checks one file's path and contents.

    Args:
        path: The file's repository-relative path, with forward slashes.
        text: Its contents (decoded leniently; binary files give noise that matches nothing).

    Returns:
        A list of problems, each "path: what is wrong"; empty when the file passes.
    """
    problems = []
    name = path.rsplit("/", 1)[-1]
    if FORBIDDEN_NAMES.match(name):
        problems.append(f"{path}: this kind of file holds secrets and must not be committed")
    if needs_header(path):
        head = "\n".join(text.splitlines()[:HEADER_LINES])
        missing = [marker for marker in HEADER_MARKERS if marker not in head]
        # The path stands alone in a comment: "// path", "# path", "/* path" or " * path".
        if path not in [line.strip().lstrip("/*#").strip() for line in text.splitlines()[:PATH_LINES]]:
            missing.insert(0, "its path on the first line")
        if missing:
            problems.append(f"{path}: header lacks {', '.join(missing)} "
                            "(expected: path, Purpose:, Copyright (c) 2026 David Mercer, SPDX-License-Identifier: MIT)")
    for description, pattern in FORBIDDEN_CONTENT:
        if pattern.search(text):
            problems.append(f"{path}: contains what looks like {description}")
    return problems


def git(*args):
    """Runs git and returns its output.

    Args:
        *args: git's arguments.

    Returns:
        The standard output, as bytes.

    Raises:
        subprocess.CalledProcessError: git failed.
    """
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout


def staged_files():
    """Lists the files staged for commit, added, copied, modified or renamed (deletions need no check).

    Returns:
        (path, contents) pairs, the contents as staged.

    Raises:
        subprocess.CalledProcessError: git failed.
    """
    names = git("diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z").decode().split("\0")
    return [(name, git("show", f":{name}").decode("utf-8", "replace")) for name in names if name]


def tracked_files():
    """Lists every tracked file, read from the working tree.

    Returns:
        (path, contents) pairs; a tracked file missing from disk is skipped.

    Raises:
        subprocess.CalledProcessError: git failed.
    """
    names = git("ls-files", "-z").decode().split("\0")
    return [(name, read(name)) for name in names if name and os.path.isfile(name)]


def read(path):
    """Reads a file leniently.

    Args:
        path: The file.

    Returns:
        Its contents, undecodable bytes replaced.

    Raises:
        OSError: The file can't be read.
    """
    with open(path, encoding="utf-8", errors="replace") as handle:
        return handle.read()


def main(argv):
    """Runs the checks.

    Args:
        argv: The command-line arguments after the program name.

    Returns:
        0 when every file passes, 1 when any fails, 2 on a usage error.
    """
    if argv == ["--staged"]:
        files = staged_files()
    elif argv == ["--all"]:
        files = tracked_files()
    elif argv and not any(a.startswith("-") for a in argv):
        # Named relative to the repository's root, whatever folder this runs from, as the header has to be.
        files = [(os.path.relpath(os.path.realpath(path), ROOT).replace(os.sep, "/"), read(path)) for path in argv]
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    problems = [problem for path, text in files for problem in check_text(path, text)]
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print(f"check-repo: {len(problems)} problem(s) in {len(files)} file(s)", file=sys.stderr)
        return 1
    print(f"check-repo: {len(files)} file(s) OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
