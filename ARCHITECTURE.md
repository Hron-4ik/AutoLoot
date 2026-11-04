# AutoLoot Architecture

This document is the technical map of the mod. Read it before changing Lua, dialog
data, or localization.

---

## 1. Runtime shape

AutoLoot is a **data-only DOS2 DE add-on**. There is no DLL and no native code.
It uses:

- Osiris story goals (`Story/RawFiles/Goals/AutoLoot_01_Book.txt`)
- Script Extender Lua (`Story/RawFiles/Lua/`)
- Stats and root templates (`Public/.../Stats`, `Public/.../RootTemplates`)
- Dialog resources (`Story/Dialogs/*.lsj`)
- Localization XML converted to `.loca`/`.lsb`

`meta.lsx`:

- Name: `AutoLoot`
- Folder/UUID: `AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41`
- Type: `Add-on`
- Target modes: Story + GM
- `OsiToolsConfig.json` requires Script Extender version 56.

---

## 2. Bootstrap and module order

`BootstrapServer.lua` creates the global `AutoLoot` table and loads modules in this
order:

```text
Config
Utils
ItemRules
PartyScoring
Filters
Lockpicking
Identification
Loot
Routing
Scanner
Merchant
```

`BootstrapClient.lua` runs client-side:

- detects the game language;
- loads `AutoLoot/ClientL10n.lua`;
- applies runtime localization handles;
- syncs the client language to the server;
- handles client-side wares marking and container-opened notifications;
- maintains the skeleton merchant's localized display name.

Most modules export both to `AutoLoot.*` and, for compatibility, to `_G.*`. New code
should prefer `AutoLoot.*`. `_G` aliases are assigned only if absent, to avoid
clobbering other mods.

---

## 3. Module responsibilities

| Module | Responsibility |
|---|---|
| `Config.lua` | Defaults, per-character config, JSON persistence, Osiris flag sync, settings sanitization. |
| `Utils.lua` | Shared helpers: logging, GUID normalization, player cache, entity access, wares flags, crime suppression, weight, scheduling. |
| `ItemRules.lua` | Pure classification: food, ingredients, keys, lockpicks, bags, garden crops, auto-wares categories. |
| `PartyScoring.lua` | Pure scoring functions for mage/scroll/archer/strength/shield/accessory/grenade routing. |
| `Filters.lua` | Pickup validity: junk, furniture, owned containers, story/quest protection, rarity, category detection. |
| `Lockpicking.lua` | Thievery, keys, lockpicks, lock level, unlock verification. |
| `Identification.lua` | Magnifying glass, Loremaster requirements, auto-identify. |
| `Loot.lua` | Collection, container/corpse extraction, routing, wares, gold, bags, sorting, garden harvest. |
| `Routing.lua` | Pure routing decision table; no Osi calls. |
| `Scanner.lua` | Area scan, batching, dropped-item tracking, aura mode, player setup, sync. |
| `Merchant.lua` | Persistent skeleton junk merchant, summon/dismiss, restock, cleanup. |

`BootstrapServer.lua` wires Osiris events, net handlers, console commands, settings
flags, tick loops, and startup/shutdown behavior.

---

## 4. Collection lifecycle

1. `SavegameLoaded` / `GameStarted` / `SessionLoaded`:
   - set world-ready false, then true after a delay;
   - call `ResetCollectionArm`;
   - clear session state and player-dropped marks;
   - refresh player cache, load settings, sync all players.
2. `ResetCollectionArm`:
   - `CollectionArmed = false`;
   - reset `AutoLoot.State` to `MODE_OFF`;
   - clear `MarkedWares`, `CreditedGold`, opened-container cache, pending checks;
   - restore crime flags;
   - reset garden harvest state.
3. Player presses an AutoLoot skill:
   - `SetAuraMode` arms collection;
   - if the same mode was already active but collection was disarmed, it arms rather
     than turning the mode off;
   - applies status/aura and starts scans.
4. `RunScan`:
   - requires `CollectionArmed` and an active mode;
   - resolves the active party leader;
   - gets nearby characters/items/containers;
   - splits work into containers/items/corpses;
   - processes in small batches (`SCAN_BATCH_ITEMS = 12`, `SCAN_BATCH_MS = 25`);
   - schedules continuation rather than blocking a frame.
5. `CollectItem`:
   - validates the item again;
   - handles gold;
   - protects story items;
   - routes to the best character/bag;
   - optionally marks selected junk as wares;
   - auto-identifies when possible.

