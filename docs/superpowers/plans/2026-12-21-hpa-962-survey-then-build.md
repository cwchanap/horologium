# HPA-962 — Survey a site, then build it: implementation plan

**Design:** [Survey a site, then build it](../specs/2026-12-21-hpa-962-survey-then-build-design.md)  
**Linear:** [HPA-962](https://linear.app/cwchanap/issue/HPA-962/mining-sites-survey-a-site-then-build-it)  
**Branch:** `jack65786656/hpa-962-mining-sites-survey-a-site-then-build`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. There is no art, sound or follow-up PR. This commit is planning only, so no gate below has run yet.

## Order

Task 1 is one compiling foundation slice, and it lands as one green commit. `unlockCost`, `SiteProgress.unlocked` and `unlockSite` are reached from almost every mining file:
- `mining_save_repository.dart` → `mining_stockpile.dart` → `site_deck_view.dart`;
- the simulation, the shell and the journey.

Removing any one of them breaks compilation everywhere until every consumer is switched, so no smaller slice compiles. Inside task 1, write each sub-step's tests first. They run once the slice compiles. Tasks 2 to 4 then start from a green tree, and each runs test-first and lands green.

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
  - These each clean-reset with the recovered flag:
    - the old `unlocked` key;
    - an unknown `stage` string;
    - a non-string `stage`;
    - a surveyed site with rigs or cargo;
    - a surveyed site whose previous site is not built;
    - a `surveyed` site on a locked planet.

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

**1f. Minimal Site Deck and shell wiring.** Files: `lib/mining/site_deck_view.dart`, `lib/mining/presentation/site_deck_screen.dart`, `lib/mining/presentation/mining_shell.dart`, and the tests that construct them.

These are compile-level changes only. Task 2 adds the new fields and task 3 the new look.
- [ ] `site_deck_view.dart`:
  - Read `isBuilt`.
  - `unlockCost` becomes the current step's cost (`surveyCost` for a prospect, `buildCost` for a surveyed site).
  - `_unlockDisabledReason` checks the previous site and Surveying only for a prospect.
- [ ] Replace `SiteDeckScreen.onUnlockSite` with `onSurveySite` and `onBuildSite`. Today's unlock buttons call the one that matches the card's stage.
- [ ] In the shell, replace `_unlockSite` with `_surveySite` and `_buildSite` (`_runSheetAction`, `Site surveyed.` / `Site built.`, `GameSound.upgrade`).
- [ ] Rename every `onUnlockSite:` argument in the tests and in the golden harness.

**1g. Journey.** File: `test/integration/merge_mining_journey_test.dart`.

- [ ] The entry target's cost becomes `site.surveyCost + site.buildCost + …` (around line 400). `_enterSite` calls `surveySite` and then `buildSite` at the same instant, and keeps one `purchases` entry per site entry so purchase counts do not move.
- [ ] No other line changes beyond the fixture rewrite in 1h.

**1h. Fixture rewrite and the green gate for the slice.**

- [ ] Rewrite every test mechanically: `unlocked: true` → `stage: MiningSiteStage.built`, `unlocked: false` → `stage: MiningSiteStage.prospect`, `.unlocked` → `.isBuilt`. Hand-fix the expression forms, such as `unlocked: id == …`. Find them with `rg -l 'unlocked:' test`, and leave `unlockedPlanetIds` alone.
- [ ] `rg -n '\.unlocked\b|unlocked:|unlockCost|unlockSite\b' lib test` returns nothing. Only `unlockedPlanetIds`, `unlockPlanet` and the planet's own `unlock*` fields remain.
- [ ] Run `flutter analyze --fatal-infos` and `flutter test` until both are green.
- [ ] Run the journey and confirm the frozen numbers are unchanged: run1 Io at 104.22h (2h visits) and 312.22h (6h visits), second-run ratios 0.750 and 0.712. Any drift blocks the commit.
- [ ] Commit the slice.

## 2. Site Deck view model

Files: `lib/mining/site_deck_view.dart`, `test/mining/site_deck_view_test.dart`.

- [ ] Replace the interim fields `isUnlocked`, `canUnlock`, `unlockCost` and `unlockDisabledReason` with the spec's fields:
  - `stage`, `isBuilt`, `stepCost`;
  - `canStep` and `stepBlockedReason`;
  - `waitsForSite` and `waitsForSurveyingLevel`;
  - `revealedYield` and `unitSaleValue`.

  Keep `canEnter`. Do not add a step enum.
- [ ] Derive the reason in this order: busy, then previous site, then Surveying, then cash. Set the one active gate field from the first failing gate among previous site and Surveying.
- [ ] Tests on a fresh save with 100 cash:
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

## 3. Site Deck cards (frame D)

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
  - Shell test:
    - Fresh save: tap survey. Cash goes from 100 to 60, and the card shows the build pill.
    - Raise the cash and tap build. The card shows the play button, and the Mine Site opens through the existing enter path.

## 4. Goldens, documentation and full gates

- [ ] Golden `G: Site Deck dry/idle warning` (`exhaustion_g_site_deck_430x932.png`) renders Carbon Ridge and Granite Crater as non-built cards, so it changes only inside those two cards. On the canonical Linux x64 runner with pinned Flutter 3.47.4:
  - Regenerate only that frame with `--update-goldens --plain-name 'G: Site Deck dry/idle warning'`.
  - Confirm that the pixel diff is confined to the two non-built cards.
  - Re-run it without update.
  - Every other baseline stays byte-identical. Do not regenerate on macOS or arm64.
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
- [ ] **Build:**
  - To fund it, run the normal loop: deploy the starter rigs on Landing Basin and sell. Alternatively, find the mining save key in `localStorage` and raise `cash` in its JSON before a reload. This is the only allowed seeding, and only for cash.
  - Click `Build for 210`.
  - Cash drops by exactly 210.
  - Carbon Ridge shows the play button and enters its Mine Site.
  - Granite Crater's pill now reads `Survey for 100`.
- [ ] **Technology copy:**
  - Open Technology.
  - Any track gated on a non-built site reads `Build <site>`, and none reads `Unlock <site>`.
- [ ] **Old save:**
  - Rewrite the stored JSON's Carbon Ridge `stage` key back to `unlocked: true` and reload.
  - The game restarts fresh: 100 cash, Carbon Ridge is a prospect.
- [ ] **Mockup parity (frame D):**
  - Capture the Site Deck at 390×844 with Landing Basin built, Carbon Ridge surveyed and Granite Crater a gated prospect, and compare it with the Linear PNG.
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
  - Capture 360×640 and 874×402 with the same state.
  - Assert no overflow stripes and that both chips and the pill are fully visible on every non-built card.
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
