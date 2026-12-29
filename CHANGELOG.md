# Changelog

## 9.91

Consolidates all post-9.90 audit, hardening, co-op, dialog, localization, and
tooling fixes into a single release.

### Highlights since 9.90
- **Co-op & authorization:** fail-closed `IsSinglePlayerSession` /
  `ResolveSenderContext` when the host user ID is unavailable; shared
  multiplayer check in `Loot.lua` so `ItemOpened` does not guess an owner in
  co-op; per-instance/per-speaker settings dialog tracking; `RequestClientLanguages`
  ignores the `-65536` sentinel.
- **Containers, loot & wares safety:** exhaustive `GetContainerContents` keeps
  snapshot confirmation when `ItemsBySlot` is unavailable; fixed `CON_*`
  false-positive food classification; `MarkItemAsWares` clears stale suppression
  markers when already tagged; world-read books are no longer tagged as wares;
  `ItemDropped` no longer blacklists unrelated combat/script drops within 5 m;
  story items stay protected when `SMART_PARTY_DISTRIBUTION = false`;
  `MARK_JUNK_AS_WARES = false` is now honored for `cat == "junk"` and converted
  flower pots; safer flower-pot rollback and weight tracking; `checkInstant`
  garden harvest checks `not after.ripe`; gold sorting respects treasurer weight
  checks; `REMOVE_ANIMAL_TEMPLATE_ITEMS` is global config-only.
- **Localization & dialogs:** translated `h4a1b2c3dg00ffg4e5fg8a9bg0000000000ff`
  ("Advanced settings") in all 17 non-EN/RU languages in `Public/`; updated
  stale `15 m` descriptions to `10 m` across all 19 languages,
  `AutoLoot_Statuses.txt`, and `DialogVariables.lsx`; simplified
  `hAutoLootWeightStandard`; normalized `Indonesia`/`PortugueseBrazil` language
  keys; fixed `PortableContainers` fallback labels, normalized Jump node
  `children`, and removed 10 unreferenced dead nodes in
  `AutoLoot_SettingsMenu.lsj`.
- **Tooling:** added `tools/install_pak.py`; hardened `tools/build_pak.py`
  (stages from `git archive <commit>`, runs `validate.py`, verifies clean
  `Mods/` and `Public/`), `tools/validate.py`, `tools/build_localization.py`,
  `tools/audit_localization.py`, and CI.
- **Static validation only:** full in-game retest of the settings book,
  `!autoloot_selftest`, `!autoloot_status`, and `!autoloot_wares` is recommended
  before publishing.

## 9.90 — audit round-9 fixes (unreleased)

Visible version stays 9.90 (code commits `6deca70`, `23e9a7e`).

- Normalized template names before exact known-root and bag lookups
  (`Osi.GetTemplate` appends `_<root-guid>`).
- `SafeTransferItem` distinguishes a self-target, an already-at-destination
  no-op, and a real transfer failure; `CollectItem` captures stack weight
  before stack merges.
- Replaced dead `CharacterHasStatus`/`ItemHasStatus` probes with
  `Osi.HasActiveStatus`.
- Guarded unreadable story, ladder, and owner probes;
  `CharacterDied`/`CharacterResurrected` refresh party carry-weight capacity.
- Settings-book cleanup prefers a top-level copy and the presence check rejects
  lookalike names; merchant setup stages are isolated in independent `pcall`
  blocks.
- Cleared stale flower-pot rollback entries once the source world pot no longer
  exists (`23e9a7e`).
- Static validation only; in-game retest still required.

## 9.90 — hardening fixes (unreleased)

Visible version stays 9.90; PAK SHA256
`EAFBC219D94DF2ECB8268A296964E43A4D9D6A41536987E21035A9B6767419E0`
(989,546 bytes, code commit `ab1d290`).

- Large container and corpse inventories are drained in bounded slices
  (`CONTAINER_BATCH_MS = 20`). The scanner requeues the entry while work remains;
  failures from earlier slices are aggregated so a partial pass cannot mark a
  container opened.
- Removed the undeclared `DB_AutoLoot_JunkMerchant` scan/insert path. Merchant
  persistence already uses the `PersistentVars` GUID list, so no custom Osiris
  database is needed.
- Added a 60 s wares reconciliation. `MarkedWares` entries are cleared only when
  the item is destroyed or both the native flag and tag confirm it is no longer
  marked; `WaresMarkedByMod` is pruned by its 10 s TTL. This prevents stale table
  growth without an `ObjectWasUntagged` event.
