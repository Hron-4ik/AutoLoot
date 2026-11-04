# AGENTS.md — AutoLoot

Read this first when working on this repository.

## Project

- DOS2 DE data-only mod, Lua + Osiris.
- Root: `D:\Auto Loot`
- Module UUID: `6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41`
- Visible version: **9.80**
- Main docs: `README.md`, `ARCHITECTURE.md`

## Read order

1. `README.md` — features and user-facing behavior.
2. `ARCHITECTURE.md` — modules, flags, dialog format, invariants.
3. `BootstrapServer.lua` and `BootstrapClient.lua`.
4. The relevant module in `Mods/.../Story/RawFiles/Lua/AutoLoot/`.

## Hard rules

- Do not reintroduce a periodic full-inventory wares sweep.
- Do not make full sorting automatic; it is manual only.
- Keep collection disarmed after load; the player must activate a mode.
- Never move story/quest items, keys, equipment, containers, or the settings book
  through wares transfer.
- Wares transfer requires a server-side mark; never trust a client flag alone.
- Use `Osi.GetInventoryOwner` (current containment) for wares ownership, not
  `Osi.ItemGetOwner` (last character owner).
- Do not call the native wares refresh on containers; it can spill bag contents.
- Keep dialog `checkflags`/`setflags` non-empty. Remove the key instead of writing `[]`.
- Dialog multi-option menus use one `children` entry with multiple `child` refs.
- Do not edit `.loca`/`.lsb` directly; edit XML and regenerate.
- Do not change the weight design (1-ton capacity / party-wide maximum); it is intentional.
- `build/` is generated; never edit it.

## Settings changes

Adding a setting requires keeping these in sync:

1. `Config.lua` defaults and `DEFAULT_PLAYER_CONFIG`.
2. `Config.SyncOsirisFlagsForPlayerImpl` on/off flag pairs.
3. `BootstrapServer.lua` `ObjectFlagSet` handler.
4. Dialog nodes with `AutoLoot_On_/Off_<Setting>`.
5. Localization handles and XML for all languages.
6. Console toggle in `settingCommands` if support/debug is useful.

## Dialog changes

- The settings book is `Story/Dialogs/AutoLoot_SettingsMenu.lsj` (JSON `.lsj`).
- The engine is fragile. Prefer adding localization handles over restructuring.
- Validate:
  - JSON parses;
  - all node UUIDs are unique;
  - every child ref resolves;
  - no empty `checkflags`/`setflags`;
  - menu uses one `children` entry with multiple `child` refs.
- Test the book in game after every structural change.

## Localization

- XML under `Public/.../Localization/<Language>/` is the source of truth.
- `.loca` and `.lsb` are generated artifacts.
- 19 languages are shipped.
- New handles use `hAutoLoot*`.
- The 9.80 translations outside English/Russian were machine-produced; native review is
  desirable.

## Build

```powershell
$stage = 'D:\Auto Loot\build\stage'
# copy only Mods/ and Public/ into $stage
Divine.exe -g dos2de -a create-package `
  -s $stage `
  -d D:\Auto Loot\build\AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41.pak
```

Install to:

`C:\Users\<user>\Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Mods\`

If the game is running, the installed `.pak` is locked. Wait for `EoCApp` to exit,
then copy and verify SHA256.

## Validation

- Parse every Lua file with `luaparser` (0 errors).
- Parse `AutoLoot_SettingsMenu.lsj` with `json.load`.
- Check every dialog handle exists in English XML.
- Check all language XMLs have the expected handle count.
- Extract the built `.pak` and verify the changed files if packaging is suspect.

## Runtime checks

After install, fully restart DOS2 DE, then:

```text
!autoloot_selftest   -> build=9.80, fail=0
!autoloot_status     -> armed/worldReady/config
!autoloot_wares      -> protectedWares=0
```

Manual checks:

- first AutoLoot press after load arms collection;
- settings book opens, all options render, toggles persist;
- books with `markWares=true` + `shareParty=false` stay on the reader;
- Dwarf quest book is protected;
- equipped Wand of the Elder is not moved by sorting;
- no automatic `SortPartyInventories start` after load;
- player-dropped items are not re-collected.

## Current known limitations

- Settings book labels for non-English/Russian languages need native review.
- Co-op authentication/container-opener behavior is not runtime-tested.
- Container/corpse contents are not yet batched; large containers may hitch.
- `meta.lsx` uses numeric Larian build versions, separate from the visible 9.80 version.
