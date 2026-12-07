# AutoLoot — code review snapshot

Date: 2026-12-07

Scope: current working tree and PAK
`24BD397F0A819A8A6ECBD8647D7FF065965FD8D84CB5E70FB6C0FC235F605566`
(983,023 bytes, code commit `49645aa`), static checks only.

## Verdict

The code parses, the dialogs and localization are internally consistent, and the
packaged PAK matches the source tree. The audit fixes are included, but there has
been no in-game smoke test after them or after the previous two review commits.
The package is ready for runtime testing, not for a final release.

## Findings

| Severity | Finding | Status |
|---|---|---|
| Resolved | Per-character `OVERLOAD_GUARD` was ignored by routing priority, candidate ranking and treasurer selection. It is now honored; fitting members are still preferred over guard-off fallbacks. | Fixed in `49645aa` |
| Resolved | `ItemDropped` used unguarded `Osi.GetPosition` calls; a destroyed/despawned item could abort the listener and lose drop tracking. | Fixed in `49645aa` |
| Resolved | `CharacterStatusApplied` ran capacity work for non-party characters; it now filters before `ClearObsoleteEncumbrance`. | Fixed in `49645aa` |
| Resolved | Dead `AutoLoot.SortPartyInventories` fallback, unused `flagsOnly` parameter, misleading auto-wares transfer log and Russian dialog-variable defaults. | Fixed in `49645aa` |
| P1 | Turkish/Thai runtime localization loads `ClientL10n.lua` at module startup and warns when the table is missing. | Not runtime-verified |
| P2 | Overload-sink scenarios A–E have no dedicated runtime test. Scenario D (all merely full, no sink, item stays in the world) is the critical check. | Test pending |
| P2 | Co-op authentication and container-opener behavior remain untested. | Known limitation |
| P2 | Large container/corpse contents are not batched; large containers can hitch. | Known limitation |
| P2 | 17 non-English/Russian translations are machine-produced. | Native review desirable |
| P2 | `GetPlayerConfig` can lazily create entries for non-party owners. All known call sites are now party-scoped; stale entries should still be monitored. | Resolved static; monitor |
| P3 | Localization width exceeds 1.45× English in several languages (French 17 rows, Spanish 7, Polish 6, German/Russian/Ukrainian/Czech/Italian/Amlatspanish 3–5). No translation defects; possible UI truncation. | Cosmetic risk |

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
- PAK: 185/185 files match the staging tree after line-ending normalization;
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
  - overload sink scenarios A–E pass.
- Decide the co-op support statement and translation review status.
- Publish the final checksum after the runtime test.
