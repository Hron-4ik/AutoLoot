# AutoLoot — translation and localization handoff (9.91)

Read this file before touching localization.

## Goal

Make the shipped localization complete and reliable for all 19 languages, including
native review where possible. The translation files already exist; the first job is
to **audit coverage and generated artifacts**, not to blindly retranslate every
language.

## Status (2026-11-10)

Root cause of the "partly Thai settings book" report is resolved and documented:

- The game locale is **English** (`Data/Localization/language.lsx` = `English`,
  `bin/language.txt` = `english`). The Thai fan pack replaces
  `Data/Localization/English.pak` and keeps the locale at English.
- Therefore the mod's own `english.loca` wins for every handle the fan pack does
  not carry, and fan packs never contain AutoLoot handles.
- `AutoLoot.ClientL10n` re-applies the real translation per handle at runtime.
  Its Thai and Turkish tables were generated from the pre-9.90 XML and were
  missing **30** handles (everything added in 9.90: mark-wares, bag sorting,
  search containers, the advanced page and its routing toggles). Those rows fell
  back to `english.loca`. The XML, `.loca` and `.lsb` were never at fault.

The missing generator now exists:

```text
tools/build_localization.py   # regenerates .loca, .lsb and ClientL10n.lua
tools/audit_localization.py   # translation quality / coverage report
```

Regenerate after any XML edit:

```powershell
python tools/build_localization.py
```

`build_localization.py --check` fails if a runtime table misses a handle.

### Review pass (2026-11-10, second batch)

Native review is still outstanding, but these defects were found by comparing
every label against English (and, for `Unlock` and `Food cleanup`, against the
code) and are fixed in both trees:

- **State suffix used the button verb.** Spanish, Italian, Polish, Ukrainian and
  Korean wrote the ON/OFF *command* into `current: …` (`actual: Activar`). Now a
  state: `Activado`, `Attivato`, `Włączone`, `Увімкнено`, `활성`.
  `Amlatspanish` was already correct, so Spanish now matches es-419.
- **Dropped qualifiers.** `hAutoLootUnlock` lost “in normal mode” in French,
  Spanish, Amlatspanish and Polish; German used the accusative, i.e. “unlock the
  normal mode”, and Japanese `通常モード解除` read as “cancel normal mode”
  (now `通常モードで解錠`). `hAutoLootRarityOpen` lost “world” in French, Italian,
  Japanese and Korean.
- **Terminology consistency.** German had `Accessoire-Zuteilung` while gear and
  shields used `-verteilung`. “Search world containers” regained the world
  qualifier in Spanish, Italian, Polish, PortugueseBrazil and Ukrainian so it
  cannot be mistaken for “Pick up portable containers”.
- **Ground items only.** Turkish and Indonesia dropped the noun; Korean used the
  technical `지면` instead of `바닥`.
- **Thai junk term.** `ของเก่า` (“old/second-hand goods”) → `ของไร้ค่า`
  (“worthless junk”), matching the Thai merchant dialogue.
- **Vietnamese.** `ngoài thế giới` (“outside the world”) → `trong thế giới`;
  untranslated `vanilla` → `bản gốc`.
- **Rarity ladder.** zh and zh-TW used near-synonyms for Uncommon (優良 / 罕見 vs
  稀有); both now use 精良, giving 普通 < 精良 < 稀有 < 史詩 < 傳說 < 神聖 < 獨特.

Russian, Czech, German and the remaining CJK labels were reviewed and needed no
change. “Unlock” really is about opening locks (`Lockpicking.lua`,
`UNLOCK_IN_NORMAL_MODE`), so Czech `Otevírání zámků` is correct despite looking
like a loose translation.

Adding the world qualifier raised the >1.45× width count for Spanish (3→7),
Italian (3→5), Polish (2→6) and Ukrainian (1→5). That is a deliberate trade for
telling the two container settings apart; check on a low resolution before
release. French remains the worst at 17 overlong rows.

