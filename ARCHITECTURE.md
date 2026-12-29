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
| `Merchant.lua` | Persistent skeleton junk merchant (fixed 20,000 gold stock), summon/dismiss, restock, cleanup. One active merchant per level; off-level rows are retained so each level's saved inventory is not destroyed. |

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
   - clear `MarkedWares`, queued scans, opened-container cache, and pending checks;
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
   - routes to the best character or bag. `SafeTransferItem` checks the
     destination and retries only while it can confirm the item is still at its source.
     Unverified moves log `[AutoLoot][TRANSFER] verify failed`;
   - for container loot, `ExtractFromContainer` returns a failed-item count and
     `ProcessContainer` keeps the container retryable while valid items remain;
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
- `CrimeRestoreAll` restores the tracked theft settings on characters present in the current region.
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

Capacity is checked while routing. `CARRY_WEIGHT_BOOST` is in grams. The engine
applies one party-wide `Ext.ExtraData["CarryWeightBase"]` (the highest active boost),
so the guard uses that real base plus `10000 * Strength`. The engine default is
`900000`, which means 1000 kg at Strength 10 and 1030 kg at Strength 13; a lower
per-character setting does not reduce the character's actual capacity in game. When bag sorting
places loot in another member's bag, the bag owner's capacity is checked and the
moved weight is charged to that owner. `RankCandidatesForItem` keeps members that fit
and also includes members whose own `OVERLOAD_GUARD` is off; fitting members are
sorted first by the fit flag, then by free capacity (slack) descending. It is not
round-robin. Role priority runs first, and a guard-off member keeps normal role
priority; candidate ranking and treasurer selection still prefer fitting members.
If the selected recipient is guard-off, the item may go there despite being full:
that is an explicit player override, not a sink. Only when no fitting or usable
guard-off fallback exists does `FindOverloadedSink` consider a member whose current
carried weight is **already above** capacity; that member is the designated
overload sink and may receive ordinary loot, containers, and food that would
otherwise overflow the rest of the party. A merely full member with the guard on is not a sink. Story/quest
items, the settings book, and protected containers keep their normal safety rules.
With the guard on and no fitting, guard-off, or sink candidate, the item or container
stays in the world; `[AutoLoot][OVERLOAD]` records the carried/capacity/item weight.
Heavy containers may need free inventory or a larger weight setting.

---

## 7. Wares and protection

Wares are marked server-side. The client only reports candidates. Server-side
`ObjectWasTagged` events with `PIP_ITEMTAGGING_WARES` are handled by setting
`MarkedWares` and calling the same transfer path. The client also listens for
the inventory context menu's Add to Wares action and Shift-clicks in inventory,
equipment, and bag windows. It reports the specific item after the UI processes
the action. A transfer to the current owner succeeds without moving the item.

Key functions in `Loot.lua`:

- `IsProtectedFromWaresTransfer(guid, allowManual)` — story, quest tags/names,
  non-empty containers, settings book, Dwarf quest books. In automatic mode keys and
  equipment are protected too; an explicit manual mark may move any other item.
- `ClearItemWaresState(guid, reason)` — clears server/client marks and tags. For
  containers it does **not** use the native wares refresh, because that can detach a
  bag and spill its contents.
- `ResolveWaresOwner(guid)` — prefers `Osi.GetInventoryOwner` (current containment)
  over `Osi.ItemGetOwner` (last character owner). This is a security boundary.
- `MarkItemAsWares` — refuses protected items and containers; an explicit manual
  request may include unequipped equipment. Transfers only when the owner has
  `SMART_PARTY_DISTRIBUTION` enabled.
- `TransferWaresItemToTreasurer` — requires a server-side mark; refuses protected
  items; respects per-owner party sharing.
- `CollectInventoryTree(root, depth)` — recursive inventory walk, including bags.
- `RemoveHiddenNpcTemplateItemsFromParty` uses specific hidden-NPC prefixes and
  `InventoryTab == "hidden"`; the broad `ItemGroup == "EMPTY"` rule was removed
  because it could match real items. Destructive cleanup is opt-in through
  `REMOVE_ANIMAL_TEMPLATE_ITEMS` (default `false`). `!autoloot_clean_animals_dry`
  previews would-remove items without deleting, even while cleanup is disabled;
  run it before the destructive command. Current-party filtering applies to role
  scoring, lockpicking/key scans and the party carry-weight cap.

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
  distribution, bag sorting, search containers, portable containers, merchant,
  advanced, exit;
- advanced menu offers the remaining toggles and `Sort inventory now`;
- new labels use `hAutoLoot*` handles; Russian/English fallback values remain in the `.lsj`,
  but every current handle is translated in all shipped languages.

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

