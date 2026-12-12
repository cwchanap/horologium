# HPA-1184 — Wider Mine Site design

- Linear: [HPA-1184](https://linear.app/cwchanap/issue/HPA-1184/mining-map-wider-mine-12-columns-so-each-band-row-holds-more-mines)
- Baseline: main after HPA-1183 / PR #62 (code search snapshot ecbdb182); HPA-1243, HPA-1244, HPA-1240 and HPA-1192 already delivered.
- Delivery: one draft-to-implementation PR; no new art/SFX, no save migration.
- Status: design only; no runtime, golden or test changes in this planning commit.

## Goal and scope

Increase the number of simultaneous mine choices per band, not the number of rigs or the number of systems. All fifteen sites get the same 12×22 vertical-only map, with B2/B3/B4 of the Linear mockup as the chosen visual contract. B1 is the old reference; B5 horizontal pan was explicitly rejected. Preserve the existing progression, mine slot and economy rules. HPA-1185 (placed-to-placed merge) is independent and deliberately not included; completing geometry first gives that task the final hit targets. PR #63 is a separate asset migration; neither change needs new assets.

## Content and geometry

Modify the one authored _mineBandGeometry and mineGridWidth in lib/mining/mining_content.dart. Rows, label rows, grid height, band order, and deposit footprints remain fixed. Stable order is band then ascending x.

| Band | Footprint | Top row | x origins | Indices | Label row |
| --- | --- | ---: | --- | --- | ---: |
| Pockets | 1×1 | 20 | 0, 2, 4, 7, 9, 11 | 0–5 | 18 |
| Seams | 2×2 | 15 | 0, 3, 7, 10 | 6–9 | 13 |
| Lodes | 3×3 | 9 | 0, 4, 9 | 10–12 | 7 |
| Motherlode | 4×4 | 2 | 4 | 13 | 0 |

Reuse mining_grid.dart's unique orthogonal adjacency and cached perimeter sets. Shared edges with ambiguous adjacency remain illegal; do not make a one-cell gap automatically legal. Each deposit must have at least its width in distinct legal perimeter cells. The existing maxDeployedRigsPerSite = 4, per-deposit capacity = size, and two distinct everExhausted mines per preceding band remain. Dry mines still accept placements if legal; refill never relocks depth.

minesPerSite already folds over _mineBandGeometry; MineProgress.pristineList, SiteProgress length validation, MiningSaveRepository._decodeMines and sparse HP remainder validation already consume it. They should automatically use 14, including Motherlode index 13. Do not add a parallel count, migration, version or fallback. A genuine old 10-entry save must recover fresh via the existing strict decoder, with the recovered-load flag; a current valid 14-entry save must round-trip. Geometry is not persisted.

## HP: same total per band, exact values

The current planet definition calls its authored value minePocketHp and exposes it as the actual pocket HP; preserve that meaning. Derive the five new pocket constants as 2/3 of their previous values (all divisible by 3); set _mineHpMultiplierByBand to 1, 4.5, 16 relative to the NEW pocket HP. This is algebraically the approved 2/3, 3, 32/3 relative to the OLD pocket HP. It avoids storing a misleading “pocket” baseline or propagating approximate thirds into exact event arithmetic. All values are exact integers below 2^53, 4.5 is exactly representable. Keep _productionMineHp, _authoredDecimal and custom maxMineHp overrides intact; no per-site tuning table.

| Planet | Old pocket HP | New pocket HP | New seam HP | New lode HP | Unchanged T1 drain/s |
| --- | ---: | ---: | ---: | ---: | ---: |
| Homeworld | 900 | 600 | 2,700 | 9,600 | 10 |
| Lunar | 720,000 | 480,000 | 2,160,000 | 7,680,000 | 100 |
| Mars | 6,750,000 | 4,500,000 | 20,250,000 | 72,000,000 | 1,000 |
| Ceres | 144,000,000 | 96,000,000 | 432,000,000 | 1,536,000,000 | 10,000 |
| Io | 3,600,000,000 | 2,400,000,000 | 10,800,000,000 | 38,400,000,000 | 100,000 |

For each old pocket base P, old and new total finite band HP are exactly 4P, 12P, 32P respectively. This is aggregate conservation, not unchanged progression pacing: because the next band requires two distinct exhaustions, the minimum cumulative HP drained to open the Motherlode falls from 2(P + 4P + 16P) = 42P to 2(⅔P + 3P + 32/3P) = 28⅔P (~31.7% lower). Mars's old measured pocket anchor 6,750,000 becomes 4,500,000 (⅔ of that base). Motherlode remains null/unlimited; 195 finite mines and 15 unlimited mines across fifteen sites. No change to size/4 contributions, tier rates, capacity, prices, adaptive spawn, sell, technology, 2h refill, 24h offline cap, commissioning/mastery or relaunch.

The ticket's prototype measured 2h Io run 1 104.22h (Mars 32.22h, Ceres 60.22h) and run2/run1 0.750; 6h Io 312.22h (Mars 90.22h, Ceres 174.22h), ratio 0.712. It was measured on ac2c94a, not this branch. Current journey's explicit spawnRig(tier:) means adaptive Spawn should not alter its policy, but verify on current main with the actual new geometry. Immediately after changing the content and its tests, before the broader fixture sweep, run both existing public-action cadences using `flutter test test/integration/merge_mining_journey_test.dart --plain-name 'fresh public actions'`. Keep the existing timing bands, clock, actions, player policy and assertions on progression/relaunch. The 6h Mars (96h ceiling) and 2h second-run ratio (0.8 ceiling) are particularly close to their limits. If either journey fails, stop before migrating fixtures and diagnose/escalate genuine pacing failures for design review; do not silently retune or widen bands. Report prototype differences even if the gates pass. Record actual `EVIDENCE` before updating CLAUDE.md.

## Presentation and interaction

mining_grid_map.dart derives miningGridSceneWidth from mineGridWidth × 56; the logical scene becomes 672×1232. Retain the existing scale-down FittedBox, vertical ScrollController, native gestures, cell hit testing and shared scene transform (including miningGridCellRect and drag hit mapping). At unobstructed portrait width 390/360 the cells are 32.5/30dp; landscape 874×402 uses the capped 56dp cells in a centered 672dp scene, not a forced 72.8dp fill or horizontal scroll. Preserve surrounding art/chrome. The accepted sub-44dp cell trade-off is not a reason to shrink the separate chrome hit targets.

Audit MineSiteScreen and MiningGridMap's rail/clearance, band heading free span, initial/jump/resize frame, idle-rig cycling and Motherlode framing, and shell commission-message bounds. B3's rightmost seam intersects the rail region; a rail-covered cell at one scroll position is acceptable only if it can be reached and actuated at another. Check every legal cell in the reachable vertical range using actual hit rectangles of rail, Sell, Back, dock, Build and nav, not just the scene rect. Reuse `_cellFrame`'s existing clearance rule: full-cell viewport inset bounds, HUD/drop-blocker vertical clearance whenever the cell horizontally overlaps a control, and rail clearance when a button covers the cell center column. Every cell must have at least one such offset, demonstrated with a real tap; a centered fallback is not proof. Specifically cover the seam at (10,15), pocket at (11,20), and lode at (9,9) where their legal cells fall in rail-covered columns 10–11 at narrow portrait sizes. Tap and drop must resolve to that exact cell (no off-by-one, sell or jump side effects). Preserve one-second refresh, plain swipe scrolling, dock recall/upgrade, placed-rig move, custom semantics actions and reduced-motion behavior. If a target cannot be reached, fix only the existing shared clearance/scroll range or geometry-based chrome avoidance; do not introduce second scroll axis, zoom, gesture/state owners or auto-scroll. A drag starts and ends in one viewport as before.

Keep the existing scene-space font sizes and compact formatting for HP/slot/dry/idle labels. The B2/B3/B4 references are the size contract, including the small portrait glyphs: the 8pt scene labels render at approximately 4.3dp (360) and 4.6dp (390), and 9pt labels at 4.8/5.2dp. Accept this trade-off; no independent minimum label size or subjective legibility gate, no counter-scaling or typography redesign. Continue requiring footprint fit, label safety, no clipping and unchanged separate chrome hit targets. Commission message retains existing cell/heading avoidance and fallback if no clear text run fits. No new assets, UI state, player settings or controller actions. Preserve the current shell → controller → simulation/repository ownership boundary.

## Verification

- Content tests: exact authored layout, unique perimeter/slots, fixed height and rows, stable order, 14 mines across each site; independently assert all HP values and per-band totals, unchanged drain, fixture override and unlimited Motherlode.
- Real repository and simulation: extend the existing short-list decoder test with literal 10 and verify existing fresh recovery; new 14-mine JSON round-trips finite HP/remainders/refill/history and last-index Motherlode placements; invalid out-of-range remainder and closed band remain invalid. Consolidate equivalent commissioned/open-Motherlode histories in one shared test fixture derived from actual authored bands. Exercise distinct exhaustion, refill, four rigs and weighted capacity. Existing exact arithmetic remains authoritative.
- Journey: both cadences, all planets, relaunch, no policy adjustments; record both runs and existing timing bands. Run the filtered public-action checkpoint immediately after content and before fixture sweep, then run the full journey suite after updating fixtures.
- Widget/layout: reference viewports and existing extra golden sizes; actual target reachability, overlay avoidance, tap/drop mapping, resize, idle framing/cycling, headings, commission message, drag, reduced motion. Keep existing assertions meaningful when moving fixtures to new cells.
- End-to-end UI: browser MCP against production web build with real assets; visually compare B2, B3, B4 Linear attachments at their exact viewports from one strict-valid seeded open-all-bands fixture. Verify actual pointer tap and dock drag/drop onto rail-column seam/pocket targets at 360×640. Repository/controller/widget tests and public-action journey cover reset, commission/reload, idle framing, long-press move and reduced motion without duplicate browser scenarios. See plan for explicit acceptance.
- Canonical pinned Linux x64 goldens: regenerate only intentionally changed frames and review diff; preserve unrelated baselines byte-identical. Full CLAUDE.md gates, native build gates in appropriate CI only; no duplicate native UI acceptance.

## Decisions and limits

The ticket's HTML attachment/captions were retrieved and agree with the issue text. The PNG/embedded raster could not be visually inspected during this planning session; implementation must reopen the actual visual references before comparing screenshots. 56dp landscape cap takes precedence over literal full-width wording, as B4 specifies. The equivalent new-pocket HP representation is a design choice; no balance change beyond the approved formula. Retaining reference-sized scene text instead of counter-scaling is an explicit scope decision; any future font-size redesign should be independently scoped. No tests or prototype measurements have been rerun in this planning-only PR.