**No background full-inventory wares sweep exists.** Wares movement happens through
explicit requests, book reads, and pickup-time marking.

---

## 5. Modes and state

```lua
MODE_OFF    = 0
MODE_NORMAL = 1
MODE_STEAL  = 2
```

- `MODE_NORMAL`: normal collection; locked containers are not opened unless
  `UNLOCK_IN_NORMAL_MODE` is enabled.
- `MODE_STEAL`: enables lockpicking and suppresses nearby theft crimes.
- `MODE_OFF`: no collection.

`AutoLoot.State[guid]` stores the per-character mode. It is intentionally reset on
fresh load. Region transitions keep the armed state.

Crime suppression:

- `CrimeSuppress` disables theft crimes on nearby NPCs and records them in
  `AffectedNpcs`.
- `CrimeRestoreAll` restores them.
- Restore is called on fresh load, death, sync, and when leaving STEAL while no other
  character remains in STEAL.

---

## 6. Routing

`Routing.Resolve(ctx, itemGuid, pickerGuid, category, ...)` is a pure function. It uses
priority rules:

1. unique companion gear → owner;
2. arrows/arrow components → best archer;
3. crafting ingredients → picker;
4. scrolls → best mage;
5. alcohol → undead if poisoned, otherwise highest Luck;
6. food → poisoned to undead, attribute food to the best matching living member;
7. skillbooks → school specialist;
8. readable books/notes/keys → treasurer;
9. lockpicks → thief (unless undead);
10. materials/ingredients → picker;
11. accessories → best stat specialist;
12. grenades → throwing talents;
13. shields → best shield member;
14. gear → required attribute specialist;
15. fallback → `FindBestPartyMemberForItem`.

`Loot.lua` builds the routing context and handles capacity/overload guards. Dead
characters are excluded from party candidates and thievery calculations.

---

## 7. Wares and protection

Wares are marked server-side. The client only reports candidates.

Key functions in `Loot.lua`:

- `IsProtectedFromWaresTransfer(guid)` — story, quest tags/names, keys, equipment,
  containers, settings book, Dwarf quest books.
- `ClearItemWaresState(guid, reason)` — clears server/client marks and tags. For
  containers it does **not** use the native wares refresh, because that can detach a
  bag and spill its contents.
- `ResolveWaresOwner(guid)` — prefers `Osi.GetInventoryOwner` (current containment)
  over `Osi.ItemGetOwner` (last character owner). This is a security boundary.
- `MarkItemAsWares` — refuses protected items and containers; transfers only when the
  owner has `SMART_PARTY_DISTRIBUTION` enabled.
- `TransferWaresItemToTreasurer` — requires a server-side mark; refuses protected
  items; respects per-owner party sharing.
- `TransferAllWaresToTreasurer` — used only by explicit paths; scans inventory trees
  and respects `MARK_JUNK_AS_WARES` / `SMART_PARTY_DISTRIBUTION`.
- `CollectInventoryTree(root, depth)` — recursive inventory walk, including bags.

`MARK_JUNK_AS_WARES` is a master gate for auto-marking. `AUTO_WARES_SELECTED_JUNK`
controls the narrower tableware/gem/painting category. Basic arrows are not
auto-marked.

---

## 8. Dialog format (critical)

The settings book is `Story/Dialogs/AutoLoot_SettingsMenu.lsj` (JSON `.lsj`).

The engine's proven multi-option format:

- root is `TagGreeting`;
- root has **one** `children` entry;
- that entry contains multiple `child` UUID refs;
- every option is a `TagQuestion` with `speaker = 1`;
- each option points to a `TagAnswer` with `speaker = 0`;
- all options can also live in a single `TagQuestion` node whose `children` entry
  contains many `TagAnswer` refs.

Rules learned from crashes:

- Do **not** create multiple `children` entries with one ref each; the engine renders
  only one option.
- Do **not** leave `checkflags: []` or `setflags: []`. Remove the key entirely.
- Keep the root/option constructors consistent with a working dialog.
- Node UUIDs must be unique; every child ref must resolve.
- Adding localization handles is safe; restructuring is risky. Test in game after any
  structural change.

Current book:

- root `3ad0d35a-134a-4b9f-b4d0-90be1947ddd0`;
- main menu offers radius, rarity, weight, ground-only, MarkWares, party
  distribution, bag sorting, containers, merchant, advanced, exit;
