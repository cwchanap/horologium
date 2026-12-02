# HPA-1240 — Rig drag and drop implementation plan

**Goal:** five legal rig drag operations, atomic move and save-confirmed merge feedback; preserve tap and scroll.
**Spec:** [design](../specs/2026-12-01-hpa-1240-rig-drag-drop-design.md) · [Linear](https://linear.app/cwchanap/issue/HPA-1240/mining-ux-drag-and-drop-rigs-to-place-merge-upgrade-and-move).
**Delivery:** one PR on `jack65786656/hpa-1240-mining-ux-drag-and-drop-rigs-to-place`. This draft initially contains only these docs. Keep subsequent code/tests here. Baseline main `2ef5cc3` has #57/#58; rebase on main after HPA-1244 (#59) merges before implementation. No code from the unmerged draft is assumed present. Follow CLAUDE.md/AGENTS.md and its pinned Flutter version.

## Task 0 — Confirm baseline and contracts

- [ ] Read merged HPA-1244 design/code, `CLAUDE.md`, controller, grid/view models and tests; identify final depth-aware placement predicate, placement-aware capacity and shared arrival/mastery helper. If actual names differ, use actual API; if deploy still embeds arrival calculation, extract its existing calculation for both operations (not a new subsystem).
- [ ] Fetch both Linear drag mockups, compare frames A–D with current Mine Site, confirm asset `MiningVisuals.mergeBurst` and GameSound.merge. Current HTML markup already confirms teal/gold colors, ghost and hint/reward states. PNG not yet rendered in this planning pass.
- [ ] Run focused baseline controller/grid/view/shell tests and public journey. Capture current portrait/landscape behavior for regression; do not change the balance bands or move economy scope here.

## Task 1 — Atomic move and one shared legality evaluation (test first)

Files: `lib/mining/mining_controller.dart`, `lib/mining/mining_grid.dart` (reuse predicate, only change if needed), `lib/mining/mine_site_view.dart` and small pure helper if needed. Tests: `test/mining/mining_controller_test.dart`, `test/mining/mine_site_view_test.dart`, existing save-repository and grid tests as needed.

- [ ] Write controller red tests using injected time/repository. Deploy a rig via public actions and move it to a different valid cell; check one successful save, no dock/cash delta (except legitimate mastery reward), same tier/order, exact cargo/HP/history, reload. Ensure site at 4 rigs and same mine at its cap can move its own rig without false cap rejection. Moving into another full mine, occupied, ambiguous, locked or out-of-range target, missing source, same cell, wrong active planet or locked site fail without saving/publishing. Full dock does not block a move.
- [ ] Test moving from larger to smaller mine with nonzero cargo, exact-fit succeeds, exact amount above weighted new capacity rejects (including fractional remainder). Sale then move succeeds; moving into larger mine preserves exact stored cargo. Dry to live and live to dry preserve per-mine refill/history and use correct rates. Test elapsed accrual before move, rejecting save and subsequent successful retry, no false mastery. Test last uncommissioned site first Motherlode arrival by move yields same result/mastery reward as deploy; repeat/recall/move cannot pay twice.
- [ ] Implement a shared pure move evaluator accepting the actual progress/definition/tech, source/destination, and final HPA-1244 eligibility. Remove source from occupied cells only for placement validation; replace at original index to compute candidate capacity, use cargoExceeds and canonical weighted capacity. Return legal outcome or existing placement/cargo reason. No general command hierarchy or copied tier math.
- [ ] Implement queued `moveRig(siteId, from, to)` with one accrue and one save, exact cargo reproject, same arrival/mastery path as deploy. Keep all save keys and remainder types. No state change on rejected candidate; preserve repository error handling. Add view-model move destinations derived from shared evaluator and reuse recall legality. Add tests comparing highlights with controller outcomes on full site/mine, dry cells and cargo shrink.
- [ ] Run focused tests: `flutter test test/mining/mining_controller_test.dart test/mining/mine_site_view_test.dart test/mining/mining_save_repository_test.dart`. Run matching grid tests and existing journey.

## Task 2 — Explicit shared shell intents and drag projection

Files: `lib/mining/presentation/mining_shell.dart`, `lib/mining/presentation/mine_site_screen.dart`, `lib/mining/mine_site_view.dart`, `lib/mining/fleet_dock_view.dart`; one small presentation-local drag data/projection file if useful. Tests: `test/mining/presentation/mining_shell_test.dart`, `test/mining/mine_site_view_test.dart`, `test/mining/fleet_dock_view_test.dart`.

- [ ] Define small typed source (dock bay or placed cell, captured tier, site/planet identity) and destination (dock bay, grid cell, recall region), plus derived legal drop action/hint. Keep one ephemeral active session in MineSiteScreen; shell builds read-only projections from current state, using actual source bay as temporary selection for FleetDockView/MineSiteView, not persisted/tap selection. For placed drag use move outcome and rig.canRecall. Highlight only allowed destinations, preserve old selected bay independently.
- [ ] Extract explicit source/target shell helpers from _handleDockBayTap/_handleSiteGridCellTap. Tap handlers keep previous selection toggling and blocked messages; drag dispatch chooses a single helper after checking source/site/planet/active route, current state and busy state. Reuse _runSheetAction, _preserveDockSelection, haptics, reject/commissioning and mastery cue. Avoid synthesizing tap sequences.
- [ ] Test dock source unselected/different selected bay; all five action mappings; invalid cases invoke no mutation; stale source, busy, navigation during save and storage error do not leak feedback or selection. Cancellation clears preview silently; invalid user release plays reject once, pre-drag selection unchanged. Dock merge selects target only on success; deploy/upgrade follow existing consumed-source selection cleanup. Placed move does not disturb valid unrelated dock selection.
- [ ] Run focused view/shell tests before adding gesture widgets.

## Task 3 — Gesture sources, drop hit testing, legal visuals

Files: `lib/mining/presentation/mine_site_screen.dart`, `lib/mining/presentation/fleet_dock.dart`, `lib/mining/presentation/mining_grid_map.dart` (and existing animated/static visual layer only if needed to hide source art); tests: `test/mining/presentation/mine_site_screen_test.dart`, `test/mining/presentation/mining_grid_map_test.dart`, `test/mining/presentation/mining_shell_test.dart`.

- [ ] Test first: actual TestGesture for dock drag vs tap; normal swipe on an occupied cell scrolls; long-press on placed rig starts ghost; source-only drag suppresses tap; second pointer/cancel cannot dispatch again. Keep screen-space semantics and keyboard focus/actions. Tests assert expected real cell for nonzero scroll offset and a scaled-down scene; reject overlap with HUD, depth rail, navigation, viewport bounds, Spawn/Build/Sell.
- [ ] Wire dock rig Draggable (ordinary drag) in _BayButton in both dock orientations, placed rig LongPressDraggable or equivalent recognizer at occupied hit region only. Keep existing visual layer state authoritative; render a temporary empty/dim source and one pointer-transparent ghost with tier. Do not remove a rig from the real view or affect slots, mining rate, HP. Gesture arena preserves scroll, and no auto-scroll.
- [ ] Grid drop target uses real pointer/globalToLocal transform of `mining-grid-surface` (scroll and FittedBox handled by Flutter) and visible clipping/rail/HUD bounds. Dock uses real bay-strip hit region: gold matching bay for dock source, teal whole bay region when recall permitted for placed source. For placed recall controller chooses first free bay even if hovering another occupied bay. Use a single completion dispatcher; hover never commits, cancellation doesn't dispatch; recheck source/target at release. Clear stale hover on viewport/layout change.
- [ ] Add teal valid cells and stronger hovered border, gold upgrade/merge rings, teal recall glow, dashed placed source, hint above portrait dock and compact equivalent in landscape. Derive legal colors and target-specific release text from same action projection. Preserve regular tap highlight outside drag, existing real HP chrome, existing asset and responsive layouts. No opaque overlay intercepting targets or accessibility actions.
- [ ] Widget tests: source artwork hidden only during gesture, ghost excluded from semantics, no illegal highlights (different tier/T5/locked/ambiguous/full/cargo), all five gestures dispatch exactly once. Invalid release restores source, no controller; cancellation/nav/resume/modal cleanup. Test animated and static maps, narrow 360×640, normal 412×915 and landscape with vertical dock, scroll/rail/HUD and tap/keyboard fallback. Preserve original tests.

## Task 4 — Merge/upgrade reward (tap and drag)

Files: `lib/mining/presentation/mining_shell.dart`, `mine_site_screen.dart`, `fleet_dock.dart`, `mining_grid_map.dart`, existing `mining_visuals.dart` asset constant. Tests: shell/screen/grid and existing asset tests.

- [ ] Test fake audio manager and repository: merge/upgrade successful save emits one GameSound.merge and reward for target bay/cell/tier; no emission during in-flight save, invalid drop, rejected write or late success on another surface. Preserve commissioning/mastery precedence and selection. Same behavior from tap and drag. Reduced motion on: static tier label, no scale/burst. Toggle reduced motion during animation, cancel/dispose and repeated merges.
- [ ] Use _runSheetAction's successful callback to create transient target-specific reward; do not start until save resolves. Reuse `MiningVisuals.mergeBurst` and existing tier art/text, brief pointer-transparent gold burst + tier pop around actual destination, no new assets/sounds or players. Use small implicit/explicit Flutter animation (~450 ms); static label only when reduced motion. Keep selection, navigation and underlying hit regions intact. Clear on surface change or replacement; no replay on reload.
- [ ] Run focused tests. Check no new art/SFX or dependency changes; if new art/audio later requested, separate ticket only.

## Task 5 — Integration, acceptance and documentation

- [ ] Extend public-action integration tests under `test/integration/` with injected clock and real repository boundary: place/merge/upgrade/move/recall, save/reload, moves at full site/dock and weighted capacity guard, two distinct exhaustions, move to opened band, Motherlode commission/mastery and once-only reward, dry/refill and retained HP history. Use public controller actions (no seeded mastery); a controlled fixture may create narrow unit-test states. Confirm existing 2h/6h public journey and both relaunch runs keep all HPA-1244 bands unchanged; no retuning here.
- [ ] Build normal production Flutter web (`flutter build web`), serve locally. Use Chrome DevTools MCP (actual UI input including touch/long-press and mouse; do not call controller via JS or add a dev flag). From fresh save open Landing Basin, drag T1 onto same tier (gold, pop, merge selected); deploy to teal legal cell; acquire matching dock rig and upgrade placed; long-press and move; recall by dropping onto dock region; verify wrong-tier/empty/locked/no-op drop snaps back and no state change, tap fallback, ordinary scroll. Verify a scrolled/scaled drop, full-dock/cap/cargo rejection where reachable, reload after move and inspect tier/cell/cargo/history. Use controller-generated reachable checkpoint for late-band/Motherlode, if needed, through existing save path, no production test-only features. Exercise reduced motion via browser emulation; audio path asserted in automated shell test plus browser where supported. Record actual MCP results.
- [ ] MCP visual acceptance: retrieve Linear `drag-mockup.png` and HTML, capture portrait A (ghost, teal place), B (gold merge), C (burst and tier pop; screenshot promptly or slow animation through normal browser devtools), D (lift, legal move cells, dock teal). Compare side by side for relative positions, colors, labels, source appearance, target-only highlights and reward; compare drag treatment rather than obsolete map backdrop. Check upgrade, invalid release, reduced-motion label, scrolled/landscape and 360×640 screenshots for clipping, obscured controls/HP and offset mismatch. MCP performs screenshot review and asserts pass/fail; no human acceptance, no additional native acceptance. Keep screenshots/logs outside git and report paths or attach as CI artifacts, not committed verification images.
- [ ] Update CLAUDE.md: move as sole controller action/atomic persistence; same shared arrival/weighted capacity rules; presentation drag, highlight, feedback ownership; gestures preserve tap/scroll and reduce motion. Do not change save schema.
- [ ] Run full repository gates:
  ```sh
  dart format --output=none --set-exit-if-changed .
  flutter analyze --fatal-infos
  flutter test
  flutter test --coverage
  flutter test --platform chrome
  flutter build apk --debug
  flutter build web
  flutter build ios --simulator --debug
  ```
  Use pinned Flutter 3.47.4 unless CLAUDE.md has updated at rebase; pinned Linux golden generation/verification for intentionally affected baselines only. Report unavailable runner/build separately; CI can run platform build gates, but no redundant native UI acceptance. Do not disable tests or loosen pacing assertions.
- [ ] Final PR description includes implemented scope, automated test and MCP visual evidence, any failures/limitations, and Linear link. Keep implementation in this single PR; no separate art, audio or follow-up implementation PR.

## Done when

All explicit Linear acceptance criteria plus design's domain/gesture/e2e gates pass. No new runtime state owner, save fields, economy rebalance, secondary merge action, new art/audio or cross-site drag. A documentation-only draft is not implementation acceptance.