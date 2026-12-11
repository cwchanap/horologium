# HPA-1183 — Adaptive Spawn implementation plan

**Design:** [Adaptive Spawn tier](../specs/2026-12-10-hpa-1183-adaptive-spawn-tier-design.md)  
**Linear:** [HPA-1183](https://linear.app/cwchanap/issue/HPA-1183/mining-economy-spawn-tier-follows-the-planets-best-rig-t5-spawn-t2)  
**Branch:** `jack65786656/hpa-1183-mining-economy-spawn-tier-follows-the`  
**Delivery:** one PR for spec, plan, implementation and verification; continue on this branch. No new art/SFX or secondary ticket. Planning only so far; none of the implementation gates below is claimed to have run.

## 1. Derived tier and mutation

Files: `lib/mining/mining_state.dart`, `lib/mining/mining_controller.dart`, `test/mining/mining_state_test.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Add focused red tests for the planet-local read method on valid state: empty, each of T1–T4, dock T5, placed T5 on any of the three authored sites (including a dry mine), and T5 confined to a different planet. Use the existing content registry and state fixtures rather than introducing a second state model. Assert the result is T1 on fresh state for each planet without a T5.
- [ ] Add `MiningSave.spawnTier(content, planet)`: use dock values and each authored site's rigPlacements; short-circuit on T5, else T1. Do not alter constructors, JSON, decoder, or content. Keep the content registry's existing tier prices.
- [ ] In controller tests extend the existing `seededSave`, `docksFor`, `controllerOver`, `CountingMiningSaveRepository`, clock and delayed repository harness. Assert default T1 at 25 (existing test), default T2 at 50 with T5 in dock and in placed rigs (including a noncurrent site); first free bay, exact debit, returned filled bay and actual tier message; one save (reuse existing persistence coverage). Test insufficient 49 (no fallback, state/persistence unchanged), full dock (full reason wins), save failure (no published purchase), explicit T1 with T5 and explicit T3–T5 remain exact; ensure existing tests still pass. Use valid depth/placement data so strict decoder does not recover the seed.
- [ ] Resolve nullable tier inside the existing queued action after accrue, using candidate active planet. Set the actual purchased-tier message in the existing success result for **both** default and explicit purchases (`'${purchasedTier.name.toUpperCase()} rig spawned.'`); verify this in the existing purchase tests. Keep existing repository order and result metadata. No other mutation changes.
- [ ] Use the existing delayed repository harness: queue default Spawn behind a merge of two dock T4s into the planet's first T5; assert the resulting purchase is T2 at 50, not the enqueue-time T1. Ensure enough cash/free bays and a fixed clock. The separate explicit T1-with-T5 test proves explicit-tier behavior; no duplicate queued explicit case or separate merge/deploy/reload sequence.
- [ ] With Homeworld T5 and Lunar unlocked, switch planet via controller, verify Lunar default T1 costs 40,000. Cover Lunar T2 price in the shared view tests; placed T5 and cross-planet state cases cover the rule. Keep existing save and Relaunch reset tests unchanged (Relaunch already asserts equality with `MiningSave.initial`); fresh-state rule tests cover the derived reset.
- [ ] Run `flutter test test/mining/mining_state_test.dart test/mining/mining_controller_test.dart`. No simulation/pacing policy edits.

## 2. Shared view, goal price and matching purchase UI

Files: `lib/mining/fleet_dock_view.dart`, `lib/mining/next_goal_view.dart`, `lib/mining/presentation/mining_shell.dart`, `lib/mining/presentation/fleet_dock.dart` (tier art only), `test/mining/fleet_dock_view_test.dart`, `test/mining/next_goal_view_test.dart`, `test/mining/presentation/mining_shell_test.dart`.

- [ ] Add view test cases using `FleetDockView.from` for T1 and T2, T5 in dock/site/other planet, tier, price, exact hint, disabled reason and Build affordability. Homeworld matrix (free bay, not busy):

| Owned T5 on active planet | Cash | Spawn | Build |
| --- | ---: | --- | --- |
| No | 24 | disabled, Need 25 cash. | hidden |
| No | 25 | T1 | hidden |
| No | 50 | T1 | T2 |
| Yes | 49 | disabled, Need 50 cash. | hidden |
| Yes | 50, 99 | T2 | hidden |
| Yes | 100 | T2 | T3 |
| Yes | 200 | T2 | T4 |
| Yes | 400+ | T2 | T5 |

- [ ] Verify T5/full dock hides Build and gives full reason even with cash; busy takes priority and disables actions with existing busy hint. Verify Lunar 40K/80K prices from the same rule; other frontier prices are registry-derived. Keep merge selection and drag projection tests unchanged. Add required `spawnTier` to FleetDockView and update any direct constructor fixtures. Use `rigCost`, not raw rigSpawnCost; `skip(spawnTier.index + 1)` for Build. Do not derive spawn tier from selected rig or cache it.
- [ ] Fix `MiningNextGoalView._spawnGoal` to use the target planet's derived price in both copy and `_cashGoal`. Extend next_goal_view_test fixtures to force the existing spawn fallback (e.g. other site has lone T5 on unlimited Motherlode with nonzero cargo, no recallable rig and dock empty, target site needs a rig). Assert correct cashCost, detail and sellWouldAfford across 49/50 boundary (including cash + projected global sale below/at new cost); use target planet, not other planet's highest. Test both reachable Motherlode and finite-band fallback branches if needed; keep generic copy, original priority/navigation and no-T5 expectations.
- [ ] In the **same step** as the new offer price, change `_spawnRig() => _spawnRigTier(null)` and `_spawnRigTier(RigTier? tier)` to pass the nullable argument to `spawnRig(tier: tier)`, removing its `successMessage:` argument; the controller owns that copy for both actions. Preserve the explicit Build callback, transient selection, drag guard, lifecycle and save behavior. Use `MiningVisuals.rigAsset(view.spawnTier)` in `_SpawnHex` now as well, so artwork, displayed price and actual purchased tier agree before Step 3. No new shell state.
- [ ] Extend the existing Mine Site shell purchase tests with injected clock/repository: one adaptive Spawn tap with a noncurrent active-planet T5 verifies first free bay, exact 50 debit, T2 toast, one rig cue, selection for deploy and no accidental tap merge. Extend the existing explicit Build test to assert a first T5 purchase shows 'T5 rig spawned.' and the next default is T2. Reuse existing failure, route/surface, busy and drag tests instead of duplicating them. Build affordability and exact explicit tiers remain covered by view/controller tests.
- [ ] Run `flutter test test/mining/fleet_dock_view_test.dart test/mining/next_goal_view_test.dart test/mining/presentation/mining_shell_test.dart`. Search `rigSpawnCost` usages: leave content/tests and journey explicit-tier planning intact; no remaining player-facing assumption that normal Spawn always costs T1.

## 3. Shared chip and geometric fit

Files: `lib/mining/presentation/fleet_dock.dart`, `test/mining/presentation/mine_site_screen_test.dart`.

- [ ] Review the actual Linear PNG before modifying the layout (the PNG was opened during design review; reopen the attachment as a reference). C2 shows the cyan T2 badge near the right edge of the hex; do not copy the overlay coordinates literally. The pointy-top `MiningHex` clip means the upper-right corner of an overlay may be cut off, especially in the 60×44 portrait hex. Use an inset lower-right position over/alongside the rig, or bottom-centre over the rig like the bay label, whichever passes the measured fit without obscuring price. The annotation bubble is mockup-only.
- [ ] Extract private `_TierLabel(tier)` from `_BayButton` and share its tier-color rule with existing bay fill/border calculations. Preserve bay label rendering, layout and color for all tiers. Reuse `_TierLabel` in `_SpawnHex` only for adaptive T2; exclude the decorative Spawn label from duplicate semantics. Maintain C1 appearance, compact price, hit box/key, selection and drag behavior in both orientations. No new assets/interaction. Leave unrelated cleanup (e.g. `showRig` removal) out unless necessary for the change.
- [ ] Extend the existing 'fits frontier spawn costs inside the Spawn hex' widget test rather than add a separate layout harness. Retain existing T1 cases; add T2 cases including Homeworld 50, Lunar 80K and Io 8.00M at 360×640, 390×844 and 874×402. Scope the label finder under `fleet-dock-spawn` (so dock labels cannot satisfy it); transform the actual chip's four bounds corners into the enclosing clipped hex's local coordinates using render boxes and assert each lies inside `miningHexPath(hexSize)`, inset sufficiently to avoid the border stroke. Verify the compact price and plus icon remain legible and separate from the chip, correct tier asset and accessible hint/disabled reason, existing target size, no overflow. Keep C1 no-chip, unchanged bay labels and existing Build/landscape/drag tests.
- [ ] Run focused screen tests and `flutter test --platform chrome test/mining/presentation/mine_site_screen_test.dart`. Existing `visual_parity_golden_test.dart` fixtures contain only T1/T2 rigs: no existing baseline changes expected, no new golden. The geometric assertion and MCP screenshots cover the new state. Run existing golden gates unchanged; unexpected pixel changes are regressions to investigate, not permission to regenerate baselines.

## 4. Documentation and full acceptance

- [ ] Update only the economy paragraph in `CLAUDE.md`: normal spawn is active-planet T1 until T5, then T2; explicit tier is exact; Build considers tiers strictly above default. Note rule uses held dock/placed rigs, no persistence. Leave frozen journey numbers and all other rules as is unless rebased onto approved HPA-1184.
- [ ] Run the unchanged journey `flutter test test/integration/merge_mining_journey_test.dart` and record both run1 Io times 110.22h/312.22h and ratios 0.728/0.750. If HPA-1184 lands before implementation, record its approved numbers from rebased main. Do not alter journey purchases, policy or assertions here. Any unexpected drift blocks completion.
- [ ] Run all `CLAUDE.md` gates with CI-pinned Flutter 3.47.4:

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

Run native compile gates in the appropriate CI environment; no duplicate native UI acceptance because there is no platform-specific change. Confirm coverage/checks are green.

### End-to-end and visual acceptance (agent-executed via MCP)

- [ ] Use browser automation MCP on one served Flutter web build with production assets and semantics enabled as needed. Use only two deterministic valid Homeworld save fixtures (C1 no T5, C2 T5 in dock), with distinctive known cash, dock occupancy and free bay; no accruing rigs so cash is deterministic. Seed through the existing browser storage/save contract (reuse strict-valid test fixtures, no dev panel or alternate mutation path). Validate actual loaded cash, dock tiers/free bay, active planet and no recovered-save state before asserting offers for either case. A rejected/recovered seed fails acceptance, not a passing C1. Reuse each fixture across viewport resizes.
- [ ] Capture both C1 and C2 before purchase at 390×844, 360×640 and 874×402 (six screenshots total). Compare the 390×844 dock crops against the Linear PNG/HTML attachments (retrieve PNG using its issue attachment ID); inspect full frames at all three sizes. Explicit pass criteria: C1 retains existing T1 art/price with no added chip; C2 uses existing T2 art, visible cyan T2 chip wholly inside the hex and +50 in the original price region; price/chip do not overlap or clip; other bays, hit targets, dock spacing and surrounding controls remain unchanged and legible; no duplicate Build tier or render errors. Compare the actual fixture's offer/cost rather than the mockup's copied bay occupancy or Build amount. The conceptual overlay's exact chip coordinates and annotation bubble are not pixel-golden requirements; the deliberate inset chip placement is the only layout accommodation. Attach/link MCP screenshot evidence and record pass/fail for the visual contract in the PR or Linear (do not commit transient screenshots).
- [ ] At 390×844 after capturing each fixture, use the actual Spawn button once: C1 buys T1 for 25, C2 buys T2 for 50. Assert semantic offer, exact before/after cash, tier in first free bay and selection; assert actual tier-specific success message. Reload C2 once and verify the purchase persisted and the next offer remains T2. This is the minimal real end-to-end smoke test, not just screenshot inspection. No direct controller calls in this flow.
- [ ] The focused state/controller/view/shell tests cover the remaining affordability edges, explicit Build and first-T5 transition, placed rigs, planet isolation, queue ordering, save failure and next-goal policy; existing reset/persistence tests cover Relaunch and reload. Do not repeat these cases through browser seed permutations. Single-platform web MCP acceptance is sufficient; no human acceptance or native UI duplication.
- [ ] Audit final diff: only targeted state/controller/views/presentation/tests/docs; unchanged save format, prices, accrual, map geometry, art/SFX and journey. No additional state owner, speculative abstraction or multiple PRs; the only new private UI reuse is the tier label and shared color rule. Leave unrelated tickets untouched; report any failed gates or MCP blocker explicitly, never mark unexecuted acceptance passed.
