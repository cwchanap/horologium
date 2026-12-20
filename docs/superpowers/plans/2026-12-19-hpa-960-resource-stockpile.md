# HPA-960 — Resource stockpile with keep thresholds: implementation plan

**Design:** [Resource stockpile with a keep threshold per resource](../specs/2026-12-19-hpa-960-resource-stockpile-design.md)  
**Linear:** [HPA-960](https://linear.app/cwchanap/issue/HPA-960/mining-economy-resource-stockpile-with-a-keep-threshold-per-resource)  
**Branch:** `jack65786656/hpa-960-mining-economy-resource-stockpile-with`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. There is no art, sound or follow-up PR. This commit is planning only, so no gate below has run yet.

Work test-first in every task: write the failing test, watch it fail, then implement.

## 1. Price on the resource

Files: `lib/mining/mining_content.dart`, `test/mining/mining_content_test.dart`.

- [ ] Add `static int saleValuePerUnit(ResourceType)` as an exhaustive switch over today's 15 values: gold 4, coal 3, stone 5, waterIce 6, titaniumOre 12, helium3 30, ironOre 32, silica 55, cobaltOre 110, nickelOre 100, platinum 180, iridium 350, sulfur 300, cinnabar 550, osmium 1050. Copy them from the current site definitions, not from this list.
- [ ] Delete `MiningSiteDefinition.saleValuePerUnit` and its 15 authored arguments.
- [ ] Add `resourceValue(ResourceType, MiningAmount, int relaunchCount)`, which holds today's exact multiplier math. Make `cargoValue(site, amount, relaunchCount)` a one-line delegate (`resourceValue(site(site).resource, …)`), so its callers and `test/integration/merge_mining_journey_test.dart` stay untouched.
- [ ] Tests: the content table test (around line 650) reads the price through `saleValuePerUnit(site.resource)` with the same expected numbers. Keep the `cargoValue` multiplier test, and add one `resourceValue` case.

## 2. Stockpile state and save shape

Files: `lib/mining/mining_state.dart`, `lib/mining/mining_save_repository.dart`, `test/mining/mining_state_test.dart`, `test/mining/mining_save_repository_test.dart`.

- [ ] Add `stock` (`Map<ResourceType, int>`) and `keep` (`Map<ResourceType, int?>`, where `null` is ALL) to `MiningSave`.
  - Both are optional constructor arguments. When omitted they default to shared static all-zero maps (`_zeroStock`, `_zeroKeep`), like `MineProgress.pristineList`. A supplied map must be complete (assert it), so an explicit `null` (ALL) is never read as a missing entry and reset to 0. Never fill gaps with `source[r] ?? 0`.
  - Include them in `copyWith`, `toJson` (`'stockpile': {name: {'held': n, 'keep': n|null}}`), `==` and `hashCode`.
  - `MiningSave.initial` leaves them at 0.
- [ ] Repository:
  - Add `stockpile` to the exact root-key set and its error text.
  - Add `_decodeStockpile(raw, discovered)`: exactly every `ResourceType` name; each value is an object with exactly `held` (an int ≥ 0) and `keep` (an int ≥ 0 or `null`).
  - An undiscovered resource, meaning no unlocked site produces it, must be `{held: 0, keep: 0}`. Decode the sites first, then derive the discovered set with `discoveredResources(content, sites)` from step 3, the same function the sheet uses.
- [ ] Tests:
  - Add `stockpile` to the exact root-key sets asserted in `mining_state_test.dart` (around line 988) and `mining_save_repository_test.dart` (around line 1282).
  - A round trip with stock, a numeric keep and an ALL keep.
  - A save missing `stockpile` resets fresh with the recovered flag.
  - These each reset: a missing or extra resource, a negative or non-int `held`, a string `keep`, and non-zero `held` or `keep` on an undiscovered resource.
  - Add `stockpile` to the raw JSON fixtures in the repository test, or build them from `toJson`.

## 3. Sale plan and controller

Files: `lib/mining/mining_stockpile.dart` (new), `lib/mining/mining_controller.dart`, `test/mining/mining_stockpile_test.dart` (new), `test/mining/mining_controller_test.dart`.

- [ ] Add `discoveredResources(content, sites)`: the resources of unlocked sites, deduplicated, in first-seen authored site order.
- [ ] Add `MiningSalePlan.of(content, state)` with `revenue`, `stockAfter`, `kept`, `sold` and `isEmpty`. `kept` is a `Map<ResourceType, int>` of the units this tap moves from cargo into the stock (`K − min(S, K)`), only where that is above 0, in authored order. `soldFromStock` is a `Map<ResourceType, int>` of the excess stock this tap sells (rule 3), only where it is above 0. It follows the design's "The sale rule" exactly:
  - `K = keep == null ? floor(S + C) : min(keep, floor(S + C))`.
  - Kept units come from the stock first, then from cargo in planet and site order.
  - The cargo that is sold is valued per site and floored once per unlocked planet.
  - The excess stock is one more floored total.
  - `isEmpty` means no unlocked cargo and no excess stock.
- [ ] Plan tests:
  - Fixture: two unlocked planets with fractional cargo and `relaunchCount: 1`. The ×1.5 multiplier gives non-integer unit values; at ×2 every whole unit is an integer and the floor cases below could not be told apart.
  - Every keep at 0: revenue equals the sum of `saleValue(planet)` over unlocked planets, and `stockAfter` is all 0.
  - Keep N above the available amount: the stock is `floor(available)`, and the fraction is sold.
  - Keep N below the available amount: the stock is N, and the rest is sold.
  - ALL: every whole unit is kept, and only the fraction is sold.
  - Keep lowered below the held stock with no cargo: the excess is sold as its own floored total, `soldFromStock` names it, and the plan is not empty.
  - The stock floor is one total across resources (Homeworld prices, `relaunchCount: 1`): one excess Coal plus one excess Stone pays floor(4.5 + 7.5) = **12**. Flooring each resource would pay 11.
  - The stock floor is separate from the cargo floors: one excess Coal plus 0.125 Gold of cargo pays floor(4.5) + floor(0.75) = **4**. Pooling them would pay 5.
  - Keeping units from one planet's cargo changes that planet's floor as the rule says. Assert one hand-computed case. Today every resource has exactly one site, so the cross-site and cross-planet take order cannot be observed. The public registry cannot build shared-resource content, and this ticket adds no test-only constructor. HPA-966 adds shared-resource sites with real content and covers the order then.
  - `kept`: held stock at its threshold with no new cargo is not kept; lowering a threshold (liquidation) keeps nothing; when the plan is empty, `kept` is empty.
  - Nothing to sell: `isEmpty` is true.
- [ ] `sellAllCargo`:
  - Accrue, then compute the plan.
  - When the plan is empty, fail with `No cargo to sell.` as today.
  - Otherwise set `cash + revenue` and `stock: stockAfter`, clear unlocked-planet site cargo as today, and save once.
  - Return `revenue`, `sold` and `kept` (the plan's).
- [ ] `setKeepThreshold(ResourceType, int? keep)`:
  - Accrue.
  - Fail with `Resource not discovered.` for an undiscovered resource, and with `Keep must be zero or more.` for a negative value.
  - Otherwise persist `keep` with that one entry changed.
- [ ] Delete `MiningSave.saleValueAcrossUnlockedPlanets` once no library caller remains (step 4 removes the last ones). Update `mining_state_test.dart` lines 612–615 to sum `saleValue` over the unlocked planets.
- [ ] Controller tests, using a real repository and a reload:
  - Keep 0 credits exactly the old cash.
  - The two floor cases above, asserting the plan's revenue and the persisted cash delta.
  - Preview against tap time, with an injected clock: the plan of the accrued state equals the sale result at the same instant. Then, with keep 500 and zero stock, publish a state just below a whole Gold unit (for example 0.95), advance the clock past the unit before tapping, and assert that the tap-time result is paid: one unit kept, and less cash than the stale preview.
  - Keep N moves units into the stock and survives a reload.
  - Lowering keep then selling sells the excess.
  - ALL keeps every whole unit.
  - An undiscovered resource and a negative keep are rejected with no save.
  - Relaunch empties the stock and keep.
  - A sale that keeps everything succeeds with revenue 0.

## 4. Sell readouts follow the plan

Files: `lib/mining/site_deck_view.dart`, `lib/mining/mine_site_view.dart`, `lib/mining/presentation/offline_return_sheet.dart`, `lib/mining/presentation/mining_shell.dart`, and their tests.

- [ ] Change `MiningSaleAffordance.from(isBusy:, plan:)`:
  - `canSell = !isBusy && !plan.isEmpty`.
  - `projectedValue = plan.revenue`.
  - `kept` is the plan's `kept`.
  - The label is unchanged for an ordinary sale (nothing kept, no stock sold). Otherwise it is `Sell for X cash` plus one part per `soldFromStock` entry (`300 Gold from stock`) and one per `kept` entry (`keep 12 Coal`), joined by commas.
- [ ] Update the callers in `site_deck_view.dart` (around line 385) and `mine_site_view.dart` (around line 715).
- [ ] Offline-return sheet:
  - Keep the away report built from the fixed opening state. Give `OfflineReturnSheet` a `ValueListenable<MiningSave>` (the shell passes `_displayNotifier`, around line 438), and rebuild only the `_continueAction` footer (around line 287) from it with a `ValueListenableBuilder`.
  - In the footer, build `MiningSaleAffordance.from(isBusy: false, plan: MiningSalePlan.of(content, liveState))`. Bind its `label` for semantics and its `projectedValue` for `SELL ALL · +X`, replacing the hardcoded `Sell all cargo for … cash.` label, so all four Sell surfaces share one rule and one label.
  - Bind the semantics `onTap` and the button's `onPressed` to `sale.canSell` (null when it is false). An enabled tap keeps the pop-then-sell flow, and `_sellCargo` keeps its dispatch-time busy guard.
- [ ] Shell `_sellCargo`:
  - On success with revenue 0 and a non-empty `kept`, show `Kept in stockpile.`. Otherwise keep `Sold X cash.`
  - Add an optional `ModalRoute<dynamic>? initiatingRoute` and forward it to `_showActionFailure`, so a failed Sell from the Stockpile sheet pops the sheet and shows its message.
- [ ] Offline-return sheet tests:
  - With a keep set, the Sell label names the kept resource and the value matches the plan.
  - A display refresh that crosses a keep boundary updates the footer's value and label while the report stays fixed.
  - An empty return (the dry-fleet case, zero cargo) has a disabled Sell that neither sells nor dismisses the sheets.
  - Zero cargo with excess stock stays enabled.
  - Give the existing tap fixture (around line 1161 of `offline_return_sheet_test.dart`) real cargo, because `_state()` now defaults to an empty, disabled sale.
- [ ] Tests:
  - The existing sell tests pass unchanged with keep 0.
  - Rebuild the four direct `MiningSaleAffordance.from(cargo:, projectedValue:)` cases in `test/mining/site_deck_view_test.dart` (around lines 596–643) from plans, keeping their busy, payable, zero-revenue and empty expectations. Add a stock-only case (zero cargo, excess stock) that is enabled.
  - Label cases: ordinary (unchanged copy), stock-only (`Sell for X cash, 300 Gold from stock.`), keep-only, and mixed.
  - Add one Site Deck view test and one Mine Site view test where a keep makes the projected value and label match the plan.
  - Add a next-goal test: "sell would afford" uses the kept-adjusted value, since it already reads `SiteDeckView.sale.projectedValue`.

## 5. Stockpile sheet and the fifth navigation destination

Files: `lib/mining/mining_stockpile.dart`, `lib/mining/presentation/stockpile_sheet.dart` (new), `lib/mining/presentation/mining_navigation.dart`, `lib/mining/presentation/mining_shell.dart`, `lib/mining/presentation/mining_visuals.dart`, `lib/mining/presentation/offline_return_sheet.dart`, `test/mining/presentation/stockpile_sheet_test.dart` (new), `test/mining/presentation/mining_shell_test.dart`.

- [ ] Make `_groupThousands` in `mining_content.dart` public (for example `groupMiningThousands`) for the editor's exact value.
- [ ] Lift the offline-return sheet's private `_resourceIcon` into a shared `MiningResourceIcon(resource, content, size)` in `mining_visuals.dart`, keeping the `offline-resource-*` key at its call site. Use it in both sheets.
- [ ] Add `StockpileSheetView.from(state, content, isBusy)` in `mining_stockpile.dart`:
  - `sale` (a `MiningSaleAffordance`).
  - `rows`: resource, name, held, keep, unit price and bar fraction.
  - `undiscoveredCount`.
- [ ] Add a `StockpileSheet` widget that follows the design's frame C section:
  - Sell card: box icon, kept tiles with `Tooltip(triggerMode: tap)`, and a compact gold coin `+X` pill that calls `onSell`.
  - `HELD` and `KEEP` headers, with the box icon on KEEP.
  - Rows. Tapping one opens it, and only one is open at a time.
  - The open row shows the price chip, the exact grouped threshold (also in its semantics label), and the editor (`−`, `0`, `500`, `1K`, `5K`, `ALL`, `+`, step 100, ALL rules), which calls `onSetKeep(resource, keep)`. The closed row keeps the compact `formatMiningCash` value.
  - A dashed `? +N` row.
  - Every icon has a semantics label, each control is at least 44dp, and the list scrolls when it overflows.
- [ ] Navigation:
  - Add `MiningNavigationDestination.stockpile` between `technology` and `stellarMap`, with icon `Icons.inventory_2_outlined` and label `Stockpile`.
  - Add the case to the shell's `_handleNavigation` switch, and add `openStockpile()` to the shell and to `MiningShellHandles`, beside `openTechnology()` and `openSettings()`. It mirrors `openTechnology()` through `_showMiningSceneSheet`:
    - `onSell: () => _sellCargo(initiatingRoute: ModalRoute.of(context))`.
    - `onSetKeep` runs `_runSheetAction(() => _controller.setKeepThreshold(...), successMessage: null, sound: GameSound.tap, initiatingRoute: ModalRoute.of(context))`.
- [ ] Widget tests:
  - The sheet at 360×640 and at 874×402 has no overflow, and every row and control is reachable.
  - Quick values and steps call `onSetKeep` with the right values (100 steps, floor at 0, ALL disables `+`, `−` from ALL gives the held amount rounded down to 100).
  - The price shows only on the open row.
  - With 1,000,500 held and keep ALL: `−` sets 1,000,500, then `−` again sets 1,000,400, and the open editor and its semantics read `1,000,500` and then `1,000,400`, while the closed row reads `1.00M` both times.
  - The Sell pill shows `+revenue` and the kept tiles, and is disabled when the plan is empty.
- [ ] Shell tests:
  - Open Stockpile from the navigation, set a keep, Sell from the sheet, then assert the held amount, the cash and the persisted save.
  - A failed save on Sell and on a keep edit from the sheet pops the sheet and shows the failure message.
  - Add `stockpile` to `expectDestinationReached`'s exhaustive switch (around line 535) and to the loop's sheet special case that closes Technology and Settings (around line 3395), closing it with `Close Stockpile`.
- [ ] Navigation test: there are five destinations in mockup order.

## 6. Goldens, documentation and full gates

- [ ] Audit `test/mining/presentation/visual_parity_golden_test.dart`. All eight active frames render the navigation, so all eight change, and only in the navigation row (the fifth hex). The two landscape frames (`mine_site_874x402.png`, `exhaustion_e_landscape_874x402.png`) fit five 48dp hexes into the 252dp compact toolbar with about 2.4dp between them: check that the hexes do not touch. On the canonical Linux x64 runner with pinned Flutter 3.47.4:
  - Regenerate only those frames with `--update-goldens --plain-name <test>`.
  - Confirm each pixel diff is confined to the navigation row.
  - Re-run them without update.
  - Every other baseline must stay byte-identical. Do not regenerate on macOS or arm64.
- [ ] Update `CLAUDE.md` in place:
  - Add `stockpile` to the root keys, with its shape (`held`, `keep`, null is ALL, undiscovered resources stay pristine).
  - Amend the "no speculative processing/sink/currency layer" line: the stockpile is the approved material store, and no other may be added.
  - Add `setKeepThreshold` to the controller mutation list.
  - Rewrite the sale paragraph around `MiningSalePlan`: keep from stock first, then cargo in authored order; per-planet floors plus one stock floor; threshold 0 equals the old sale.
  - The price is on the resource (`saleValuePerUnit(ResourceType)`, with `cargoValue` delegating).
  - Add Stockpile to the presentation surfaces as the fifth navigation destination.
  - Relaunch empties the stockpile.
- [ ] Run the unchanged journey with `flutter test test/integration/merge_mining_journey_test.dart`. Every keep stays at 0, so the frozen numbers (104.22h, 312.22h, 0.750, 0.712) cannot move. Any drift blocks completion. The journey file must have no diff.
- [ ] Run every `CLAUDE.md` gate on the pinned Flutter 3.47.4. Report any gate that could not run on this host instead of marking it passed.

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

### End-to-end and visual acceptance (agent-run via MCP)

The change is shared Flutter code with no platform-specific path, so one platform is enough: the production web build in Chrome.

- [ ] Setup:
  - Run `flutter build web` and serve `build/web` locally.
  - Drive it with the Playwright MCP. Chrome DevTools MCP is an acceptable equivalent.
  - Use a 390×844 viewport, which matches the mockup's 2× PNG.
  - Turn on Flutter web semantics and read values from the semantics nodes.
  - Use only the normal UI: no controller JavaScript, no seeded save, no test-only hook.
- [ ] Stable cargo: exact comparisons need cargo that is not changing.
  - A starter T1 dries its pocket in exactly 60 s, leaving 7.5 Gold that stays put until the two-hour refill. Two rigs on two pockets make one stable batch of 15 Gold.
  - For each batch below, place or move both rigs onto two fresh Landing Basin pockets through the UI (a long-press drag moves a placed rig, as in HPA-1185's run), wait at least 60 s, and confirm that the cargo gauge has stopped changing.
  - The six pockets cover the three batches. The preview-against-tap-time boundary is covered by the fixed-clock controller test, not in the browser.
- [ ] Fresh save: deploy the two starter T1 rigs on two Landing Basin pockets and wait for batch 1.
- [ ] **Threshold 0:** open Stockpile from the fifth navigation hex. Assert one Gold row with keep `0`, a dashed `? +14` row, and a Sell pill whose `+X` equals the Site Deck Sell value. Tap the pill, then assert that cash rose by X (60 for 15 Gold at 4) and Gold's held amount is `0`.
- [ ] **Keep N:** open the Gold row and tap `500`. Assert that the price chip shows only on that row. Move both rigs to fresh pockets and wait for batch 2. Assert that the Sell card shows a Gold tile and that tapping the tile shows `15`. Tap Sell, then assert that the held amount is `15`, that no cash was paid, and that the message reads `Kept in stockpile.`
- [ ] **Persist:** reload the page, reopen Stockpile and assert the same held amount and keep `500`.
- [ ] **Lower:** with no cargo, set keep to `0`. Assert that the Sell card shows no Gold tile (liquidation keeps nothing), that the pill is enabled with `+60`, and that its label reads `Sell for 60 cash, 15 Gold from stock.` Tap Sell, then assert that the held amount is `0` and that cash rose by 60.
- [ ] **ALL:** set `ALL`, move both rigs to the last two fresh pockets and wait for batch 3. Tap Sell, then assert that the held amount is `15` and that no cash was paid (15 Gold is whole, so no fraction is sold).
- [ ] **Mockup parity (frame C):**
  - Capture the sheet at 390×844 with the Gold row open and compare it with the Linear PNG.
  - Pass when the layout and structure match: the Sell card (box, kept tiles, gold coin pill at the right), the `HELD` and `KEEP` headers with the box icon, rows with icon, name, held amount, bar and a cyan KEEP pill, the open row with the price chip and the `− 0 500 1K 5K ALL +` editor, and the dashed `? +N` row.
  - In portrait the sheet uses the existing sheet chrome (the scene's box hex tab and close button) and covers the bottom navigation, as Technology and Settings do. Frame C draws the navigation under the sheet; that difference is expected. Check the five-hex navigation with the box selected on the landscape screenshot below.
  - These are not requirements: element tiles (today's icons are used), the Lunar Lander card (HPA-968), the resource count and the exact numbers.
- [ ] **Small and landscape:** capture screenshots at 360×640 and 874×402. Assert no overflow stripes, that every row is reachable by scrolling, and that the editor is fully visible on the open row. At 874×402, also assert the compact five-hex navigation with the box selected.
- [ ] Record pass or fail and attach the screenshots to the PR or Linear. Do not commit screenshots.
- [ ] The automated tests cover these cases, so the browser does not repeat them: the exact floor arithmetic, the preview-against-tap-time boundary, the offline-return footer, Relaunch, old-save reset, invalid saves, the busy guard and reduced motion. There are no human acceptance steps.

## Done when

Every Linear acceptance criterion is met by the automated tests and the MCP run above, all gates pass, and the journey file is unchanged and passes with its frozen numbers. The diff touches only the content price, `MiningSave` and the repository, the new stockpile file, the controller, the sale affordance and its four Sell surfaces, the sheet, navigation and the shell, tests, the eight navigation goldens and `CLAUDE.md`/docs. There is no spending, migration, cap, per-body stock or economy change, and this is one PR.
