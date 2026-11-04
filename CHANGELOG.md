# Changelog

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

Current visible version: **9.80**. Internal `meta.lsx` build numbers are intentionally
higher and are not the public version.
