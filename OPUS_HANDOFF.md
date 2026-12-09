# AutoLoot — low-context handoff

Read this file first if you are an AI with a small context window.  
Do **not** load `README.md`, `ARCHITECTURE.md`, or `CHANGELOG.md` in full unless the
task needs them. Use `grep`/targeted reads and keep changes small.

Detailed review snapshot: `CODE_REVIEW.md`. Localization backlog:
`TRANSLATION_HANDOFF.md`.

## Snapshot

- Project: `D:\Auto Loot`
- Game: Divinity: Original Sin 2 — Definitive Edition
- Type: data-only mod (Lua + Osiris + stats/root templates/localization)
- Module UUID: `6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41`
- Visible version: **9.90**
- Installed PAK:
  `C:\Users\Hron\Documents\Larian Studios\Divinity Original Sin 2 Definitive Edition\Mods\AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41.pak`
- Current PAK SHA256:
  `6AE5B8F9BB05BC6106911A33C5576A19686CDB0D38A33553C5A6CF548B890CB9`
  (991,207 bytes; code commits `6deca70`/`23e9a7e`, audit fixes on top of
  9.90, version not bumped; docs-only follow-up commit updates this file)
- Previous known-good backup (old build, for rollback testing only):
  `C:\Users\Hron\.gemini\antigravity-ide\brain\53d8179a-97e7-4a0b-8ba3-7ec8f7fe0a29\backups\working_autoloot_pak\AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41.pak`
  SHA256 `21847CC07EB559CC99A5E020F337F380E43E9AA94D139A162B6EAFD9B3241F48`

## Current state

- **Audit round 9 fixes (commit `6deca70`, same 9.90):** template names are
  normalized before exact known-root/bag lookups (`Osi.GetTemplate` appends
  `_<root-guid>`); `SafeTransferItem` now distinguishes a self-target, an
  already-at-destination no-op and a real failure, and `CollectItem` captures
  stack weight before a merge; `Osi.HasActiveStatus` replaces the dead
  `CharacterHasStatus`/`ItemHasStatus` calls; unreadable story/ladder/owner
  probes are skipped safely; `CharacterDied`/`CharacterResurrected` refresh the
  party carry-weight cap; settings-book cleanup prefers a top-level copy and the
  presence check no longer accepts lookalike names; merchant setup calls are
  isolated pcall stages; a stale flower-pot rollback is dropped once its source
  pot no longer exists. Static validation and 184/184 PAK comparison only;
  in-game retest still required.
- **Hardening fixes (commit `ab1d290`, same 9.90):** large container/corpse
  inventories are drained in 20 ms slices and the scanner requeues the entry;
  earlier failed transfers are aggregated so a partial pass cannot mark a
  container opened. The undeclared `DB_AutoLoot_JunkMerchant` path was removed
  (merchant persistence uses `PersistentVars`). `MarkedWares` is reconciled every
  60 s against the native flag/tag and `WaresMarkedByMod` is TTL-pruned. Settings
  saves now use a verified `.new` sidecar, a previous-main `.bak`, read-back
  verification and a generation counter; loads pick the newest valid generation.
  Static validation and 184/184 PAK comparison only; in-game retest still
  required.
- **Second-audit fixes (commit `a33adb6`, same 9.90):** unreadable book
  inventories are treated as unknown and retried instead of adding duplicates;
  lockpick consumption is verified before logging success; `ResetCollectionArm`
  clears book-attempt and merchant-summon state; `PortableLogAt`,
  `DugUpTreasures`, `LastBookUse` and `LastDebugLogs` are pruned; stale-GUID
  Osiris reads use `SafeItemIsInInventory`/`SafeGetTemplate`; `NormalizeGuid`
  lowercases GUIDs. Static validation and 184/184 PAK comparison only; in-game
  retest still required.