- Settings saves now write a verified `.new` sidecar and a previous-main `.bak`,
  include a generation counter, and read back every write. Loads choose the
  newest valid generation and restore the main file after an interrupted write.
- Static validation and 184/184 PAK comparison only; in-game retest still
  required.

## 9.90 — second-audit fixes (unreleased)

Visible version stays 9.90; PAK SHA256
`974BDD1FB537FFDB3B02E5021D944F6A2941E27E1A9DC21A3353F13DED35572A`
(987,112 bytes, code commit `a33adb6`).

- `CharacterHasBook` now treats an unreadable inventory (including a failed
  nested bag read) as unknown and lets `GiveBookToParty` retry, instead of
  reporting "no book" and adding a duplicate.
- `ConsumeLockpick` verifies the stack decrement or object removal, and
  `CanUnlockContainer` only logs `(consumed lockpick)` when consumption is
  confirmed; an unverified consumption is logged explicitly.
- `ResetCollectionArm` now clears `GiveAttempts`, `BookAddRetries` and
  `MerchantIsSummoned` in addition to the existing session state.
- Added `SafeItemIsInInventory` and expanded `SafeGetTemplate` use in
  `Filters`, `Loot`, `Utils`, `Identification` and `Merchant`; `IsSneaking` is
  pcall-guarded.
- Session caches are pruned in the 60 s cleanup tick: `PortableLogAt`,
  `DugUpTreasures` (now timestamped), `LastBookUse` and `LastDebugLogs`.
- `NormalizeGuid` now lowercases 36-character GUIDs and UUID suffixes, avoiding
  duplicate cache/state keys when an engine or custom GUID arrives uppercase.
- Static validation and 184/184 PAK comparison only; in-game retest still
  required.

## 9.90 — audit round-8 fixes (unreleased)

Visible version stays 9.90; PAK SHA256
`D999B971497A615C21114FE067516B4C10E2B818C60EC41E205DFFA130800735`
(986,089 bytes, code commit `3e6cd4d`).

- Removed the invalid `"Player"` faction relation from merchant setup and split
  the monolithic `pcall` into independent stages, so a relation failure cannot
  skip HP, level, pickpocket tags or the custom display name.
- Settings-book handout now runs after `WorldReady` and `SyncAllPlayers`, so it
  uses the populated player cache instead of handing books out at 2 s while the
  world-ready flag is still false.
- `ResetCollectionArm` now clears empty-container, container-attempt, dead-GUID
  and level-container state. Scanner keeps the `AutoLoot.*` and `_G`
  `LevelContainers` mirrors synchronized instead of leaving stale aliases.
- Poisoned food is filtered to undead first in both normal routing and the
  transfer-retry path; living members are used only when no undead has room.
- Unknown-weight carried totals now estimate 10 kg per unit with
  `GetStackWeight`, matching `CanCharacterCarryItem` instead of charging once per
  inventory entry.
- A failed `Osi.ObjectGetFlag` read now writes the requested state instead of
  assuming the flag is already clear.
- Removed the dead `hAutoLoot_JunkMerchant_Name` setter, the duplicate
  `a3f8e7d2-…` root-template file, and the unused
  `WARES_TRANSFER_INTERVAL` / `AutoLoot.lastLevelContainerRefresh` fields.
- Static validation and 184/184 PAK comparison only; in-game retest still
  required.

## 9.90 — follow-up audit fixes (unreleased)

Visible version stays 9.90; PAK SHA256
`42EF15BC0AC8E2BF1452F93B01B04AD568209D67D1BF3685C8F28C69C44E1819`
(983,216 bytes, code commit `8dca0bc`).

- `RankCandidatesForItem` now sorts by the fit flag before slack, so a fitting
  member with unknown capacity stays ahead of a guard-off full fallback.
- Container guard-off fallback now uses the same `overload-guard-off` status and
  log wording as normal routing.
- `GetBestTreasurer` memoizes capacity checks within one selection, avoiding
  duplicate `CanCharacterCarryItem` reads and logs.
- Clarified the targeted auto-wares comment: it is independent of the generic
  junk classifier but still behind the `MARK_JUNK_AS_WARES` master switch.
- Updated `ARCHITECTURE.md` and `README.md` for per-character `OVERLOAD_GUARD`,
  guard-off fallback and overload-sink precedence.
- Static validation and 185/185 PAK comparison only; in-game retest still
  required.

## 9.90 — audit fixes (unreleased)

