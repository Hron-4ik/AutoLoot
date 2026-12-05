# AutoLoot — code review snapshot

Date: 2026-11-10  
Scope: current working tree, PAK `E2201C0080A269F61EF662063297523E92E4A0C895BD267F7574BEC283A3EE76`, static checks only.

## Verdict

The code parses and the package is internally consistent. The reported 83% load
hang was another game, not AutoLoot; the current package still needs a full in-game
smoke test before calling it stable.

## Findings

| Severity | Finding | Status |
|---|---|---|
| Resolved | Reported 83% loading hang was another game; AutoLoot loading is fine. | Closed |
| Resolved | Skeleton merchant LSJ contained 7 empty `checkflags`/`setflags` entries; they were removed after the false hang suspicion was cleared. | Closed |
| P1 | Turkish/Thai runtime localization is loaded through `Ext.Require` after startup and warns when the table is missing; fan-pack clients need a real test. | Not runtime-verified |
| P2 | Overload sink (`FindOverloadedSink`) has no dedicated runtime test yet. Verify five scenarios: normal routing, one overloaded with others fitting, all full with one sink, all merely full with no sink, and story-item protection. Scenario D (all merely full, no sink) is the critical regression check. | Test pending |
| P2 | Co-op authentication and container-opener behavior remain untested. | Known limitation |
| P2 | Large container/corpse contents are not batched; large containers can hitch. | Known limitation |
| P2 | 17 non-English/Russian translations are machine-produced and need native review. The Thai settings book also shows mixed Thai/English rows although the handles exist in XML; audit locale selection and generated `.loca`/`.lsb`. | Separate task; see `TRANSLATION_HANDOFF.md` |
| P2 | `GetPlayerConfig` call sites can still create per-character entries for non-party owners; stale settings were cleaned once, but a future leak should be monitored. | Audit before release |
| P3 | Working tree has ~170 modified files; no release commit/tag was made. | Release process |
| P3 | Old runtime debug file `AutoLoot_FlowerProbe.txt` remains in user data; it is not packaged. | Optional cleanup |

## Independent review

Claude reviewed PAK `E2201C...A3EE76` on 2026-11-10; artifact:
`C:\Users\Hron\.gemini\antigravity\brain\7298bd26-ede7-4078-9b29-19be03436702\release-review-9.90.md`.
Verdict: **ready for in-game smoke test, no P0 defects**. It independently confirmed
that the sink requires strict `carried > capacity` or `OVERENCUMBERED`, is reached only
after normal ranking is empty, and is bypassed by story items. No code changes were
requested. This was static review, not an in-game smoke test.

## Static checks passed

- 14 Lua files parse with 0 errors.
- Settings dialog: 253 unique node UUIDs, 364 child refs, 0 unresolved, 0 empty flags.
- Settings dialog: one `children` entry per menu; no invalid multi-entry menus.
- Localization: 19 languages × 148 handles; no missing handles.
- PAK: 185/185 stage files match extracted content.
- Current settings: 8 entries; 66 stale entries removed; backup exists.
- Removed test commands no longer appear in the source or documented console list.

## Load issue

- The reported 83% load hang was another game; no further AutoLoot load isolation
  is needed.
- The merchant LSJ cleanup was safely reapplied after this was confirmed.
- Current dialogs: both have 0 empty flags and all node/ref checks pass.

## Release blockers

- Run an in-game smoke test after restart:
  - settings book opens;
  - skeleton merchant dialog/trade works;
  - `!autoloot_selftest` returns `fail=0`;
  - `!autoloot_wares` works;
  - manual wares still transfer;
  - flower pots still collect;
  - capacity at Strength 13 shows 1030 kg;
  - overload sink scenarios pass.
- Decide co-op support statement and translation review status.
- Commit/tag the release and publish the final checksum.