- `PICKUP_PORTABLE_CONTAINERS` — pick up portable chests, crates, baskets, barrels,
  buckets, barrel lids, kitchen water barrels, pet sleeping baskets, bags, flower
  pots, and generated `DONOTUSE_FTJ_CONT_*` world containers; empty Herb Gardens
  plots are collectable, active crops stay protected; flower pots are classified as
  junk/wares and sent to the party trader, including placed pots whose item proxy
  reports `CanBePickedUp=false`; an emptied world pot that the engine refuses to
  move is converted to the same template in the recipient inventory and removed from
  the world; story and owned-property protections still apply; the bucket-helmet is
  handled as ordinary equipment. Known roots in `PORTABLE_PICKUP_KNOWN_ROOTS`
  (including flower pots and vases) are an explicit allow-list and bypass the
  generic `PORTABLE_PICKUP_WHITELIST`, which only limits name-only furniture;

- `SEARCH_CONTAINERS` — search world containers.

Bag sorting and the legacy undead-food sweep are per-character settings. A normal
sort only scans members with `SMART_BAG_SORTING` enabled, and the food sweep checks
`LEGACY_FOOD_SWEEP` on both the current owner and the destination. An explicit
`AutoLoot_SortNow`/`autoloot_sort` is a manual party-wide operation.

---

## 10. Localization

Source of truth is XML in both trees:

Languages: English, Russian, German, French, Spanish, Amlatspanish, Italian, Polish,
Czech, PortugueseBrazil, Turkish, Ukrainian, Chinese, Chinesetraditional, Japanese,
Korean, Indonesian, Thai, Vietnamese.

The mod ships two localization trees, both generated from their XML:

```text
Mods/AutoLoot_.../Localization/<Language>/<language>.xml
Public/AutoLoot_.../Localization/<Language>/<language>.xml
```

The `Mods` tree carries the current 148-handle settings set. The `Public` tree is a
larger legacy set (205 handles) and is kept as a fallback; all handles used by the
current settings book exist in both trees. The multiple `.loca` copies (root and
per-language folder) and the `AutoLoot_<lang>.lsb` files are generated artifacts.
Regenerate `.loca` with `Divine -g dos2de -a convert-loca -s <xml> -d <loca>`; generate
the LSB from a `TranslatedStringKeys` LSX with `convert-resource -i lsx -o lsb`.

The mod ships `.loca` and `.lsb` generated from XML. Do not hand-edit `.loca`/`.lsb`;
edit XML and regenerate all formats. New settings labels use `hAutoLoot*` handles.
English and Russian are maintained manually; the other 17 languages were translated
for 9.80 and should be reviewed by native speakers. For the dedicated localization
audit, generation and native-review workflow, see `TRANSLATION_HANDOFF.md`.

Fan packs can translate DOS2 by replacing `Data/Localization/English.pak` while
leaving `language.lsx` at `English`. In that configuration the mod's `english.loca`
is the runtime source, so translated strings must be re-applied by handle from
`Story/RawFiles/Lua/AutoLoot/ClientL10n.lua` (loaded by `BootstrapClient` and pushed
through `Ext.L10N.CreateTranslatedStringHandle`). That file is generated from the
same XML by `tools/build_localization.py`; a handle missing from its table silently
renders in English. It currently carries Turkish and Thai.

Generation:

```powershell
python tools/build_localization.py           # .loca + .lsb + ClientL10n.lua
python tools/build_localization.py --check    # validate, no writes
python tools/audit_localization.py --report build/l10n_audit_report.md
```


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
- `AURA_MODE` 0..2 for compatibility with existing settings. Active modes come from the current session; the player must activate them after load.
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
- Container/corpse contents are drained in bounded slices
  (`CONTAINER_BATCH_MS = 20`). The scanner requeues the container/corpse entry
  while more work remains; failed transfers from earlier slices are aggregated so
  a huge container is never marked opened on a partial pass.

---

## 14. Invariants

Do not break these without an explicit design change:

1. Collection is disarmed after load until the player activates a mode.
2. Full inventory sorting is manual only.
3. Player-dropped items are ignored until the player toggles an AutoLoot mode;
   toggling clears the ignore list so dropped loot can be collected again.
4. Story/quest items, non-empty containers, and the settings book are protected from
   wares transfer. A manual wares mark may move any other inventory item, including
   keys, food, empty containers and equipped gear; equipped gear is unequipped first.
   Automatic marking never moves equipment.
5. Wares transfer requires a server-side mark and respects party distribution.
6. No empty `checkflags`/`setflags` arrays in `.lsj`.
7. Dialog menus use one `children` entry with multiple `child` refs.
8. Weight design is intentional: 900 kg base + 10 kg per Strength (1000 kg at
   Strength 10, 1030 kg at Strength 13) and party-wide maximum.
9. Do not edit generated `.loca`/`.lsb` directly.
10. Keep `AutoLoot_On/Off_*` flags in sync across dialog, BootstrapServer, and Config.
11. Overload guard must not force a transfer into a member for which
    `CanCharacterCarryItem` is false, except a designated `FindOverloadedSink`
    member who is already above capacity when every normal candidate is full, or
    a member whose own `OVERLOAD_GUARD` setting is off. A guard-off member never
    bypasses the story, settings-book, protected-container or equipment safety
    checks; only the capacity check is skipped for that member.
12. Do not mark a container opened while valid contents failed transfer; keep it
    retryable.
