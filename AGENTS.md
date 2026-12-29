# AGENTS.md — AutoLoot

Read this first when working on this repository.

## Project

- DOS2 DE data-only mod, Lua + Osiris.
- Module UUID: `6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41`
- Visible version: **9.91**
- Main docs: `README.md`, `ARCHITECTURE.md`

## Read order

For a dedicated localization/translation task, read `TRANSLATION_HANDOFF.md`
first.

1. `README.md` — features and user-facing behavior.
2. `ARCHITECTURE.md` — modules, flags, dialog format, invariants.
3. `BootstrapServer.lua` and `BootstrapClient.lua`.
4. The relevant module in `Mods/.../Story/RawFiles/Lua/AutoLoot/`.

## Hard rules

- Do not reintroduce a periodic full-inventory wares sweep.
- Do not make full sorting automatic; it is manual only.
- Keep collection disarmed after load; the player must activate a mode.
- Never move story/quest items, non-empty containers, or the settings book through
  wares transfer. A manual wares mark may send any other inventory item, including
  keys, food, empty containers and equipped gear (equipped gear is unequipped first);
  automatic marking never moves equipment.
- Wares transfer requires a server-side mark; never trust a client flag alone.
- Route server-side `PIP_ITEMTAGGING_WARES` events through the transfer path;
  owner == treasurer is an intentional no-op, not a failure.
- Use `Osi.GetInventoryOwner` (current containment) for wares ownership, not
  `Osi.ItemGetOwner` (last character owner).
- Do not call the native wares refresh on containers; it can spill bag contents.
- Keep dialog `checkflags`/`setflags` non-empty. Remove the key instead of writing `[]`.
- Dialog multi-option menus use one `children` entry with multiple `child` refs.
- Do not edit `.loca`/`.lsb` directly; edit XML and regenerate.
- Do not change the weight design (900 kg base + 10 kg/Strength: 1000 kg at
  Strength 10, 1030 kg at Strength 13 / party-wide maximum); it is intentional.
- Do not force a transfer to a member for which `CanCharacterCarryItem` is false,
  except the designated `FindOverloadedSink` member when every normal candidate is
  full and that member is already above capacity, or a member whose own
  `OVERLOAD_GUARD` setting is off. A guard-off member is an explicit player
  override, not a sink; candidate ranking and treasurer selection still prefer
  fitting members. A merely full member is not a sink; story/quest items, the
  settings book, and protected containers keep their safety rules. Overload
  guard otherwise leaves heavy containers in the world.
- A guard-off member never bypasses the story, settings-book, protected-container
  or equipment safety checks; only the capacity check is skipped for that member.
- When a party bag belongs to a different member than the routed recipient, account
  the moved weight against the bag owner, not the recipient.
- Never let bag sorting move the settings book away from the picker.
- Flower pots (`FUR_FlowerPot` family) are explicit portable wares, including placed
  pots whose item proxy reports `CanBePickedUp=false`. If the engine will not move
  an emptied world pot, convert it by adding the same template to the recipient and
  removing the world object; never duplicate a non-empty pot. Story and owned-property
  protections still apply; pots are sold to the party trader.
- The skeleton junk merchant is intentionally fixed at 20,000 gold.
- `CharacterStatusAttempt` / `CharacterStatusApplied` handlers must ignore
  non-party characters; `GetPlayerConfig` lazily creates entries otherwise.
- Do not treat an arbitrary Offhand item as a shield; only a confirmed Shield
  slot, shield stats type/slot, or a shield name counts.
- Do not mark a container fully opened while valid contents failed transfer; keep it
  retryable on a later scan.
- Keep `!autoloot_clean_animals_dry` read-only; preview before destructive cleanup.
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

- XML under `Mods/.../Localization/<Language>/` and `Public/.../Localization/<Language>/`
  is the source of truth; both trees are shipped.
- `.loca` and `.lsb` are generated artifacts.
- 19 languages are shipped.
- The `Public` tree has 205 handles and the `Mods` tree has 148; both are shipped and
  must stay in sync.
- For a dedicated translation audit or native-review task, see
  `TRANSLATION_HANDOFF.md`; do not mix it with release smoke testing.
- New handles use `hAutoLoot*`.
- The 9.80 translations outside English/Russian were machine-produced; native review is
  desirable.
- `SearchContainers` and `PortableContainers` are separate settings and must keep
  separate dialog rows and flags.
- `Story/RawFiles/Lua/AutoLoot/ClientL10n.lua` is generated; never hand-edit it.
  It re-applies Turkish/Thai text for fan packs that replace `English.pak` but keep
  the game locale at English. Any XML edit must be followed by
  `python tools/build_localization.py`, and `--check` must pass.

## Build

After changing code or shipped assets, validate the changes, create a local
Git commit, and build the `.pak` from that commit. Stage only the commit's
`Mods/` and `Public/`, extract the result, and compare it with the staging
tree. Report the commit, package path, and SHA256. Keep `build/` outside Git.

```powershell
python tools/build_pak.py
# Or explicitly specify Divine.exe (or set DIVINE_EXE):
python tools/build_pak.py --divine <path-to-Divine.exe>
```

Git hooks live in `.githooks/`; enable once per clone with
`python tools/install_git_hooks.py`. The `post-commit` hook auto-pushes the
current branch to `origin` after every commit (failure is logged to
`.git/auto-push.log` and does not abort the commit).

GitHub Release automation: after bumping the visible version and committing,
run `python tools/publish_github.py --divine <path-to-Divine.exe>`. It
validates, builds from `HEAD`, packages `build/release/AutoLoot-<version>.7z`,
pushes `main` + tag `v<version>`, waits for green `Validate Mod` CI, creates the
release and asset, and verifies the downloaded asset. Use `--dry-run` to skip
GitHub side effects.

Install to:

`C:\Users\<user>\Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Mods\`

If the game is running, the installed `.pak` is locked. Wait for `EoCApp` to exit,
then copy and verify SHA256.

## Validation

- Run `python tools/validate.py` (or `--skip-binaries` when `Divine.exe` is not
  installed) to check:
  - every Lua file parses with `luaparser` (and `luac5.3`/`luac` if available);
  - both `.lsj` dialogs parse cleanly, have unique node UUIDs, resolving child
    refs, and no empty `checkflags`/`setflags`;
  - all 19 language XMLs have the expected handle count, every dialog handle
    exists in English XML, and generated artifacts match.
- `python tools/build_pak.py` extracts the built `.pak` and verifies every file
  against the staging tree.

## Runtime checks

After install, fully restart DOS2 DE, then:

```text
!autoloot_selftest   -> build=9.91, fail=0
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
- player-dropped items are not re-collected while a mode stays active, but become
  collectable again after toggling/restarting a mode.

## Current known limitations

- Settings book labels for non-English/Russian languages need native review.
- Co-op authentication/container-opener behavior is not runtime-tested.
- `meta.lsx` uses numeric Larian build versions, separate from the visible 9.91 version.