- **Audit round 8 fixes (commit `3e6cd4d`, same 9.90):** removed the invalid
  `"Player"` relation and isolated merchant setup stages; the settings book is
  handed out after `WorldReady`/`SyncAllPlayers`; `ResetCollectionArm` clears
  container, dead-GUID and level-container state and Scanner keeps the
  `AutoLoot.*`/`_G` mirrors synchronized; poisoned food prefers undead in normal
  routing and retries; unknown-weight carried totals use 10 kg per unit; failed
  flag reads still write the requested state; removed the dead
  `hAutoLoot_JunkMerchant_Name` setter, duplicate root template and unused
  fields. Static validation and 184/184 PAK comparison only; in-game retest
  still required.
- **Audit round 7 fixes (commit `55245b7`, same 9.90):** `SafeTransferItem`
  no longer skips the exhaustive bag-containment check when
  `GetInventoryOwner` returns a character, and refuses item-as-its-own-target
  moves; split scan always stamps `LastScan*`, so the scan prologue cannot
  re-run every frame while a queue drains; `SessionLoaded` now disarms and
  clears session state (merchant dialog state included); the merchant watchdog
  skips an empty player cache, open dialogs and active trades; `MerchantTrade`
  expires after 10 minutes and `DB_Pickpocketed` rows are deduplicated;
  `WaresMarkedByMod` survives a failed transfer; wares net requests are
  authorized before the protection probe; the portable scan pass pcall-guards
  its last raw Osiris call; bag sorting uses `IsModSettingsBook`; the dead
  constructor probe was removed, `distribution_off` is reported by
  `!autoloot_explain`, Thai gets the missing-table warning, and
  `tools/audit_localization.py` forces UTF-8 stdout. Static validation and
  185/185 PAK comparison only; in-game retest still required.
- **Audit round 6 fixes (commit `0c44411`, same 9.90):** paper/parchment/notes
  and letters are protected from automatic wares (manual marks still allowed),
  and stale marks are cleared on read; `SafeGetTemplate`/`SafeItemIsDestroyed`
  guard hot scan paths and the nearby-item loop is fault-tolerant per item;
  `IsPlayerOrPartyMember` checks both GUID forms and `CharacterIsPlayer`;
  settings-book adds are verified with one bounded retry; a
  `CharacterResurrected` hook retries the handout. Static validation and
  185/185 PAK comparison only; in-game retest still required.
- **Audit round 5 fixes (commit `8383645`, same 9.90):** settings-book
  collection now deduplicates GUIDs before removing excess copies and verifies
  the kept copy; readable notes/letters/journals/documents are kept off the
  automatic wares pipeline; `SafeTransferItem` retries when
  `Osi.ItemToInventory` returns `false`, not only when it throws; `RunScan` and
  `ExtractNearbyContainer` use guarded position reads; hidden-NPC cleanup walks
  two bag levels; `WaresMarkedByMod` markers expire after 10 s so a stale marker
  cannot swallow a later manual tag. Static validation and 185/185 PAK
  comparison only; in-game retest still required.
- **Follow-up audit fixes (commit `8dca0bc`, same 9.90):**
  `RankCandidatesForItem` now orders fitting candidates before guard-off
  fallbacks even when capacity is unknown; the container guard-off fallback
  uses the same status/log wording as normal routing; `GetBestTreasurer`
  memoizes capacity checks within one selection; the targeted auto-wares
  comment now matches its `MARK_JUNK_AS_WARES` master switch. `ARCHITECTURE.md`
  and `README.md` document the per-character guard override and sink
  precedence. Static validation and 185/185 PAK comparison only; in-game
  retest still required.
- **Audit fixes (commit `49645aa`, same 9.90):** each character's
  `OVERLOAD_GUARD` setting is now honored by routing priority, candidate
  ranking and treasurer selection; members that fit are still preferred over
  guard-off fallbacks. `ItemDropped` position lookups use a guarded helper.
  `CharacterStatusApplied` ignores non-party targets before encumbrance
  cleanup. The dead `SortPartyInventories` fallback and unused `flagsOnly`
  parameter were removed, the auto-wares transfer log now distinguishes
  "marked" from "moved", and dialog-variable defaults are neutral English.
  Static validation and 185/185 PAK comparison only; in-game retest still
  required.
