# AutoLoot — code review snapshot

Date: 2026-12-09

Scope: current working tree and PAK
`EAFBC219D94DF2ECB8268A296964E43A4D9D6A41536987E21035A9B6767419E0`
(989,546 bytes, code commit `ab1d290`, hardening fixes on top of 9.90),
static checks only.

## Verdict

The code parses, the dialogs and localization are internally consistent, and the
packaged PAK matches the source tree. Large container/corpse extraction is now
time-sliced, and the settings/wares state hardening is included. There has been
no in-game smoke test after these commits; the package is ready for runtime
testing, not for a final release.

## Second-audit fixes (commit `a33adb6`)

- `CharacterHasBook` returns `nil` for an unreadable inventory and propagates
  unknown nested-bag reads, so `GiveBookToParty` retries instead of adding a
  duplicate settings book.
- `ConsumeLockpick` verifies the stack amount or object removal; unverified
  consumption is logged instead of claiming success.
- `ResetCollectionArm` clears `GiveAttempts`, `BookAddRetries` and
  `MerchantIsSummoned`.
- `SafeItemIsInInventory` and guarded `SafeGetTemplate` reads cover stale GUIDs
  in Filters, Loot, Utils, Identification and Merchant; `IsSneaking` is guarded.
- `PortableLogAt`, `DugUpTreasures` (timestamped), `LastBookUse` and
  `LastDebugLogs` are pruned by the 60 s cache cleanup.
- `NormalizeGuid` lowercases 36-character GUIDs and UUID suffixes.

Runtime verification is still required for book handout, lockpick consumption,
cache pruning, stale-GUID reads and uppercase GUID handling.

## Round 8 fixes (commit `3e6cd4d`)

- Removed the invalid `"Player"` faction relation from
  `ConfigureMerchantStatus`; merchant setup stages are now independent `pcall`
  blocks.
- The settings book is handed out after `SetWorldReady(true)` and
  `SyncAllPlayers`, not at the 2 s mark before the world-ready flag is set.
- `ResetCollectionArm` clears empty-container, container-attempt, dead-GUID and
  level-container state. `Scanner.ResetLevelContainers` keeps the
  `AutoLoot.*`/`_G` mirrors in sync.
- Poisoned food uses `onlyUndead` first in normal routing and transfer retries;
  living members are a fallback only when no undead has room.
- Unknown-weight carried totals use 10 kg per unit, matching
  `CanCharacterCarryItem`, instead of 10 kg per inventory entry.
- Failed `ObjectGetFlag` reads now force the requested state instead of skipping
  a clear operation.
- Removed the dead `hAutoLoot_JunkMerchant_Name` setter, the duplicate
  `a3f8e7d2-…` root template, `WARES_TRANSFER_INTERVAL` and
  `AutoLoot.lastLevelContainerRefresh`.

Runtime verification is still required for the merchant, book handout, poisoned
food fallback and unknown-weight paths.

## Findings

