#!/usr/bin/env python3
"""Report translation quality signals for every shipped AutoLoot language.

This is a *review aid*, not a native review. It finds defects a machine can
prove (placeholder drift, identical ON/OFF labels, untranslated Latin text in
non-Latin locales, duplicated labels, runaway UI length, encoding damage) and
lists entries that still need a human.

Usage:
    python tools/audit_localization.py                    # summary + defects
    python tools/audit_localization.py --lang Thai -v     # one language, verbose
    python tools/audit_localization.py --report out.md    # write Markdown
"""

from __future__ import annotations

import argparse
from collections import Counter
import os
import re
import sys
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_localization import (  # noqa: E402
    DIALOG,
    LANGUAGES,
    MODS,
    PUBLIC,
    TOKEN,
    dialog_handles,
    language_path,
    read_xml,
)

# Languages that do not use the Latin alphabet at all; a value with no character
# outside ASCII is suspicious unless it is a pure technical token.
NON_LATIN = {
    "Russian",
    "Ukrainian",
    "Chinese",
    "Chinesetraditional",
    "Japanese",
    "Korean",
    "Thai",
}

# Latin words allowed inside non-Latin locales (mod/engine proper names and units).
ALLOWED_LATIN = {"AutoLoot", "Osiris", "Extender", "kg", "MOD"}

# Tokens that are legitimately identical across languages (numeric values, units,
# or bracketed dialog variables — not arbitrary single English words).
TECHNICAL = re.compile(
    r"^(?:[+\u2212-]?\s*\d+(?:[.,]\d+)?\s*(?:kg|m|%)?|"
    r"\[?\s*[X ]\s*\]?\s*\d+(?:[.,]\d+)?\s*(?:kg|m)?|"
    r"AutoLoot|.*\[AutoLoot_[A-Za-z0-9_\-]+\].*)$"
)

MAX_WIDTH_RATIO = 1.45  # vs English, using the width model below


def display_width(text: str) -> float:
    """Rough rendered width: Latin ~0.55em, CJK ~1.0em, Thai base ~0.85em.

    Thai combining marks and other zero-width marks contribute nothing.
    """
    width = 0.0
    for ch in text:
        codepoint = ord(ch)
        if ch in " \t":
            width += 0.28
        elif 0x0E31 <= codepoint <= 0x0E3A or 0x0E47 <= codepoint <= 0x0E4E:
            continue  # Thai combining marks
        elif 0x0300 <= codepoint <= 0x036F:
            continue  # Latin combining marks
        elif unicodedata.east_asian_width(ch) in ("W", "F"):
            width += 1.0
        elif 0x0E00 <= codepoint <= 0x0E7F:  # Thai base characters
            width += 0.85
        elif 0x0400 <= codepoint <= 0x04FF:  # Cyrillic
            width += 0.56
        elif ch in "il.,:;'!|[]()":
            width += 0.3
        else:
            width += 0.55
    return width