### Review pass (pre-release polish)

- **Synced live Unlock labels.** `hAutoLootUnlock_CurrentOn/Off` (the handles
  actually rendered by `AutoLoot_SettingsMenu.lsj`) still carried the pre-fix
  wording in German (`Normaler Modus entsperren` → `Im normalen Modus entsperren`),
  French (`Déverrouillage normal` → `Déverrouillage en mode normal`), Spanish, and
  Amlatspanish (`Desbloqueo modo normal` → `Desbloqueo en modo normal`).
- **Terminology & mixed-script polish.** Replaced untranslated `vanilla` (and
  Thai `วานิลลา`) with base-game wording in Ukrainian (`базова гра`), Thai
  (`เกมหลัก`), Indonesia (`game dasar`), and Turkish (`temel oyun`). In
  Vietnamese, `hAutoLootRarityUncommon` changed `Khá` → `Không phổ biến`. In
  Indonesia, `hAutoLootMarkWares_CurrentOn/Off` changed `barang` → `barang dagangan`
  and `party` → `grup`. Restored the item noun and consistent floor wording in
  `hAutoLootGroundOnly*` for Vietnamese, Indonesia, Turkish, and Korean.
- **Tooling coverage.** `dialog_handles()` in `tools/build_localization.py` now
  parses JSON `"handle"` fields across all `.lsj` dialogs (including
  `AutoLoot_MerchantDialog.lsj`) instead of regex-scanning raw text of
  `AutoLoot_SettingsMenu.lsj`. `tools/audit_localization.py` now checks all 148
  `Mods` handles for token drift, English-identical strings, and untranslated
  entries; checks `Public` encoding/whitespace hygiene; and flags embedded Latin
  words inside non-Latin locales.

### In-game verification (2026-11-10)

Both text-delivery paths are now confirmed on a real install:

- **Thai** — settings book fully Thai (reporter's screenshot).
- **Turkish** — fully Turkish after installing the TR fan pack. This exercises
  `AutoLoot.ClientL10n`, the runtime override table.
- **Russian** — fully Russian. Russian has no runtime table, so this is the plain
  `.loca` path, the same one used by the other 17 languages.

German is an official DOS2 language, so German players load `german.loca`
normally and need no runtime table. A runtime table is only required for fan
packs that *replace* `English.pak` while keeping the locale at English — today
that is Turkish and Thai, which is why `RUNTIME_LANGUAGES` is exactly those two.

### Fan-pack side effects (diagnosed 2026-11-10)

Not part of the mod, but they cost an hour to find, so they are recorded here:

- The Thai pack replaced `Data/Public/Game/GUI/fonts/fonts.lsx`, changing the
  fallback font from `fb` → `BeVietnamPro-Regular.ttf` to `PT Serif`, which is
  not shipped with the game or usually installed on Windows. Under a Russian
  locale this made tooltip/body text render tiny. Restoring the vanilla
  `fonts.lsx` (3254 bytes) fixes it. Keep the replacement — a `.fanpack.bak` —
  if Thai must be restored, because the Thai glyphs rely on that system fallback.
- The same pack left `bin/language.txt` at `english` while
  `Data/Localization/language.lsx` said `Russian`. The two must agree; the file
  format is a UTF-8 BOM plus the lowercase language name plus CRLF.

## Snapshot

- Module UUID: `6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41`
- Visible version: **9.91**
- `build/` is generated; never edit it.

## Source of truth

Both XML trees are shipped and must stay in sync:

```text
Mods/AutoLoot_<UUID>/Localization/<Language>/<language>.xml
Public/AutoLoot_<UUID>/Localization/<Language>/<language>.xml
```

- `Public` currently has **205 handles per language** (legacy superset).
- `Mods` currently has **148 handles per language** (current settings set).
- The settings book is `Story/Dialogs/AutoLoot_SettingsMenu.lsj` (JSON `.lsj`).
- `AutoLoot/ClientL10n.lua` contains runtime tables for Turkish and Thai; it is
  generated from the same translation source.
- `.loca` and `.lsb` are generated artifacts. Never hand-edit them.

Languages: English, Russian, German, French, Spanish, Amlatspanish, Italian, Polish,
Czech, PortugueseBrazil, Turkish, Ukrainian, Chinese, Chinesetraditional, Japanese,
Korean, Indonesian, Thai, Vietnamese.

## Resolved problem (2026-11-10)

> **Fixed.** See “Status (2026-11-10)” above. The text below is kept as the
> historical bug report, not as a current symptom.

The user's Thai settings book was only partly Thai. In the original screenshot:

- Main menu rows for radius, rarity, weight, portable containers, party distribution,
  containers, skeleton merchant and Exit are Thai.
- `Mark junk as wares: current ON`, `Sort items into bags: current ON`,
  `Search world containers: current ON`, and `Advanced settings` remain English.
- The advanced settings page (rows for story protection, auto-wares, owned containers,
  overload guard, smart routing, food cleanup, gardening, sorting) is English.

These handles **do exist** in the Thai XML (`hAutoLootMarkWares_CurrentOn`,
`hAutoLootBagSorting_CurrentOn`, `hAutoLootSearchContainers_CurrentOn`,
`hAutoLootAdvancedMenu`, etc.). Therefore do not assume the only problem is missing
translation. First determine whether:

1. the game is loading the Thai loose XML / `English.pak` / the correct language;
2. the generated `.loca` or `.lsb` is stale or incomplete;
3. the settings dialog is resolving `value` instead of `handle`;
4. the `Mods`/`Public` tree selected by the game differs from the edited tree.

Avoid running Steam “Verify integrity of game files” while testing a fan pack,
and always keep a backup of your original game localization files.

## Translation quality

English and Russian are maintained manually. The other 17 languages were
machine-produced for 9.80 and need native review. Do not treat
“not identical to English” as proof of quality; context, terminology and UI length
matter.

Useful checks:

- Count handles per language in both trees.
- Find handles missing from one tree.
- List entries identical to English; ignore proper names and technical tokens such as
  `AutoLoot`, `Strength`, `5 m`, `ON/OFF` where appropriate.
- Check placeholders such as `[AutoLoot_*_Current_*]` are preserved.
- Check long translations do not overflow the settings book.

## Required validation

- Parse every XML as UTF-8 XML; 19 languages in both trees.
- `Public`: 205 handles/language; `Mods`: 148 handles/language.
- Every handle used by `AutoLoot_SettingsMenu.lsj` exists in both trees.
- No missing or extra dialog handles introduced by the change.
- Regenerate all `.loca` and `AutoLoot_<lang>.lsb` artifacts from XML.
- Build the PAK and extract it; verify the packaged localization files match source.
- In game, open the settings book in Thai (and Turkish if available); no English
  fallback rows, no missing glyphs, no overflow.
- `!autoloot_selftest` must still return `fail=0`.

## Build commands

Regenerate localization artifacts from XML (set `DIVINE_EXE` or pass `--divine`):

```powershell
python tools/build_localization.py
python tools/build_localization.py --check
```

Build and verify the `.pak` package:

```powershell
python tools/build_pak.py
```

`ARCHITECTURE.md` section 10 describes the `TranslatedStringKeys` LSX → LSB step
implemented by `tools/build_localization.py`.

## Rules

- Do not change gameplay, routing, dialog structure, or generated binary localization
  files as part of this task.
- Do not delete the Public 205-handle legacy set; it is a fallback.
- Do not edit `.loca`/`.lsb` directly.
- Do not overwrite the user's game install without explicit permission and a backup.
- Keep changes reviewable; prefer one language batch at a time.
- This task deserves its own chat: 19 languages plus native review is too large to
  mix with the 9.91 release smoke test.