- The reported **83% load hang was another game**, not AutoLoot. Loading is fine.
- The current PAK includes the overload-sink change, removal of the old test
  commands, and the merchant LSJ empty-flag cleanup.
- The merchant LSJ was temporarily restored during diagnosis, then cleaned again
  after the load issue was ruled out.
- Static review is complete, including an independent Claude review with **no P0
  defects**; it agreed the overload sink is correct.
- **Localization update (same 9.90):** `ClientL10n` is now complete (148/148) for
  Turkish and Thai, 12 languages were repaired, and all 116 `.loca`/`.lsb`
  artifacts are regenerated from XML by `tools/build_localization.py`. No
  gameplay, routing, dialog or stat file was touched. Details and the per-language
  log: `TRANSLATION_HANDOFF.md`.
- **Review fixes (commit `18f7d52`, same 9.90):** dead/dismissed recipients are
  filtered from loot, gold, wares, books and potions without using
  `CharacterIsInPartyWith`; the hidden-item cleanup format crash is fixed;
  merchant trade keeps native `StartTrade` and tracks active dialog/trade state
  across `DialogEnded`/`TradeEnds`; a guarded settings-book fallback is back;
  `SMART_ATTRIBUTE_ROUTING`/`SMART_GRENADE_ROUTING` are authoritative; wares
  capacity selection retries the next fitting member; stale registered merchants
  are left safely in place while same-level crime entries are cleaned up; wares treasurer selection ignores
  stale `RoutingItem`; merchant slot equips verify the actual item; the dead
  `CreditedGold` ledger path was removed; pickpocket feedback follows the
  player's language; mode/book feedback is localized; saved `default` settings
  are preserved. Static validation only; no in-game retest after this commit.
- **Review fixes (commit `93858ed`, same 9.90):** corrected the Osiris status
  listener to `CharacterStatusRemoved` so the stealth-restore window can run;
  fixed `^grn_`/`^lts_` checks that used `plain=true`; removed dead Osiris
  listeners; skip containers already in inventory in the container-open path;
  dropped the ignored `charGuid` argument from `GetPartyMaxLoremaster`. Static
  validation only; no in-game retest after this commit.
- **API-name review fixes (commits `74eb746`, `015eec3`, `4c3c2cf`, same
  9.90):** corrected Osiris names that were silently failing inside `pcall`
  (`CharacterUnequipItem`, `ItemSetCanPickUp`, `ItemSetCanMove`,
  `ObjectIsOnStage`, `SetCanFight`); replaced the non-existent
  `ItemGetEquippedSlot` with an owner/`CharacterGetEquippedItem` check
  (`ItemGetEquipmentSlot` only returns the static slot type and `Item.Slot` is
  the original inventory slot); replaced the invalid `ItemIsKey` /
  `CharacterIsUndead` probes with `IsTagged`/talent checks; exported
  `IsProtectedWorldQuestItem` and `IsAutoLootTemplate`; fixed the stuck-NPC
  cleanup dry-run return; stopped treating off-level merchant rows as
  removable; `StartTrade` is recorded even if the dialog closes first. Static
  validation and 185/185 PAK comparison only; no in-game retest after these
  commits.
- **Second-review fixes (commit `4b654d3`, same 9.90):** removed the remaining
  `MerchantDialogActive` gate for native `StartTrade`; equipment checks now
  share one set with `Offhand`, dedicated weapon/shield queries and an
  `InUseByCharacterHandle` fallback; merchant dialog/tag registration is split
  so a missing optional API cannot skip the dialog/tag, and a `PersistentVars`
  GUID list persists merchant GUIDs; keys use tag,
  root-template and keyword fallbacks in stuck/hidden cleanup; removed the
  remaining invalid `GetPartyMembers`/`HasStatus`/`ItemGetCustomName`/weight/
  `ItemSetIdentified` probes and the no-op stale-merchant cleanup. Static
  validation and 185/185 PAK comparison only; in-game retest still required.
