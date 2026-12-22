# HPA-967 — Sol system as a graph with body surveys: implementation plan

**Design:** [Sol system as a graph with body surveys](../specs/2026-12-22-hpa-967-sol-star-map-design.md)  
**Linear:** [HPA-967](https://linear.app/cwchanap/issue/HPA-967/star-map-sol-system-as-a-graph-with-body-surveys)  
**Branch:** `claude/project-thread-hfgvkr`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. There is no art, sound or follow-up PR. This commit is planning only, so no gate below has run yet.

## Order

Each task starts from a green tree, runs test-first and lands as one green commit.

1. The rename, with no behaviour change, so later diffs show only real changes.
2. The rules: content, state, save, controller, next goal, Technology line and journey. The old card list still compiles and only its price copy changes.
3. The read model and everything drawn from it: graph screen, mastery card and shell. The card list and its tests are rewritten **once**, here.
4. Docs and gates.

After task 2 the game cannot get past Homeworld through the interface, because the old list has no survey button. That is accepted inside one PR. The branch is not ready for review or play between tasks 2 and 3.

## 1. Rename to Star map

Files: `lib/mining/presentation/stellar_map_screen.dart` (becomes `star_map_screen.dart`), `lib/mining/mining_progression_views.dart`, `lib/mining/next_goal_view.dart`, and in `lib/mining/presentation/`: `mining_shell.dart`, `mining_navigation.dart`, `planet_mastered_card.dart`. Also the doc comment at `lib/mining/site_deck_view.dart:74` and `README.md:17`. Tests: the ten test files that name it, with `stellar_map_screen_test.dart` renamed.

- [ ] Rename `StellarMap*` classes, `MiningNavigationDestination.stellarMap`, `MiningGoalTargetKind.stellarMap`, `stellarMapResultPanelBottomTop` and the `stellar-map-*` and `mining-stellar-map-*` keys to their `starMap` forms.
- [ ] Copy: title `STAR MAP`, navigation label `Star map`, mastery button `OPEN STAR MAP`, goal details `Unlock it from the Star map.` and `Ready on the Star map.`.
- [ ] `rg -i "stellar.?map" lib test README.md` returns nothing except the skipped golden's file name, which task 3 replaces. `MiningContentRegistry.stellarMining` keeps its name.
- [ ] Analyzer and full test suite are green. Every active golden is byte-identical.

## 2. Rules

**2a. Content.** Files: `lib/mining/mining_content.dart`, `test/mining/mining_content_test.dart`.

- [ ] Add `surveyCost`, `mapPosition` (the spec's five points), `routes` and `hasRouteToAny`, and lower the four unlock prices to the spec's table.
- [ ] **Split `_ioUnlockCashCost`** (lines 849–850). It also feeds Io's `masteryRewardCash`, which stays 90,000,000.
- [ ] Tests:
  - Survey plus unlock equals a hard-coded copy of today's prices: 200,000, 10,000,000, 30,000,000 and 90,000,000.
  - Each survey is exactly 5% of that price.
  - The assertion near line 804 (reward equals unlock price) becomes reward equals survey plus unlock, and equals 90,000,000.
  - Every mastery prerequisite is joined to its planet by a route, and every body is reachable from Homeworld.
  - `hasRouteToAny` works in both directions of a pair and is false for a body two routes away.

**2b. State and save.** Files: `lib/mining/mining_state.dart`, `lib/mining/mining_save_repository.dart` and their tests.

- [ ] Add `surveyedPlanetIds` to `MiningSave` (constructor default empty, `copyWith`, `toJson`, `==`, `hashCode`, unmodifiable copy) and the pure `planetBodyState`.
- [ ] Add the root key to the exact key set (lines 229–238), decode it strictly beside `_decodeUnlockedPlanets`, and add the three rules to `_validateInvariants`. They read the decoded sets through `hasRouteToAny`, not through `planetBodyState`.
- [ ] Tests:
  - Body states on a fresh save, with Lunar surveyed, with Lunar reached and with all five held.
  - Round-trip an empty and a non-empty set.
  - Each invalid document starts from `_rawDocument` (test lines 119–123) and changes only the field under test, so it fails for the reason it names: missing key, non-list, unknown id, repeated id, an unlocked body, and a body with no route to a held one (Io Frontier on a fresh save).
  - Positive control: the same document with Lunar Frontier surveyed loads without the recovered flag.

**2c. Controller.** Files: `lib/mining/mining_controller.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Add `surveyPlanet` and the new `unlockPlanet` guard in the spec's order. `unlockPlanet` removes the id from the set.
- [ ] Tests:
  - Each failure message, in order, with no write.
  - Survey charges 10,000 and reveals Lunar. Reload keeps it. Unlock charges 190,000 and clears it.
  - Queued repeat, with `DelayedMiningSaveRepository`: at 25,000 cash, two queued surveys give one save, 15,000 cash and `Planet already surveyed.`.
  - Unaffordable, with `CountingMiningSaveRepository`: at 9,999 cash nothing is written.
  - A mastered, affordable but unsurveyed planet cannot be unlocked.
  - A refused Relaunch keeps a surveyed Lunar Frontier, also after a reload.
  - A successful Relaunch equals the fresh save, as the test at lines 3765–3781 already checks. It needs no survey in its fixture: Io mastery means all five bodies are held, so a surveyed one would be an invalid save.
- [ ] Existing unlock tests gain a survey call, or a surveyed fixture where the survey is not the subject. Cash expectations move with the new prices.

**2d. Next goal, Technology line and old screen copy.** Files: `lib/mining/next_goal_view.dart`, `lib/mining/mining_progression_views.dart`, `lib/mining/presentation/mining_next_goal_strip.dart` (only if it switches on the kind), and their tests.

- [ ] Add `MiningGoalKind.surveyPlanet`. `nextPlanet` asks for the survey, then research, then the unlock.
  - New cases in `next_goal_view_test.dart`: an unsurveyed mastered Homeworld asks for the survey at 9,999 and at 10,000 cash, at Surveying 0 and 3.
  - The research tests (lines 1053–1067) and the unlock tests (lines 1069–1234) get a surveyed successor and keep their goals. Unlock costs move to the new prices.
- [ ] Surveying's effect line names a frontier only when it is surveyed. The unsurveyed fixtures at `mining_progression_views_test.dart:223` and `:277` now expect the generic line. Add a surveyed case that keeps the name.
- [ ] Shell tests that follow a goal (`mining_shell_test.dart`):
  - The two Technology tests (lines 6696 and 6737) tap the goal from a mastered Homeworld. That tap now opens the Star map. Seed Lunar Frontier surveyed, so they still reach research, and **keep** `Next: Needed for Lunar Frontier` at line 6915.
  - Add one test that opens Technology directly while Lunar is unsurveyed and reads the generic line.
  - The planet-goal test at line 7020 expects `Survey Lunar Frontier`.
- [ ] The mastery card already reads the live projection. In `planet_mastered_card_test.dart`, unlock prices taken from it move to the new values (`200,000 cash` at line 721 becomes `190,000 cash`, and likewise for Mars and Io). Literal fixtures do not change. Its new survey row comes in task 3.
- [ ] Keep the old card list green with the least work, because task 3 deletes it:
  - The two shell unlock tests (`mining_shell_test.dart` around lines 1126 and 1387) get a surveyed fixture.
  - The unlock-price strings and numbers in `star_map_screen_test.dart` and `mining_progression_views_test.dart` move to the new prices, about 20 lines.
  - No card-list widget changes.

**2e. Journey.** File: `test/integration/merge_mining_journey_test.dart`.

- [ ] The unlock target's cost (lines 433–438) becomes `surveyCost + unlockCashCost`. `_unlockPlanet` (line 521) surveys and then unlocks at the same instant, and keeps one purchase entry.
- [ ] The four goal checks before an unlock (lines 1405, 1460, 1484 and 1506) expect `Survey <planet>`. After the survey the goal is `Unlock <planet>`. The purchase log keeps its `Unlock Lunar Frontier` label (lines 2044, 2628 and 2636).
- [ ] The frozen numbers are unchanged: Io at 104.22h and 312.22h, ratios 0.750 and 0.712. Any drift blocks the commit.

## 3. Read model, graph screen, mastery card and shell

Files: new `lib/mining/star_map_view.dart`, `lib/mining/mining_progression_views.dart`, and in `lib/mining/presentation/`: `star_map_screen.dart`, `site_deck_screen.dart`, a new shared file for the pill and chip, `planet_mastered_card.dart`, `mining_shell.dart`. Tests: `star_map_view_test.dart` (new), `mining_progression_views_test.dart`, `star_map_screen_test.dart`, `site_deck_screen_test.dart`, `planet_mastered_card_test.dart`, `mining_shell_test.dart`, `mining_shell_result_panel_fonts_test.dart`, `visual_parity_golden_test.dart`, and the journey's import.

**3a. Read model.**

- [ ] Move `StarMapView` to its own file in the spec's final shape, with the four requirement kinds and the mastery planet's id. Delete the string parsing, the unused aliases and the per-site cargo fields.
- [ ] Tests: every body and route state; blocked reasons in controller order; a detected body exposes only its survey; resource stars follow `discoveredResources`; each suggestion rule from a reachable state. The surveyed-before-detected tie has no valid save until HPA-968 adds a branch, so it is not tested here.

**3b. Shared pill and chip.**

- [ ] Extract two widgets from `_SiteStepRow` in `site_deck_screen.dart` (lines 860–1105):
  - `MiningActionPill`: icons, text, semantic label, enabled and `onTap`. It knows nothing about `MiningSiteCardView`.
  - `MiningTapChip`: a child, a tooltip and a border colour, so Site Deck passes icon plus text and the Star map passes icon plus tick or progress bar.
- [ ] Site Deck keeps its reflow logic, which measures card text, and its keys. Its tests and golden G pass unchanged. That proves the extraction changed nothing.

**3c. Screen.**

- [ ] Replace the card list with the canvas, route painter, node buttons and sheet slot from the spec and the mockup. Delete the list-only widgets.
- [ ] Formatters: `formatMiningCompact` on the pill, and `groupMiningThousands` on both sides of the cash bubble and of its accessible label, as `stockpile_sheet.dart:511` does. Other counts are plain `have / need`. The survey button's label uses `formatMiningCash`, because the authored prices lose nothing in it.
- [ ] Icons: `Icons.radar_rounded` (as on site cards), `Icons.rocket_launch_rounded`, `Icons.play_arrow_rounded`, `Icons.location_on_rounded`, `Icons.replay_rounded`.
- [ ] Relaunch pill and current multiplier under the title. The Relaunch sheet does not change.

**3d. Mastery card and shell.**

- [ ] The card formats its rows from the requirement kind. Test both a detected successor (one row, `Survey for 10,000 cash`) and a successor surveyed early (three rows, `190,000 cash`).
- [ ] The shell adds `_surveyPlanet` beside `_unlockPlanet` (line 657), with the same busy and message path, `<Planet> surveyed.` and `GameSound.upgrade`. Test survey, then unlock, through the visible buttons.
- [ ] Message bounds use the shared layout function:
  - Portrait: `_bottomChromeTop` (line 2156) returns the sheet slot's top.
  - Landscape: `_buildResultPanel` narrows `usableRight` (line 1747) to the slot's left edge minus 8, and `_bottomChromeTop` still returns the navigation's top.

**3e. Tests and golden.**

- [ ] Rework the structural tests in `star_map_screen_test.dart` for the graph. Keep each behaviour they cover: actions, busy state, active marker, Relaunch and semantics. New tests:
  - Node, name and pip rects do not overlap each other, the sheet, the HUD or the Relaunch pill, with all five bodies held. Sizes are 360×640 with a status bar, 390×844, 430×932 and 874×402, at text scale 1.0 and 1.3, using the real Orbitron font.
  - At 568×320 and text 1.3 nothing overflows, only the canvas scrolls, and the recovery notice stays clear of both the sheet and the navigation (extends the existing test near line 757).
  - Every node is at least 44dp with the spec's label. An unknown node is disabled and reveals no name.
  - Selecting a body changes the sheet and does not move any node.
  - The selection falls back when its body becomes unknown.
  - A tapped chip shows `have / need`. With Mars one cash short, both the bubble and the semantics read `9,499,999 / 9,500,000`, and the rocket is disabled.
  - Lunar 1 of 3 with Mars surveyed: a short mastery bar and a disabled rocket, although Surveying and cash are met.
  - A shell message stays clear of the sheet in both orientations.
  - The screen is identical with animations disabled.
- [ ] Golden: replace the skipped, stale `stellar_map_430x932.png` with an active `star_map_430x932.png` (Lunar held, Mars surveyed). Generate only that frame, on Linux x64 with Flutter 3.47.4. Every other baseline stays byte-identical. If the work runs on macOS or arm64, use an x64 container. If there is none, the golden stays skipped in this commit and a follow-up commit on this PR adds it. The PR does not leave draft with it skipped.

## 4. Documentation and gates

- [ ] `CLAUDE.md`: the Star map name in the four places that say Stellar Map, `surveyPlanet` in the mutation list, the new root key and its rules, the survey and unlock prices with the unchanged reward, the message panel bounds, and the journey's survey step.
- [ ] Run every gate on the pinned Flutter 3.47.4. Report any gate that this host cannot run instead of marking it passed.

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

## End-to-end acceptance (agent-run via MCP)

This is shared Flutter code, so one platform is enough: the production web build in Chrome, driven with the Playwright MCP at 390×844 with web semantics on. Steps act on accessible names.

Seeding needs care, because a wrong key looks like a fresh game:
- The `localStorage` key is `flutter.horologium.mergeMining.save`. The preferences plugin adds the `flutter.` prefix.
- The value is encoded twice. The save is a JSON string and the plugin JSON-encodes that string again: `localStorage.setItem(key, JSON.stringify(JSON.stringify(save)))`.
- Each `save` is the `toJson` output of a valid test fixture, so the strict decoder accepts it.
- After each seed and reload, assert the seeded cash. A fresh 100 cash or a recovery notice fails the step.

- [ ] **Fresh game.** Open the Star map from the navigation button named `Star map`. Homeworld is reached and marked as the current body. Lunar Frontier is detected with a disabled survey at 10,000. The other three nodes are unnamed.
- [ ] **Survey and persist.** Seed 25,000 cash. Survey Lunar Frontier. Cash is 15,000, and the three resources and three requirements appear. The rocket is disabled and gives its reason. Reload: it is still surveyed.
- [ ] **Goal and mastery copy.** Seed Homeworld with two sites commissioned and a rig ready for the third Motherlode, then deploy it. The mastery card's button reads `OPEN STAR MAP` and its one requirement reads `Survey for 10,000 cash`. The Site Deck strip reads `Survey Lunar Frontier`.
- [ ] **Reach and travel.** Seed Homeworld mastered, Surveying 3 and 200,000 cash. Survey, then reach Lunar Frontier. Cash is 0, both nodes are reached, and Mars Frontier is now detected. Travel to Homeworld and back.
- [ ] **Relaunch.** Seed all five bodies mastered. The Relaunch pill opens the Relaunch sheet. Confirm it. Only Homeworld is reached and nothing is surveyed.
- [ ] **Old save.** Remove `surveyedPlanetIds` from a valid save and reload. The game restarts fresh with the recovery notice.
- [ ] **Mockup parity.** Capture the six states of `star-map-hpa-967-mockup.png` at their sizes (390×844, 360×640 and 874×402) and compare each with its frame. Frame 5, the enabled rocket, is seeded with Lunar 3 of 3, Surveying 5, Mars surveyed and 12,400,000 cash. It passes when these match:
  - node order, route style, ring style and pips;
  - the sheet's contents and the position of its one action;
  - compact buttons, no helper sentences and no overlap or overflow.

  Exact numbers, star dots, pixel offsets and the coin inside the survey pill are not requirements. The pill follows the shipped Site Deck pill, which has no coin.
- [ ] Attach the screenshots to the PR or the ticket. Do not commit them.

There are no human acceptance steps.

## Done when

- Every acceptance criterion on the ticket is met by the tests and the MCP run above, and all gates pass.
- The journey keeps its frozen numbers.
- There is no migration, animation, new art, route beyond the four, or second place that decides whether a body is detected.
- This is one PR.
