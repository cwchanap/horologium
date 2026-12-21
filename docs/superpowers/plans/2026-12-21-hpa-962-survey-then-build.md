# HPA-962 — Survey a site, then build it: implementation plan

**Design:** [Survey a site, then build it](../specs/2026-12-21-hpa-962-survey-then-build-design.md)  
**Linear:** [HPA-962](https://linear.app/cwchanap/issue/HPA-962/mining-sites-survey-a-site-then-build-it)  
**Branch:** `jack65786656/hpa-962-mining-sites-survey-a-site-then-build`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. There is no art, sound or follow-up PR. This commit is planning only, so no gate below has run yet.

Work test-first in every task: write the failing test, watch it fail, then implement. Tasks 2 to 4 rename a field that about 400 test lines construct (`unlocked: true/false`), so the tree does not compile between them. Land them as one commit, or keep each commit compiling with a temporary `unlocked` getter that is deleted in task 4.

## 1. Survey and build prices

Files: `lib/mining/mining_content.dart`, `test/mining/mining_content_test.dart`.

- [ ] Replace `MiningSiteDefinition.unlockCost` with `surveyCost` and `buildCost`. Author the values from the spec's price table, so starters are `0/0` and Carbon Ridge is `40/210`.
- [ ] Change `technologyGateUnlockMessage`'s site branch to `Build the ${label} site first.` and keep the planet branch.
- [ ] Tests:
  - For each of the 15 sites, `surveyCost + buildCost` equals a hard-coded copy of today's `unlockCost` table (0, 250, 700, 0, 250,000, 650,000, 0, 6,000,000, 15,000,000, 0, 18,000,000, 45,000,000, 0, 55,000,000, 135,000,000).
  - Each non-starter survey price is 15% of that table rounded to one significant figure.
  - Update the gate-message expectation.

## 2. Stage in state and save

Files: `lib/mining/mining_state.dart`, `lib/mining/mining_save_repository.dart`, `test/mining/mining_state_test.dart`, `test/mining/mining_save_repository_test.dart`.

- [ ] Add `enum MiningSiteStage { prospect, surveyed, built }`. Replace `SiteProgress.unlocked` with `stage` and add `bool get isBuilt`.
  - Thread it through the factory, the private constructor, `copyWith`, `toJson` (`'stage': stage.name`), `==`, `hashCode` and `_copySites`.
  - In `MiningSave.initial`, Landing Basin is `built` and every other site is `prospect`.
- [ ] Repository:
  - The exact site keys become `stage, commissioned, storedAmount, rigPlacements, mines, accrualRemainders`, with matching error text.
  - Decode `stage` strictly: a string that names a `MiningSiteStage`, else `FormatException`.
  - Every `unlocked` check becomes `isBuilt` / `stage == built`:
    - remainders only on a built site of an unlocked planet;
    - `mustBePristine` for a non-built site;
    - "must be pristine" for a non-built site;
    - every site on a locked planet is `prospect`;
    - the starter site of an unlocked planet is `built`;
    - commissioned requires built.
  - The `requiredSite` check now covers `surveyed` as well as `built`.
- [ ] Tests:
  - Update the exact site-key set asserted in both test files.
  - Round-trip one save that has a prospect, a surveyed and a built site.
  - These each clean-reset with the recovered flag:
    - a save with the old `unlocked` key;
    - an unknown `stage` string;
    - a non-string `stage`;
    - a surveyed site with rigs or cargo;
    - a surveyed site whose previous site is not built;
    - a locked planet's site that is `surveyed`.
- [ ] Rewrite the test fixtures mechanically: `unlocked: true` → `stage: MiningSiteStage.built`, `unlocked: false` → `stage: MiningSiteStage.prospect`, `.unlocked` → `.isBuilt`. Hand-fix the few expression forms, such as `unlocked: id == …`. Use `rg -l 'unlocked:' test` to find them. Leave `unlockedPlanetIds` alone.

## 3. Survey and build mutations

Files: `lib/mining/mining_controller.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Delete `unlockSite`. Add `surveySite(id)` and `buildSite(id)` as in the spec's mutation table, built on one private helper that does the following, in the shape `unlockSite` has today:
  - accrue;
  - run the active-planet check;
  - run a step-specific guard;
  - charge the cost;
  - set the stage;
  - `repository.save`.
- [ ] `unlockPlanet` sets the starter site to `built`. `purchaseTechnology` and the rig guards (today lines 358, 418, 478) read `isBuilt`.
- [ ] Tests:
  - Rewrite `unlockSite enforces active planet, prerequisite, Surveying, and cash` (around line 1103) as two tests:
    - survey enforces active planet, previous site built, Surveying and cash, then charges 40 and leaves the site `surveyed` and not deployable;
    - build rejects a prospect, charges 210, makes the site `built` and deployable, and rejects a second build.
  - With a real repository, survey, reload, build and reload, and assert the stage and cash each time.
  - Survey on another planet's site fails without writing.
  - A technology purchase gated on Carbon Ridge fails while it is only `surveyed` (`Build the Carbon Ridge site first.`) and succeeds once it is built.

## 4. Readers switch to Built

Files: `lib/mining/mining_simulation.dart`, `lib/mining/site_mining_layout.dart`, `lib/mining/mine_site_view.dart`, `lib/mining/mining_progression_views.dart`, `lib/mining/mining_stockpile.dart`, `lib/mining/presentation/offline_return_sheet.dart`, `lib/mining/presentation/stellar_map_screen.dart` (only if it reads the renamed field), and their tests.

- [ ] Replace each `progress.unlocked` with `progress.isBuilt`. Rename `SiteMiningLayout`'s `unlocked:` parameter to `built:`, and `StellarMapSiteIndicatorView.isUnlocked` to `isBuilt`.
- [ ] Add one test per reader that a `surveyed` site behaves as today's locked site:
  - the simulation accrues nothing on it;
  - `discoveredResources` excludes its resource;
  - offline return counts only built sites in `N OF 3 SITES`;
  - the technology view's gate stays unsatisfied.
- [ ] `rg -n '\.unlocked\b|unlocked:' lib` returns nothing (only `unlockedPlanetIds` remains).

## 5. Site Deck view model

Files: `lib/mining/site_deck_view.dart`, `test/mining/site_deck_view_test.dart`.

- [ ] Add `enum MiningSiteStep { enter, survey, build }`.
- [ ] In `MiningSiteCardView`, replace `isUnlocked`, `canUnlock`, `unlockCost` and `unlockDisabledReason` with:
  - `stage`, `isBuilt`, `step` and `stepCost`;
  - `canStep` and `stepBlockedReason`;
  - `waitsForSite` and `waitsForSurveyingLevel`;
  - `revealedYield` and `unitSaleValue`.
- [ ] Derive the blocked reason in today's order: busy, then previous site not built, then Surveying, then cash. A built card has no blocker.
- [ ] `SiteMetrics.of` keeps `locked` for every non-built stage.
- [ ] Tests on a fresh save with 100 cash:
  - Carbon Ridge is `survey`, cost 40, can step, yield null, sale 3.
  - Granite Crater is `survey`, cost 100, waits for Carbon Ridge, with the reason `Build Carbon Ridge first.`.
  - After surveying Carbon Ridge, it is `build`, cost 210, yield 0.75, with the reason `Need 210 cash.`.
  - A Lunar prospect under Surveying 4 has `waitsForSurveyingLevel == 4`.
  - Busy blocks every step.
  - With `relaunchCount: 1`, the sale value is 4.5.

## 6. Site Deck cards (frame D)

Files: `lib/mining/presentation/site_deck_screen.dart`, `lib/mining/presentation/mining_shell.dart`, `test/mining/presentation/site_deck_screen_test.dart`, `test/mining/presentation/mining_shell_test.dart`.

- [ ] Add one private `_SiteStepRow` (yield chip, sale chip, compact step pill) and use it in both `_PrototypeSiteCard` (portrait) and `_SiteCard` (landscape).
  - Delete `_LockedSite`, `_AvailableSiteMetrics`, both `…-unlock` buttons and the landscape non-built status text.
  - Drop the landscape state chip for non-built cards.
  - Icons, tooltips, semantics and keys follow the spec.
  - The pill is at least 44dp tall, sized to its content and right-aligned in the row. Reuse the Stockpile Sell pill's `Tooltip` → `Semantics(button)` → `InkWell` structure.
- [ ] Replace `SiteDeckScreen.onUnlockSite` with `onSurveySite` and `onBuildSite`. In the shell, replace `_unlockSite` with `_surveySite` and `_buildSite` (`_runSheetAction`, `Site surveyed.` / `Site built.`, `GameSound.upgrade`).
- [ ] Tests:
  - Portrait 430×932, 390×844 and 360×640, and landscape 874×402. Each card shows the right pill icon and text and no overflow.
  - The pill is ≥ 44dp tall and right of both chips.
  - Tapping the survey pill calls `onSurveySite(carbonRidge)` and tapping the build pill calls `onBuildSite`.
  - A disabled pill does not call back.
  - A chip tap shows its bubble text.
  - The semantics labels read `Survey for 40`, `Build for 210` and `Build Carbon Ridge first.`.
  - Shell test: fresh save, tap survey, cash 100 → 60, and the card turns into the build pill; give cash, tap build, and the card turns into the play button. The Mine Site then opens through the existing enter path.
- [ ] Rename every `onUnlockSite:` argument in the tests and the golden harness.

## 7. Next-goal strip and copy

Files: `lib/mining/next_goal_view.dart`, `lib/mining/presentation/mining_next_goal_strip.dart` (only if it switches on the kind), `test/mining/next_goal_view_test.dart`, `test/mining/presentation/mining_next_goal_strip_test.dart`.

- [ ] Replace `MiningGoalKind.unlockSite` with `surveySite` and `buildSite`. The goal reads the site's stage: prospect → `Survey <site>` at `surveyCost`; surveyed → `Build <site>` at `buildCost`. Use the details from the spec. The `_surveying` fallback uses the same step goal.
- [ ] Tests: update the two `unlockSite` expectations (around lines 931 and 1380). Add one case where a surveyed Carbon Ridge yields `Build Carbon Ridge` with cost 210. Update the strip fixture kind.

## 8. Journey

File: `test/integration/merge_mining_journey_test.dart`.

- [ ] The entry target's cost becomes `site.surveyCost + site.buildCost + …` (around line 400). `_enterSite` calls `surveySite` and then `buildSite` at the same instant, and keeps one `purchases` entry per site entry so purchase counts do not move.
- [ ] Rewrite the fixture and the `.unlocked` reads mechanically, as in task 2.
- [ ] No other line changes. Run it and confirm the frozen numbers are unchanged: run1 Io at 104.22h (2h visits) and 312.22h (6h visits), second-run ratios 0.750 and 0.712. Any drift blocks completion.

## 9. Goldens, documentation and full gates

- [ ] Golden `G: Site Deck dry/idle warning` (`exhaustion_g_site_deck_430x932.png`) renders Carbon Ridge and Granite Crater as non-built cards, so it changes only inside those two cards. On the canonical Linux x64 runner with pinned Flutter 3.47.4:
  - Regenerate only that frame with `--update-goldens --plain-name 'G: Site Deck dry/idle warning'`.
  - Confirm that the pixel diff is confined to the two non-built cards.
  - Re-run it without update.
  - Every other baseline stays byte-identical. Do not regenerate on macOS or arm64.
- [ ] Update `CLAUDE.md` in place:
  - the site keys (`stage` replaces `unlocked`, with its three values);
  - the mutation list (`surveySite` and `buildSite` replace unlock);
  - "Technology purchases require the gate site's unlocked flag" now reads "Built stage";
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
- [ ] **Old save:**
  - Rewrite the stored JSON's Carbon Ridge `stage` key back to `unlocked: true` and reload.
  - The game restarts fresh: 100 cash, Carbon Ridge is a prospect.
- [ ] **Mockup parity (frame D):**
  - Capture the Site Deck at 390×844 with Landing Basin built, Carbon Ridge surveyed and Granite Crater a gated prospect, and compare it with the Linear PNG.
  - Pass when, on each non-built card, the structure matches: the name and resource; the yield chip and the coin `+N` chip on the left; one compact pill at the right end of the same row (tools and price, or padlock, tools and `Carbon Ridge`); and no state chip or helper sentence.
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
  - the price table;
  - the Surveying-locked card;
  - the next-goal copy;
  - the technology gate;
  - invalid saves;
  - relaunch;
  - the journey.

There are no human acceptance steps.

## Done when

- Every Linear acceptance criterion is met by the automated tests and the MCP run above.
- All gates pass.
- The journey passes with its frozen numbers.
- The diff touches only:
  - site prices;
  - `SiteProgress` and the repository;
  - the controller;
  - the stage readers;
  - the Site Deck view and screen;
  - the shell wiring;
  - the next-goal view;
  - tests;
  - one golden;
  - `CLAUDE.md` and docs.
- There is no migration, timer, new art, new save key beyond `stage`, or second way to open a site.
- This is one PR.
