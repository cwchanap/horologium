# HPA-967 — Sol system as a graph with body surveys: implementation plan

**Design:** [Sol system as a graph with body surveys](../specs/2026-12-22-hpa-967-sol-star-map-design.md)  
**Linear:** [HPA-967](https://linear.app/cwchanap/issue/HPA-967/star-map-sol-system-as-a-graph-with-body-surveys)  
**Branch:** `claude/project-thread-hfgvkr`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. There is no art, sound or follow-up PR. This commit is planning only, so no gate below has run yet.

## Order

Each task starts from a green tree, runs test-first and lands as one green commit.

1. The rename, with no behaviour change, so later diffs show only real changes.
2. The rules and every consumer. Today's card list stays on screen and is bound to the **final** view model and callbacks, so the game stays playable and no interim API survives.
3. The graph screen, which only replaces how that view model looks.
4. Docs and gates.

## 1. Rename to Star map

Files: `lib/mining/presentation/stellar_map_screen.dart` (becomes `star_map_screen.dart`), `lib/mining/mining_progression_views.dart`, `lib/mining/next_goal_view.dart`, and in `lib/mining/presentation/`: `mining_shell.dart`, `mining_navigation.dart`, `planet_mastered_card.dart`. Tests: the ten test files that name it, with `stellar_map_screen_test.dart` renamed.

- [ ] Rename `StellarMap*` classes, `MiningNavigationDestination.stellarMap`, `MiningGoalTargetKind.stellarMap`, `stellarMapResultPanelBottomTop` and the `stellar-map-*` and `mining-stellar-map-*` keys to their `starMap` forms.
- [ ] Copy: title `STAR MAP`, navigation label `Star map`, mastery button `OPEN STAR MAP`, goal details `Unlock it from the Star map.` and `Ready on the Star map.`.
- [ ] `rg -i "stellar.?map" lib test README.md` returns nothing except the skipped golden's file name, which task 3 replaces. `MiningContentRegistry.stellarMining` keeps its name.
- [ ] Analyzer and full test suite are green. Every active golden is byte-identical.

## 2. Rules and consumers

**2a. Content.** Files: `lib/mining/mining_content.dart`, `test/mining/mining_content_test.dart`.

- [ ] Add `surveyCost`, `mapPosition` and `routes`, and lower the four unlock prices to the spec's table.
- [ ] **Split `_ioUnlockCashCost`** (lines 849–850). It also feeds Io's `masteryRewardCash`, which stays 90,000,000.
- [ ] Tests:
  - Survey plus unlock equals a hard-coded copy of today's prices: 200,000, 10,000,000, 30,000,000 and 90,000,000.
  - Each survey is exactly 5% of that price.
  - The assertion near line 804 (reward equals unlock price) becomes reward equals survey plus unlock, and equals 90,000,000.
  - Every mastery prerequisite is joined to its planet by a route, and every body is reachable from Homeworld.

**2b. State and save.** Files: `lib/mining/mining_state.dart`, `lib/mining/mining_save_repository.dart` and their tests.

- [ ] Add `surveyedPlanetIds` to `MiningSave` (constructor default empty, `copyWith`, `toJson`, `==`, `hashCode`, unmodifiable copy) and the pure body-state function.
- [ ] Add the root key to the exact key set (lines 229–238), decode it strictly beside `_decodeUnlockedPlanets`, and add the three rules to `_validateInvariants`.
- [ ] Tests:
  - Body states on a fresh save, with Lunar surveyed, with Lunar reached and with all five held.
  - Round-trip an empty and a non-empty set.
  - Each invalid document starts from `_rawDocument` (test lines 119–123) and changes only the field under test, so it fails for the reason it names: missing key, non-list, unknown id, repeated id, an unlocked body, and a body with no route to a held one.
  - Positive control: the same document with Lunar Frontier surveyed loads without the recovered flag.

**2c. Controller.** Files: `lib/mining/mining_controller.dart`, `test/mining/mining_controller_test.dart`.

- [ ] Add `surveyPlanet` and the new `unlockPlanet` guard in the spec's order. `unlockPlanet` removes the id from the set.
- [ ] Tests:
  - Each failure message, in order, with no write.
  - Survey charges 10,000 and reveals Lunar. Reload keeps it. Unlock charges 190,000 and clears it.
  - Queued repeat, with `DelayedMiningSaveRepository`: at 25,000 cash, two queued surveys give one save, 15,000 cash and `Planet already surveyed.`.
  - Unaffordable, with `CountingMiningSaveRepository`: at 9,999 cash nothing is written.
  - A mastered, affordable but unsurveyed planet cannot be unlocked.
  - Relaunch clears a surveyed body.
- [ ] Existing unlock tests gain a survey call, or a surveyed fixture where the survey is not the subject. Cash expectations move with the new prices.

**2d. Read model and consumers.** Files: new `lib/mining/star_map_view.dart`, `lib/mining/mining_progression_views.dart`, `lib/mining/next_goal_view.dart`, and in `lib/mining/presentation/`: `star_map_screen.dart`, `mining_shell.dart`, `planet_mastered_card.dart`, `mining_next_goal_strip.dart` (only if it switches on the kind). Tests for each.

- [ ] Move `StarMapView` to its own file in the spec's final shape. Delete the string parsing, the unused aliases and the per-site cargo fields.
- [ ] Bind today's card list to it. A detected card's button calls `onSurvey` and shows the survey price. A surveyed card shows today's requirement rows and calls `onUnlock`. Unknown bodies keep the locked teaser.
- [ ] The shell adds `_surveyPlanet` beside `_unlockPlanet` (line 657), with the same busy and message path, `<Planet> surveyed.` and `GameSound.upgrade`.
- [ ] Next goal: add `MiningGoalKind.surveyPlanet`. `nextPlanet` asks for the survey, then research, then the unlock.
- [ ] The mastery card formats its requirement lines from kind, have and need.
- [ ] Tests:
  - View model: every state, route state and suggestion rule; blocked reasons in controller order; a detected body exposes only its survey price; resource stars follow `discoveredResources`.
  - Next goal: the group around lines 1069–1234 gains the survey step at 9,999 and 10,000 cash and at a missing Surveying level.
  - Mastery card: after Homeworld mastery it shows the 10,000 survey and not Surveying 3.
  - Shell: survey, then unlock, through the visible buttons.

**2e. Journey.** File: `test/integration/merge_mining_journey_test.dart`.

- [ ] The unlock target's cost (lines 433–438) becomes `surveyCost + unlockCashCost`. `_unlockPlanet` (line 521) surveys and then unlocks at the same instant, and keeps one purchase entry.
- [ ] The four goal checks before an unlock (lines 1405, 1460, 1484 and 1506) expect `Survey <planet>`. After the survey the goal is `Unlock <planet>`.
- [ ] The frozen numbers are unchanged: Io at 104.22h and 312.22h, ratios 0.750 and 0.712. Any drift blocks the commit.

## 3. Graph screen

Files: `lib/mining/presentation/star_map_screen.dart`, `mining_shell.dart`, `star_map_screen_test.dart`, `mining_shell_test.dart`, `mining_shell_result_panel_fonts_test.dart`, `visual_parity_golden_test.dart`.

- [ ] Replace the card list with the canvas, route painter, node buttons and sheet slot from the spec and the mockup. Delete the list-only widgets.
- [ ] Reuse the step pill, chips and `Tooltip(triggerMode: tap)` bubble from `site_deck_screen.dart`. Move the pieces both screens need into one shared file and do not copy them.
- [ ] Formatters: `formatMiningCompact` on the pill, and `formatMiningCashPair` for cash and plain `have / need` for other counts in bubbles. Semantics use `formatMiningCash`.
- [ ] Icons: `Icons.radar_rounded` (as on site cards), `Icons.rocket_launch_rounded`, `Icons.play_arrow_rounded`, `Icons.location_on_rounded`, `Icons.replay_rounded`.
- [ ] Relaunch pill and current multiplier under the title. The Relaunch sheet does not change.
- [ ] The shell's `_bottomChromeTop` (line 2156) and its landscape width limit read the sheet slot from the screen's shared function.
- [ ] Rework the structural tests in `star_map_screen_test.dart` for the graph. Keep each behaviour they cover: actions, busy state, active marker, Relaunch and semantics. New tests:
  - Node, name and pip rects do not overlap each other, the sheet, the HUD or the Relaunch pill, with all five bodies held. Sizes are 360×640 with a status bar, 390×844, 430×932 and 874×402, at text scale 1.0 and 1.3, using the real Orbitron font.
  - At 568×320 and text 1.3 nothing overflows, the content scrolls, and the recovery notice stays clear of the navigation (existing test near line 757).
  - Every node is at least 44dp with the spec's label. An unknown node is disabled and reveals no name.
  - Selecting a body changes the sheet and does not move any node.
  - The selection falls back when its body becomes unknown.
  - A tapped chip shows `have / need`.
  - A shell message stays clear of the sheet in both orientations.
  - The screen is identical with animations disabled.
- [ ] Golden: replace the skipped, stale `stellar_map_430x932.png` with an active `star_map_430x932.png` (Lunar held, Mars surveyed). Generate it on Linux x64 with Flutter 3.47.4 and regenerate only that frame. Every other baseline stays byte-identical.

## 4. Documentation and gates

- [ ] `CLAUDE.md`: the Star map name in the four places that say Stellar Map, `surveyPlanet` in the mutation list, the new root key and its rules, the survey and unlock prices with the unchanged reward, the message panel bound, and the journey's survey step. `README.md` line 17.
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

Seeded states are written to the mining key in `localStorage`. Each one is the `toJson` output of a valid test fixture, so the strict decoder accepts it. A recovery notice after seeding fails the step.

- [ ] **Fresh game.** Open the Star map from the navigation button named `Star map`. Homeworld is reached and marked as the current body. Lunar Frontier is detected with a disabled survey at 10,000. The other three nodes are unnamed.
- [ ] **Survey and persist.** Seed 25,000 cash. Survey Lunar Frontier. Cash is 15,000, and the three resources and three requirements appear. The rocket is disabled and gives its reason. Reload: it is still surveyed.
- [ ] **Goal and mastery copy.** Seed Homeworld with two sites commissioned and a rig ready for the third Motherlode, then deploy it. The mastery card's button reads `OPEN STAR MAP` and its requirement is the survey price. The Site Deck strip reads `Survey Lunar Frontier`.
- [ ] **Reach and travel.** Seed Homeworld mastered, Surveying 3 and 200,000 cash. Survey, then reach Lunar Frontier. Cash is 0, both nodes are reached, and Mars Frontier is now detected. Travel to Homeworld and back.
- [ ] **Relaunch.** Seed all five bodies mastered. The Relaunch pill opens the Relaunch sheet. Confirm it. Only Homeworld is reached and nothing is surveyed.
- [ ] **Old save.** Remove `surveyedPlanetIds` from a valid save and reload. The game restarts fresh with the recovery notice.
- [ ] **Mockup parity.** Capture the six states of `star-map-hpa-967-mockup.png` at their sizes (390×844, 360×640 and 874×402) and compare each with its frame. It passes when these match:
  - node order, route style, ring style and pips;
  - the sheet's contents and the position of its one action;
  - compact buttons, no helper sentences and no overlap or overflow.

  Exact numbers, star dots and pixel offsets are not requirements.
- [ ] Attach the screenshots to the PR or the ticket. Do not commit them.

There are no human acceptance steps.

## Done when

- Every acceptance criterion on the ticket is met by the tests and the MCP run above, and all gates pass.
- The journey keeps its frozen numbers.
- There is no migration, animation, new art, route beyond the four, or second place that decides whether a body is detected.
- This is one PR.
