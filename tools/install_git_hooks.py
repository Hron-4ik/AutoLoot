#!/usr/bin/env python3
"""Enable the repository Git hooks stored in .githooks/.

Currently this installs the post-commit hook that auto-pushes the current
branch to origin after every commit.

Usage:
    python tools/install_git_hooks.py
"""

from __future__ import annotations

import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOOKS_PATH = ".githooks"


def main() -> int:
    subprocess.run(
        ["git", "config", "core.hooksPath", HOOKS_PATH], cwd=ROOT, check=True
    )
    print(f"OK: core.hooksPath={HOOKS_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
