# HPA-962 — Survey a site, then build it: implementation plan

**Design:** [Survey a site, then build it](../specs/2026-12-21-hpa-962-survey-then-build-design.md)  
**Linear:** [HPA-962](https://linear.app/cwchanap/issue/HPA-962/mining-sites-survey-a-site-then-build-it)  
**Branch:** `jack65786656/hpa-962-mining-sites-survey-a-site-then-build`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. There is no art, sound or follow-up PR. This commit is planning only, so no gate below has run yet.

## Order

Task 1 is one compiling foundation slice, and it lands as one green commit. `unlockCost`, `SiteProgress.unlocked` and `unlockSite` are reached from almost every mining file:
- `mining_save_repository.dart` → `mining_stockpile.dart` → `site_deck_view.dart`;
- the simulation, the shell and the journey.

Removing any one of them breaks compilation everywhere until every consumer is switched, so no smaller slice compiles. Inside task 1, write each sub-step's tests first. They run once the slice compiles.

The slice also switches the Site Deck cards and the shell to their **final** view-model API (1f), so no interim API survives it. Task 2 is then purely the visual redesign and task 3 the docs and gates. Each starts from a green tree, runs test-first and lands green.

## 1. Foundation: prices, stage, save, mutations and every consumer

**1a. Prices and gate copy.** Files: `lib/mining/mining_content.dart`, `lib/mining/mining_progression_views.dart`, `lib/mining/presentation/technology_sheet.dart`, `test/mining/mining_content_test.dart`, `test/mining/mining_progression_views_test.dart`, `test/mining/presentation/technology_sheet_test.dart`.

- [ ] Replace `MiningSiteDefinition.unlockCost` with `surveyCost` and `buildCost`, using the spec's price table (starters `0/0`, Carbon Ridge `40/210`).
- [ ] `_technologyGateTarget` owns the verb:
  - Rename `technologyGateUnlockLabel` to `technologyGateLabel`. It returns `Unlock <planet>` or `Build <site>`.
  - `technologyGateUnlockMessage` returns `Unlock <planet> first.` or `Build the <site> site first.`.
  - Rename `TechnologyTrackView.gateUnlockLabel` to `gateLabel`.
  - `technology_sheet.dart:330` renders `track.gateLabel!` without the `Unlock ` prefix.
- [ ] Tests:
  - For each of the 15 sites, `surveyCost + buildCost` equals a hard-coded copy of today's unlock table: 0, 250, 700, 0, 250,000, 650,000, 0, 6,000,000, 15,000,000, 0, 18,000,000, 45,000,000, 0, 55,000,000, 135,000,000.
  - Each non-starter survey price is 15% of that table rounded to one significant figure.
  - Technology sheet assertions:
    - `Unlock Landing Basin` becomes `Build Landing Basin` (around lines 180, 262, 695, 745 and 775).
    - `Unlock Lunar Frontier` stays (around line 147).
    - The fixture's `disabledReason` (line 48) becomes `Build the Landing Basin site first.`.

**1b. Stage in state and save.** Files: `lib/mining/mining_state.dart`, `lib/mining/mining_save_repository.dart`, `test/mining/mining_state_test.dart`, `test/mining/mining_save_repository_test.dart`.

- [ ] Add `enum MiningSiteStage { prospect, surveyed, built }`. Replace `SiteProgress.unlocked` with `stage` and add `bool get isBuilt`.
  - Thread it through the factory, the private constructor, `copyWith`, `toJson` (`'stage': stage.name`), `==`, `hashCode` and `_copySites`.
  - In `MiningSave.initial`, Landing Basin is `built` and every other site is `prospect`.
- [ ] Repository:
  - The exact site keys become `stage, commissioned, storedAmount, rigPlacements, mines, accrualRemainders`, with matching error text.
  - Decode `stage` strictly: a string that names a `MiningSiteStage`, else `FormatException`.
  - Every `unlocked` check becomes `isBuilt`:
    - remainders only on a built site of an unlocked planet;
    - `mustBePristine` and the "must be pristine" check for a non-built site;
    - every site on a locked planet is `prospect`;
    - the starter site of an unlocked planet is `built`;
    - commissioned requires built.
  - The `requiredSite` check covers `surveyed` as well as `built`.
- [ ] Tests:
  - Update the exact site-key sets.
  - Round-trip one save that has a prospect, a surveyed and a built site.
  - **Each invalid document must fail for the reason it names, not at the exact-key check.**
    - Build each one from `_rawDocument` (test lines 119–123), which has every key. Change only the field under test, and use the `stage` key.
    - The old `unlocked` key appears only in the legacy-save case.
    - Rewrite the fixtures that set a quoted `'unlocked'`: the `..['unlocked'] =` helpers around lines 2134 and 2505, and the hand-written site maps around 2440–2458. The site maps also omit `mines` and `accrualRemainders`, so they currently fail at the key check, not at the rule they target.
  - These each clean-reset with the recovered flag:
    - the old `unlocked` key on otherwise current JSON;
    - an unknown `stage` string;
    - a non-string `stage`;
    - a surveyed site with rigs or cargo;
    - a `surveyed` site on a locked planet;
    - a commissioned site that is not built;
    - **prerequisite:** Granite Crater `surveyed`, and separately `built`, while Carbon Ridge is still `prospect`.
  - Positive control for the prerequisite rule: the same two Granite documents with Carbon Ridge `built` load without the recovered flag.

**1c. Survey and build mutations.** Files: `lib/mining/mining_controller.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Delete `unlockSite`. Add `surveySite(id)` and `buildSite(id)` as in the spec's mutation table, sharing one private helper that does the following, in the shape `unlockSite` has today:
  - accrue;
  - run the active-planet check;
  - run a step-specific guard;
  - charge the cost;
  - set the stage;
  - `repository.save`.
- [ ] `unlockPlanet` sets the starter site to `built`. `purchaseTechnology` and the site guards in `deployRig`, `moveRig` and `mergePlacedRigs` read `isBuilt`.
- [ ] Tests:
  - Replace `unlockSite enforces active planet, prerequisite, Surveying, and cash` (around line 1103) with two tests:
    - survey enforces active planet, previous site built, Surveying and cash, then charges 40 and leaves the site `surveyed` and not deployable;
    - build rejects a prospect, charges 210, makes the site `built` and deployable, and rejects a second build.
  - **A queued repeat survey is rejected inside the queue:**
    - Use 300 cash and `DelayedMiningSaveRepository` (test lines 48–62).
    - Start the first Carbon Ridge survey and wait for `saveStarted`.
    - Queue a second `surveySite(carbonRidge)`, then complete `allowFirstSave`.
    - Expect `saveCount == 1`, 260 cash and `surveyed`. The second result fails with `Site already surveyed.`.
  - **An unaffordable build writes nothing:**
    - Use `CountingMiningSaveRepository` (test lines 94–102).
    - Survey Carbon Ridge, then set cash to 209.
    - `buildSite` fails with `Not enough cash.`.
    - `saveCount` does not change, and the stage and cash are unchanged.
  - With a real repository, survey, reload, build and reload, and assert the stage and cash each time.
  - Survey on another planet's site fails without writing.
  - A technology purchase gated on Carbon Ridge fails while it is only `surveyed` (`Build the Carbon Ridge site first.`) and succeeds once it is built.

**1d. Readers switch to Built.** Files: `lib/mining/mining_simulation.dart`, `lib/mining/site_mining_layout.dart`, `lib/mining/mine_site_view.dart`, `lib/mining/mining_progression_views.dart`, `lib/mining/mining_stockpile.dart`, `lib/mining/presentation/offline_return_sheet.dart`, `lib/mining/presentation/stellar_map_screen.dart` (only if it reads the renamed field), and their tests.

- [ ] Replace each `progress.unlocked` with `progress.isBuilt`. Rename `SiteMiningLayout`'s `unlocked:` parameter to `built:`, and `StellarMapSiteIndicatorView.isUnlocked` to `isBuilt`.
- [ ] Add one test per reader that a `surveyed` site behaves as today's locked site:
  - the simulation accrues nothing on it;
  - `discoveredResources` excludes its resource;
  - offline return counts only built sites in `N OF 3 SITES`;
  - the technology view's gate stays unsatisfied.

**1e. Next-goal strip.** Files: `lib/mining/next_goal_view.dart`, `lib/mining/presentation/mining_next_goal_strip.dart` (only if it switches on the kind), `test/mining/next_goal_view_test.dart`, `test/mining/presentation/mining_next_goal_strip_test.dart`.

- [ ] Replace `MiningGoalKind.unlockSite` with `surveySite` and `buildSite`. Check the stage in the spec's order: built → Motherlode; **surveyed → `Build <site>` at `buildCost`, before the Surveying check**; Surveying unmet → research; prospect → `Survey <site>` at `surveyCost`. The `_surveying` fallback uses the same step goal.
- [ ] Tests:
  - Rewrite every `MiningGoalKind.unlockSite` expectation (the `unlock site` group around lines 922–967, and those around 1192–1233 and 1380–1396) as `surveySite` or `buildSite`.
  - The group's fixtures were tuned to the 250 unlock price:
    - `landingOnly(100)` was short of cash; it is now ready for the 40 survey.
    - Its sell variants (`sellableValue: 150` / `149`) must be re-tuned around 40. For example, `landingOnly(20)` with `sellableValue: 20` gives ready-by-sale and `19` gives short.
  - Add one case on a hand-built save: a surveyed Titanium Highlands at Surveying 3 (it requires 4) still yields `Build Titanium Highlands` at cost 210,000, not a research goal.
  - Update the strip fixture's kind.

**1f. Site Deck view model and live card bindings.** Files: `lib/mining/site_deck_view.dart`, `lib/mining/presentation/site_deck_screen.dart`, `lib/mining/presentation/mining_shell.dart`, `test/mining/site_deck_view_test.dart`, `test/mining/presentation/site_deck_screen_test.dart`, `test/mining/presentation/mining_shell_test.dart`, `test/mining/presentation/visual_parity_golden_test.dart`.

The view model reaches its final API here, and today's widgets read it. Task 2 changes only how the cards look.
- [ ] In `MiningSiteCardView`, replace `isUnlocked`, `canUnlock`, `unlockCost` and `unlockDisabledReason` with the spec's fields:
  - `stage`, `isBuilt`, `stepCost`;
  - `canStep` and `stepBlockedReason`;
  - `waitsForSite` and `waitsForSurveyingLevel`;
  - `revealedYield` and `unitSaleValue`.

  Keep `canEnter`. Do not add a step enum.
- [ ] Derive the reason in this order: busy, then previous site, then Surveying, then cash. Set the one active gate field from the first failing gate among previous site and Surveying.
- [ ] Rebind every widget read of a removed field to the new one, in both orientations: `site_deck_screen.dart` around lines 383, 401, 478, 532, 578, 604, 623, 652, 782, 1364–1370, 1446, 1467, 1523, 1579, 1600 and 1615.
  - Today's unlock buttons keep their look. They show `stepCost`, are enabled by `canStep`, and call `onSurveySite` or `onBuildSite` by `stage`.
  - `_LockedSite`'s prerequisite line reads `stepBlockedReason` when `waitsForSite` is set.
- [ ] Replace `SiteDeckScreen.onUnlockSite` with `onSurveySite` and `onBuildSite`. In the shell, replace `_unlockSite` with `_surveySite` and `_buildSite` (`_runSheetAction`, `Site surveyed.` / `Site built.`, `GameSound.upgrade`). Rename every `onUnlockSite:` argument in the tests and the golden harness.
- [ ] View-model tests on a fresh save with 100 cash:
  - Carbon Ridge is a `prospect` with cost 40, `canStep`, a null yield and a sale value of 3.
  - Granite Crater has cost 100, `waitsForSite == carbonRidge`, a null `waitsForSurveyingLevel`, the reason `Build Carbon Ridge first.` and `canStep == false`.
  - After surveying Carbon Ridge, it is `surveyed` with cost 210, yield 0.75, the reason `Need 210 cash.` and no gate field set.
  - **Helium Mare** on a fresh Lunar Frontier at Surveying 3:
    - `waitsForSite == titaniumHighlands`;
    - `waitsForSurveyingLevel == null`;
    - the reason `Build Titanium Highlands first.`.
  - **Titanium Highlands** at Surveying 3: `waitsForSurveyingLevel == 4` and `waitsForSite == null`.
  - Busy: every non-built card has `canStep == false` with `Finishing previous action…`. A built card has no reason, and `canEnter` is unchanged.
  - With `relaunchCount: 1`, Coal's sale value is 4.5.
- [ ] Update the expectations tied to the old 250 price:
  - `site_deck_view_test.dart:109` (`Need 250 cash.`): Carbon Ridge's reason is now about its 40 survey.
  - `site_deck_screen_test.dart:1176` (`find.text('250')`): now `40`.
  - `site_deck_screen_test.dart:2072–2078`: at 100 cash the strip now reads `Survey Carbon Ridge` and is ready. If the test is about the cash-progress pair, lower the fixture's cash below 40 and expect `<cash> / 40`.
- [ ] Rewrite the shell test at `mining_shell_test.dart:4413–4426` as two taps through the existing key:
  - Tap Carbon Ridge's button. It is `surveyed` and cash is 260.
  - Tap it again. It is `built` and cash is 50, the same end state as today's single unlock.
- [ ] Golden G (`exhaustion_g_site_deck_430x932.png`) shows Carbon Ridge's price, which changes here. Regenerate that frame alone in this commit on the canonical Linux x64 runner, following the golden rules in task 3.

**1g. Journey.** File: `test/integration/merge_mining_journey_test.dart`.

- [ ] The entry target's cost becomes `site.surveyCost + site.buildCost + …` (around line 400). `_enterSite` calls `surveySite` and then `buildSite` at the same instant, and keeps one `purchases` entry per site entry so purchase counts do not move.
- [ ] No other line changes beyond the fixture rewrite in 1h.

**1h. Fixture rewrite and the green gate for the slice.**

- [ ] Rewrite every test mechanically: `unlocked: true` → `stage: MiningSiteStage.built`, `unlocked: false` → `stage: MiningSiteStage.prospect`, `.unlocked` → `.isBuilt`. Hand-fix the expression forms, such as `unlocked: id == …`. Find them with `rg -l 'unlocked:' test`, and leave `unlockedPlanetIds` alone. Raw JSON fixtures with a quoted `'unlocked'` key follow 1b, not this rewrite.
- [ ] `rg -n "\.unlocked\b|unlocked:|'unlocked'|isUnlocked|canUnlock|unlockCost|unlockDisabledReason|unlockSite\b|onUnlockSite|site-card-\w+-unlock" lib test` returns only:
  - the one legacy-save case in `mining_save_repository_test.dart`;
  - the `site-card-<id>-unlock` keys that today's buttons keep until task 2.

  Only `unlockedPlanetIds`, `unlockPlanet` and the planet's own `unlock*` fields remain otherwise.
- [ ] Run `flutter analyze --fatal-infos` and `flutter test` until both are green.
- [ ] Run the journey and confirm the frozen numbers are unchanged: run1 Io at 104.22h (2h visits) and 312.22h (6h visits), second-run ratios 0.750 and 0.712. Any drift blocks the commit.
- [ ] Commit the slice.

## 2. Site Deck cards (frame D)

Files: `lib/mining/presentation/site_deck_screen.dart`, `test/mining/presentation/site_deck_screen_test.dart`, `test/mining/presentation/mining_shell_test.dart`.

- [ ] Add one private `_SiteStepRow` (yield chip, sale chip, compact step pill) and use it in both `_PrototypeSiteCard` (portrait) and `_SiteCard` (landscape).
  - Delete `_LockedSite`, `_AvailableSiteMetrics`, both `…-unlock` buttons and the landscape non-built status text.
  - Drop the landscape state chip for non-built cards.
  - Formatters:
    - yield `toStringAsFixed(2)` and `/s`;
    - sale `formatMiningUnits(v, hpPrecision: true)`;
    - pill price `formatMiningCompact`;
    - semantics and tooltips `formatMiningCash`.
  - Icons, tooltips, keys and the single-blocker pill follow the spec.
  - Chips keep their intrinsic width. The pill is `Flexible`, at least 44dp tall, and its text has `maxLines: 1` and an ellipsis. Reuse the Stockpile Sell pill's `Tooltip` → `Semantics(button)` → `InkWell` structure.
- [ ] Portrait non-built layout, as in the spec:
  - Drop the top resource pill and show the resource name under the title.
  - Title, resource and row form one padded `Column` in `ConstrainedBox(minHeight: height)`, with the art and gradient in `Positioned.fill`.
  - Built cards keep today's fixed-height `Stack`.
- [ ] `_siteCardLabel` replaces only `LOCKED` with `PROSPECT` or `SURVEYED`. `AVAILABLE`, `IDLE`, `OPERATIONAL` and `FULL` stay. Update the existing `AVAILABLE` assertions (around lines 461 and 905) only if their fixture now builds a non-built card.
- [ ] Tests:
  - Portrait 430×932, 390×844 and 360×640, and landscape 874×402: each non-built card shows the right pill icon and text, and nothing overflows.
  - **Card index 2 (104dp) does not overlap:**
    - On a fresh save, Granite Crater's title, resource line and `_SiteStepRow` rects do not intersect, at text scale 1.0 and 1.3.
    - The card's rect contains all three.
    - Follow the existing overlap test around `site_deck_screen_test.dart:511–530`.
  - **Narrow late game, 360×640:**
    - Lunar Frontier active at Surveying 3: Helium Mare's pill shows padlock, tools and an ellipsized `Titanium Highlands`, with no overflow.
    - Io Frontier at `relaunchCount: 1`: Osmium Caldera's chips (`+1,575`) and pill (`115.00M` once surveyed) fit, with no overflow.
  - The pill is at least 44dp tall and right of both chips.
  - Tapping the survey pill calls `onSurveySite(carbonRidge)`, and tapping the build pill calls `onBuildSite`. A disabled pill does not call back.
  - A chip tap shows its bubble text.
  - The semantics labels read `Survey for 40`, `Build for 210`, `Survey for 40,000` (unlike the pill's `40K`) and `Build Carbon Ridge first.`.
  - Shell test: point the two-tap test from 1f at the new `site-card-carbonRidge-survey` and `-build` keys. Then tap play, and the Mine Site opens through the existing enter path.
- [ ] Golden G changes again here, in the same two non-built cards. Regenerate it in this commit under the golden rules below.

## 3. Documentation and full gates

- [ ] **Golden rules** (used by 1f and task 2). Golden `G: Site Deck dry/idle warning` (`exhaustion_g_site_deck_430x932.png`) renders Carbon Ridge and Granite Crater as non-built cards. It is the only frame this ticket changes. On the canonical Linux x64 runner with pinned Flutter 3.47.4:
  - Regenerate only that frame with `--update-goldens --plain-name 'G: Site Deck dry/idle warning'`.
  - Confirm that the pixel diff is confined to the two non-built cards.
  - Re-run it without update.
  - Every other baseline stays byte-identical. Do not regenerate on macOS or arm64.
  - In this task, re-run the whole golden file without update on that runner.
- [ ] Update `CLAUDE.md` in place:
  - the site keys (`stage` replaces `unlocked`, with its three values);
  - the mutation list (`surveySite` and `buildSite` replace unlock);
  - "Technology purchases require the gate site's unlocked flag" now reads "Built stage", and the gate label reads `Build <site>`;
  - the survey/build price rule in Economy and progression;
  - the locked-site pristine rules now read non-built.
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
  - Turn on Flutter web semantics and act on semantics nodes by their accessible names.
- [ ] **Fresh prospect:**
  - Clear site storage and start a new game.
  - Carbon Ridge's pill reads `Survey for 40`.
  - Granite Crater's pill is disabled and reads `Build Carbon Ridge first.`.
  - Both yield chips show `?`.
  - Coal's sale chip shows `+3` and Stone's shows `+5`.
- [ ] **Survey:**
  - Click `Survey for 40`.
  - Cash drops from 100 to 60.
  - Carbon Ridge shows yield `0.75/s` and a build pill whose label is `Need 210 cash.`.
- [ ] **Persist:**
  - Reload the page.
  - Carbon Ridge is still surveyed and cash is still 60.
- [ ] **Mockup parity (frame D):** do this now, while Landing Basin is built, Carbon Ridge is surveyed and Granite Crater is a gated prospect.
  - Capture the Site Deck at 390×844 and compare it with the Linear PNG.
  - Pass when, on each non-built card, the structure matches:
    - the name, with the resource underneath;
    - the yield chip and the coin `+N` chip on the left;
    - one compact pill at the right end of the same row: tools and price, or padlock, tools and `Carbon Ridge`;
    - no state chip and no helper sentence;
    - Granite Crater's content sits inside its card, with no overlap.
  - These are not requirements:
    - the built card's art frame, which stays as today;
    - the yield glyph (`speed_rounded` replaces the pickaxe);
    - the exact numbers;
    - the HUD.
- [ ] **Small and landscape:**
  - Capture 360×640 and 874×402 in the same state.
  - Assert no overflow stripes and that both chips and the pill are fully visible on every non-built card.
- [ ] **Technology gate, then Build.** A fresh save's level-0 gates all name the already-built Landing Basin, so the changed label shows only after one purchase.
  - Find the mining save key in `localStorage`, set `cash` to 610 in its JSON and reload. This is the only allowed seeding, and only for cash.
  - Open Technology and buy Extraction 1 for 300. Cash is now 310.
  - Extraction's next level is gated on Carbon Ridge, which is only surveyed. Assert that it reads `Build Carbon Ridge` and that no track reads `Unlock Carbon Ridge`.
  - Close the sheet and click `Build for 210`. Cash drops to exactly 100, and Carbon Ridge shows the play button.
  - Reopen Technology. Extraction's gate is satisfied (check icon and `Carbon Ridge`).
  - On the Site Deck, Granite Crater's pill now reads `Survey for 100` and is enabled by the remaining 100.
  - Enter Carbon Ridge's Mine Site with play.
- [ ] **Old save:**
  - Rewrite the stored JSON's Carbon Ridge `stage` key back to `unlocked: true` and reload.
  - The game restarts fresh: 100 cash, Carbon Ridge is a prospect.
- [ ] Record pass or fail and attach the screenshots to the PR or Linear. Do not commit screenshots.
- [ ] The automated tests cover these cases, so the browser does not repeat them:
  - every gate order and failure message;
  - the single-blocker precedence (Helium Mare);
  - the price table;
  - the Lunar and Io narrow layouts;
  - the next-goal copy;
  - invalid saves;
  - relaunch;
  - the journey.

There are no human acceptance steps.

## Done when

- Every Linear acceptance criterion is met by the automated tests and the MCP run above.
- All gates pass.
- The journey passes with its frozen numbers.
- The diff touches only:
  - site prices and gate copy;
  - `SiteProgress` and the repository;
  - the controller;
  - the stage readers;
  - the Site Deck view and screen;
  - the Technology sheet label;
  - the shell wiring;
  - the next-goal view;
  - tests;
  - one golden;
  - `CLAUDE.md` and docs.
- There is no migration, timer, new art, new save key beyond `stage`, or second way to open a site.
- This is one PR.
