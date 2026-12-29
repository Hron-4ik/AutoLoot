#!/usr/bin/env python3
"""Rebuild stale AutoLoot localization binaries, build/verify the .pak, and install it to DOS2 DE.

Adapted from Truehard's install_pak.py for Divinity: Original Sin 2 Definitive Edition:
  0. Check all 19 languages in both Mods/ and Public/ for missing or stale .loca/.lsb/ClientL10n.lua
     relative to XML sources and invoke tools/build_localization.py if needed.
  1. Build and verify build/AutoLoot_<UUID>.pak via tools/build_pak.py (which validates Lua,
     dialogs, flag sync, and localization, stages from the Git commit, and checks extracted hashes).
  2. Copy the built .pak into the DOS2 DE Mods directory (checking for running EoCApp.exe, with
     optional --wait and atomic .old rename fallback on PermissionError).
  3. Compare SHA256 of the built and installed .pak files.

Usage:
    python tools/install_pak.py
    python tools/install_pak.py --divine /path/to/Divine.exe
    python tools/install_pak.py --no-build          # install already-built .pak only
    python tools/install_pak.py --wait              # wait for EoCApp.exe to exit before copying
    python tools/install_pak.py --dest /custom/Mods/AutoLoot_<UUID>.pak
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TOOLS_DIR)

from build_localization import (  # noqa: E402
    LANGUAGES,
    MODS,
    PUBLIC,
    RUNTIME_LANGUAGES,
    UUID,
    language_path,
    resolve_divine as _base_resolve_divine,
)
from build_pak import DEFAULT_OUTPUT, sha256_file  # noqa: E402

PAK_NAME = f"AutoLoot_{UUID}.pak"
DEFAULT_DEST = os.path.join(
    os.path.expanduser("~"),
    "Documents",
    "Larian Studios",
    "Divinity Original Sin 2 Definitive Edition",
    "Mods",
    PAK_NAME,
)
LOCAL_DIVINE = os.path.join(ROOT, "tools", "LsLib", "Tools", "Divine.exe")
CLIENT_L10N = os.path.join(MODS, "Story", "RawFiles", "Lua", "AutoLoot", "ClientL10n.lua")


def resolve_divine(explicit: str | None = None) -> str:
    found = _base_resolve_divine(explicit)
    if found and os.path.isfile(found):
        return found
    if os.path.isfile(LOCAL_DIVINE):
        return LOCAL_DIVINE
    return ""


def _is_stale(source: str, targets: list[str]) -> bool:
    if not os.path.isfile(source):
        return True
    src_mtime = os.path.getmtime(source)
    for target in targets:
        if not os.path.isfile(target) or src_mtime > os.path.getmtime(target):
            return True
    return False


def find_stale_languages() -> tuple[list[str], bool]:
    """Return (stale_languages, client_l10n_stale)."""
    stale: list[str] = []
    client_stale = False
    for language in LANGUAGES:
        locale = language.lower()
        lang_stale = False
        for base in (MODS, PUBLIC):
            xml_path = language_path(base, language)
            loc_dir = os.path.join(base, "Localization")
            targets = [
                os.path.join(loc_dir, f"{locale}.loca"),
                os.path.join(loc_dir, language, f"{locale}.loca"),
                os.path.join(loc_dir, f"AutoLoot_{locale}.lsb"),
            ]
            if language == "English":
                targets.append(os.path.join(loc_dir, "AutoLoot.lsb"))
            if _is_stale(xml_path, targets):
                lang_stale = True
                break
        if lang_stale:
            stale.append(language)
        if language in RUNTIME_LANGUAGES:
            mods_xml = language_path(MODS, language)
            if _is_stale(mods_xml, [CLIENT_L10N]):
                client_stale = True
    return stale, client_stale


def is_game_running() -> bool:
    if os.name != "nt":
        return False
    proc = subprocess.run(
        ["tasklist", "/FI", "IMAGENAME eq EoCApp.exe", "/NH"],
        capture_output=True,
        text=True,
    )
    return "EoCApp.exe" in (proc.stdout or "")


def wait_for_game_exit(timeout_s: int = 120) -> bool:
    deadline = time.monotonic() + timeout_s
    printed = False
    while is_game_running():
        if not printed:
            print("   Waiting for EoCApp.exe to exit...")
            printed = True
        if time.monotonic() >= deadline:
            return False
        time.sleep(1.0)
    return True


def run_step(label: str, cmd: list[str]) -> None:
    proc = subprocess.run(cmd, cwd=ROOT)
    if proc.returncode != 0:
        raise SystemExit(f"{label} failed (exit code {proc.returncode}).")


def copy_pak(pak: str, dest: str, allow_old_rename: bool) -> bool:
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    old = dest + ".old"
    for attempt in range(1, 4):
        try:
            shutil.copyfile(pak, dest)
            print("   Successfully copied to Mods directory.")
            return True
        except PermissionError:
            if not allow_old_rename:
                print(
                    f"   Attempt {attempt}: destination is locked by a running game "
                    "(pass --wait or --force-replace)."
                )
                break
            print(
                f"   Attempt {attempt}: file is locked. Trying atomic .old rename..."
            )
            try:
                if os.path.exists(old):
                    os.remove(old)
                os.rename(dest, old)
                shutil.copyfile(pak, dest)
                print("   Atomic copy succeeded via .old (restart DOS2 DE to reload).")
                return True
            except OSError as exc:
                print(f"   Attempt {attempt} failed: {exc}")
                if attempt < 3:
                    time.sleep(1.0)
    return False


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--divine",
        default=None,
        help="path to LSLib Divine.exe (default: DIVINE_EXE, PATH, or tools/LsLib/Tools/Divine.exe)",
    )
    parser.add_argument(
        "--commit",
        default="HEAD",
        help="Git commit passed to tools/build_pak.py (default: HEAD)",
    )
    parser.add_argument(
        "--output",
        default=DEFAULT_OUTPUT,
        help="built .pak path (default: build/AutoLoot_<UUID>.pak)",
    )
    parser.add_argument(
        "--dest",
        default=DEFAULT_DEST,
        help="installed .pak destination in the DOS2 DE Mods directory",
    )
    parser.add_argument(
        "--no-build",
        action="store_true",
        help="skip localization rebuild and .pak build; only install the existing .pak",
    )
    parser.add_argument(
        "--no-verify",
        action="store_true",
        help="pass --no-verify to tools/build_pak.py",
    )
    parser.add_argument(
        "--skip-validate",
        action="store_true",
        help="pass --skip-validate to tools/build_pak.py",
    )
    parser.add_argument(
        "--wait",
        action="store_true",
        help="wait for EoCApp.exe to exit before copying into Mods/",
    )
    parser.add_argument(
        "--force-replace",
        action="store_true",
        help="fall back to renaming a locked .pak to .old if copyfile raises PermissionError",
    )
    args = parser.parse_args(argv)

    pak = os.path.abspath(args.output)
    dest = os.path.abspath(args.dest)

    if not args.no_build:
        divine = resolve_divine(args.divine)
        if not divine:
            raise SystemExit(
                "Divine executable not found; pass --divine, set DIVINE_EXE, "
                f"or place Divine.exe at {LOCAL_DIVINE}."
            )

        print("0. Checking localization binaries (.loca / .lsb / ClientL10n.lua)...")
        stale, client_stale = find_stale_languages()
        if stale or client_stale:
            l10n_cmd = [
                sys.executable,
                os.path.join(TOOLS_DIR, "build_localization.py"),
                "--divine",
                divine,
            ]
            if not client_stale and len(stale) < len(LANGUAGES):
                print(f"   Stale languages: {', '.join(stale)}")
                for lang in stale:
                    run_step(
                        f"Localization rebuild ({lang})",
                        l10n_cmd + ["--only", lang],
                    )
            else:
                reason = "ClientL10n.lua stale" if client_stale else f"{len(stale)} languages stale"
                print(f"   Running full localization rebuild ({reason})...")
                run_step("Localization rebuild", l10n_cmd)
            print(
                "   NOTE: Localization artifacts were regenerated; commit them before "
                "tools/build_pak.py packages from Git."
            )
        else:
            print("   All 19 language binaries and ClientL10n.lua are up to date.")

        print("1. Building and verifying .pak via tools/build_pak.py...")
        build_cmd = [
            sys.executable,
            os.path.join(TOOLS_DIR, "build_pak.py"),
            "--divine",
            divine,
            "--commit",
            args.commit,
            "--output",
            pak,
        ]
        if args.no_verify:
            build_cmd.append("--no-verify")
        if args.skip_validate:
            build_cmd.append("--skip-validate")
        run_step("PAK build", build_cmd)
    else:
        print("0-1. Skipping build (--no-build).")

    if not os.path.isfile(pak):
        raise SystemExit(f"Built .pak not found: {pak}")

    print(f"2. Installing to: {dest}")
    if is_game_running():
        if args.wait:
            if not wait_for_game_exit():
                raise SystemExit("Timed out waiting for EoCApp.exe to exit.")
        elif not args.force_replace:
            print("   WARNING: EoCApp.exe is currently running and may lock the .pak.")

    copied = copy_pak(pak, dest, allow_old_rename=args.force_replace)

    print("3. Verifying SHA256...")
    build_hash = sha256_file(pak)
    print(f"   Build PAK SHA256:     {build_hash}")
    if os.path.isfile(dest):
        installed_hash = sha256_file(dest)
        print(f"   Installed PAK SHA256: {installed_hash}")
        if build_hash == installed_hash and copied:
            print("SUCCESS: INSTALLED AND MATCHED!")
            return 0
        if build_hash == installed_hash:
            print("INSTALLED: hashes match.")
            return 0
        print(
            "WARNING: Installed PAK does not match built PAK "
            "(close EoCApp.exe and re-run with --no-build)."
        )
        return 1

    print("WARNING: Destination PAK does not exist after copy attempt.")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