- **Third-review fixes (same 9.90):** current-party filtering now covers
  `GetBestPartyCandidate`, lockpicking/key scans and `UpdatePartyCarryWeight`;
  an empty cache no longer resets a custom weight cap to 900 kg; native
  `StartTrade` is recorded only when the dialog NPC matches the summoned junk
  merchant; wares transfers cannot select the moved empty bag as their own
  destination; the invalid `Osi.ItemSetWares` calls were removed and fallback
  paths set `DontAddToBottomBar`; the invalid `GetPartyMembers` selftest probe
  was removed; hidden-item dry-run returns `wouldRemove` (and previews while
  cleanup is disabled); unknown-weight items are estimated at 10 kg each;
  legacy food sweep honors `SMART_PARTY_DISTRIBUTION`; encumbrance cleanup works
  at Vanilla Standard. Hidden-item cleanup remains opt-in (`false` by default).
  Static validation and 185/185 PAK comparison; in-game retest still required.
- **Fourth-review fixes (same 9.90):** known portable roots (flower pots, vases,
  quest reward containers) bypass the generic keyword whitelist; all-unknown
  inventory weight is estimated instead of blocking transfers; bag sorting and
  the legacy food sweep honor each affected character's setting; dead/dismissed
  picker fallbacks are rejected; wares marking returns the actual transfer result,
  suppresses its own tag event and mirrors/clears the tag on the client; gold uses
  `ItemGetAmount`, not `ItemGetGoldValue`; the single-player network fallback fails
  closed on an empty cache. Merchant persistence is one active merchant per level
  so off-level inventories are never destroyed. Static validation and 185/185 PAK
  comparison; in-game retest still required.
- Settings book verified in game in Thai and Turkish (runtime-table path) and in
  Russian (plain `.loca` path, the one the other 17 languages use).
- Native review of the 17 machine-produced languages is deliberately skipped; fix
  on complaint. Nothing else blocks release.
- Test commands `autoloot_give`, `autoloot_give_wand`, `autoloot_flowerprobe`,
  `autoloot_containerprobe`, `autoloot_debug_on/off` are intentionally absent.

## Fast source map

All Lua is under:

`Mods/AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41/Story/RawFiles/Lua/`

- `BootstrapServer.lua` — Osiris listeners, console commands, party sync, settings book.
- `BootstrapClient.lua` — client UI hooks, Shift/context-menu wares bridge, localization.
- `AutoLoot/Config.lua` — defaults, per-character config, JSON persistence, flags.
- `AutoLoot/Filters.lua` — item/container/pickup protection and classification.
- `AutoLoot/Loot.lua` — collection, routing, wares, bags, weight, garden.
- `AutoLoot/Routing.lua`, `PartyScoring.lua` — role routing.
- `AutoLoot/ItemRules.lua` — pure item classification.
- `AutoLoot/Merchant.lua` — skeleton merchant (fixed 20,000 gold).
- `AutoLoot/ClientL10n.lua` — runtime tables for Turkish/Thai fan packs.
- `AutoLoot/Scanner.lua`, `Utils.lua`, `Identification.lua`, `Lockpicking.lua`.

Important `Loot.lua` symbols:

- `GetCarryCapacity` — engine party-wide base + `10000 * Strength`.
- `GetCarriedWeight` — exhaustive inventory weight.
- `CanCharacterCarryItem` — normal capacity check.
- `GetOverloadInfo` / `FindOverloadedSink` — new sink selection.
- `FindBestPartyMemberForItemEx` — normal/container routing fallback.
- `CollectItem` — actual transfer and verification.

## Current weight/routing behavior

- Base is 900,000 g + 10,000 g/Strength.
- Strength 10 = 1,000 kg; Strength 13 = 1,030 kg.
- `RankCandidatesForItem` keeps normal candidates that fit, ordered by free
  slack; a member whose own `OVERLOAD_GUARD` is off is appended only as a
  last-resort fallback.
