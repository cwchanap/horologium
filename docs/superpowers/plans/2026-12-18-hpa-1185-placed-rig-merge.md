# HPA-1185 — Merge placed rigs by drag: implementation plan

**Design:** [Merge placed rigs by drag](../specs/2026-12-18-hpa-1185-placed-rig-merge-design.md)  
**Linear:** [HPA-1185](https://linear.app/cwchanap/issue/HPA-1185/mining-ux-merge-placed-rigs-by-dragging-one-onto-another-on-the-mine)  
**Branch:** `jack65786656/hpa-1185-mining-ux-merge-placed-rigs-by`  
**Delivery:** one PR for spec, plan, implementation and verification, continued on this branch. No art, sound or follow-up PR. This commit is planning only: no gate below is claimed to have run.

Work test-first in every task: write the failing test, watch it fail, then implement.

## 1. Merge rule and controller mutation

Files: `lib/mining/site_mining_layout.dart`, `lib/mining/mining_controller.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Add red controller tests in a new `group('placed rig merges')` next to `group('rig moves')`. Reuse `controllerOver`, `site(...)`, `sitesFor`, `docksFor`, `TestClock` and `CountingMiningSaveRepository`. Use valid open-band placements so the strict decoder never recovers the seed.
  - Success with source **after** the target, and success with source **before** the target. The target cell holds the next tier. The source cell is gone. The other rigs keep their relative order. There is exactly one save. A fresh controller over the same repository reloads an equal state.
  - Cash, every dock bay, every `commissioned` flag, `masteredPlanetId == null`, and all fourteen mine entries (`remainingHp`, `refillAtUtc`, `everExhausted`) are unchanged. Include a source on the Motherlode of a commissioned site: the flag stays true.
  - The exact cargo amount is preserved through `_projectCargo` when a remainder exists. Seed a non-null `accrualRemainders` cargo value.
  - Accrual runs before the mutation. Advance `TestClock` and assert the mutated state's `lastAccruedAtUtc` and cargo, as the move tests do.
  - Merging two placed T4 into the planet's first T5 makes the next default `spawnRig()` buy T2 (HPA-1183). Add it as one assertion at the end of a success test, not a new harness.
  - Rejections, each with zero saves and an unchanged state: a locked site (`Unlock this site first.`, matching `moveRig`), different tier (`Rigs must be the same tier.`), T5 + T5 (`T5 rigs cannot merge.`), same cell (`Choose a different grid cell.`), empty source or empty target (`Grid cell is empty.`), a site on another planet (`Site is not on the active planet.`), and exact cargo above the post-merge capacity (`Sell cargo before merging these rigs.`).
  - Merge direction, on one commissioned Landing Basin fixture at base tech: one T2 on a pocket and one T2 on the Motherlode (capacity 6,750).
    - With exactly 1,800 cargo, both directions succeed. Pocket onto Motherlode ends at capacity 7,200; Motherlode onto pocket ends at 1,800.
    - With exact cargo 1,800 plus the tiny remainder already used in the move test (`MiningAmount.decimal(1800) + MiningAmount.readRemainder('1/10000000000000')`), merging onto the pocket is refused with zero saves, and merging onto the Motherlode succeeds. The displayed cargo is 1,800 in both cases, so only the exact amount decides.
- [ ] Add `evaluateRigMerge({content, site, progress, technology, from, to})` beside `evaluateRigMove`. It returns `({String? failure, List<MiningRigPlacement>? placements})`.
  - Check in this order: source/target index, then same cell, then `rigMergeFailure(sourceTier, targetTier)`.
  - Build the placements: the target at its own index becomes `RigTier.values[tier.index + 1]`, and the source index is skipped.
  - Then check `progress.cargoExceeds(content.effectiveSiteCapacity(site.id, miningRigContributions(site: site, placements: placements), technology.logistics))`.
  - Add a short doc comment: it is the one merge rule, used by the controller and `MineSiteView`.
- [ ] Add `MiningController.mergePlacedRigs(MiningSiteId siteId, MiningGridCell from, MiningGridCell to)` inside `_enqueueMutation`:
  - Accrue, then `_activePlanetSiteFailure`, then `if (!progress.unlocked) return failure('Unlock this site first.')` as in `moveRig`, then `evaluateRigMerge` on the candidate.
  - On a failure, return `MiningActionResult.failure(failure)`.
  - Otherwise set `sites[siteId] = _projectCargo(siteId, progress.copyWith(rigPlacements: placements), technology)`, save once, publish, and return `success()`.
  - Do not call `_persistRigArrival` and do not touch docks or cash.
- [ ] Run `flutter test test/mining/mining_controller_test.dart test/mining/mining_save_repository_test.dart`.

## 2. View-model legality (one source)

Files: `lib/mining/mine_site_view.dart`, `test/mining/mine_site_view_test.dart`.

- [ ] Red view tests:
  - `moveOutcome(from, to)` on another rig returns `merge` with `isMerge` true and the target deposit. On a different tier, T5, or cargo block it returns `blocked` with the rule copy. Busy, locked and inactive-planet copy still comes first.
  - `mergeCellsFor(cell)` lists only legal same-tier targets, never the source.
  - With `movingFrom` set, `upgradeableCells == mergeCellsFor(movingFrom)` and it is empty when busy or off the active planet. Without `movingFrom`, the dock-selection upgrade cells are unchanged.
  - Update the existing `'Grid cell is already occupied.'` expectation in `'projects legal, capped and dry destinations from the evaluator'`: T1 onto T1 is now a legal merge. Use a different-tier rig to keep a blocked occupied-cell case. Keep the other move cases unchanged.
- [ ] Add `MineSiteMoveAction.merge` and `const MineSiteMoveOutcome.merge(this.target)`, with `bool get isMerge`. `isLegal` stays move-only. `MineSiteView` stores no `content`, `progress` or `technology`, so in `MineSiteView.from` capture an `evaluateMerge(from, to)` closure over `evaluateRigMerge` beside the existing `evaluateMove`, and pass it to the constructor as `_evaluateMerge`. In `moveOutcome`, after the busy, locked and inactive checks, an occupied `to != from` goes to `_evaluateMerge`. Everything else stays on `_evaluateMove`. Update the doc comment.
- [ ] Add `Set<MiningGridCell> mergeCellsFor(MiningGridCell rigCell)`. Make `upgradeableCells` a `late final`: `movingFrom == null ? <selection cells passed to the constructor> : mergeCellsFor(movingFrom!)`. Update the `movingFrom` doc: it now also projects merge rings.
- [ ] Run `flutter test test/mining/mine_site_view_test.dart test/mining/next_goal_view_test.dart`. The next-goal tests confirm that move guidance is untouched.

## 3. Drag, rings, copy, dispatch, reward and semantics

Files: `lib/mining/presentation/mine_site_screen.dart`, `lib/mining/presentation/mining_grid_map.dart`, `lib/mining/presentation/mining_shell.dart`, `test/mining/presentation/mining_shell_test.dart`, `test/mining/presentation/mining_grid_map_test.dart`, `test/mining/presentation/mine_site_screen_test.dart`.

- [ ] Red widget tests. Put the shell cases in the existing `group('rig drag intents')` and reuse its long-press drag helpers, injected clock and repository.
  - **Hover:** long-press a placed T2 and move over a same-tier placed T2. The `MiningGridPainter` `upgradeableCells` contains only the legal same-tier cells (not the source, not a T5, not a different tier). `hoveredCell` is the target. `dragReleaseHint` is `RELEASE TO MERGE · T2 + T2 → T3`. Teal `moveCells` are unchanged.
  - **Release:** one save. The target holds T3 and the source cell is empty. Message `Rigs merged.`, the merge cue once, and a `MiningMergeReward` mounted at the target cell after the save resolves. Under `disableAnimations` only the static tier label shows (reuse the existing reduced-motion reward assertion).
  - **Different tier:** releasing on a T1 plays the reject cue once and shows `Rigs must be the same tier.`. Call `onGridDrop!` directly (not through `_dragDropCell`) and assert `controller.isBusy` is false right after it, before any await. A mutation would have been enqueued synchronously, so this proves there was no controller call; zero saves alone would also pass for a call the controller rejected. Then pump and assert zero saves and an unchanged pre-drag `_selectedBayId`. Use the same synchronous `isBusy` check for the cargo-block and stale-intent cases below.
  - **Cargo block:** a same-tier target with cargo over the post-merge capacity has no ring, and its hover copy is `Sell cargo before merging these rigs.`. Releasing on it rejects once with zero saves.
  - **Late result:** a merge whose save resolves after leaving the site mounts no reward. Extend the existing superseded-surface reward test with one merge case instead of writing a new harness.
  - **Unchanged paths:** keep the existing dock-rig upgrade, placed move, recall-to-dock and plain-swipe-scrolls-map tests green. Do not edit their expectations.
  - **The one existing grid map test that must change:** `'paints legal move cells, the hovered outline and a placed source overlay'` in `mining_grid_map_test.dart` hovers a T1 over another T1 at `(1, 14)` and expects no outline. That is now a legal merge. Make the second rig `RigTier.t2` to keep the blocked occupied-cell case. Add the paired same-tier case: `hoveredCell == (1, 14)` and `upgradeableCells == {(1, 14)}`.
  - **Semantics (grid map test):** with no dock selection, no drag and not busy, a placed T2 node exposes `Merge with T2 rig on <deposit>` for each legal target. `<deposit>` uses the same naming as `Move to …`: `Pockets 3`, or `Motherlode` with no number. Invoking it calls `onRigMove(from, to, MineSiteMoveAction.merge)`. Move actions pass `.move`. In the shell it saves the merge. No merge action appears while a dock rig is selected, a drag is live, or the controller is busy. With two same-tier targets on one deposit, the node exposes two actions, `Merge with T2 rig at (x,y) on <deposit>`, and each dispatches its own cell. The existing `enabled` tests (`'a full dock still enables a valid placed upgrade'`, `'reports merge-rule failures on selected upgrade targets'`) stay green unchanged.
  - **Stale captured intent (shell):** extend the existing stale-action tests (`'a stale per-rig semantics move cannot fire after a dock selection'` and the captured-action block before it) with both occupancy changes:
    - Capture a `Move to …` action. Then make a same-tier rig occupy that destination through a controller move. Invoking the stale action rejects with `Grid cell is already occupied.`, with no extra save and the source still placed.
    - Capture a `Merge with …` action. Then move the target rig away. Invoking it rejects with `Grid cell is empty.`, with no extra save and the source not moved.
- [ ] `mine_site_screen.dart`: in `dragReleaseHint`, for a placed source over a cell, read `widget.view.moveOutcome(source.cell!, cell)`, the same outcome `dragHoverHint` reads. Return `RELEASE TO MERGE · $tier + $tier → $next` when `isMerge`, else `RELEASE TO MOVE HERE`. Do not read `upgradeableCells`: the live source can lead the painted view by a frame, and a T5 there would index past `RigTier.values`. Leave the steady-state `RELEASE TO MOVE OR RECALL` and `FleetDock._landscapeHint` unchanged.
- [ ] `mining_grid_map.dart`:
  - `legalHovered` for a placed source becomes `movingCells.contains(hovered) || view.upgradeableCells.contains(hovered)`.
  - Pull `_depositName(deposit)` out of `_moveActionLabel`.
  - In `_rigActionNode`, under `canAddMoves`, take `targets = view.mergeCellsFor(rig.placement.cell)`.
    - For each target cell, the base label is `'Merge with ${rig.placement.tier.name.toUpperCase()} rig on ${_depositName(view.rigAt(targetCell)!.target)}'`.
    - When more than one target has the same base label, every one of them uses `'Merge with $tier rig at (${cell.x},${cell.y}) on $deposit'` instead.
    - Add one `CustomSemanticsAction` per target, calling `widget.onRigMove?.call(rig.placement.cell, targetCell, MineSiteMoveAction.merge)`.
    - Existing move actions pass `MineSiteMoveAction.move`.
  - Keep the selected-bay branch of `enabled`: `selectedRig != null ? rig.canUpgradeWithSelection : rig.canRecall || moves.isNotEmpty || merges.isNotEmpty`.
  - Add the third positional `MineSiteMoveAction intent` to the `onRigMove` type in `MiningGridMap` and in the three `MineSiteScreen` declarations. Update the test harness lambdas in `mining_grid_map_test.dart` and `mine_site_screen_test.dart` from `(from, to)` to `(from, to, _)`, keeping intent where a test asserts it.
  - The painter and `_rigChip` already read `upgradeableCells`, so they need no change.
- [ ] `mining_shell.dart`:
  - Give `_handleSiteGridCellTap` an optional `MineSiteMoveAction? intent`. The `onRigMove` lambda keeps its `_selectedBayId` guard and passes the intent through: `_handleSiteGridCellTap(to, moveFrom: from, intent: intent)`. `_dispatchRigGridDrop` passes none.
  - In the `moveFrom` branch, after computing `outcome`: if `intent != null`, the outcome is not blocked, and `outcome.action != intent`, call `_rejectRigDrop(intent == MineSiteMoveAction.move ? 'Grid cell is already occupied.' : 'Grid cell is empty.')` and return.
  - Add `case MineSiteMoveAction.merge:` to the `moveFrom` switch. It runs `_runSheetAction(() => _controller.mergePlacedRigs(siteId, moveFrom, cell), successMessage: 'Rigs merged.', sound: GameSound.merge, onReward: () => _showMergeReward(cell: cell))`. Fix the "projects no bay so deploy/upgrade/merge never light up" comments here and in `mining_drag.dart`: a placed drag lights placed merges through the view, not through a projected bay.
- [ ] Run `flutter test test/mining/presentation/mining_shell_test.dart test/mining/presentation/mining_grid_map_test.dart test/mining/presentation/mine_site_screen_test.dart test/mining/presentation/mining_drag_test.dart`. Then run `flutter test --platform chrome` on the same files.
- [ ] Goldens: `visual_parity_golden_test.dart` has no live placed-drag frame, so no baseline should change. Run it unchanged. Any pixel diff is a regression to investigate, not a reason to regenerate.

## 4. Documentation, gates and acceptance

- [ ] Update `CLAUDE.md` in place:
  - Add placed merge to the controller mutation list as "one atomic same-site mutation, never an arrival".
  - Add it to the drop dispatcher list (deploy/merge/upgrade/move/recall/placed merge).
  - Placed-rig drag: legal same-tier placed rigs get the gold ring, through `MineSiteView.moveOutcome`.
  - Add merge custom actions next to the move actions. Every legal target keeps its own action, with coordinates only when labels collide. A captured semantics action does only what it announced: the shell rejects a changed action before any controller call.
  - Save note: a merge rewrites `rigPlacements` only and keeps mine entries.
  - Keep every frozen journey number unchanged.
- [ ] Run the unchanged journey `flutter test test/integration/merge_mining_journey_test.dart` and confirm it passes untouched. It never merges placed rigs, so the frozen timings cannot move. Any drift blocks completion.
- [ ] Run every `CLAUDE.md` gate on the pinned Flutter 3.47.4:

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

  Verify pixel goldens only on the canonical Linux x64 runner. Report any gate that could not run on this host instead of marking it passed.

### End-to-end and visual acceptance (agent-run via MCP)

The change is shared Flutter code with no platform-specific path, so one platform is enough: the production web build in Chrome.

- [ ] `flutter build web`, then serve `build/web` locally. Drive it with the Playwright MCP (`browser_run_code_unsafe` for `page.mouse.down` → wait ≥ 600 ms → stepped `move` → `up`, because the placed lift needs a real long-press). Chrome DevTools MCP is an acceptable equivalent. Viewport 390×844, matching the mockup base renders. Turn on Flutter web semantics and read rig positions from the semantics nodes' bounding rects. Use normal UI only: no controller JS, no seeded save, no test-only hook.
- [ ] Fresh-save setup through the real UI. `MiningSave.initial` starts with 100 cash and T1 in `b1` and `b2` of the four-bay dock. Spawn two more T1: that fills all four bays and leaves 50 cash. Merge two in the dock into a T2. Deploy T2, T1 and T1 on three Homeworld pockets.
- [ ] **Reject:** long-press a placed T1 and hover the placed T2. Assert by screenshot that the T2 has no gold ring and the hint shows `Rigs must be the same tier.`. Release, then assert the reject copy, and that a semantics snapshot still shows T2, T1 and T1 in their cells.
- [ ] **Merge T1 + T1:** long-press one T1 and hover the other. Assert by screenshot the gold ring and `RELEASE TO MERGE · T1 + T1 → T2`. Release, then assert by semantics snapshot that the target cell is T2 and the source cell is empty. Reload the page and assert the same layout persisted.
- [ ] **Mockup parity A2/A3:** long-press one placed T2 and hover the other T2. Capture the A2 frame. Release, then capture the A3 frame within the reward window. Use DevTools animation slowdown if needed. Compare them with the Linear PNG frames A2 and A3. Pass criteria:
  - A2: gold ring on the same-tier target only, and `RELEASE TO MERGE · T2 + T2 → T3` in the dock hint row.
  - A3: the target shows T3 with the burst and the `T3!` pop, and the source cell is empty.
  - Teal move cells look the same as before.
  - The mockup's annotation bubbles and exact HUD numbers are not requirements.
- [ ] Record pass or fail and attach the screenshots to the PR or Linear. Do not commit screenshots.
- [ ] These cases are covered by the automated tests above and are not repeated in the browser: cargo refusal, T5, reduced motion, late result, semantics custom action, the busy guard and swipe scrolling. There are no human acceptance steps.

## Done when

Every Linear acceptance criterion is met by the automated tests and the MCP run above, all gates pass, and the journey is unchanged. The diff touches only the rule, controller, view model, the three presentation files, tests, and `CLAUDE.md`/docs. There is no new state owner, save field, callback, art, sound or economy change, and this is one PR.