- advanced menu offers the remaining toggles and `Sort inventory now`;
- new labels use `hAutoLoot*` handles; Russian fallback values remain in the `.lsj`.

---

## 9. Settings flags

The book writes Osiris object flags on the reader:

```text
AutoLoot_On_<Setting> / AutoLoot_Off_<Setting>
AutoLoot_Radius_<5|10|15|20|30>
AutoLoot_Rarity_<Common|...|Unique>
AutoLoot_Weight_*
AutoLoot_SortNow
AutoLoot_Merchant_Trade
```

`BootstrapServer.lua` handles `ObjectFlagSet`:

- verifies the flag is set;
- updates `GetPlayerConfig(char)`;
- saves settings;
- calls `SyncOsirisFlagsForPlayer(char)`.

`Config.SyncOsirisFlagsForPlayer` applies the selected flag true and the opposite
false. If you add a setting, keep three places in sync:

1. dialog `checkflags`/`setflags`;
2. `BootstrapServer.lua` `ObjectFlagSet` handler;
3. `Config.SyncOsirisFlagsForPlayerImpl` apply pairs.

`PortableContainers` and `SearchContainers` are separate settings:

- `PICKUP_PORTABLE_CONTAINERS` — pick up portable containers;
- `SEARCH_CONTAINERS` — search world containers.

---

## 10. Localization

Source of truth is XML:

```text
Public/AutoLoot_.../Localization/<Language>/<language>.xml
```

Languages: English, Russian, German, French, Spanish, Amlatspanish, Italian, Polish,
Czech, PortugueseBrazil, Turkish, Ukrainian, Chinese, Chinesetraditional, Japanese,
Korean, Indonesian, Thai, Vietnamese.

The mod ships `.loca` and `.lsb` generated from XML. Do not hand-edit `.loca`/`.lsb`;
edit XML and regenerate all formats. New settings labels use `hAutoLoot*` handles.
English and Russian are maintained manually; the other 17 languages were translated
for 9.80 and should be reviewed by native speakers.

---

## 11. Persistence

- Settings: `Osiris Data/AutoLoot_Settings.json`
- Log: `Osiris Data/AutoLoot_Log.txt`
- Opened-container persistence: intentionally disabled/no-op; state is session-only.

`LoadSettingsFromFile` validates and clamps values through `SanitizePlayerConfig`:

- booleans must be booleans;
- numbers must be finite;
- `RADIUS` clamped to 0..30;
- `CARRY_WEIGHT_BOOST` clamped to 0..10000000;
- `AURA_MODE` 0..2;
- `MIN_RARITY_TO_PICKUP` whitelist.

`SyncOsirisFlagsForPlayer` runs under `pcall` and always clears `InFlagSync`.

---

## 12. Security model

- `Ext.Events.NetMessageReceived` provides the sender `UserID`.
- `ResolveSenderContext` maps a user to controlled characters.
- Authorization uses the item's **current inventory owner**, not the last character
  owner.
- Wares transfer requires a server-side mark; the client's flag is not trusted.
- ToggleWares and language payloads are size-bounded and rate-limited.
- Console commands are server-only.
- `autoloot_givebook` was removed.

Single-player has an explicit host fallback; multiplayer must not treat a missing
user ID as host.

---

## 13. Performance notes

- Main scan: 750 ms, batched.
- Drop polling: disabled (`USE_DROP_POLLING = false`).
- Client wares scan: 5 s.
- No periodic wares sweep.
- `DEBUG = false` by default; diagnostics temporarily enable it.
- `IsProtectedFromWaresTransfer` is expensive per item; avoid calling it in per-frame
  loops. Cache by template if adding new bulk paths.
- Container/corpse contents are processed in one call; large containers can still
  cause a hitch. Batching them is a possible future optimization.

---

## 14. Invariants

Do not break these without an explicit design change:

1. Collection is disarmed after load until the player activates a mode.
2. Full inventory sorting is manual only.
3. Player-dropped items are ignored for the session.
4. Story/quest items, keys, equipment, containers, and the settings book are protected
   from automatic wares transfer.
5. Wares transfer requires a server-side mark and respects party distribution.
6. No empty `checkflags`/`setflags` arrays in `.lsj`.
7. Dialog menus use one `children` entry with multiple `child` refs.
8. Weight design is intentional: 1-ton base capacity and party-wide maximum.
9. Do not edit generated `.loca`/`.lsb` directly.
10. Keep `AutoLoot_On/Off_*` flags in sync across dialog, BootstrapServer, and Config.