- If nobody fits and a member is **already over capacity** (or has
  `OVERENCUMBERED`), ordinary items, portable containers, and food may go to that
  `FindOverloadedSink` member.
- A merely full member is not a sink. A member with `OVERLOAD_GUARD` off is an
  explicit player override, not a sink: role routing treats it as unguarded,
  while candidate ranking and treasurer selection prefer fitting members.
- Story/quest items, the settings book, and protected containers keep safety rules.
- If no sink exists, the item/container stays in the world for retry.

## Hard invariants

1. Collection is disarmed after load.
2. No automatic full-inventory wares sweep.
3. Full sorting is manual only.
4. Never move story/quest items, non-empty containers, or the settings book through
   wares transfer.
5. Wares transfer requires the server-side mark.
6. Do not call the native wares refresh on containers.
7. Do not force transfer to a non-sink member that lacks capacity, except a
   member whose own `OVERLOAD_GUARD` is off; safety checks still apply.
8. Keep dialog `checkflags`/`setflags` non-empty; remove the key instead of `[]`.
9. A dialog menu uses one `children` entry with multiple `child` refs.
10. Do not edit `.loca`/`.lsb` by hand; edit XML and regenerate.
11. Do not edit `build/` directly.
12. Preserve the 900 kg + 10 kg/Strength design.

## Build and install

Use `Divine.exe`:

`C:\Users\Hron\Downloads\LsLib\Tools\Divine.exe`

```powershell
$stage = 'D:\Auto Loot\build\stage'
robocopy 'D:\Auto Loot\Mods' "$stage\Mods" /MIR
robocopy 'D:\Auto Loot\Public' "$stage\Public" /MIR
Divine.exe -g dos2de -a create-package `
  -s $stage `
  -d 'D:\Auto Loot\build\AutoLoot_6c1e0e7e-9f2b-4a6c-8d1e-3b5f7a9c2d41.pak'
```

Close `EoCApp` before copying the PAK to the installed path. Copy only the PAK;
do not edit `build/` by hand.

## Validation

- Lua parser: 14 files, 0 errors.
- Parse both `.lsj` files as JSON.
- Dialog node UUIDs must be unique; child refs must resolve; no empty flags.
- All `hAutoLoot*` handles must exist in all 19 English/localized XML trees.
- Extract the PAK and compare every stage file; current check: 184/184 match.
- Verify installed PAK SHA256 equals the built PAK.

## Current review findings

1. **Resolved — 83% load hang** was another game; AutoLoot loading is fine.
2. **Resolved — merchant LSJ empty flags** were removed after the false hang
   suspicion was cleared; both dialogs now have 0 empty flags.
3. **P1 — Turkish/Thai runtime localization**: `BootstrapClient` loads
   `ClientL10n.lua` at module startup through `Ext.Require` and warns if the table
   is missing. Test a Turkish/Thai fan-pack client before release.
4. **P2 — co-op** authentication/container-opener is not runtime-tested.
5. **Resolved — large container/corpse contents are batched**: `CONTAINER_BATCH_MS = 20` bounds each slice; scanner requeues and failed transfers from earlier slices are aggregated. Runtime retest still needed.
6. **P2 — 17 non-English/Russian translations are machine-produced**; native review
   is desirable.
7. **Resolved (static) — settings JSON**: the last non-party
   `CharacterStatusApplied` path now filters before `GetPlayerConfig`; remaining
   call sites are party-scoped. Monitor stale entries, but no known lazy NPC path
   remains.
8. **P2 — overload sink has no dedicated runtime test yet**; verify five scenarios
   A–E before shipping (normal routing; one overloaded but others fit; all full with
   one sink; all merely full with no sink; story-item protection). Scenario D — all
   merely full, no sink, item stays in the world — is the critical regression check.
9. **Resolved (static) — per-character guard and safety cleanups**: routing
   priority, candidate ranking and treasurer selection honor `OVERLOAD_GUARD`;
   `ItemDropped` position reads are guarded; dead fallbacks and misleading logs
   were removed; dialog-variable defaults are neutral English. Follow-up
   `8dca0bc` fixed fit-before-slack ordering, container guard-off logging,
   duplicate capacity reads and the architecture/readme docs. Runtime still
   pending.