Visible version stays 9.90; PAK SHA256
`24BD397F0A819A8A6ECBD8647D7FF065965FD8D84CB5E70FB6C0FC235F605566`
(983,023 bytes, code commit `49645aa`).

- `OVERLOAD_GUARD` is now honored consistently. A member whose own guard is off
  keeps routing priority, is included in candidate ranking and can be selected
  as a treasurer fallback; candidate ranking and treasurer selection still
  prefer members that fit, and a merely full member with the guard on remains
  blocked.
- Guarded `ItemDropped` position lookups with `SafeGetPosition`, so a destroyed
  or despawned item cannot abort drop tracking and be immediately re-collected.
- `CharacterStatusApplied` now ignores non-party characters before any
  settings/capacity work.
- Removed the dead `AutoLoot.SortPartyInventories` fallback and the unused
  `flagsOnly` parameter of `ClearItemWaresState`.
- The targeted auto-wares log now distinguishes "marked as wares" from "marked
  and actually transferred"; a failed transfer no longer claims the item
  reached the treasurer.
- Dialog-variable defaults use neutral English `On`/`Off` instead of Russian,
  so a failed flag sync does not briefly show Russian text in other locales.
- Static validation and 185/185 PAK comparison only; in-game retest still
  required.

## 9.90 — review fixes (unreleased)

- Stop routing loot, gold, wares, books, keys, food and potions to dead or
  dismissed companions; recipient selectors now require a living current party
  member when the world is ready.
- Fixed the hidden-item cleanup `string.format` arity crash (`wouldRemove`).
- Exported `FindMerchantGuid`, kept native `StartTrade` as the single trade
  opener, used the custom flag only for trade state so the merchant is not
  dismissed mid-trade, queried `DB_AutoLoot_JunkMerchant`, and added pickpocket
  re-entry protection.
- Made `SMART_ATTRIBUTE_ROUTING` and `SMART_GRENADE_ROUTING` authoritative in
  both the explicit router and the legacy fallback.
- Account for wares weight in treasurer selection and retry the next fitting
  member when the chosen trader is overloaded.
- Localized mode and book-read feedback for all shipped languages.
- Preserve saved `default` settings and snap JSON radii to the dialog values.
- Removed stale `ManualPlayerItems` / `AddGoldToCharacter` code and replaced
  fragile `_G` forward references with proper forward declarations.
- Follow-up review fixes: party-recipient filtering no longer uses
  `CharacterIsInPartyWith` (avoids the documented four-member collapse), merchant
  dialog/trade state is tracked across `StartTrade`/`DialogEnded`/`TradeEnds`,
  a guarded settings-book fallback was restored, stale registered merchants are
  left safely in place while same-level crime entries are cleaned up, wares
  treasurer selection ignores a
  stale global `RoutingItem`, merchant slot equips verify the actual item, the
  dead `CreditedGold` ledger path was removed, and pickpocket feedback follows
  the player's language.
- API-name review fixes: corrected `CharacterUnequipItem`,
  `ItemSetCanPickUp`, `ItemSetCanMove`, `ObjectIsOnStage` and `SetCanFight`;
  replaced the non-existent `ItemGetEquippedSlot` with an authoritative
  owner/`CharacterGetEquippedItem` check (`ItemGetEquipmentSlot` only returns
  the static slot type and `Item.Slot` is the original inventory slot);
  replaced the invalid `ItemIsKey`/`CharacterIsUndead` probes with
  `IsTagged`/talent checks; exported `IsProtectedWorldQuestItem` and
  `IsAutoLootTemplate`; fixed the
  stuck-NPC cleanup return value for dry-run mode; no longer treats off-level
  merchant rows as removable; record `StartTrade` even when the dialog closes
  first. Static validation only; in-game retest still required.
- Second review fixes: removed the remaining `MerchantDialogActive` gate for
  native `StartTrade`; equipment checks now share one set covering `Offhand`,
  dedicated weapon/shield queries and an `InUseByCharacterHandle` fallback;
  merchant DB/dialog/tag registration is split so a missing custom DB cannot
  skip the dialog/tag, with a `PersistentVars` GUID backup; keys use tag,
  root-template and keyword fallbacks in stuck/hidden cleanup; removed the
  remaining invalid `GetPartyMembers`/`HasStatus`/`ItemGetCustomName`/weight/
  `ItemSetIdentified` probes and the no-op stale-merchant cleanup.
