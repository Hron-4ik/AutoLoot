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
import re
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
            dialog_root = data["save"]["regions"]["dialog"]["nodes"][0]
            nodes = dialog_root["node"]
        except (KeyError, IndexError, TypeError) as exc:
            failures.append("%s: unexpected dialog structure (%s)" % (rel, exc))
            continue

        seen: set[str] = set()
        by_id: dict[str, dict] = {}
        for idx, node in enumerate(nodes):
            uid = node.get("UUID", {}).get("value")
            if not uid:
                failures.append("%s: node[%d] missing UUID" % (rel, idx))
                continue
            if uid in seen:
                failures.append("%s: duplicate node UUID %s" % (rel, uid))
            seen.add(uid)
            by_id[uid] = node

        roots: list[str] = []
        for entry in dialog_root.get("RootNodes", []):
            r_uid = (
                entry.get("RootNodes", {}).get("value")
                if isinstance(entry, dict) and "RootNodes" in entry
                else None
            )
            if not r_uid or r_uid not in seen:
                failures.append("%s: invalid RootNode %r" % (rel, r_uid))
            else:
                roots.append(r_uid)
        if not roots:
            failures.append("%s: no valid RootNodes" % rel)

        reachable: set[str] = set()
        stack = list(roots)
        while stack:
            cur = stack.pop()
            if cur in reachable or cur not in by_id:
                continue
            reachable.add(cur)
            cur_node = by_id[cur]
            for ch_group in cur_node.get("children", []):
                for ch in ch_group.get("child", []):
                    t = ch.get("UUID", {}).get("value")
                    if t:
                        stack.append(t)
            jt = cur_node.get("jumptarget", {}).get("value")
            if jt:
                stack.append(jt)
        for unreach in sorted(seen - reachable):
            failures.append("%s: unreachable node %s" % (rel, unreach))

        for node in nodes:
            uid = node.get("UUID", {}).get("value", "?")
            for flag_key in ("checkflags", "setflags"):
                if flag_key in node:
                    groups = node[flag_key]
                    if not groups:
                        failures.append(
                            "%s: node %s has empty %s" % (rel, uid, flag_key)
                        )
                    else:
                        for grp in groups:
                            fgs = grp.get("flaggroup") if isinstance(grp, dict) else None
                            if fgs is not None and not fgs:
                                failures.append(
                                    "%s: node %s has empty %s.flaggroup" % (rel, uid, flag_key)
                                )
                            for fg in fgs or []:
                                fl = fg.get("flag") if isinstance(fg, dict) else None
                                if fl is not None and not fl:
                                    failures.append(
                                        "%s: node %s has empty %s.flaggroup.flag" % (rel, uid, flag_key)
                                    )
            ch_groups = node.get("children", [])
            if len(ch_groups) > 1:
                failures.append(
                    "%s: node %s has %d children entries (must be 1)"
                    % (rel, uid, len(ch_groups))
                )
            outgoing = 0
            for ch_group in ch_groups:
                if "child" in ch_group and not ch_group["child"]:
                    failures.append(
                        "%s: node %s has empty child list" % (rel, uid)
                    )
                child_ids: set[str] = set()
                for ch in ch_group.get("child", []):
                    target = ch.get("UUID", {}).get("value")
                    if target not in seen:
                        failures.append(
                            "%s: node %s references missing child %s"
                            % (rel, uid, target)
                        )
                    if target in child_ids:
                        failures.append(
                            "%s: node %s has duplicate child ref %s"
                            % (rel, uid, target)
                        )
                    child_ids.add(target)
                    outgoing += 1
            jt = node.get("jumptarget", {}).get("value")
            if jt is not None:
                if jt not in seen:
                    failures.append(
                        "%s: node %s references missing jumptarget %s" % (rel, uid, jt)
                    )
                outgoing += 1
            is_end = node.get("endnode", {}).get("value") is True
            if not is_end and outgoing == 0:
                failures.append("%s: non-endnode %s has no outgoing links" % (rel, uid))

    if failures:
        print("FAIL: dialog validation failed (%d):" % len(failures))
        for item in failures:
            print("  -", item)
        return False

    print("OK: Dialogs valid (%d .lsj files)" % len(dialog_files))
    return True


def check_flag_sync() -> bool:
    settings_path = os.path.join(DIALOG_DIR, "AutoLoot_SettingsMenu.lsj")
    config_path = os.path.join(LUA_DIR, "AutoLoot", "Config.lua")
    bootstrap_path = os.path.join(LUA_DIR, "BootstrapServer.lua")
    with open(settings_path, encoding="utf-8") as f:
        dialog_text = f.read()
    with open(config_path, encoding="utf-8") as f:
        config_text = f.read()
    with open(bootstrap_path, encoding="utf-8") as f:
        bootstrap_text = f.read()

    on_off_pat = re.compile(r'"(AutoLoot_(On|Off)_[A-Za-z0-9_]+)"')
    dialog_flags = {m.group(1) for m in on_off_pat.finditer(dialog_text)}
    adv_block = re.search(r"ADVANCED_SETTING_FLAGS\s*=\s*\{(.*?)\}", bootstrap_text, re.DOTALL)
    adv_suffixes = set(re.findall(r"^\s*([A-Za-z0-9_]+)\s*=", adv_block.group(1), re.MULTILINE)) if adv_block else set()
    failures: list[str] = []
    for flag in sorted(dialog_flags):
        if flag not in config_text:
            failures.append("flag %s used in SettingsMenu.lsj missing from Config.lua" % flag)
        suffix = flag.split("_", 2)[2]
        if flag not in bootstrap_text and suffix not in adv_suffixes:
            failures.append("flag %s used in SettingsMenu.lsj missing from BootstrapServer.lua" % flag)
        mate = flag.replace("AutoLoot_On_", "AutoLoot_Off_") if "_On_" in flag else flag.replace("AutoLoot_Off_", "AutoLoot_On_")
        if mate not in dialog_flags:
            failures.append("flag %s has no matching %s in SettingsMenu.lsj" % (flag, mate))

    # meta.lsx handles must exist in English XML
    meta_path = os.path.join(MODS, "meta.lsx")
    if os.path.isfile(meta_path):
        with open(meta_path, encoding="utf-8") as f:
            meta_text = f.read()
        meta_handles = set(re.findall(r'handle="(AutoLoot_[^"]+)"', meta_text))
        for tree_name, base in (("Mods", MODS), ("Public", build_localization.PUBLIC)):
            en = dict(build_localization.read_xml(build_localization.language_path(base, "English")))
            for h in sorted(meta_handles):
                if h not in en:
                    failures.append("meta.lsx handle %s missing from %s/English XML" % (h, tree_name))

    if failures:
        print("FAIL: flag/meta sync failed (%d):" % len(failures))
        for item in failures:
            print("  -", item)
        return False
    print("OK: Dialog flag pairs (%d) and meta.lsx handles synced" % (len(dialog_flags) // 2))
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
    sync_ok = check_flag_sync()
    l10n_rc = build_localization.validate(
        verbose=True, divine=args.divine, skip_binaries=args.skip_binaries
    )
    return 0 if (lua_ok and dialogs_ok and sync_ok and l10n_rc == 0) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
