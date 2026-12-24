# HORO-35 — World map screen for choosing sites: implementation plan

**Design:** [World map screen for choosing sites](../specs/2026-12-24-horo-35-world-map-design.md)  
**Plane:** [HORO-35](https://app.plane.so/cwchanap/browse/HORO-35/)  
**Branch:** `claude/project-thread-k0cjoc`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. So far this PR is planning only, so no gate below has run yet.

## Before starting

- [x] This branch is rebased on `62090f4`, which contains the Earth map art (PR #73).
- [ ] `tool/restore_assets.sh` has restored `maps/earth.png` (3072×1536).

## Order

Each task runs test-first and lands as one green commit. The map is reachable only after task 4.

### Task 1: Content and read model

Files: `mining_content.dart`, `site_deck_view.dart`, new `world_map_view.dart`, `pubspec.yaml`, `mining_visuals_test.dart`, and the content and view tests.

- [ ] Add the planet's `mapAsset` and the site's named `lon`/`lat` location, author Homeworld's, and add the `maps/` asset entry. The planet's constructor asserts a location inside the crop for every site when `mapAsset` is set.
- [ ] Carry `mapAsset` on `SiteDeckView` and derive `hasMap` from it.
- [ ] Add `WorldMapView.from(SiteDeckView)`: pins with state, alert and location.
- [ ] Tests:
  - A body with a map rejects a missing location and one outside the crop.
  - The planet loop in `mining_visuals_test.dart` also loads each `mapAsset`.
  - Each pin state, including both locked reasons.
  - Each alert, `FULL` over `IDLE`, and an alert on a commissioned site.
  - A built site with no rigs that is not commissioned has no alert.

### Task 2: Shared widgets, with no visual change

Files: `site_deck_screen.dart`, `star_map_screen.dart`, `mining_action_pill.dart`, a new file for the shared site controls, and a pill test.

- [ ] Move out the two chips, the cargo bar, the portrait header, and the landscape header row (`MiningHud` with Sell beside it). Move the Star map's square button into `mining_action_pill.dart`.
- [ ] Move out the step pill with its double-tap guard. The guard arms only for the same site and clears when the site changes. The pill still reports the width it needs, which the Site Deck row uses to reflow.
- [ ] Test the pill alone: a prospect replaced by another surveyed site accepts Build at once, and surveying one site then switching to another surveyed site does too.
- [ ] `MiningHud` itself does not change here. Task 3 adds its toggle.
- [ ] Existing tests pass with only import changes, and every golden is byte-identical. That proves the move changed nothing.

### Task 3: Map screen

Files: new `world_map_layout.dart` and `world_map_screen.dart`, `mining_hud.dart`, `mining_next_goal_strip.dart`, `next_goal_view.dart`, `site_deck_screen.dart`, `mining_shell.dart`, and tests. The goal change breaks the shell's exhaustive switch and existing copy checks, so all of its callers change in this same commit.

- [ ] Add the pure layout function from the spec: map, full image, pin size and slot.
- [ ] Add the map, pins, slot, sheet and toggle. The image is painted at the layout's image rectangle inside a clip. The screen takes `reducedMotion` as an argument.
- [ ] Add the optional toggle and the 58dp gauge to `MiningHud` and the portrait header. The new screen uses them now, and the Site Deck turns them on in task 4.
- [ ] Replace the strip's `compact` flag with one layout enum: standard, compact and slot. The slot form puts title and detail on their own lines, and its text scales down only when it does not fit.
- [ ] Replace `MiningGoalTarget.none()` with a site-step target for survey and build goals, remove `isNavigable`, and add the new copy. The map handles that target itself. The Site Deck passes no tap handler for it, so its strip stays informational, and the shell's switch ignores it.
- [ ] Update the existing goal checks in `next_goal_view_test.dart`, `mining_next_goal_strip_test.dart` and the three copy checks in `mining_shell_test.dart` (near lines 7130, 7146 and 7169).
- [ ] Tests:
  - Header, map, slot and navigation do not overlap at 360×640 with a status bar, 390×844, 430×932 and 874×402 with side insets, at text scale 1.0 and 1.3, with the real Orbitron font.
  - The painted image covers 90°N to 90°S: its rectangle, measured on screen, places Landing Basin's longitude and latitude at the centre of its pin, in both orientations.
  - In landscape at 1024×768 and 600×500, both longitude edges are inside the safe width and all three 44dp targets are clear of the slot, at text scale 1.0 and 1.3.
  - At 640×360 landscape nothing overflows and today's three pins are clear of the slot.
  - Selecting a pin, or closing the sheet, does not move the map.
  - The sheet shows the right button and reason for every state, and each button calls its handler once. A double tap on Survey does not build. Moving from a prospect pin to a surveyed pin accepts Build at once.
  - The goal selects its pin and scrolls to it.
  - Every pin has a 44dp target and the spec's label.
  - Scroll Carbon Ridge fully out of view, bring it back with the map's horizontal scroll semantics action, check that its button is visible and enabled, and activate it with `SemanticsAction.tap`. Its sheet opens, and no survey or build handler is called.
  - A failed map image leaves working pins.
  - With animations disabled, the scroll jumps.

### Task 4: Shell

Files: `mining_shell.dart`, `site_deck_screen.dart` (the toggle), `mining_shell_harness.dart`, `mining_shell_test.dart`, `site_deck_screen_test.dart`, `visual_parity_golden_test.dart`.

- [ ] Add the home view and last entered site, route Homeworld to the map, and pass `reducedMotion` to it. Clear the last entered site when the active body changes and after a successful Relaunch.
- [ ] Turn the toggle on in the Site Deck for a body with a map, in both orientations.
- [ ] In `_buildResultPanel`, bound the message for the map: under its header, clear of the slot, above the compact navigation in landscape, with the Star map's fallback for large text in portrait.
- [ ] Existing shell tests start on Sites through the harness. The two tests in `mining_shell_test.dart` that build `MiningShell` directly (near lines 12478 and 13044) pass the starting view themselves.
- [ ] In `site_deck_screen_test.dart` (near lines 359 and 1877), change Homeworld's gauge and Sell rectangles to the new geometry, and keep the 80dp, no-toggle geometry asserted on Lunar Frontier.
- [ ] New tests, starting on the Map:
  - A fresh game opens on the Map. The toggle goes to Sites and back.
  - Survey, build and enter from the sheet change the save exactly as the same taps on the Site Deck card do.
  - Back from a mine returns to the view the player left, centred on that site.
  - A pin turns `FULL` on the one-second refresh.
  - Entering a Lunar site, then returning to Homeworld, centres the map on Landing Basin. So does a Relaunch after entering Carbon Ridge.
  - The toggle has the same rectangle on Map and Sites, in portrait and landscape.
  - Lunar Frontier shows today's Site Deck with no toggle.
  - A message stays clear of the slot in both orientations, and still shows a line of text at 360×640 with text scale 1.3.
- [ ] Goldens: add `world_map_430x932.png` and `world_map_874x402.png`, with the same Linux x64 skip guard as `star_map_430x932.png`, and regenerate `exhaustion_g_site_deck_430x932.png`, which gains the toggle and the smaller gauge. Generate them on Linux x64 with Flutter 3.47.4. Every other baseline stays byte-identical.

### Task 5: Documentation and gates

- [ ] `CLAUDE.md`: the map in the ownership section, the two transient shell fields, the pin rules, the shared layout function and the message bounds.
- [ ] Run every gate listed in `CLAUDE.md`. Report a gate this host cannot run instead of marking it passed.
- [ ] The public-action journey passes with no edits, because no rule changes.

## End-to-end acceptance (agent-run via MCP)

This is shared Flutter code, so one platform is enough: the production web build in Chrome, driven with the Playwright MCP at 390×844 with web semantics on. Steps act on accessible names.

Seeding works as in HPA-967. The `localStorage` key is `flutter.horologium.mergeMining.save`, the value is `JSON.stringify(JSON.stringify(save))`, and each save is the `toJson` output of a valid test fixture. After each seed and reload, assert the seeded cash, because a rejected save looks like a fresh game.

The production build accrues up to the browser's clock, so a stale fixture can refill a dry mine or open the return sheet while its cash still matches. Just before each load, shift `lastAccruedAtUtc` and every non-null `refillAtUtc` by the same amount, so that `lastAccruedAtUtc` is the browser's current time. Then check that no return sheet is open.

- [ ] **Fresh game.** Homeworld opens on the Map with Landing Basin centred and built, Carbon Ridge a prospect and Granite Crater locked. The slot shows the next goal.
- [ ] **Survey, build, enter.** Seed 300 cash. Select Carbon Ridge, survey it (cash 260), build it (cash 50) and enter it. Back returns to the Map, centred on Carbon Ridge. Reload: it is still built.
- [ ] **Locked.** On a fresh game Granite Crater's button is disabled and its label is `Build Carbon Ridge first.`.
- [ ] **Toggle.** Switch to Sites. The same three sites show the same states, and the toggle is in the same place. Repeat the toggle check at 874×402. Enter a site and go back: Sites is still showing.
- [ ] **Alerts.** Seed one full site, one with an idle rig and one commissioned and running. Before any tap, the map is unobstructed and the pins read full, idle and commissioned. Sell: the full pin clears.
- [ ] **Goal.** Seed Landing Basin commissioned with Carbon Ridge unsurveyed. Tapping the goal opens Carbon Ridge's sheet.
- [ ] **Other bodies.** Seed Lunar Frontier reached and active. It shows the Site Deck with no toggle.
- [ ] **Mockup parity.** Capture the seven states of `world-map-horo-35-mockup.png` at their sizes and compare each with its frame. It passes when the pin states, slot contents, button position and header order match, and nothing overlaps or overflows. Exact numbers and pixel offsets are not requirements.
- [ ] Attach the screenshots to the PR or the ticket. Do not commit them.

There are no human acceptance steps.

## Done when

- Every acceptance criterion on the ticket is met by the tests and the MCP run above, and all gates pass.
- The controller, simulation, save format and journey are unchanged.
- This is one PR.
