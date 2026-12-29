# AutoLoot for Divinity: Original Sin 2 — Definitive Edition

Current public version: **9.91**
Module UUID: `6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41`  
Game: **Divinity: Original Sin 2 — Definitive Edition**  
Type: data-only add-on (Lua + Osiris + stats/root templates/localization; no DLL)

AutoLoot is a large quality-of-life mod that automatically collects nearby loot, filters
what should be ignored, routes items to the most suitable party member, manages wares,
opens/unlocks containers, identifies gear, harvests gardens, and provides an in-game
settings book.

---

## What the mod does

- Scans the area around the active party leader and collects valid items.
- Filters junk, furniture, candles, quest objects, owned containers, and other noise.
- Routes loot by character build: archers get arrows, mages get wands/scrolls,
  strength characters get heavy gear, thieves get lockpicks, etc.
- Supports party distribution: items can be sent to the best character, a treasurer,
  or a matching bag.
- Handles wares: marks selected junk as wares, keeps story/quest items safe,
  and transfers wares only when party sharing is enabled.
- Opens unlocked containers, unlocks locked ones in steal mode (or in normal mode only
  when the corresponding setting is enabled).
- Auto-identifies items when the party has a magnifying glass and enough Loremaster.
- Harvests garden crops.
- Summons a persistent skeleton junk merchant with a 20,000 gold stock.
- Provides a settings book with main and advanced options.
- Ships with localization for 19 languages.

The mod is designed around **explicit player control**:

- Collection is disarmed after every save/game load; the player must activate an
  AutoLoot mode once.
- Full inventory sorting is **manual only** (`Sort inventory now` or console command).
- There is **no periodic inventory-wide wares sweep**.
- Items dropped by the player are ignored by AutoLoot until the player toggles an
  AutoLoot mode (or reloads).

---

## Installation

