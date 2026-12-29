#!/usr/bin/env python3
"""Regenerate AutoLoot localization artifacts from the XML source of truth.

The XML files under
    Mods/AutoLoot_<UUID>/Localization/<Language>/<language>.xml
    Public/AutoLoot_<UUID>/Localization/<Language>/<language>.xml
are the only hand-edited localization inputs. Everything else is generated:

    Localization/<language>.loca              (root copy)
    Localization/<Language>/<language>.loca   (per-language copy)
    Localization/AutoLoot_<language>.lsb      (TranslatedStringKeys resource)
    Localization/AutoLoot.lsb                 (English fallback copy)
    Story/RawFiles/Lua/AutoLoot/ClientL10n.lua (runtime override tables)

`ClientL10n.lua` exists because some fan packs translate the game by replacing
`Data/Localization/English.pak` while leaving `language.lsx` at `English`. The
mod's own `english.loca` then wins for every handle the fan pack does not carry,
so the client must re-apply the real translation per handle at runtime.

Usage:
    python tools/build_localization.py                  # regenerate everything (uses DIVINE_EXE / PATH)
    python tools/build_localization.py --divine <path>  # explicit Divine.exe path
    python tools/build_localization.py --check          # validate XML + binaries
    python tools/build_localization.py --check --skip-binaries  # validate XML/Lua only
    python tools/build_localization.py --only Thai      # one language
    python tools/build_localization.py --skip-lsb       # skip .lsb rebuild
"""

from __future__ import annotations

import argparse
from collections import Counter
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UUID = "6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41"
MODS = os.path.join(ROOT, "Mods", "AutoLoot_" + UUID)
PUBLIC = os.path.join(ROOT, "Public", "AutoLoot_" + UUID)

def resolve_divine(explicit: str | None = None) -> str:
    """Resolve the path to LSLib Divine.exe from argument, env var, or PATH."""
    if explicit and explicit.strip():
        return explicit.strip()
    env = os.environ.get("DIVINE_EXE", "").strip()
    if env:
        return env
    found = shutil.which("Divine.exe") or shutil.which("Divine")
    return found or ""

# Order matches the shipped dialog and the translation handoff.
LANGUAGES = [
    "English",
    "Russian",
    "German",
    "French",
    "Spanish",
    "Amlatspanish",
    "Italian",
    "Polish",
    "Czech",
    "PortugueseBrazil",
    "Turkish",
    "Ukrainian",
    "Chinese",
    "Chinesetraditional",
    "Japanese",
    "Korean",
    "Indonesia",
    "Thai",
    "Vietnamese",
]

# Languages whose game locale can resolve to another slot; these get a runtime
# override table in ClientL10n.lua.
RUNTIME_LANGUAGES = ["Turkish", "Thai"]

EXPECTED_MODS_HANDLES = 148
EXPECTED_PUBLIC_HANDLES = 205


def language_path(base: str, language: str) -> str:
    return os.path.join(base, "Localization", language, language.lower() + ".xml")


def read_xml(path: str) -> list[tuple[str, str]]:
    """Return [(contentuid, text)] in document order."""
    if not os.path.isfile(path):
        raise SystemExit("missing localization XML: " + path)
    root = ET.parse(path).getroot()
    entries: list[tuple[str, str]] = []
    seen: set[str] = set()
    for node in root:
        if node.tag != "content":
            continue
        uid = node.get("contentuid")
        if not uid:
            raise SystemExit("content without contentuid in " + path)
        if uid in seen:
            raise SystemExit("duplicate contentuid %r in %s" % (uid, path))
        seen.add(uid)
        entries.append((uid, node.text or ""))
    return entries


# --------------------------------------------------------------------------
# .loca
# --------------------------------------------------------------------------


def write_loca(xml_path: str, loca_path: str, divine: str) -> None:
    os.makedirs(os.path.dirname(loca_path), exist_ok=True)
    tmp = loca_path + ".new.loca"
    run_divine(divine, ["-a", "convert-loca", "-s", xml_path, "-d", tmp])
    os.replace(tmp, loca_path)