- Third review fixes: current-party filtering now also covers role scoring,
  lockpicking/key scans and the party carry-weight cap; an empty player cache no
  longer resets a custom weight cap to 900 kg; native `StartTrade` is attributed
  only when the dialog NPC is the summoned junk merchant; a wares transfer can no
  longer choose the moved empty bag as its own destination; removed the
  non-existent `Osi.ItemSetWares` calls and set the authoritative
  `DontAddToBottomBar` wares flag; removed the invalid `GetPartyMembers` selftest
  probe; hidden-item dry-run now reports `wouldRemove`; unknown-weight items are
  estimated conservatively; legacy food sweep honors `SMART_PARTY_DISTRIBUTION`;
  encumbrance cleanup works in Vanilla Standard; hidden-item cleanup remains
  opt-in but its dry-run preview works while disabled.
- Fourth review fixes: portable pickup lets known roots (flower pots, vases and
  quest reward containers) bypass the generic keyword whitelist; all-unknown
  inventory weight is estimated at 10 kg per item instead of deferring every
  transfer; bag sorting and the legacy food sweep honor each affected character's
  setting; dead/dismissed picker fallbacks are rejected; wares marking returns
  the actual transfer result and the client mirrors/clears the wares tag; gold
  stacks use `ItemGetAmount`, not `ItemGetGoldValue`; single-player network
  fallback fails closed on an empty player cache. Merchant persistence remains
  one active merchant per level so off-level inventories are never destroyed.

## 9.90 — localization update (unreleased)

Localization only; no gameplay, routing, dialog-structure or stat changes.
Visible version stays 9.90.

- Fixed the partly-English Thai settings book. The game runs with an English
  locale while the Thai fan pack replaces `English.pak`, so the mod's
  `ClientL10n` runtime table is what supplies Thai text. That table was missing
  the 30 handles added in 9.90; it is now generated from XML and complete
  (148/148) for both Thai and Turkish.
- Added `tools/build_localization.py` (XML → `.loca` + `.lsb` + `ClientL10n.lua`,
  with `--check`) and `tools/audit_localization.py`.
- Normalized all 21 ON/OFF setting rows onto one `Label — current: State` format
  per language, removing mixed `Label: current ON` styles.
- Fixed the state suffix in Spanish, Italian, Polish, Ukrainian and Korean, which
  used the ON/OFF button verb (`actual: Activar`) instead of a state
  (`actual: Activado`).
- Restored dropped qualifiers: “in normal mode” (fr/es/es-419/pl, German case,
  Japanese `解除` → `解錠`), “world” for rarity and container search
  (fr/it/ja/ko, plus es/it/pl/pt-BR/uk).
- Fixed “Ground items only” in Turkish, Indonesia and Korean; the Thai junk term
  (`ของเก่า` → `ของไร้ค่า`); Vietnamese `ngoài` → `trong`; and the zh/zh-TW
  Uncommon rarity, which used a near-synonym of Rare.
- Regenerated all 116 `.loca`/`.lsb` artifacts.

## 9.90

Container transfer retry and hidden-item cleanup safety.

- Removed empty `checkflags`/`setflags` entries from the skeleton merchant
  dialog so the shipped LSJ follows the dialog format rules.
- Retry container item transfers to other candidates when verification fails,
  even if the initial transfer reported success; log `[AutoLoot][TRANSFER]
  verify failed` for diagnosis.
- Track failed container contents and do not mark a container fully opened when
  valid items were left behind, so a later scan can retry them.
- Hidden NPC cleanup no longer uses the broad `ItemGroup == "EMPTY"` rule.
- Add `!autoloot_clean_animals_dry` to report would-remove items without
  deleting anything.
- Document weight/party-distribution behavior, transfer verification, and the
  cleanup dry-run in README, ARCHITECTURE, and AGENTS.
- Overload guard now uses the engine's party-wide `CarryWeightBase` plus the
  character's Strength, so a character with a stale or lower personal weight
  setting is no longer treated as full while the game grants the party capacity.
- Weight default aligned with the engine's 900 kg base: Strength 10 gives 1000 kg
  and Strength 13 gives 1030 kg; `Mod Default` now uses the same base.
- When every normal party candidate is full and one member is already above
  capacity, ordinary items, portable containers and food now route to that
  already-overweight member as a designated sink. A merely full member is not a
  sink, and story/quest items, the settings book, and protected containers keep
  their safety rules.
- `!autoloot_capacity` now prints both raw grams and kilograms, so the weight
  unit is unambiguous.