1. Install **Norbyte's Script Extender** for DOS2 DE.
2. Copy the `.pak` file to:

   `C:\Users\<user>\Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Mods\`

3. Enable the mod in the in-game mod menu.
4. Load a save or start a new game.
5. Press the AutoLoot skill once to arm collection.

The settings book is given automatically on `GameStarted`/`SavegameLoaded` if the
party does not already have it.

---

## Using the settings book

Open the book from the inventory. The reader is the character whose settings are edited.
Settings are stored per character GUID in:

`Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Osiris Data\AutoLoot_Settings.json`

Main menu:

- Radius
- Minimum rarity
- Weight capacity
- Ground items only
- Mark junk as wares
- Party distribution
- Sort items into bags
- Search world containers
- Pick up portable containers
- Skeleton merchant
- Advanced settings
- Exit

Advanced settings include barrels, corpses, unlock-in-normal, notifications, owned
containers, story-item protection, automatic junk marking, overload guard, smart
routing for accessories/gear/shields/grenades, undead food cleanup, garden harvesting,
and manual inventory sorting.

> `Search world containers` controls **searching world containers**. With it off,
> portable pickup can take unlocked containers without opening them. `Pick up
> portable containers` controls taking portable chests, crates, baskets, barrels,
> buckets, barrel lids, kitchen water barrels, pet sleeping baskets, generated world
> containers (including `DONOTUSE_FTJ_CONT_*`), bags, flower pots (including placed
> pots whose item proxy reports non-pickable), and empty Herb Gardens plots into the
> inventory. Flower pots are classified as wares and sent to the party trader for
> sale; placed pots the engine refuses to move are converted to a normal inventory
> copy after their contents are drained, so no world duplicate is left. Story and
> owned-property protections still apply. The bucket-helmet is collected as ordinary
> equipment. Active garden crops stay protected. It is **off by default**.

## Weight and party distribution

`CARRY_WEIGHT_BOOST` is stored in grams and is added to the Strength capacity:
`CARRY_WEIGHT_BOOST + 10000 * Strength`. The engine default base is **900000 g**, so
Strength 10 gives **1000 kg** and Strength 13 gives **1030 kg**. The settings book
exposes this as **Weight capacity**; **Mod Default** selects the 900000 g base,
while **Standard** sets it to 0. The engine applies one party-wide base equal to
the highest boost in the active party, so a character whose own setting is lower still
uses that party maximum in game; the overload guard uses the same real engine value.

`Party distribution` applies the smart role rules first (books to the treasurer,
food to a living member, gear to the matching specialist, and so on). If the
preferred recipient cannot carry the item, AutoLoot falls back to the party member
with the most free capacity, or to a member whose own `Overload guard` is off if
nobody fits. Candidates are ordered by free weight (slack), not round-robin: an
almost-empty character can receive several items before a character with less free
space gets one. Check every party member and their bags before assuming loot is
missing.

`Overload guard` prevents over-capacity transfers and is set per character. A
member whose own guard is off is an explicit override: they may receive the item
even when full, but candidate ranking and treasurer selection still prefer members
that fit. This override never bypasses story/quest, settings-book, protected-
container or equipment safety. If no member fits and no guard-off member is
available, AutoLoot may use a character who is already overweight (including after
the player manually moved items onto them) as the designated overload sink: only a
character whose carried weight is already above capacity qualifies, so a merely
full member with the guard on is never used. If no character fits, no one has the
guard off, and no one is overweight, the item or container stays in the world and a
later scan retries it.
Heavy chests and barrels (roughly 50-150 kg) need real free weight. Free inventory,
raise **Weight capacity**, or disable `Overload guard` for the affected character
if you accept the over-capacity risk. `!autoloot_capacity` reports capacity state
and `!autoloot_explain` explains routing decisions.

Container contents are transferred individually. AutoLoot tries another recipient
when it confirms the item is still at its original location. Containers with failed
pickups remain eligible for later scans. With diagnostics enabled,
`[AutoLoot][TRANSFER] verify failed` identifies the item and recipient.

---

## Console commands

Commands are server-only and must be entered with the `!` prefix in the Script
Extender server console:

```text
!autoloot_status          - build, armed state, world state, party, config
!autoloot_selftest        - subsystem self-test (expected: fail=0)
!autoloot_wares           - audit wares and protected items
!autoloot_fix_wares       - repair stuck/protected wares marks
!autoloot_sort            - manually sort party inventories
!autoloot_explain         - explain routing decisions
!autoloot_capacity        - show carry capacity state
!autoloot_clean_animals   - remove hidden animal-template items
!autoloot_clean_hidden    - remove hidden-NPC template items
!autoloot_scan_hidden     - dry-run scan for hidden items
!autoloot_clean_animals_dry - preview hidden animal-template cleanup (no deletion)
!autoloot_searchcontainers_on/off     - toggle world-container search
!autoloot_portablecontainers_on/off   - toggle portable-container pickup
```

Per-character setting toggles exist as `!autoloot_<setting>_on/off`, for example:

```text
!autoloot_markwares_on
!autoloot_shareparty_off
!autoloot_bagsorting_off
!autoloot_searchcontainers_on
!autoloot_portablecontainers_on
!autoloot_protectstory_on
```

Raw Lua must be entered **without** `!`; `!name` only invokes registered console
commands.

Logs:

- `Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Osiris Data\AutoLoot_Log.txt`
- `Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Extender Logs\`

---

## Repository layout

```text
Mods/AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41/
  meta.lsx
  OsiToolsConfig.json
  Story/
    Dialogs/
      AutoLoot_SettingsMenu.lsj
      AutoLoot_MerchantDialog.lsj
    RawFiles/
      Lua/
        BootstrapServer.lua
        BootstrapClient.lua
        AutoLoot/*.lua
      Goals/
        AutoLoot_01_Book.txt

Public/AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41/
  Stats/Generated/Data/*.txt
  GUI/AutoLoot_Icons.lsx
  RootTemplates/*.lsf
  Localization/<Language>/*.xml
  Localization/*.loca
  Localization/*.lsb

tools/
  build_localization.py
  audit_localization.py
  build_pak.py
  validate.py
  install_pak.py
  install_git_hooks.py
  publish_github.py
```

`Mods/.../Story/RawFiles/Lua/AutoLoot/ClientL10n.lua` is generated by
`tools/build_localization.py`; never hand-edit it.

`build/` is generated output, not source. Do not edit files under `build/`.

---

## Build & Validation

Packaging uses LSLib (`Divine.exe`). Either add `Divine.exe` to `PATH`, set the
`DIVINE_EXE` environment variable, or pass `--divine <path>`:

```powershell
python tools/build_pak.py
python tools/build_pak.py --divine <path-to-Divine.exe>
```

`tools/build_pak.py` stages only `Mods/` and `Public/` into `build/stage/`,
builds `build/AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41.pak`, extracts it to
`build/verify/`, and verifies every file's SHA256 against the staged tree.

To run static validation (Lua syntax, dialog `.lsj` integrity, and localization
consistency):

```powershell
python tools/validate.py --skip-binaries   # XML/Lua/dialogs only (matches CI)
python tools/validate.py                   # full check including .loca/.lsb via Divine
```

Install by copying the resulting `.pak` to the DOS2 DE `Mods` folder.

### GitHub automation

The repository ships Git hooks under `.githooks/`. Enable them once per clone:

```powershell
python tools/install_git_hooks.py    # sets core.hooksPath=.githooks
```

The `post-commit` hook pushes the current branch to `origin` after every commit.
A failed push never aborts the commit; details go to `.git/auto-push.log`. Skip
one push with `AUTO_PUSH_SKIP=1 git commit ...`.

To publish a GitHub Release, bump the visible version in `README.md` and
`CHANGELOG.md`, commit, then run:

```powershell
python tools/publish_github.py --divine <path-to-Divine.exe>
```

It validates the sources, builds the `.pak` from `HEAD`, creates
`build/release/AutoLoot-<version>.7z` (pak + README), pushes `main` and tag
`v<version>`, waits for the `Validate Mod` workflow, creates the GitHub Release
with the 7z asset, and verifies the downloaded asset's size and SHA256. Use
`--dry-run` to run validation/build/packaging without touching GitHub.

---

## Localization

The settings book and merchant dialogue follow the game language. Nineteen
languages ship:

```text
English, Russian, German, French, Spanish, Amlatspanish, Italian, Polish,
Czech, PortugueseBrazil, Turkish, Ukrainian, Chinese, Chinesetraditional,
Japanese, Korean, Indonesia, Thai, Vietnamese
```

XML is the source of truth, in **both** trees, and both are shipped:

```text
Mods/AutoLoot_<UUID>/Localization/<Language>/<language>.xml     (148 handles)
Public/AutoLoot_<UUID>/Localization/<Language>/<language>.xml   (205 handles)
```

`.loca` and `.lsb` are generated artifacts. Never edit them by hand; edit the XML
and regenerate:

```powershell
python tools/build_localization.py           # all languages, both trees
python tools/build_localization.py --check   # validate only
python tools/build_localization.py --only German
```

The generator writes every `.loca`, every `.lsb`, and `ClientL10n.lua`. It fails
if a tree has the wrong handle count, if the languages disagree on the handle
set, if a dialog handle is missing from English, or if a `[AutoLoot_*]` variable
token was dropped.

`tools/audit_localization.py` produces a quality report — untranslated rows,
ON/OFF collisions, encoding damage, Mods↔Public divergence and overlong strings:

```powershell
python tools/audit_localization.py --report build/l10n_audit_report.md
```

### Fan packs that replace `English.pak`

Some fan packs localize the game by replacing `Data/Localization/English.pak`
and leaving the locale at English. They never contain the mod's handles, so the
mod's own `english.loca` would win and the book would appear in English.
`AutoLoot.ClientL10n` re-applies the real text per handle at startup for that
case. Today the Turkish and Thai packs work this way; their tables are the ones
listed in `RUNTIME_LANGUAGES` in the generator, and both are complete.

### Adding a language

1. Copy an existing `Localization/<Language>/` folder in **both** trees and
   translate the 148 / 205 handles.
2. Add the language to `LANGUAGES` in `tools/build_localization.py`.
3. Run `python tools/build_localization.py` and `--check`.
4. Add the dialog handles to `AutoLoot_SettingsMenu.lsj` only if new rows were
   added; existing handles need no dialog change.

---

## Safety model

- Story/quest items, non-empty containers, and the AutoLoot settings book are
  protected from wares transfer. A manual wares mark sends any other inventory item,
  including keys, food, empty containers and weapons/armor, to the party trader.
  Equipped gear is unequipped first; automatic marking never moves equipment.
- Wares transfer requires a server-side wares mark; the client flag alone is not trusted.
- Server-side wares tags are routed immediately. The client reports individual
  Add to Wares and Shift-click actions in inventories and bags. An item on the
  chosen treasurer stays there. `!autoloot_wares` shows each member's Barter,
  the owner, and the treasurer.
- Network wares/language handlers validate sender identity and item ownership.
- Player-dropped items are ignored until a mode is toggled or the game reloads.
- Collection must be armed; background inventory-wide movement is disabled.
- Full sorting is explicit only.
- The 900 kg base + 10 kg per Strength (1000 kg at Strength 10, 1030 kg at
  Strength 13) and the party-wide maximum are intentional design choices.

---

## Contributing

Pull requests and bug reports are welcome — especially **native localization
reviews** for the 17 machine-translated languages (all shipped languages except
English and Russian).

When submitting changes:

1. Edit localization XML under both `Mods/.../Localization/<Language>/` and
   `Public/.../Localization/<Language>/`, then run
   `python tools/build_localization.py` (never hand-edit `.loca`, `.lsb`, or
   `ClientL10n.lua`).
2. Run `python tools/validate.py --skip-binaries` (or `python tools/validate.py`
   if you have LSLib `Divine.exe` installed) and ensure all checks pass.
3. For bug reports, use the issue template and include `!autoloot_status` /
   `!autoloot_selftest` output when available.

---

## Credits & Acknowledgements

- **Larian Studios** — Divinity: Original Sin 2 — Definitive Edition.
- **Norbyte** — [Script Extender](https://github.com/Norbyte/ositools) and
  [LSLib](https://github.com/Norbyte/lslib) (`Divine`).
- **Epip Encounters** — compatibility reference for native wares flags and item
  handling.

---

## License

This project is licensed under the [MIT License](LICENSE).

---

## Documentation

- [`ARCHITECTURE.md`](ARCHITECTURE.md) — modules, data flow, settings flags, dialog
  format, localization, and invariants.
- [`TRANSLATION_HANDOFF.md`](TRANSLATION_HANDOFF.md) — localization state, known
  fan-pack pitfalls, and the per-language review log.
- [`AGENTS.md`](AGENTS.md) — concise instructions for future AI/code agents.
- [`CHANGELOG.md`](CHANGELOG.md) — public version notes.