10. **Separate task — localization**: the Thai settings book currently shows a mix of
   Thai and English rows even though those handles exist in the Thai XML. Treat this
   as an audit of locale selection and generated `.loca`/`.lsb`, not as a reason to
   retranslate everything. See `TRANSLATION_HANDOFF.md`.
11. **Fixed statically (commit `8383645`) — audit round 5**: duplicate
    settings-book removal (dedupe + kept-copy verification), quest-note
    auto-wares guard, `SafeTransferItem` false-return retry, guarded position
    reads, two-level hidden-NPC cleanup, and `WaresMarkedByMod` expiry. Runtime
    retest is still pending; verify that duplicate-book cleanup leaves exactly
    one copy, notes/letters stay in inventory after reading, and a manual wares
    mark still transfers after a stale marker window.
12. **Fixed statically (commit `0c44411`) — audit round 6**: paper/parchment/
    note/letter protection and stale-mark clearing; safe template/destroyed
    reads in hot scans; two-GUID party membership fallback; verified book add
    with one retry; resurrection handout retry. Runtime retest is still pending.
13. **Fixed statically (commit `55245b7`) — audit round 7**: see the
    "Current state" bullet for the full list. Runtime checks to run: a
    successful bag move must not log `[AutoLoot][TRANSFER] verify failed`;
    no per-frame scan work while a queue drains; the merchant survives a
    load/pause and an open dialog/trade; collection is disarmed after a
    session reload. Accepted/deferred, do not re-report: the single-player
    `isHost` fallback (a tighter check breaks SP wares; host user id 65536 vs
    character `-65536`), the wares unequip re-verify branch, the lockpicking key
    fallback, the `SetAuraMode` party gate (shout is player-only) and
    `DetectClientLanguage` caching (premature "English" risk).
14. **Fixed statically (commit `3e6cd4d`) — audit round 8**: see the
    "Current state" bullet for the full list. Runtime checks to run: the
    skeleton merchant is level 30, neutral, pickpocket-blocked and has the custom
    name after summoning; the settings book appears for all current party
    members after load; poisoned food goes to an undead member when one has
    room; an unknown-weight stack is not treated as free by the carried-weight
    guard. The undeclared `DB_AutoLoot_JunkMerchant` path was removed in
    `ab1d290`; merchant persistence uses `PersistentVars`.
15. **Fixed statically (commit `a33adb6`) — second audit**: see the
    "Current state" bullet for the full list. Runtime checks to run: a failed
    inventory read does not create a duplicate settings book; lockpicking logs
    either verified consumption or an explicit failure; a co-op session reload
    does not retain stale book/merchant attempts; long sessions do not grow the
    portable-log, dug-treasure, book-use or debug-log caches; stale GUIDs do not
    abort scans; uppercase GUID inputs normalize to the same state keys.
16. **Fixed statically (commit `ab1d290`) — hardening**: large container/corpse
    slicing, removal of the undeclared merchant DB, `MarkedWares`/`WaresMarkedByMod`
    reconciliation, and generation-based settings `.new`/`.bak` recovery. Runtime
    checks to run: a 200+ item container/corpse does not hitch and is fully looted
    across frames; a failed transfer in an early slice keeps the container
    retryable; an untagged item is removed from `MarkedWares` after the 60 s
    reconciliation; deleting/corrupting `AutoLoot_Settings.json` recovers from
    `.new`/`.bak` without losing the newest valid generation.

## Low-context rules

- Use `grep` to locate symbols; never read the 336 KB `Loot.lua` in full.
- Read only the relevant 40–100 line block.
- Keep logs out of context; summarize only the last error and surrounding 10 lines.
- Make one change, parse, build, verify, then test.
- Do not trust old PAK hashes or old logs; check timestamps.
- Do not change defaults, dialogs, and routing in one batch.