- Removed the pre-release test commands and probes (`!autoloot_give`,
  `!autoloot_give_wand`, `!autoloot_flowerprobe`, `!autoloot_containerprobe`,
  `!autoloot_debug_on/off`) from the public console command surface.
- Fixed invalid `Osi.GetHostCharacter` / `Osi.GetPartyLeader` calls by using
  `Osi.CharacterGetHostCharacter`.
- Flower pots are now collected with portable containers and classified as wares,
  so they are sent to the party trader for sale. Placed pots whose item proxy reports
  `CanBePickedUp=false` are included; template detection now works even when the
  proxy is incomplete, and pots are no longer rejected by the broad `pot` keyword in
  banned furniture. When the engine refuses to move the world container, an emptied
  pot is converted to a normal inventory item and the world object is removed.
  Story and owned-property protections still apply.
- The vanilla Shift wares shortcut is now observed from the party inventory UI and
  reported immediately after the client toggle; unmarking is not re-reported.
- A manual wares mark now sends any inventory item to the party trader, including
  keys, food, empty containers and equipped weapons/armor. Equipped gear is unequipped
  first. Only story/quest items, non-empty containers, and the settings book stay
  behind; automatic marking still never touches equipment, keys, food or containers.
- Server-side `PIP_ITEMTAGGING_WARES` events now route through the wares transfer
  path immediately. Manual vanilla marks are detected by the client scan, which now
  walks nested bags and checks the `PIP_ITEMTAGGING_WARES` tag when the client entity
  does not expose the bottom-bar flag. `!autoloot_wares` prints each member's Barter
  plus the current owner and chosen treasurer; an item already on the treasurer is a
  no-op by design.
- The skeleton junk merchant now keeps a fixed 20,000 gold stock (previously scaled
  from 1,000 to 8,000 by party level).
- NPC encumbrance listeners ignore non-party characters, stopping status removal
  and stray per-NPC entries in `AutoLoot_Settings.json`.
- The settings book is excluded from bag sorting, and loot placed in another
  member's bag is charged to the bag owner for capacity purposes.
- Fixed Red Prince and Sebille fallback GUIDs, removed the false shield result for
  arbitrary offhand items, throttled the player-cache refresh, and bounded the
  item-weight cache.

Current visible version: **9.91**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.89

Hidden inventory probe.

- Added `!autoloot_hiddenprobe` (alias of `!autoloot_scan_hidden`) for diagnosing
  phantom or hidden NPC items that the cleanup cannot identify.
- The probe scans party inventories and nested containers up to six levels and
  prints suspicious entries with `guid`, template, StatsId, Name,
  CustomDisplayName, DisplayName, CanBeMoved, InventoryTab, ItemGroup and depth.
- Output is forced to the console and the probe never removes items.

Visible version: **9.89**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.88

Hidden NPC cleanup fix.

- Hidden NPC family matching now strips leading `-`/`_` markers before the
  prefix check, so leftover `-Animals_*`, `-Summon_*` and `-FTJ_*` inventory
  entries are recognized instead of being skipped with `matched=0`.
- Cleanup scans two bag levels instead of one, covering hidden gear stored in
  nested bags.
- A literal leading `-` on a non-movable item is also treated as internal
  hidden NPC gear.

Visible version: **9.88**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.87

Hidden NPC cleanup setting fix.

- `!autoloot_clean_animals` and `!autoloot_clean_hidden` now read
  `REMOVE_ANIMAL_TEMPLATE_ITEMS` from the active player config instead of
  the global default. The global default is false, which silently disabled
  cleanup even when the player had enabled the option.
- Automatic load cleanup uses the same per-player resolution.

Visible version: **9.87**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.86

Generated world-container fix.

- Dynamic `DONOTUSE_FTJ_CONT_*` world containers (barrels, crates, old chests)
  are now recognized as portable and collected.
- `IsContainerLike` recognizes the same generated templates, so the scanner
  routes them through container processing.
- `IsForbiddenJunkItem` no longer rejects `DONOTUSE_FTJ_CONT_*`; the `donotuse`
  blacklist entry is bypassed only for these generated containers. Other
  `DONOTUSE_`/FTJ guards and protections remain.
- Existing protections stay: bucket-helmet equipment, active garden crops,
  static props, story/protected containers, ownership rules, and the portable
  whitelist.

Visible version: **9.86**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.85

Known-container whitelist fix.

