# HPA-1183 — Adaptive Spawn implementation plan

**Design:** [Adaptive Spawn tier](../specs/2026-12-10-hpa-1183-adaptive-spawn-tier-design.md)  
**Linear:** [HPA-1183](https://linear.app/cwchanap/issue/HPA-1183/mining-economy-spawn-tier-follows-the-planets-best-rig-t5-spawn-t2)  
**Branch:** `jack65786656/hpa-1183-mining-economy-spawn-tier-follows-the`  
**Delivery:** one PR for spec, plan, implementation and verification; continue on this branch. No new art/SFX or secondary ticket. Planning only so far; none of the implementation gates below is claimed to have run.

## 1. Derived tier and mutation

Files: `lib/mining/mining_state.dart`, `lib/mining/mining_controller.dart`, `test/mining/mining_state_test.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Add focused red tests for the planet-local read method on valid state: empty, each of T1–T4, dock T5, placed T5 on any of the three authored sites (including a dry mine), and T5 confined to a different planet. Use the existing content registry and state fixtures rather than introducing a second state model. Assert the result is T1 on fresh state for each planet without a T5.
- [ ] Add `MiningSave.spawnTier(content, planet)`: use dock values and each authored site's rigPlacements; short-circuit on T5, else T1. Do not alter constructors, JSON, decoder, or content. Keep the content registry's existing tier prices.
- [ ] In controller tests extend the existing `seededSave`, `docksFor`, `controllerOver`, `CountingMiningSaveRepository`, clock and delayed repository harness. Assert default T1 at 25 (existing test), default T2 at 50 with T5 in dock and in placed rigs (including a noncurrent site); first free bay, exact debit, returned filled bay and actual tier message; one save and identical result on reload with real repository. Test insufficient 49 (no fallback, state/persistence unchanged), full dock (full reason wins), save failure (no published purchase), explicit T1 with T5 and explicit T3–T5 remain exact; ensure existing tests still pass. Use valid depth/placement data so strict decoder does not recover the seed.
- [ ] Resolve nullable tier inside the existing queued action after accrue, using candidate active planet. Return actual purchased tier message in existing success result; keep existing repository order and result metadata. No other mutation changes.
- [ ] Add one public-action sequence: merge two dock T4 into first T5, then default Spawn → T2; deploy that T5 to a legal cell and confirm default still T2; real reload continues the rule. Use a fixed clock and a valid late-game seed. Queue a default purchase behind a delayed first-T5 merge or explicit T5 purchase to prove resolution sees prior committed state (not enqueue-time state); queue explicit T1 similarly and verify it stays T1. Ensure enough cash/free bays and no elapsed-time confounder.
- [ ] With Homeworld T5 and Lunar unlocked, switch planet via controller, verify Lunar T1 costs 40,000, then own a Lunar T5 and verify Lunar T2 costs 80,000; return to Homeworld to verify its own T2. Extend existing mastered-final-planet Relaunch test with T5 held before reset; after reset, default spawn returns T1 at 25 and reload reflects it.
- [ ] Run `flutter test test/mining/mining_state_test.dart test/mining/mining_controller_test.dart`. No simulation/pacing policy edits.

## 2. Shared view and goal price

Files: `lib/mining/fleet_dock_view.dart`, `lib/mining/next_goal_view.dart`, `test/mining/fleet_dock_view_test.dart`, `test/mining/next_goal_view_test.dart`.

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
- [ ] Run `flutter test test/mining/fleet_dock_view_test.dart test/mining/next_goal_view_test.dart`. Search `rigSpawnCost` usages: leave content/tests and journey explicit-tier planning intact; no remaining player-facing assumption that normal Spawn always costs T1.

## 3. Wire the real UI

Files: `lib/mining/presentation/mining_shell.dart`, `lib/mining/presentation/fleet_dock.dart`, `test/mining/presentation/mining_shell_test.dart`, `test/mining/presentation/mine_site_screen_test.dart`, `test/mining/presentation/visual_parity_golden_test.dart` (only when appropriate).

- [ ] Reuse the existing Mine Site shell tests with injected clock/repository (including delayed-save and drag tests). Add a case with T5 on a noncurrent active-planet site: tap `fleet-dock-spawn`, confirm first free bay is T2, cash decreases by 50, actual tier toast, one rig cue, successful selection for two-tap deploy, no accidental tap merge on another dock bay. On failed save or rejected purchase confirm no phantom selection or success cue. Keep existing route/surface and busy guards.
- [ ] Test Build with no T5 and enough cash for T5: explicitly purchases T5, toast 'T5 rig spawned.' and next Spawn reads T2; with T5 already owned, Build T3 (or higher) is exact; Build absent when only T2 is affordable. This pins the difference between the actual purchase and next projected default.
- [ ] Change shell common spawn/build handler as specified; omit the tier for normal Spawn (no hard-coded T1), forward Build's explicit tier and let result.message supply the success copy via `_runSheetAction`. Preserve transient selection, drag guard, lifecycle and save behavior; no new shell state.
- [ ] In _SpawnHex reuse tier artwork and add the small cyan T2 chip for the adaptive state, preserving C1, compact price, semantics, hit box/key and layout. Scope chip to spawn hex; avoid duplication with other bay labels. Both orientations use the same widget. No new asset or interaction.
- [ ] In Mine Site widget tests extend 'fits frontier spawn costs inside the Spawn hex' and existing Build/landscape layout tests: chip and '+ 50' (plus icon and price text), correct accessible label or disabled reason, button enabled state, asset tier, 80K/8.00M fit, no overflow/clipping or changed hit box at 360×640, 390×844 and 874×402. Verify existing no-T5 frames/layout and drag behaviors continue. Test actual tap, not merely view fields.
- [ ] Run focused shell/screen tests and `flutter test --platform chrome test/mining/presentation/mine_site_screen_test.dart`. Add a narrowly scoped T2 dock golden using existing production-theme harness if useful; do not update unchanged T1 images. If existing golden fixtures contain T5, update only intentionally changed frames on canonical pinned Linux x64 and review the diff. Never regenerate on macOS/arm64 or blanket update goldens.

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

- [ ] Use browser automation MCP (e.g. Playwright/browser MCP on a served Flutter web build, production assets loaded and semantics enabled as needed). Seed deterministic valid late-game saves with the existing save contract/test fixtures through the browser harness before reload; do not add a runtime dev panel, alternate mutation path or bypass gameplay actions under test. Fresh profile per case, wait for shell initialization, drive the visible UI, inspect the semantic tree and capture screenshots. Assert persisted save via browser storage/read-back or reload and UI state; avoid using direct controller calls as a substitute for this flow. Use a single platform (web).
- [ ] **C1**: Homeworld no T5, sufficient funds/free bay; screenshot at 390×844 before purchase, then tap Spawn and verify 25 cash debit and T1 selected in first free bay. **C2**: Homeworld has T5 in a bay; screenshot at 390×844 before purchase (T2 chip, +50, no duplicate T2 Build), buy T2 and confirm 50 debit, first free bay, selection and tier-specific success. Reload and confirm T2 persisted and offer remains T2.
- [ ] Repeat C2 with T5 placed on a different Homeworld site rather than dock; verify the same offer in the active Mine Site. At 49 cash verify disabled semantic reason, no mutation on tap; at 50–99 cash no Build; at 100 verify Build T3, buy via the UI and check exact tier/cash. Use a separate valid seeded case to exercise Build T5 transition or merge T4 pair into T5 through current dock UX and immediately inspect the new Spawn offer.
- [ ] Travel through the Stellar Map to unlocked Lunar with no local T5 (despite Homeworld T5): confirm T1 at 40K; buy, reload, and verify planet-local offer. Seed Lunar T5 separately to verify 80K T2 purchase. In a valid final-mastery fixture confirm Relaunch via the existing confirmation sheet, return to Homeworld, verify T1 at 25 and buy T1. Exercise the Site Deck's spawn fallback with T5 and inadequate cash to ensure next-goal affordability/copy agrees with actual Spawn.
- [ ] Visual parity: retrieve Linear PNG/HTML attachments by issue ID (fresh signed URL if needed). Compare actual C1/C2 dock crops to the 390×844 mockup: C1 unchanged; C2 visible cyan T2 chip upper-right of spawn art, +50 price in existing region, same dock dimensions/other bays, no clipping or accidental overlap. Account for the mockup being a conceptual overlay, not an exact full-frame golden; compare static geometry, tier/cost, visual hierarchy and existing style. Also inspect full-screen 390×844 and screenshots at 360×640 and 874×402; verify readable compact costs, at least existing hit sizes, unaffected controls, no errors. Use updated ticket's Build rule even if HTML caption says Build unchanged. Record MCP assertions and screenshot comparison outcomes in PR verification notes, linking CI artifacts or other existing evidence location (do not commit transient screenshots to repo).
- [ ] Audit final diff: only targeted state/controller/views/presentation/tests/docs; unchanged save format, prices, accrual, map geometry, art/SFX and journey. No new abstraction or multiple PRs. Leave unrelated tickets untouched; report any failed gates or MCP blocker explicitly, never mark unexecuted acceptance passed.
