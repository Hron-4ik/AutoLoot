#!/usr/bin/env python3
"""Stage Mods/ and Public/, build the AutoLoot .pak with LSLib Divine, and verify it.

Usage:
    python tools/build_pak.py
    python tools/build_pak.py --divine /path/to/Divine.exe
    python tools/build_pak.py --output build/custom.pak --no-verify
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_localization import UUID, resolve_divine  # noqa: E402

DEFAULT_OUTPUT = os.path.join(ROOT, "build", f"AutoLoot_{UUID}.pak")
STAGE_DIR = os.path.join(ROOT, "build", "stage")
VERIFY_DIR = os.path.join(ROOT, "build", "verify")


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def collect_hashes(base: str) -> dict[str, str]:
    result: dict[str, str] = {}
    for dirpath, _, filenames in os.walk(base):
        for name in filenames:
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, base).replace("\\", "/")
            result[rel] = sha256_file(full)
    return result


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--divine",
        default=None,
        help="path to LSLib Divine.exe (default: DIVINE_EXE env var or PATH)",
    )
    parser.add_argument(
        "--output",
        default=DEFAULT_OUTPUT,
        help="output .pak path (default: build/AutoLoot_<UUID>.pak)",
    )
    parser.add_argument(
        "--no-verify",
        action="store_true",
        help="skip extracting and comparing the built .pak against staging",
    )
    args = parser.parse_args(argv)

    divine = resolve_divine(args.divine)
    if not divine or not os.path.isfile(divine):
        raise SystemExit(
            "Divine executable not found; pass --divine or set DIVINE_EXE."
        )

    output = os.path.abspath(args.output)
    os.makedirs(os.path.dirname(output), exist_ok=True)

    if os.path.exists(STAGE_DIR):
        shutil.rmtree(STAGE_DIR)
    os.makedirs(STAGE_DIR, exist_ok=True)

    for folder in ("Mods", "Public"):
        src = os.path.join(ROOT, folder)
        dst = os.path.join(STAGE_DIR, folder)
        shutil.copytree(src, dst)

    proc = subprocess.run(
        [
            divine,
            "-g",
            "dos2de",
            "-a",
            "create-package",
            "-s",
            STAGE_DIR,
            "-d",
            output,
        ],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit("Divine create-package failed")

    staged = collect_hashes(STAGE_DIR)
    if not args.no_verify:
        if os.path.exists(VERIFY_DIR):
            shutil.rmtree(VERIFY_DIR)
        os.makedirs(VERIFY_DIR, exist_ok=True)

        ext = subprocess.run(
            [
                divine,
                "-g",
                "dos2de",
                "-a",
                "extract-package",
                "-s",
                output,
                "-d",
                VERIFY_DIR,
            ],
            capture_output=True,
            text=True,
        )
        if ext.returncode != 0:
            sys.stderr.write(ext.stdout)
            sys.stderr.write(ext.stderr)
            raise SystemExit("Divine extract-package failed")

        extracted = collect_hashes(VERIFY_DIR)
        missing = sorted(set(staged) - set(extracted))
        extra = sorted(set(extracted) - set(staged))
        mismatched = sorted(
            k for k in set(staged) & set(extracted) if staged[k] != extracted[k]
        )
        if missing or extra or mismatched:
            if missing:
                print("Missing in PAK:", missing)
            if extra:
                print("Extra in PAK:", extra)
            if mismatched:
                print("Hash mismatch:", mismatched)
            raise SystemExit("PAK verification failed")
        print("Verified: %d/%d files match staging" % (len(staged), len(staged)))
    else:
        print("Staged: %d files (verification skipped)" % len(staged))

    size = os.path.getsize(output)
    digest = sha256_file(output)
    print("Output: %s" % output)
    print("Size:   %d bytes" % size)
    print("SHA256: %s" % digest)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
