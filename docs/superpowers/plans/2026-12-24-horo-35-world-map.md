# HORO-35 — World map screen for choosing sites: implementation plan

**Design:** [World map screen for choosing sites](../specs/2026-12-24-horo-35-world-map-design.md)  
**Plane:** [HORO-35](https://app.plane.so/cwchanap/browse/HORO-35/)  
**Branch:** `claude/project-thread-k0cjoc`  
**Delivery:** one PR for the spec, plan, implementation and verification, continued on this branch. This commit is planning only, so no gate below has run yet.

## Before starting

- [ ] Art PR #73 is merged and this branch is rebased on `main`. `pubspec.yaml` cannot name `assets/images/mining/maps/` before the folder exists, because the build fails.
- [ ] `tool/restore_assets.sh` has restored `maps/earth.png` (3072×1536).

## Order

Each task runs test-first and lands as one green commit. The map is reachable only after task 4.

### 1. Content and read model

Files: `mining_content.dart`, new `world_map_view.dart`, `pubspec.yaml`, and their tests.

- [ ] Add the optional map asset and site location, author Homeworld's, and add the `maps/` asset entry.
- [ ] Add `WorldMapView`: pins with state, alert and location, built from `SiteDeckView`.
- [ ] Tests:
  - A body with a map has a location for every site, inside the visible crop. The asset loads in the all-assets test.
  - Each pin state, including both locked reasons.
  - Each alert, `FULL` over `IDLE`, and an alert on a commissioned site.
  - A built site with no rigs that is not commissioned has no alert.

### 2. Shared widgets, with no visual change

Files: `site_deck_screen.dart`, `star_map_screen.dart`, `mining_action_pill.dart`, and a new file for the shared site controls.

- [ ] Move out the step pill with its double-tap guard, the two chips, the cargo bar, the portrait header and the square play button.
- [ ] Existing tests pass with only import changes, and every golden is byte-identical. That proves the move changed nothing.

### 3. Map screen

Files: new `world_map_layout.dart` and `world_map_screen.dart`, `mining_next_goal_strip.dart`, `next_goal_view.dart`, and tests.

- [ ] Add the pure layout function from the spec.
- [ ] Add the map, pins, slot, sheet and toggle.
- [ ] Give the goal strip a form that fills the slot, with the title and detail each on their own lines. Its text scales down only when it does not fit.
- [ ] Add a goal target for survey and build steps, and the new copy. The Sites list passes no tap handler for that target, so its strip stays informational.
- [ ] Tests:
  - Header, map, slot and navigation do not overlap at 360×640 with a status bar, 390×844, 430×932 and 874×402 with side insets, at text scale 1.0 and 1.3, with the real Orbitron font.
  - At 640×360 landscape nothing overflows and today's three pins are clear of the slot.
  - Selecting a pin, or closing the sheet, does not move the map.
  - The sheet shows the right button and reason for every state, and each button calls its handler once. A double tap on Survey does not build.
  - The goal selects its pin and scrolls to it.
  - Every pin has a 44dp target and the spec's label, and one scrolled out of view is still in the semantics tree.
  - A failed map image leaves working pins.
  - With animations disabled, the scroll jumps.

### 4. Shell

Files: `mining_shell.dart`, `site_deck_screen.dart` (the toggle), `mining_shell_harness.dart`, `mining_shell_test.dart`.

- [ ] Add the home view and last entered site, and route Homeworld to the map. Existing shell tests start on Sites through the harness.
- [ ] Bound the message panel by the layout function.
- [ ] New tests, starting on the Map:
  - A fresh game opens on the Map. The toggle goes to Sites and back.
  - Survey, build and enter from the sheet change the save exactly as the same taps on the Site Deck card do.
  - Back from a mine returns to the view the player left, centred on that site.
  - A pin turns `FULL` on the one-second refresh.
  - Lunar Frontier shows today's Site Deck with no toggle.
  - A message stays clear of the slot in both orientations.
- [ ] Goldens: add `world_map_430x932.png` and `world_map_874x402.png`, and regenerate `exhaustion_g_site_deck_430x932.png`, which gains the toggle and the smaller gauge. Generate them on Linux x64 with Flutter 3.47.4. Every other baseline stays byte-identical.

### 5. Documentation and gates

- [ ] `CLAUDE.md`: the map in the ownership section, the two transient shell fields, the pin rules, the shared layout function and the message bounds.
- [ ] Run every gate listed in `CLAUDE.md`. Report a gate this host cannot run instead of marking it passed.
- [ ] The public-action journey passes with no edits, because no rule changes.

## End-to-end acceptance (agent-run via MCP)

This is shared Flutter code, so one platform is enough: the production web build in Chrome, driven with the Playwright MCP at 390×844 with web semantics on. Steps act on accessible names.

Seeding works as in HPA-967. The `localStorage` key is `flutter.horologium.mergeMining.save`, the value is `JSON.stringify(JSON.stringify(save))`, and each save is the `toJson` output of a valid test fixture. After each seed and reload, assert the seeded cash, because a rejected save looks like a fresh game.

- [ ] **Fresh game.** Homeworld opens on the Map with Landing Basin centred and built, Carbon Ridge a prospect and Granite Crater locked. The slot shows the next goal.
- [ ] **Survey, build, enter.** Seed 300 cash. Select Carbon Ridge, survey it (cash 260), build it (cash 50) and enter it. Back returns to the Map, centred on Carbon Ridge. Reload: it is still built.
- [ ] **Locked.** On a fresh game Granite Crater's button is disabled and its label is `Build Carbon Ridge first.`.
- [ ] **Toggle.** Switch to Sites. The same three sites show the same states, and the toggle is in the same place. Enter a site and go back: Sites is still showing.
- [ ] **Alerts.** Seed one full site, one with an idle rig and one commissioned and running. The pins read full, idle and commissioned. Sell: the full pin clears.
- [ ] **Goal.** Seed Landing Basin commissioned with Carbon Ridge unsurveyed. Tapping the goal opens Carbon Ridge's sheet.
- [ ] **Other bodies.** Seed Lunar Frontier reached and active. It shows the Site Deck with no toggle.
- [ ] **Mockup parity.** Capture the seven states of `world-map-horo-35-mockup.png` at their sizes and compare each with its frame. It passes when the pin states, slot contents, button position and header order match, and nothing overlaps or overflows. Exact numbers and pixel offsets are not requirements.
- [ ] Attach the screenshots to the PR or the ticket. Do not commit them.

There are no human acceptance steps.

## Done when

- Every acceptance criterion on the ticket is met by the tests and the MCP run above, and all gates pass.
- The controller, simulation, save format and journey are unchanged.
- This is one PR.
