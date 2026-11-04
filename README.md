# AutoLoot for Divinity: Original Sin 2 — Definitive Edition

Current public version: **9.80**  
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
- Handles wares: marks selected junk as wares, keeps story/quest/equipment safe,
  and transfers wares only when party sharing is enabled.
- Opens unlocked containers, unlocks locked ones in steal mode (or in normal mode only
  when the corresponding setting is enabled).
- Auto-identifies items when the party has a magnifying glass and enough Loremaster.
- Harvests garden crops.
- Summons a persistent skeleton junk merchant.
- Provides a settings book with main and advanced options.
- Ships with localization for 19 languages.

The mod is designed around **explicit player control**:

- Collection is disarmed after every save/game load; the player must activate an
  AutoLoot mode once.
- Full inventory sorting is **manual only** (`Sort inventory now` or console command).
- There is **no periodic inventory-wide wares sweep**.
- Items dropped by the player are ignored by AutoLoot for the rest of the session.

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
- Skeleton merchant
- Advanced settings
- Exit

Advanced settings include barrels, corpses, unlock-in-normal, notifications, owned
containers, story-item protection, automatic junk marking, overload guard, smart
routing for accessories/gear/shields/grenades, undead food cleanup, garden harvesting,
and manual inventory sorting.

> The `Containers` option controls **searching world containers**, not picking up
> portable containers.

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
!autoloot_debug_on/off    - toggle diagnostic logging
```

Per-character setting toggles exist as `!autoloot_<setting>_on/off`, for example:

```text
!autoloot_markwares_on
!autoloot_shareparty_off
!autoloot_bagsorting_off
!autoloot_searchcontainers_on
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
```

`build/` is generated output, not source. Do not edit files under `build/`.

---

## Build

Packaging uses LSLib/Divine:

```powershell
Divine.exe -g dos2de -a create-package `
  -s D:\AutoLoot\build\stage `
  -d D:\AutoLoot\build\AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41.pak
```

The staging folder must contain only:

```text
stage/Mods/AutoLoot_.../
stage/Public/AutoLoot_.../
```

Install by copying the resulting `.pak` to the DOS2 DE `Mods` folder.

---

## Safety model

- Story/quest items, keys, equipment, containers, and the AutoLoot settings book are
  protected from wares transfer.
- Wares transfer requires a server-side wares mark; the client flag alone is not trusted.
- Network wares/language handlers validate sender identity and item ownership.
- Player-dropped items are ignored for the session.
- Collection must be armed; background inventory-wide movement is disabled.
- Full sorting is explicit only.
- The 1-ton carry capacity and party-wide maximum are intentional design choices.

---

## Documentation

- [`ARCHITECTURE.md`](ARCHITECTURE.md) — modules, data flow, settings flags, dialog
  format, localization, and invariants.
- [`AGENTS.md`](AGENTS.md) — concise instructions for future AI/code agents.
- [`CHANGELOG.md`](CHANGELOG.md) — public version notes.