def dashes(text: str) -> str:
    return text.replace("\u2014", "-").replace("\u2013", "-").replace("\u2212", "-")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lang", action="append", default=None)
    parser.add_argument("--report", default=None)
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    languages = args.lang or LANGUAGES
    mods = {lang: dict(read_xml(language_path(MODS, lang))) for lang in LANGUAGES}
    public = {lang: dict(read_xml(language_path(PUBLIC, lang))) for lang in LANGUAGES}
    english = mods["English"]
    all_handles = sorted(english.keys())
    used = dialog_handles()

    out: list[str] = []

    def emit(line: str = "") -> None:
        out.append(line)
        if args.verbose:
            print(line)

    emit("# AutoLoot localization audit")
    emit()
    emit(
        "Handle counts: Mods=%d, Public=%d, dialog handles=%d"
        % (len(english), len(public["English"]), len(used))
    )
    emit()

    # --- structural -------------------------------------------------------
    defects: list[str] = []
    for tree_name, tree in (("Mods", mods), ("Public", public)):
        en_tree = tree["English"]
        for lang in languages:
            if lang == "English":
                continue
            for handle in sorted(en_tree.keys()):
                e = en_tree.get(handle, "")
                t = tree[lang].get(handle, "")
                if not t or not t.strip():
                    defects.append("%s/%s/%s: empty text" % (tree_name, lang, handle))
                    continue
                if Counter(TOKEN.findall(e)) != Counter(TOKEN.findall(t)):
                    defects.append(
                        "%s/%s/%s: dialog token drift (%s vs %s)"
                        % (tree_name, lang, handle, TOKEN.findall(e), TOKEN.findall(t))
                    )
            # ON/OFF and Current ON/Off pairs must not collapse to the same string
            for suffix_on, suffix_off in (
                ("hAutoLootOn", "hAutoLootOff"),
                ("_CurrentOn", "_CurrentOff"),
                ("_On_Set", "_Off_Set"),
            ):
                if suffix_on.startswith("hAutoLoot"):
                    pairs = [(suffix_on, suffix_off)]
                else:
                    pairs = [
                        (h, h.replace(suffix_on, suffix_off))
                        for h in tree[lang]
                        if h.endswith(suffix_on)
                    ]
                for on, off in pairs:
                    if on in tree[lang] and off in tree[lang]:
                        if tree[lang][on].strip() == tree[lang][off].strip():
                            defects.append(
                                "%s/%s: %s and %s are identical (%r)"
                                % (tree_name, lang, on, off, tree[lang][on])
                            )

    # --- encoding / hygiene ----------------------------------------------
    for lang in languages:
        for handle, text in mods[lang].items():
            if "\ufffd" in text or "??" in text:
                defects.append("%s/%s: encoding damage %r" % (lang, handle, text[:60]))
            if text != text.strip():
                defects.append("%s/%s: leading/trailing whitespace" % (lang, handle))
            if "\n" in text or "\t" in text:
                defects.append("%s/%s: embedded newline/tab" % (lang, handle))
        for handle, text in public[lang].items():
            if "\ufffd" in text or "??" in text:
                defects.append(
                    "%s/Public/%s: encoding damage %r" % (lang, handle, text[:60])
                )
            if text != text.strip():
                defects.append(
                    "%s/Public/%s: leading/trailing whitespace" % (lang, handle)
                )
            if "\n" in text or "\t" in text:
                defects.append(
                    "%s/Public/%s: embedded newline/tab" % (lang, handle)
                )

    # --- Mods / Public divergence ----------------------------------------
    # Both trees ship; the 148 settings handles must agree between them.
    for lang in languages:
        for handle, text in mods[lang].items():
            other = public[lang].get(handle)
            if other is not None and other != text:
                defects.append(
                    "%s/%s: Mods and Public disagree (%r vs %r)"
                    % (lang, handle, text[:50], other[:50])
                )

    # --- untranslated -----------------------------------------------------
    untranslated: dict[str, list[str]] = {}
    identical: dict[str, list[str]] = {}
    pub_en = public["English"]
    for lang in languages:
        if lang == "English":
            continue
        untranslated[lang] = []
        identical[lang] = []
        for tree_name, tree, ref in (
            ("Mods", mods, english),
            ("Public", public, pub_en),
        ):
            for handle in sorted(ref.keys()):
                if tree_name == "Public" and handle in english:
                    continue  # shared handles already checked in Mods
                e = ref.get(handle, "")
                t = tree[lang].get(handle, "")
                label = handle if tree_name == "Mods" else f"Public/{handle}"
                if not t or not t.strip():
                    continue
                if t.strip() == e.strip():
                    if not TECHNICAL.match(e.strip()):
                        identical[lang].append(label)
                if lang in NON_LATIN:
                    if not re.search(r"[^\x00-\x7f]", t):
                        if not TECHNICAL.match(t.strip()):
                            untranslated[lang].append(label)
                    else:
                        cleaned = re.sub(r"\[AutoLoot_[^\]]+\]", "", t)
                        cleaned = re.sub(r"\bv\d+\+?", "", cleaned)
                        latin_words = [
                            w
                            for w in re.findall(r"[A-Za-z]{2,}", cleaned)
                            if w not in ALLOWED_LATIN
                        ]
                        if latin_words:
                            defects.append(
                                "%s/%s: embedded Latin word(s) %s in %r"
                                % (lang, label, latin_words, t[:60])
                            )

    # --- length -----------------------------------------------------------
    too_long: dict[str, list[tuple[str, float, str]]] = {}
    for lang in languages:
        if lang == "English":
            continue
        too_long[lang] = []
        for handle in used:
            e = english.get(handle, "")
            t = mods[lang].get(handle, "")
            if not e or not t:
                continue
            # Ratio only matters for rows wide enough to wrap in the settings book;
            # "ON" -> "Activado" is long in ratio but harmless in absolute terms.
            if display_width(e) < 12.0:
                continue
            ratio = display_width(t) / max(display_width(e), 1.0)
            if ratio > MAX_WIDTH_RATIO:
                too_long[lang].append((handle, ratio, t))

    # --- remaining English-identical -------------------------------------
    emit("## Languages needing native review")
    emit()
    emit(
        "| Language | English-identical | Untranslated | >%.2fx width | Defects |"
        % MAX_WIDTH_RATIO
    )
    emit("|---|---|---|---|---|")
    for lang in languages:
        if lang == "English":
            continue
        d = sum(
            1 for x in defects if x.startswith(lang + "/") or x.startswith(lang + ":")
        )
        emit(
            "| %s | %d | %d | %d | %d |"
            % (
                lang,
                len(identical[lang]),
                len(untranslated[lang]),
                len(too_long[lang]),
                d,
            )
        )
    emit()

    emit("## Defects")
    emit()
    if defects:
        for d in defects:
            emit("- " + d)
    else:
        emit("None.")
    emit()

    emit("## English-identical strings (excluding technical tokens)")
    emit()
    for lang in languages:
        if lang == "English":
            continue
        if identical[lang]:
            emit("- **%s**: %s" % (lang, ", ".join(identical[lang])))
    emit()

    emit("## Untranslated Latin text in non-Latin locales")
    emit()
    for lang in languages:
        if lang == "English" or lang not in untranslated:
            continue
        if untranslated[lang]:
            emit("- **%s**: %s" % (lang, ", ".join(untranslated[lang])))
    emit()

    emit("## Longest translations relative to English (>%.2fx)" % MAX_WIDTH_RATIO)
    emit()
    for lang in languages:
        if lang == "English" or not too_long[lang]:
            continue
        emit("### %s" % lang)
        for handle, ratio, text in sorted(too_long[lang], key=lambda x: -x[1])[:12]:
            emit("- `%s` %.2fx — %s" % (handle, ratio, text.replace("\n", " ")))
        emit()

    report = "\n".join(out)
    if args.report:
        with open(args.report, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(report + "\n")
        print("wrote", args.report)
    elif not args.verbose:
        print(report)

    hard = list(defects)
    for lang, items in untranslated.items():
        for h in items:
            hard.append("%s/%s: untranslated Latin text in non-Latin locale" % (lang, h))
    return 1 if hard else 0


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
