# AutoLoot — code review snapshot

Date: 2026-12-07

Scope: current working tree and PAK
`4C28946EB5429414B19A07A738BF8B33CE363F2259305770E8C6A038BE3C82D1`
(985,834 bytes, code commit `0c44411`), static checks only.

## Verdict

The code parses, the dialogs and localization are internally consistent, and the
packaged PAK matches the source tree. The audit round-6 fixes are included on
top of the previous review commits, but there has been no in-game smoke test
after them. The package is ready for runtime testing, not for a final release.

## Findings

| Severity | Finding | Status |
|---|---|---|
| Resolved | Per-character `OVERLOAD_GUARD` was ignored by routing priority, candidate ranking and treasurer selection. It is now honored; fitting members are still preferred over guard-off fallbacks. | Fixed in `49645aa` |
| Resolved | `ItemDropped` used unguarded `Osi.GetPosition` calls; a destroyed/despawned item could abort the listener and lose drop tracking. | Fixed in `49645aa` |
| Resolved | `CharacterStatusApplied` ran capacity work for non-party characters; it now filters before `ClearObsoleteEncumbrance`. | Fixed in `49645aa` |
| Resolved | Dead `AutoLoot.SortPartyInventories` fallback, unused `flagsOnly` parameter, misleading auto-wares transfer log and Russian dialog-variable defaults. | Fixed in `49645aa` |
| Resolved | `RankCandidatesForItem` sorted only by slack, so a fitting member with unknown capacity could fall behind a guard-off full fallback. Sorting now checks the fit flag first. | Fixed in `8dca0bc` |
| Resolved | Container guard-off fallback logged `free capacity fallback` and returned `overload-rerouted` instead of the guard-off status/wording used by normal routing. | Fixed in `8dca0bc` |
| Resolved | `GetBestTreasurer` measured each candidate's capacity twice through `acceptable()` and the fit pass; results are now memoized within one selection. | Fixed in `8dca0bc` |
| Resolved | `ARCHITECTURE.md` still claimed only fitting members are ranked and omitted the guard-off exception; `README.md` omitted the per-character override and guard-off-before-sink behavior. | Fixed in `8dca0bc` |
| P1 | Turkish/Thai runtime localization loads `ClientL10n.lua` at module startup and warns when the table is missing. | Not runtime-verified |
| P2 | Overload-sink scenarios A–E have no dedicated runtime test. Scenario D (all merely full, no sink, item stays in the world) is the critical check. | Test pending |
| P2 | Co-op authentication and container-opener behavior remain untested. | Known limitation |
| P2 | Large container/corpse contents are not batched; large containers can hitch. | Known limitation |
| P2 | 17 non-English/Russian translations are machine-produced. | Native review desirable |
| P2 | `GetPlayerConfig` can lazily create entries for non-party owners. All known call sites are now party-scoped; stale entries should still be monitored. | Resolved static; monitor |
| P3 | Localization width exceeds 1.45× English in several languages (French 17 rows, Spanish 7, Polish 6, German/Russian/Ukrainian/Czech/Italian/Amlatspanish 3–5). No translation defects; possible UI truncation. | Cosmetic risk |
| Resolved | Settings-book duplicate cleanup could delete the only copy when the inventory binding returned the same GUID twice. Collection now deduplicates by GUID and verifies the kept copy. | Fixed in `8383645` |
| Resolved | Readable notes/letters/journals/documents without a story flag could be auto-marked as wares and sold after reading. They now stay off the automatic wares pipeline. | Fixed in `8383645` |
| Resolved | `SafeTransferItem` only retried the alternate GUID form when `ItemToInventory` threw, not when it returned `false`. | Fixed in `8383645` |
| Resolved | Unguarded `Osi.GetPosition` in `RunScan` and `ExtractNearbyContainer`. | Fixed in `8383645` |
| Resolved | Hidden-NPC cleanup walked only one bag level despite the two-level contract. | Fixed in `8383645` |
| Resolved | `WaresMarkedByMod` markers could leak and swallow a later genuine manual tag. Markers now expire after 10 s. | Fixed in `8383645` |
| P2 | Audit round-5 fixes have static validation only; runtime retest still pending. | Test pending |
| Resolved | Note guard missed `paper`/`parchment` and did not clear stale wares marks. Readable note types are now protected from automatic wares and cleared on read. | Fixed in `0c44411` |
| Resolved | Unguarded `Osi.GetTemplate`/`ItemIsDestroyed` in hot scan paths could abort a nearby scan. Added safe helpers and per-item pcall. | Fixed in `0c44411` |
| Resolved | `IsPlayerOrPartyMember` rejected valid companions when `CharacterIsInPartyWith` returned 0. Now checks both GUID forms and `CharacterIsPlayer`. | Fixed in `0c44411` |
| Resolved | Settings-book add was not verified and had no retry. Now verifies and retries once per member. | Fixed in `0c44411` |
| Resolved | Dead party members never received the book on resurrection. Handout now includes dead current members and retries on `CharacterResurrected`. | Fixed in `0c44411` |
| P2 | Audit round-6 fixes have static validation only; runtime retest still pending. | Test pending |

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
- PAK: 185/185 files match the staging tree by exact SHA256;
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
  - skeleton merchant dialog/trade works;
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
  - a failed book add is retried once without accumulating copies.
- Decide the co-op support statement and translation review status.
- Publish the final checksum after the runtime test.
