#!/usr/bin/env python3
"""Validate AutoLoot Lua scripts, dialog .lsj files, and localization.

Usage:
    python tools/validate.py                    # full check (uses DIVINE_EXE / PATH)
    python tools/validate.py --skip-binaries    # skip .loca/.lsb checks (e.g. CI)
    python tools/validate.py --divine /path/to/Divine.exe
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_localization  # noqa: E402

UUID = build_localization.UUID
MODS = os.path.join(ROOT, "Mods", "AutoLoot_" + UUID)
LUA_DIR = os.path.join(MODS, "Story", "RawFiles", "Lua")
DIALOG_DIR = os.path.join(MODS, "Story", "Dialogs")


def check_lua() -> bool:
    lua_files = sorted(
        glob.glob(os.path.join(LUA_DIR, "**", "*.lua"), recursive=True)
    )
    if not lua_files:
        print("FAIL: no Lua files found under %s" % LUA_DIR)
        return False

    try:
        from luaparser import ast  # type: ignore
    except ImportError:
        ast = None

    luac = shutil.which("luac5.3") or shutil.which("luac")
    if ast is None and luac is None:
        print(
            "FAIL: neither 'luaparser' nor 'luac5.3'/'luac' is available to check Lua syntax"
        )
        return False

    failures: list[str] = []
    for path in lua_files:
        rel = os.path.relpath(path, ROOT)
        if ast is not None:
            try:
                with open(path, encoding="utf-8") as handle:
                    ast.parse(handle.read())
            except Exception as exc:
                failures.append("%s (luaparser): %s" % (rel, exc))
        if luac is not None:
            proc = subprocess.run(
                [luac, "-p", path], capture_output=True, text=True
            )
            if proc.returncode != 0:
                detail = (proc.stderr or proc.stdout).strip()
                failures.append("%s (%s): %s" % (rel, os.path.basename(luac), detail))

    if failures:
        print("FAIL: Lua validation failed (%d):" % len(failures))
        for item in failures:
            print("  -", item)
        return False

    checkers = []
    if ast is not None:
        checkers.append("luaparser")
    if luac is not None:
        checkers.append(os.path.basename(luac))
    print("OK: Lua syntax valid (%d files via %s)" % (len(lua_files), ", ".join(checkers)))
    return True


def check_dialogs() -> bool:
    dialog_files = sorted(glob.glob(os.path.join(DIALOG_DIR, "*.lsj")))
    if not dialog_files:
        print("FAIL: no .lsj dialog files found under %s" % DIALOG_DIR)
        return False

    failures: list[str] = []
    for path in dialog_files:
        rel = os.path.relpath(path, ROOT)
        try:
            with open(path, encoding="utf-8") as handle:
                data = json.load(handle)
        except Exception as exc:
            failures.append("%s: invalid JSON (%s)" % (rel, exc))
            continue

        try:
            nodes = data["save"]["regions"]["dialog"]["nodes"][0]["node"]
        except (KeyError, IndexError, TypeError) as exc:
            failures.append("%s: unexpected dialog structure (%s)" % (rel, exc))
            continue

        seen: set[str] = set()
        for idx, node in enumerate(nodes):
            uid = node.get("UUID", {}).get("value")
            if not uid:
                failures.append("%s: node[%d] missing UUID" % (rel, idx))
                continue
            if uid in seen:
                failures.append("%s: duplicate node UUID %s" % (rel, uid))
            seen.add(uid)

        for node in nodes:
            uid = node.get("UUID", {}).get("value", "?")
            for flag_key in ("checkflags", "setflags"):
                if flag_key in node and not node[flag_key]:
                    failures.append(
                        "%s: node %s has empty %s" % (rel, uid, flag_key)
                    )
            for ch_group in node.get("children", []):
                for ch in ch_group.get("child", []):
                    target = ch.get("UUID", {}).get("value")
                    if target not in seen:
                        failures.append(
                            "%s: node %s references missing child %s"
                            % (rel, uid, target)
                        )

    if failures:
        print("FAIL: dialog validation failed (%d):" % len(failures))
        for item in failures:
            print("  -", item)
        return False

    print("OK: Dialogs valid (%d .lsj files)" % len(dialog_files))
    return True


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--divine",
        default=None,
        help="path to LSLib Divine.exe (default: DIVINE_EXE env var or PATH)",
    )
    parser.add_argument(
        "--skip-binaries",
        action="store_true",
        help="skip .loca/.lsb binary checks during localization validation",
    )
    args = parser.parse_args(argv)

    lua_ok = check_lua()
    dialogs_ok = check_dialogs()
    l10n_rc = build_localization.validate(
        verbose=True, divine=args.divine, skip_binaries=args.skip_binaries
    )
    return 0 if (lua_ok and dialogs_ok and l10n_rc == 0) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