# --------------------------------------------------------------------------
# .lsb (TranslatedStringKeys)
# --------------------------------------------------------------------------


def _xml_escape(value: str) -> str:
    return (
        value.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def build_string_keys_lsx(entries: list[tuple[str, str]]) -> str:
    lines = [
        '<?xml version="1.0" encoding="utf-8"?>',
        "<save>",
        '\t<version major="3" minor="1" revision="8" build="0" lslib_meta="v1,bswap_guids" />',
        '\t<region id="TranslatedStringKeys">',
        '\t\t<node id="root">',
        "\t\t\t<children>",
    ]
    for uid, text in entries:
        lines.append('\t\t\t\t<node id="TranslatedStringKey">')
        lines.append(
            '\t\t\t\t\t<attribute id="Content" type="28" handle="%s" value="%s" />'
            % (_xml_escape(uid), _xml_escape(text))
        )
        lines.append('\t\t\t\t\t<attribute id="ExtraData" type="23" value="" />')
        lines.append('\t\t\t\t\t<attribute id="Speaker" type="22" value="" />')
        lines.append('\t\t\t\t\t<attribute id="Stub" type="19" value="False" />')
        lines.append(
            '\t\t\t\t\t<attribute id="UUID" type="22" value="%s" />' % _xml_escape(uid)
        )
        lines.append("\t\t\t\t</node>")
    lines += ["\t\t\t</children>", "\t\t</node>", "\t</region>", "</save>", ""]
    return "\n".join(lines)


def write_lsb(entries: list[tuple[str, str]], lsb_path: str, divine: str) -> None:
    os.makedirs(os.path.dirname(lsb_path), exist_ok=True)
    lsx = build_string_keys_lsx(entries)
    fd, tmp_lsx = tempfile.mkstemp(suffix=".lsx")
    os.close(fd)
    tmp_lsb = lsb_path + ".new.lsb"
    try:
        with open(tmp_lsx, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(lsx)
        run_divine(
            divine,
            [
                "-a",
                "convert-resource",
                "-i",
                "lsx",
                "-o",
                "lsb",
                "-s",
                tmp_lsx,
                "-d",
                tmp_lsb,
            ],
        )
        os.replace(tmp_lsb, lsb_path)
    finally:
        for path in (tmp_lsx, tmp_lsb):
            if os.path.exists(path):
                os.remove(path)


# --------------------------------------------------------------------------
# ClientL10n.lua
# --------------------------------------------------------------------------


def lua_escape(value: str) -> str:
    out = []
    for ch in value:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        else:
            out.append(ch)
    return "".join(out)


def build_client_l10n(tables: dict[str, list[tuple[str, str]]]) -> str:
    lines = [
        "-- Generated by tools/build_localization.py. Do not edit by hand.",
        "-- Applied by BootstrapClient for languages whose game locale lives in another",
        "-- slot (the Turkish fan pack replaces English.pak and keeps Value=English).",
        "-- Regenerate with: python tools/build_localization.py",
        "_G.AutoLoot = _G.AutoLoot or {}",
        "AutoLoot.ClientL10n = AutoLoot.ClientL10n or {}",
    ]
    for language in RUNTIME_LANGUAGES:
        entries = tables.get(language)
        if not entries:
            continue
        lines.append("")
        lines.append('AutoLoot.ClientL10n["%s"] = {' % language)
        for uid, text in entries:
            lines.append('\t["%s"] = "%s",' % (uid, lua_escape(text)))
        lines.append("}")
    lines.append("")
    return "\n".join(lines)


def write_client_l10n(tables: dict[str, list[tuple[str, str]]]) -> None:
    path = os.path.join(MODS, "Story", "RawFiles", "Lua", "AutoLoot", "ClientL10n.lua")
    content = build_client_l10n(tables)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(content)
    print("wrote", os.path.relpath(path, ROOT))


# --------------------------------------------------------------------------
# Divine
# --------------------------------------------------------------------------


def run_divine(divine: str, args: list[str]) -> None:
    result = subprocess.run(
        [divine, "-g", "dos2de", *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if result.returncode != 0:
        sys.stderr.write(result.stdout or "")
        sys.stderr.write(result.stderr or "")
        raise SystemExit("Divine failed: %s" % " ".join(args))


# --------------------------------------------------------------------------
# Validation
# --------------------------------------------------------------------------

DIALOGS_DIR = os.path.join(MODS, "Story", "Dialogs")
DIALOG = os.path.join(DIALOGS_DIR, "AutoLoot_SettingsMenu.lsj")
TOKEN = re.compile(r"\[(AutoLoot_[A-Za-z0-9_\-]+)\]")
HANDLE = re.compile(r"hAutoLoot[A-Za-z0-9_]*")


def _collect_json_handles(obj: object, out: set[str]) -> None:
    if isinstance(obj, dict):
        value = obj.get("handle")
        if isinstance(value, str) and value:
            out.add(value)
        for child in obj.values():
            _collect_json_handles(child, out)
    elif isinstance(obj, list):
        for item in obj:
            _collect_json_handles(item, out)


def dialog_handles() -> list[str]:
    handles: set[str] = set()
    for name in sorted(os.listdir(DIALOGS_DIR)):
        if not name.lower().endswith(".lsj"):
            continue
        path = os.path.join(DIALOGS_DIR, name)
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        _collect_json_handles(data, handles)
    return sorted(handles)


def validate_binaries(base: str, tree: dict, divine: str, failures: list[str]) -> None:
    loc = os.path.join(base, "Localization")
    with tempfile.TemporaryDirectory(prefix="autoloot-localization-") as temp:
        for language, expected in tree.items():
            locale = language.lower()
            paths = [
                (os.path.join(loc, locale + ".loca"), "loca"),
                (os.path.join(loc, language, locale + ".loca"), "loca"),
                (os.path.join(loc, "AutoLoot_" + locale + ".lsb"), "lsb"),
            ]
            if language == "English":
                paths.append((os.path.join(loc, "AutoLoot.lsb"), "lsb"))
            for path, kind in paths:
                label = os.path.relpath(path, ROOT)
                if not os.path.isfile(path):
                    failures.append("%s: missing generated resource" % label)
                    continue
                decoded = os.path.join(temp, "decoded.xml" if kind == "loca" else "decoded.lsx")
                try:
                    if os.path.exists(decoded):
                        os.remove(decoded)
                    if kind == "loca":
                        run_divine(divine, ["-a", "convert-loca", "-s", path, "-d", decoded])
                        actual = dict(read_xml(decoded))
                    else:
                        run_divine(
                            divine, ["-a", "convert-resource", "-i", "lsb", "-o", "lsx",
                                     "-s", path, "-d", decoded],
                        )
                        actual = {}
                        for attr in ET.parse(decoded).iter("attribute"):
                            if attr.get("id") == "Content":
                                key = attr.get("handle")
                                if not key or key in actual:
                                    raise ValueError("missing or duplicate resource handle: %r" % key)
                                actual[key] = attr.get("value", "")
                    if actual != expected:
                        differences = sum(
                            actual.get(key) != expected.get(key) for key in actual.keys() | expected.keys()
                        )
                        failures.append("%s: %d entries differ from XML" % (label, differences))
                except (OSError, ET.ParseError, SystemExit, ValueError) as exc:
                    failures.append("%s: %s" % (label, exc))


def validate(
    verbose: bool = True,
    divine: str | None = None,
    skip_binaries: bool = False,
) -> int:
    failures: list[str] = []
    notes: list[str] = []

    trees = {"Mods": {}, "Public": {}}
    for name, base in (("Mods", MODS), ("Public", PUBLIC)):
        for language in LANGUAGES:
            path = language_path(base, language)
            if not os.path.isfile(path):
                failures.append("%s: missing XML for %s" % (name, language))
                continue
            try:
                trees[name][language] = dict(read_xml(path))
            except SystemExit as exc:
                failures.append("%s: %s" % (name, exc))

    expected = {"Mods": EXPECTED_MODS_HANDLES, "Public": EXPECTED_PUBLIC_HANDLES}
    for name, tree in trees.items():
        for language, entries in tree.items():
            if len(entries) != expected[name]:
                failures.append(
                    "%s/%s: %d handles, expected %d"
                    % (name, language, len(entries), expected[name])
                )
            for handle, text in entries.items():
                if not text or not text.strip():
                    failures.append(
                        "%s/%s/%s: empty or whitespace-only text"
                        % (name, language, handle)
                    )

    # Shared handles must agree between Mods and Public in every language.
    for language in LANGUAGES:
        mods_entries = trees["Mods"].get(language, {})
        pub_entries = trees["Public"].get(language, {})
        for handle, m_text in mods_entries.items():
            if handle in pub_entries and pub_entries[handle] != m_text:
                failures.append(
                    "Mods/Public mismatch for %s/%s" % (language, handle)
                )

    # Detect stray .loca/.lsb files outside the expected generated set.
    for name, base in (("Mods", MODS), ("Public", PUBLIC)):
        loc = os.path.join(base, "Localization")
        expected_files: set[str] = set()
        for language in LANGUAGES:
            locale = language.lower()
            expected_files.add(locale + ".loca")
            expected_files.add(f"{language}/{locale}.loca")
            expected_files.add(f"AutoLoot_{locale}.lsb")
            if language == "English":
                expected_files.add("AutoLoot.lsb")
        for dirpath, _, filenames in os.walk(loc):
            for fname in filenames:
                if fname.lower().endswith((".loca", ".lsb")):
                    rel = os.path.relpath(os.path.join(dirpath, fname), loc).replace("\\", "/")
                    if rel not in expected_files:
                        failures.append("%s/Localization/%s: unexpected artifact" % (name, rel))

    # handle sets must be identical across languages within a tree
    for name, tree in trees.items():
        if "English" not in tree:
            continue
        reference = set(tree["English"])
        for language, entries in tree.items():
            extra = set(entries) - reference
            missing = reference - set(entries)
            if missing:
                failures.append(
                    "%s/%s: missing %d handles" % (name, language, len(missing))
                )
            if extra:
                failures.append(
                    "%s/%s: %d unknown handles" % (name, language, len(extra))
                )

    used = dialog_handles()
    for name, tree in trees.items():
        english = trees[name].get("English", {})
        for handle in used:
            if handle not in english:
                failures.append(
                    "%s: dialog handle %s absent from English" % (name, handle)
                )

    # Dialog variable tokens and their counts must survive translation in both shipped trees.
    for name, tree in trees.items():
        english = tree.get("English", {})
        for language, entries in tree.items():
            for handle, text in entries.items():
                if handle not in english:
                    continue
                want = Counter(TOKEN.findall(english[handle]))
                got = Counter(TOKEN.findall(text))
                if want != got:
                    failures.append(
                        "%s/%s/%s: dialog tokens %s -> %s"
                        % (name, language, handle, dict(want), dict(got))
                    )

    runtime_path = os.path.join(
        MODS, "Story", "RawFiles", "Lua", "AutoLoot", "ClientL10n.lua"
    )
    try:
        with open(runtime_path, encoding="utf-8") as handle:
            runtime_source = handle.read()
        tables = {
            lang: list(trees["Mods"].get(lang, {}).items()) for lang in RUNTIME_LANGUAGES
        }
        if runtime_source != build_client_l10n(tables):
            failures.append("ClientL10n.lua: regenerate from Mods localization XML")
    except OSError as exc:
        failures.append("ClientL10n.lua: %s" % exc)

    if skip_binaries:
        notes.append("skipped .loca/.lsb binary verification (--skip-binaries)")
    else:
        divine_path = resolve_divine(divine)
        if divine_path and os.path.isfile(divine_path):
            validate_binaries(MODS, trees["Mods"], divine_path, failures)
            validate_binaries(PUBLIC, trees["Public"], divine_path, failures)
        else:
            failures.append(
                "Divine executable not found (pass --divine, set DIVINE_EXE, or pass --skip-binaries)"
            )

    if verbose:
        for name in ("Mods", "Public"):
            print(
                "%-6s handles/language: %s"
                % (
                    name,
                    ", ".join(
                        "%s=%d" % (lang, len(trees[name][lang]))
                        for lang in LANGUAGES
                        if lang in trees[name]
                    ),
                )
            )
        print("dialog handles used: %d" % len(used))
        for note in notes:
            print("note:", note)

    if failures:
        print("\nFAIL (%d):" % len(failures))
        for failure in failures:
            print("  -", failure)
        return 1
    print(
        "\nOK: %d languages, %d dialog handles, all artifacts consistent"
        % (len(LANGUAGES), len(used))
    )
    return 0


# --------------------------------------------------------------------------


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--divine",
        default=None,
        help="path to LSLib Divine.exe (default: DIVINE_EXE env var or PATH)",
    )
    parser.add_argument(
        "--only",
        action="append",
        default=None,
        help="limit to one language (repeatable)",
    )
    parser.add_argument("--check", action="store_true", help="validate only")
    parser.add_argument(
        "--skip-binaries",
        action="store_true",
        help="skip .loca/.lsb binary checks during --check",
    )
    parser.add_argument("--skip-loca", action="store_true")
    parser.add_argument("--skip-lsb", action="store_true")
    parser.add_argument("--skip-lua", action="store_true")
    args = parser.parse_args(argv)

    if args.check:
        return validate(divine=args.divine, skip_binaries=args.skip_binaries)

    divine = resolve_divine(args.divine)
    if not (args.skip_loca and args.skip_lsb) and (
        not divine or not os.path.isfile(divine)
    ):
        raise SystemExit(
            "Divine executable not found; pass --divine or set DIVINE_EXE."
        )

    languages = args.only or LANGUAGES
    unknown = [lang for lang in languages if lang not in LANGUAGES]
    if unknown:
        raise SystemExit("unknown language(s): " + ", ".join(unknown))

    for name, base in (("Mods", MODS), ("Public", PUBLIC)):
        for language in languages:
            xml_path = language_path(base, language)
            entries = read_xml(xml_path)
            loc = os.path.join(base, "Localization")
            if not args.skip_loca:
                write_loca(
                    xml_path, os.path.join(loc, language.lower() + ".loca"), divine
                )
                write_loca(
                    xml_path,
                    os.path.join(loc, language, language.lower() + ".loca"),
                    divine,
                )
            if not args.skip_lsb:
                write_lsb(
                    entries,
                    os.path.join(loc, "AutoLoot_" + language.lower() + ".lsb"),
                    divine,
                )
            print("%-5s %-18s %d handles" % (name, language, len(entries)))
        if not args.skip_lsb:
            # unsuffixed fallback copies mirror English
            english = read_xml(language_path(base, "English"))
            write_lsb(
                english,
                os.path.join(base, "Localization", "AutoLoot.lsb"),
                divine,
            )
            print("%-5s %-18s AutoLoot.lsb refreshed" % (name, "English"))

    if not args.skip_lua:
        tables = {
            language: read_xml(language_path(MODS, language))
            for language in RUNTIME_LANGUAGES
        }
        write_client_l10n(tables)

    return validate(
        divine=divine, skip_binaries=(args.skip_loca and args.skip_lsb)
    )


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