- Added a static set of known movable container root templates: chests, crates,
  barrels, baskets, bags, and the requested decorative props. Pickup no longer
  depends on unreliable `CanBePickedUp` values from the runtime item proxy.
- The same whitelist is used by `IsContainerLike`, so these containers are
  scanned even when the engine reports no container flag.
- Existing protections remain: the bucket-helmet stays on the normal equipment
  path, active garden crops stay protected, and blacklist/whitelist filters
  still apply.

Visible version: **9.85**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.84

World-container pickup fix.

- World containers whose item proxy reports `CanBePickedUp=false` while their
  root template is pickable are now accepted. This fixes ordinary barrels,
  crates, well-worn/old chests and ornate chests that were searched but never
  moved to the party inventory.
- The portable-container check now runs before the early `CanBePickedUp=false`
  and generic non-loot rejection in `IsValidPickupItem`.

Visible version: **9.84**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.83

Container inclusion update.

- Portable-container pickup now includes barrel lids, kitchen water barrels,
  pet sleeping baskets, and empty Herb Gardens plots. Active garden crops remain
  protected.
- The bucket-helmet armour is collected through the normal equipment path and is
  no longer blocked by the ground-container filter.
- Removed the 9.82 decorative-lookalike blacklist entries.

Visible version: **9.83**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.82

Container pickup hotfix.

- Chests, crates, baskets and barrels are re-checked for pickability after their
  contents are searched; a fallback also recognises pickable world containers when
  `Osi.ItemIsContainer` does not report them.
- Non-armour buckets are treated as ordinary loot instead of static containers.
  The bucket-helmet armour and the Herb Gardens seedling plot remain protected.
- Portable containers are never marked as junk/wares after pickup, even when the
  engine does not report them as containers.
- Portable-container pickup no longer depends on how the engine reports
  `CanBePickedUp` for a full container.
- Added `!autoloot_containerprobe` to dump nearby container flags when a
  specific chest or basket still refuses to move.
- Excluded decorative lookalikes (barrel lids, kitchen water barrels and pet
  sleeping baskets) from the name-based portable-container fallback.

Current visible version: **9.82**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.81

Bug-fix release.

- Collection: player-dropped items are collectable again after toggling or changing
  the active AutoLoot mode. Previously the drop ignore list survived the mode toggle
  for the rest of the session. A fresh save/load still starts with a clean list.
- Settings book: split the containers control into two rows:
  - `Search world containers` now toggles `SEARCH_CONTAINERS`;
  - new `Pick up portable containers` row toggles `PICKUP_PORTABLE_CONTAINERS`
    (off by default).
  - This fixes chests and crates being searched but never picked up when the old
    combined row was enabled.
- Localization:
  - added the 30 missing main-menu and advanced-settings handles to the 9.80
    localization set for all 19 languages, removing the Russian fallback text that
    appeared in Chinese and other non-Russian games;
  - both shipped localization trees now contain every handle used by the settings
    book;
  - reviewed the settings UI in all 19 languages; clarified the portable-container
    row and fixed incomplete or ambiguous French, Russian, Indonesian, Vietnamese,
    and Italian strings;
  - regenerated `.loca` and `.lsb` from XML.
- Added `!autoloot_portablecontainers_on/off` console toggles.

Visible version: **9.81**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.

## 9.80

Public release.

Highlights since the previous Nexus version:

- Reworked wares handling:
  - removed the periodic inventory-wide wares sweep;
  - collection must be armed;
  - player-dropped items are ignored for the session;
  - story items, keys, equipment, containers, and the settings book are protected;
  - wares transfer requires a server-side mark and respects party sharing.
- Settings book:
  - restored a stable, non-crashing dialog;
  - main menu and advanced settings menu;
  - added MarkWares, bag sorting, owned-container, story-protection, routing,
    overload, garden, and sort-now controls;
  - all settings update the per-character config and Osiris flags.
- Localization:
  - settings UI translated into 19 languages;
  - `.loca` and `.lsb` regenerated from XML.
- Safety:
  - authenticated wares/language network handlers;
  - server-only console commands;
  - container-opener validation;
  - gold credit/removal verification;
  - lockpick-in-bag support and unlock verification.
- Performance and diagnostics:
  - `DEBUG=false` by default;
  - disabled 1-second drop polling;
  - main scan remains batched;
  - console diagnostics temporarily enable debug output.
- Manual sorting only:
  - no automatic `SortPartyInventories` on load, region change, or settings sync;
  - sorting runs from the settings book or `!autoloot_sort`.

Visible version: **9.80**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.