| Severity | Finding | Status |
|---|---|---|
| Resolved | `SafeTransferItem` skipped its exhaustive bag-containment check whenever `GetInventoryOwner` returned an owner, but that call reports the top-level character for items inside a bag, so a completed move into a bag could be reported as failed. The check is now unconditional. | Fixed in `55245b7` |
| Resolved | `SafeTransferItem` had no `item == target` guard, and `IsValidBagContainer` accepts `cont_io_*` items that `ItemIsContainer` rejects, so an item could be chosen as its own category bag. | Fixed in `55245b7` |
| Resolved | Split scan did not update `LastScan*` when `RunScan` returned `false` ("queued behind an active queue"), so the full scan prologue re-ran every frame during a drain. Stamps are now always written. | Fixed in `55245b7` |
| Resolved | Merchant watchdog seeded `minDist` at 999999 and dismissed the merchant when the player cache was empty or no position could be read; it also ignored open dialogs and active trades. It now skips all three cases. | Fixed in `55245b7` |
| Resolved | `SessionLoaded` did not disarm or clear session state, contradicting ARCHITECTURE §4; a co-op resync without `SavegameLoaded`/`GameStarted` kept armed modes, wares marks and opened-container state. It now resets and schedules world-ready. | Fixed in `55245b7` |
| Resolved | Merchant dialog state could stick across a load; `ResetCollectionArm` now clears `MerchantDialogActive`/`MerchantDialogInstance`. | Fixed in `55245b7` |
| Resolved | `MerchantTrade` had no expiry; a trade ended by a level change or disconnect (no `TradeEnds`) kept the merchant alive forever. `ActiveMerchantTrade` expires it after 10 minutes. | Fixed in `55245b7` |
| Resolved | `ConfigureMerchantStatus` inserted each `DB_Pickpocketed` row twice because `targets` contained both `m` and `raw == m`. Targets are deduplicated. | Fixed in `55245b7` |
| Resolved | `MarkItemAsWares` dropped its `WaresMarkedByMod` marker on a failed transfer, so the queued automatic tag re-entered through the manual path. The marker now survives and expires on its 10 s TTL. | Fixed in `55245b7` |
| Resolved | The wares transfer net handler ran the expensive per-item protection probe before authorization. Authorization now runs first. | Fixed in `55245b7` |
| Resolved | `Osi.ItemIsInInventory` was the only raw Osiris call in the portable-container scan pass; a throw aborted the whole pass. It is now pcall-guarded. | Fixed in `55245b7` |
| Resolved | Bag sorting protected the settings book by name substring only; it now also uses `IsModSettingsBook` (root-template name and the wider marker set). | Fixed in `55245b7` |
| Resolved | Dead `Ext.CreateItemConstructor` probe: the constructor object is not indexable, so the block never set `LockLevel`/`Key`. Removed. | Fixed in `55245b7` |
| Resolved | `Routing.Resolve` returned the picker without a route reason when `SMART_PARTY_DISTRIBUTION` was off; `!autoloot_explain` now reports `distribution_off`. | Fixed in `55245b7` |
| Resolved | Thai clients got no missing-table warning in `BootstrapClient`; `tools/audit_localization.py` crashed on a cp1251 console. Both fixed. | Fixed in `55245b7` |
| P2 | Single-player fallback grants `isHost` to any net sender while `Osi.GetUserCount() <= 1`. A tighter check would break single-player wares (host user id is often 65536 while the character reports `-65536`/`0`), and no sender-identity API exists in the engine. | Accepted risk |
| Resolved | `DB_AutoLoot_JunkMerchant` was not declared in the Goals header. The dead DB scan/insert path was removed; merchant persistence already uses the `PersistentVars` GUID list. | Fixed in b1d290 |
| Resolved | `AutoLoot.MarkedWares` was never invalidated on untag because `ObjectWasUntagged` does not exist in `story_header.div` (only `ObjectWasTagged`). A 60 s reconciliation now clears entries whose native flag and tag are both absent, and `WaresMarkedByMod` is pruned by its TTL. | Fixed in b1d290 |
| Resolved | Settings file write was not atomic (`Ext.IO` has no rename). Saves now use a verified sidecar (`.new`) plus a previous-main backup (`.bak`) with a generation counter; loads choose the newest valid generation and restore the main file. | Fixed in b1d290 |
| P3 | Wares unequip: if `CharacterUnequipItem` succeeds but the slot re-read still reports equipped, the item stays unequipped and the re-equip branch is skipped. A naive re-equip can undo an intended unequip. | Deferred, needs runtime test |
| P3 | Lockpicking key fallback matches any item whose template/stats id equals the lock `Key`; requires verifying `RootTemplate.IsKey` semantics in game. | Deferred |
| P3 | `SetAuraMode`/`HandleSkillToggle` create `PlayerConfigs` entries without a party check. The shout is only granted to players, so the exposure is theoretical and a gate risks breaking arming during load transitions. | Deferred |
| P3 | `DetectClientLanguage()` re-runs from the 3 s merchant tick; caching risks pinning a premature "English" during startup. | Deferred |
| Resolved | Per-character `OVERLOAD_GUARD` was ignored by routing priority, candidate ranking and treasurer selection. It is now honored; fitting members are still preferred over guard-off fallbacks. | Fixed in `49645aa` |
| Resolved | `ItemDropped` used unguarded `Osi.GetPosition` calls; a destroyed/despawned item could abort the listener and lose drop tracking. | Fixed in `49645aa` |
| Resolved | `CharacterStatusApplied` ran capacity work for non-party characters; it now filters before `ClearObsoleteEncumbrance`. | Fixed in `49645aa` |
| Resolved | Dead `AutoLoot.SortPartyInventories` fallback, unused `flagsOnly` parameter, misleading auto-wares transfer log and Russian dialog-variable defaults. | Fixed in `49645aa` |
| Resolved | `RankCandidatesForItem` sorted only by slack, so a fitting member with unknown capacity could fall behind a guard-off full fallback. Sorting now checks the fit flag first. | Fixed in `8dca0bc` |
| Resolved | Container guard-off fallback logged `free capacity fallback` and returned `overload-rerouted` instead of the guard-off status/wording used by normal routing. | Fixed in `8dca0bc` |
| Resolved | `GetBestTreasurer` measured each candidate's capacity twice through `acceptable()` and the fit pass; results are now memoized within one selection. | Fixed in `8dca0bc` |
| Resolved | `ARCHITECTURE.md` still claimed only fitting members are ranked and omitted the guard-off exception; `README.md` omitted the per-character override and guard-off-before-sink behavior. | Fixed in `8dca0bc` |
| Resolved | Settings-book duplicate cleanup could delete the only copy when the inventory binding returned the same GUID twice. Collection now deduplicates by GUID and verifies the kept copy. | Fixed in `8383645` |
| Resolved | Readable notes/letters/journals/documents without a story flag could be auto-marked as wares and sold after reading. They now stay off the automatic wares pipeline. | Fixed in `8383645` |
| Resolved | `SafeTransferItem` only retried the alternate GUID form when `ItemToInventory` threw, not when it returned `false`. | Fixed in `8383645` |
| Resolved | Unguarded `Osi.GetPosition` in `RunScan` and `ExtractNearbyContainer`. | Fixed in `8383645` |
| Resolved | Hidden-NPC cleanup walked only one bag level despite the two-level contract. | Fixed in `8383645` |
| Resolved | `WaresMarkedByMod` markers could leak and swallow a later genuine manual tag. Markers now expire after 10 s. | Fixed in `8383645` |
| Resolved | Note guard missed `paper`/`parchment` and did not clear stale wares marks. Readable note types are now protected from automatic wares and cleared on read. | Fixed in `0c44411` |
| Resolved | Unguarded `Osi.GetTemplate`/`ItemIsDestroyed` in hot scan paths could abort a nearby scan. Added safe helpers and per-item pcall. | Fixed in `0c44411` |
| Resolved | `IsPlayerOrPartyMember` rejected valid companions when `CharacterIsInPartyWith` returned 0. Now checks both GUID forms and `CharacterIsPlayer`. | Fixed in `0c44411` |
| Resolved | Settings-book add was not verified and had no retry. Now verifies and retries once per member. | Fixed in `0c44411` |
| Resolved | Dead party members never received the book on resurrection. Handout now includes dead current members and retries on `CharacterResurrected`. | Fixed in `0c44411` |
| P1 | Turkish/Thai runtime localization loads `ClientL10n.lua` at module startup and warns when the table is missing. | Not runtime-verified |
| P2 | Overload-sink scenarios A–E have no dedicated runtime test. Scenario D (all merely full, no sink, item stays in the world) is the critical check. | Test pending |
| P2 | Co-op authentication and container-opener behavior remain untested. | Known limitation |
| Resolved | Large container/corpse contents were extracted in one synchronous call. `CONTAINER_BATCH_MS = 20` now bounds each slice; the scanner requeues the entry and aggregates earlier failed transfers so a partial pass cannot mark the container opened. | Fixed in b1d290 |
| Resolved | `Osi.CharacterHasStatus`/`Osi.ItemHasStatus` do not exist in DOS2 Osiris; the guarded overload/garden status fallbacks were dead. Replaced with `Osi.HasActiveStatus` and the entity-status fallback. | Fixed in `6deca70` |
| Resolved | A flower-pot rollback entry could persist forever after its source pot disappeared. The entry is now dropped when `ObjectExists` confirms the source is gone; it is still kept while the source exists to avoid duplicating a non-empty pot. | Fixed in `23e9a7e` |
| P2 | 17 non-English/Russian translations are machine-produced. | Native review desirable |
| P2 | `GetPlayerConfig` can lazily create entries for non-party owners. All known call sites are now party-scoped; stale entries should still be monitored. | Resolved static; monitor |
| P3 | Localization width exceeds 1.45× English in several languages (French 17 rows, Spanish 7, Polish 6, German/Russian/Ukrainian/Czech/Italian/Amlatspanish 3–5). No translation defects; possible UI truncation. | Cosmetic risk |
| P2 | The container/corpse batching and settings recovery changes have static validation only; runtime retest still pending. | Test pending |

## Static checks passed

- 14 Lua files parse with 0 errors.
- Both `.lsj` files parse as JSON.
- Settings dialog: 253 unique node UUIDs, 364 child refs, 0 unresolved, 0 empty
  `checkflags`/`setflags`, no multi-entry menus.
- 21 `AutoLoot_On_*` / `AutoLoot_Off_*` setting pairs align between
  `Config.lua`, `BootstrapServer.lua` and the settings dialog.
- Localization: 19 languages × 148 handles in `Mods`, 19 × 205 in `Public`,
  94 dialog handles; `tools/build_localization.py --check` passes and
  `tools/audit_localization.py` reports no defects.
- PAK: 184/184 files match the staging tree by exact SHA256;
  installed PAK SHA256 equals the built PAK.
- Weight design verified: 900,000 g base + 10,000 g/Strength; 1000 kg at
  Strength 10, 1030 kg at Strength 13; party-wide maximum.
- Safety invariants verified: collection disarmed after load; no automatic
  full-inventory wares sweep; manual sorting only; settings book excluded from
  routing/wares/sorting; server-side wares mark required; `GetInventoryOwner`
  used for wares ownership; no native wares refresh on containers/equipment;
  fully opened only when no valid contents failed transfer.

## Release blockers

- Run an in-game smoke test after restart:
  - `!autoloot_selftest` returns `build=9.90`, `fail=0`;
  - `!autoloot_status` and `!autoloot_wares` are sane (`protectedWares=0`);
  - settings book opens and every toggle persists;
  - skeleton merchant dialog/trade works; the merchant is not dismissed while
    the dialog or trade window is open, nor right after a load or pause;
  - manual wares mark, shift-mark and unmark work;
  - flower pots still collect without duplication;
  - capacity at Strength 13 shows 1030 kg;
  - overload sink scenarios A–E pass;
  - duplicate-book cleanup leaves exactly one settings book;
  - reading a note/letter/journal/paper/parchment keeps it in inventory;
  - a stale wares mark on such a note is cleared when it is read;
  - a manual wares mark still transfers after the 10 s marker window;
  - a nearby scan continues after one invalid/despawned item;
  - a valid companion is recognized by ownership/wares checks;
  - a member dead during the handout receives the book after resurrection;
  - a failed book add is retried once without accumulating copies;
  - items collected into a category bag stay in that bag (no
    `[AutoLoot][TRANSFER] verify failed` for a successful bag move);
  - while a scan queue drains, there is no per-frame scan work (smoothness);
  - after a co-op resync / session reload, collection is disarmed until a mode
    is toggled.
- Decide the co-op support statement and translation review status.
- Publish the final checksum after the runtime test.
