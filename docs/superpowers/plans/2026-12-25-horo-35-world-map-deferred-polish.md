# HORO-35 World Map Deferred Polish Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Resolve the deferred HORO-35 world-map polish items on the existing PR branch without disturbing the shipped mining rules.

**Architecture:** Keep the existing pure `worldMapLayout` projection and single `WorldMapScreen`/`MiningShell` ownership model. Add a narrow compact-landscape scrolling fallback inside the layout function, make small bounded production corrections in place, and harden the existing widget-test oracles rather than introducing parallel layout or rendering systems.

**Tech Stack:** Flutter 3.47.4 canonical Linux x64 SDK for goldens and analyze, host Flutter 3.50 for focused VM tests, Chrome for focused web tests, existing Flutter widget-test infrastructure.

**Spec:** `docs/superpowers/specs/2026-12-24-horo-35-world-map-design.md` (amended in place by this follow-up so it remains the design authority for PR #77)

## Global Constraints

- Implementation stays on branch `claude/project-thread-k0cjoc` in the existing worktree `/home/opc/orca/workspaces/horologium/horo-35-design-spec-and-implementation-plan-worl`; PR #77 remains open.
- Do not modify `MiningController`, `MiningSimulation`, `MiningState`, `MiningSaveRepository`, save fixtures, or `merge_mining_journey_test.dart`.
- Do not add dependencies or migrate Material imports. Host Flutter 3.50 `package:flutter/material.dart` deprecation infos are SDK migration noise because `package:material_ui/material_ui.dart` is unavailable in both local SDKs; canonical Flutter 3.47.4 analysis must remain clean.
- Preserve the measured landscape rows already in the spec: 874×402 with side insets, 640×360, 600×500, and 1024×768 must keep their existing map geometry unless a test explicitly proves otherwise.
- Keep the slot fixed-height at a given text scale. Do not add a collapse/expand control, modal sheet, zoom control, or second navigation mode.
- Pins remain 44dp targets; the Sites list remains the complete accessibility fallback.
- Canonical goldens are Linux x64 Flutter 3.47.4 artifacts. Regenerate them only with `/home/opc/opt/flutter-3.47.4-x64/flutter-x64` and report every intentional pixel change.
- Chrome tests need `CHROME_EXECUTABLE=/opt/google/chrome/chrome`.

## Review Focus

- A narrow landscape window can make the slot cover low/southern pins. A reasonable user expects every pin to be scrollable or otherwise reachable on the map, not only through the Sites list.
- Long commission guidance must remain complete in the real 300dp landscape slot at text scale 1.3; semantics alone are not enough because sighted users need the instruction.
- Decode-size optimization must not trade a large visible quality loss for memory savings. Width-only, DPR-aware sizing and the 1536px first-mip floor bound that risk.
- Test oracles are scoped to the controlled production/test tree. They must fail closed for unverified render objects without pretending to prove arbitrary Flutter render trees.
- Compact narrow suffixes must never throw a `RenderFlex` overflow or ellipsize the authored reward/cash suffix, even when they scale down.

---

### Task 1: Compact landscape reachability and selected-pin halo

**Files:**
- Modify: `lib/mining/world_map_layout.dart`
- Modify: `lib/mining/presentation/world_map_screen.dart`
- Modify: `lib/mining/presentation/mining_hud.dart`
- Modify: `lib/mining/presentation/mining_site_controls.dart`
- Modify: `lib/mining/presentation/site_deck_screen.dart`
- Modify: `lib/mining/presentation/mining_shell.dart`
- Modify: `test/mining/world_map_layout_test.dart`
- Modify: `test/mining/presentation/world_map_screen_test.dart`
- Modify: `test/mining/presentation/site_deck_screen_test.dart`
- Modify: `test/mining/presentation/mining_shell_test.dart`
- Modify: `docs/superpowers/specs/2026-12-24-horo-35-world-map-design.md`
- Modify: `CLAUDE.md`

**Interfaces:**
- Consumes: existing `WorldMapLayout`, `worldMapPinOffset`, `_MapPin`, `_PinMarker`, `_scrollToSite`.
- Produces: the same `WorldMapLayout` value API plus a small public `worldMapUsesLandscape` orientation helper shared by the map-capable home views and shell. Later tasks rely on `worldMapLayout` continuing to return only the real render projection and on the pin halo key `world-map-pin-<id>-halo`.

- [ ] **Step 1: Write the failing compact-layout tests**

In `test/mining/world_map_layout_test.dart`, add a test named `compact narrow windows fill the free height and scroll sideways` covering 360×320, 440×320, and 360×360 with no insets at text scale 1.0. Assert:

- `layout.landscape` is true, including the compact square case;
- `layout.map.height` equals the free height (`height - 74 - 58` with zero padding);
- `layout.image.width` is greater than `layout.map.width`, so horizontal scrolling has content;
- the slot rectangle keeps the existing bottom-left origin, width rule, and height rule.

Add a boundary test named `windows above the compact width keep the fitted landscape projection` covering 441×320, 500×360, 600×500, 640×360, 874×402 with side insets, and 1024×768. Assert the current `min(free height, safe width × 136 / 360)` height and, where width-limited, `image.width == map.width`. Also assert an 800×800 square remains portrait: the compact square exception is only for narrow windows. For 640×360 and 874×402 the existing exact assertions already prove much of this; do not duplicate every assertion.

- [ ] **Step 2: Run the layout tests and verify they fail**

Run: `flutter test test/mining/world_map_layout_test.dart`
Expected: FAIL because narrow landscape still uses the width-limited height, `image.width == map.width`, and 360×360 is still classified portrait.

- [ ] **Step 3: Implement the compact scrolling fallback in `worldMapLayout`**

In `lib/mining/world_map_layout.dart`:

1. compute safe width once before choosing orientation;
2. treat a square window as compact landscape only when its safe width is at most 440dp (`width == height && safeWidth <= 440`); narrower upright windows remain portrait and large squares keep the existing portrait rule;
3. inside the landscape branch, when safe width is at most 440dp use the whole free height instead of `min(free height, safeWidth × 136 / 360)`;
4. otherwise keep the existing fitted landscape calculation exactly.

Use a named private constant for the 440dp threshold with a short comment: that is the width at which the half-width slot reaches its 220dp floor, so a width-fitted narrow map leaves the fixed slot covering the low pins. Because filling the free height makes the 2:1 art wider than these narrow windows, the existing horizontal `SingleChildScrollView` and pin overlay already provide the scrolling behavior; do not add another scroller.

Do not change portrait geometry outside the narrow-square exception, the slot height formula, slot width range, measured landscape rows, or the map's latitude crop. Extremely short windows can still leave no useful map band; they are documented as Sites-list territory rather than given a collapse control.

- [ ] **Step 4: Run the layout tests and verify they pass**

Run: `flutter test test/mining/world_map_layout_test.dart`
Expected: PASS.

- [ ] **Step 4A: Write the failing compact chrome and shared-orientation tests**

The implementer evidence for this amendment is part of the design input: pumping the existing landscape header at 360×320 and 320×320 overflows `MiningHud` because the cash chip, fixed-width toggle, gauge and gaps already exceed the width left beside Sell. This is a pre-existing narrow-landscape defect that the compact fallback must not carry into square windows.

In `test/mining/presentation/site_deck_screen_test.dart` add `a map-capable compact square uses the shared landscape home chrome`:

- pump the Homeworld Site Deck at 360×360;
- assert no exception and that `MiningHud` is present, proving the Sites view uses the same compact landscape header family as the map at that size;
- pump a no-map body such as Lunar Frontier at 360×360 and assert `MiningHud` is absent, proving bodies without maps keep today's strict portrait/landscape geometry;
- pump Homeworld at 800×800 and assert `MiningHud` is absent, proving large squares keep portrait geometry.

Add `the compact landscape header fits narrow width at large text`:

- pump Homeworld at 360×320, text scale 1.3, cash 999999;
- assert no exception, the Map toggle, cash chip, cargo gauge and Sell control are all present;
- assert the compact cash chip is used and the gauge is the compact 44dp form;
- pump the same scenario at 441×320 and assert the normal 58dp gauge is used, pinning the boundary.

In `test/mining/presentation/mining_shell_test.dart`, extend `map messages stay clear of the slot in both orientations` with a 360×360 leg. Treat that leg as compact landscape because that is now the shared map-capable home orientation. Use a pin actually visible at the initial zero scroll offset (Carbon Ridge or Granite Crater) when opening the sheet. Assert the same landscape invariants as the 874×402 leg: panel right of the slot, under the 74dp header reserve, and above compact navigation.

- [ ] **Step 4B: Run the compact chrome tests and verify they fail**

Run the two new Site Deck tests and the amended shell test. Expected: FAIL. The square Homeworld deck is still portrait, the narrow header overflows `MiningHud`, and/or the shell still uses dimensional portrait message bounds at the compact square.

- [ ] **Step 4C: Implement shared compact orientation and compact header chrome**

In `lib/mining/world_map_layout.dart`, expose a small `worldMapUsesLandscape(Size, EdgeInsets)` helper that implements exactly the orientation rule already introduced for the map: width greater than height, plus a square whose safe width is at most 440dp. Make `worldMapLayout` call it rather than duplicating the expression.

In `lib/mining/presentation/site_deck_screen.dart`, use that helper for `view.hasMap` bodies so the Map/Sites toggle never changes header or navigation families at a compact square. Keep strict dimensional orientation for bodies without a map.

In `lib/mining/presentation/mining_shell.dart`, compute the same home orientation for a map-capable home surface (whether the player is on Map or Sites) and pass it into `_buildResultPanel`; keep dimensional orientation for every non-home or no-map surface. Inside `_buildResultPanel`, derive the panel's portrait/landscape branch from that passed home orientation when present. The world-map-specific top, left and bottom bounds must therefore use compact landscape at a narrow square and remain unchanged everywhere else.

In `lib/mining/presentation/mining_hud.dart` and `lib/mining/presentation/mining_site_controls.dart`, keep normal landscape chrome byte-for-byte equivalent above 440dp. At or below 440dp use the compact header form:

- `SiteDeckLandscapeHeader` decides compactness from its own constraints and uses a 6dp gap before Sell;
- the cash chip is the existing compact chip constrained to 100dp wide so its text scales instead of overflowing;
- the Map/Sites toggle keeps a fixed 80×44 visual target; if text scale makes its natural form wider, wrap it in a scale-down `FittedBox` rather than dropping the label;
- the cargo gauge is 44dp (it is display-only in this header, so the 44dp pin-target rule does not apply);
- internal HUD gaps are 4dp;
- Sell is constrained to its existing 48dp minimum square so its existing internal `FittedBox` scales the label/value;
- the planet column remains `Expanded` and may shrink away at the narrowest widths.

This fixed compact budget is designed to fit a 320dp-wide window: 24dp header horizontal padding + 236dp compact HUD fixed content + 6dp gap + 48dp Sell, leaving the remainder to the planet column. Do not hide Sell, the toggle, cash or cargo; do not add a second header row or a horizontally scrolling header. Widths narrower than 320dp remain extreme resize territory and are not a reason to add more modes.

- [ ] **Step 4D: Run the compact chrome tests and verify they pass**

Run the two Site Deck tests, the amended shell message test, and the two compact world-map screen tests. Expected: PASS with no header overflow.

- [ ] **Step 5: Write the failing screen reachability and halo tests**

In `test/mining/presentation/world_map_screen_test.dart` add `a compact landscape starts unscrolled with low pins clear`:

- pump 360×320, text scale 1.0, `initialSiteId: MiningSiteId.graniteCrater`, `reducedMotion: true`, and a normal next goal;
- pump enough frames for the post-frame scroll callback;
- assert the `Scrollable` maximum scroll extent is positive;
- assert the scroll offset remains zero even though an initial site was supplied;
- assert Granite Crater's keyed 44dp pin rectangle does not overlap the goal-strip/slot rectangle;
- rely on the existing 640×360 rotation/semantics tests to prove normal landscape still has zero extent; do not duplicate that whole scenario here.

Add `a compact landscape goal scrolls into the slot-clear band`:

- use a custom `MiningNextGoalView` whose target is `MiningGoalTarget.siteStep(MiningSiteId.graniteCrater)`;
- pump 320×320, text scale 1.0, `reducedMotion: true`;
- tap `world-map-next-goal` and pump;
- assert the sheet names Granite Crater, the scroll offset is positive, and the keyed Granite pin target does not overlap the sheet/slot rectangle. At this size the slot-clear anchor should put the whole target right of the slot when the extent permits.

Add `the selected pin halo blooms outside the grown marker` in the pin group:

- pump 430×932 with the existing padding;
- assert `world-map-pin-carbonRidge-halo` is absent before selection;
- tap Carbon Ridge;
- assert the keyed halo is 51×51 within tolerance (`30 × 1.7`, because this viewport caps the pin diameter at 30), centred on the keyed pin target, while the pin target remains 44×44.

These tests may use production geometry keys; do not add tiny-window goldens for this polish fix.

- [ ] **Step 6: Run the focused screen tests and verify they fail**

Run the three new tests with `flutter test test/mining/presentation/world_map_screen_test.dart --plain-name '<test name>'`.
Expected: FAIL. The compact map has zero scroll extent or still initial-centres, goal scrolling still viewport-centres rather than using the slot-clear band, and no halo key exists.

- [ ] **Step 7: Implement compact scroll targeting and the halo geometry**

In `_WorldMapScreenState` in `lib/mining/presentation/world_map_screen.dart`:

- run the initial first/last-site centering only when `layout.landscape` is false. Compact landscape must start at scroll offset zero so the already visible pins are not dragged back under the slot; normal landscape is unaffected because its extent is zero.
- keep portrait `_scrollToSite` centred in the whole viewport.
- for landscape `_scrollToSite`, centre the pin in the slot-clear horizontal band instead: in map-local coordinates compute `clearMin = slot.right - map.left + 22` and `clearMax = map.width - 22`; when the band has positive width use its midpoint as the desired pin-centre x, otherwise fall back to the viewport midpoint. Clamp the resulting offset through the existing scroll extent. This is a no-op in normal landscape because the extent is zero.

In `_PinMarker`, preserve the existing 1.25 growth and 1.7 halo design value. Give the halo container key `world-map-pin-<id>-halo`, place it as a `Positioned` child with equal negative left/top overhang `(d × (1.7 - 1.25)) / 2`, and set the marker stack's `clipBehavior` to `Clip.none`. Follow the existing negative-positioned overflow pattern in `star_map_screen.dart`; do not use `OverflowBox`, change the 44dp tap target, or alter alert/state colors.

- [ ] **Step 8: Run the focused screen tests and verify they pass**

Run the three focused tests from Step 6 plus:
`flutter test test/mining/presentation/world_map_screen_test.dart --plain-name 'scroll actions follow the extent across rotation'`
Expected: PASS.

- [ ] **Step 9: Update the design and project documentation**

Amend `docs/superpowers/specs/2026-12-24-horo-35-world-map-design.md` so the design authority states all of the following plainly:

- the measured landscape rows still fit every longitude without scrolling;
- a landscape or square window whose safe width is at most 440dp is the compact exception: it fills the free height, scrolls sideways, starts at scroll offset zero rather than centring the initial site, and scrolls explicit pin targets into the slot-clear band;
- add or footnote matrix rows for 360×320 and 360×360 compact behavior;
- at or below the same 440dp compact width the shared landscape header uses compact cash/gauge/Sell spacing while keeping cash, planet, toggle, cargo and Sell present; a no-map body keeps its existing orientation rules;
- extremely short or narrower-than-320dp windows that cannot fit even compact chrome remain extreme resize territory; no collapse control or second header row is being added.

Update the world-map paragraph in `CLAUDE.md` with the same compact fallback and remove any statement that landscape never scrolls.

- [ ] **Step 10: Run the task verification**

Run:
`flutter test test/mining/world_map_layout_test.dart test/mining/presentation/world_map_screen_test.dart test/mining/presentation/site_deck_screen_test.dart`
plus the focused shell test:
`flutter test test/mining/presentation/mining_shell_test.dart --plain-name 'map messages stay clear of the slot in both orientations'`
Expected: PASS on the host VM. Then run the world-map screen file on Chrome:
`CHROME_EXECUTABLE=/opt/google/chrome/chrome flutter test test/mining/presentation/world_map_screen_test.dart --platform chrome`
Expected: PASS, allowing the file's existing web skips.

- [ ] **Step 11: Commit**

```bash
git add lib/mining/world_map_layout.dart lib/mining/presentation/world_map_screen.dart lib/mining/presentation/mining_hud.dart lib/mining/presentation/mining_site_controls.dart lib/mining/presentation/site_deck_screen.dart lib/mining/presentation/mining_shell.dart test/mining/world_map_layout_test.dart test/mining/presentation/world_map_screen_test.dart test/mining/presentation/site_deck_screen_test.dart test/mining/presentation/mining_shell_test.dart docs/superpowers/specs/2026-12-24-horo-35-world-map-design.md CLAUDE.md docs/superpowers/plans/2026-12-25-horo-35-world-map-deferred-polish.md
git commit -m "fix(HORO-35): keep narrow landscape pins reachable"
```

### Task 2: Complete slot guidance and compact suffix hardening

> **Controller amendment (Ruling 5, post-review):** the uncapped-detail design this task originally specified is superseded. Review measurement against the longest real copy (the ~140-character storage-full recall sequence) proved uncapped scaling paints it at ~5.9dp — unreadable. The shipped detail is instead capped at **6 wrapped lines**: every common copy (including the motivating commission guidance at 3–5 lines) still paints complete, and only genuinely extreme sequences ellipsize — readably, at worst-case ~10.4dp. The compact title row is likewise corrected: uniform row scaling regressed suffix readability versus the pre-existing flex priority, so the compact form restores the width-bounded priority layout (title yields first, suffixes natural whenever they fit) with scaling reserved for genuinely extreme widths, and the slot form keeps the scaled-unit row it already had. The metric regression test must run its functional assertions on Chrome too, not skip.


**Files:**
- Modify: `lib/mining/presentation/mining_next_goal_strip.dart`
- Modify: `test/mining/presentation/mining_next_goal_strip_test.dart`
- Modify: `docs/superpowers/specs/2026-12-24-horo-35-world-map-design.md`

**Interfaces:**
- Consumes: `MiningNextGoalStripLayout.slot` and `.compact` from Task 1's unchanged slot geometry.
- Produces: no public API change. The slot detail is no longer line-capped; the compact layout remains 48dp high.

- [ ] **Step 1: Write the failing real-copy slot test**

In the slot group of `test/mining/presentation/mining_next_goal_strip_test.dart`, add `real commission guidance paints complete in narrow landscape slots` using exactly:

- title: `Reach the Landing Basin Motherlode`
- detail: `Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.`
- height 116, text scale 1.3, and both slot widths 300 and 220.

For each width assert `tester.takeException()` is null, the detail `RenderParagraph.didExceedMaxLines` is false, the detail's painted rect stays inside the strip, and the final words of the detail have selection boxes (probe the last several characters rather than only the first glyph, so end-ellipsis cannot pass). Use the measured Orbitron natural heights as the oracle: 60dp (three lines at exactly 20.0dp line height) in the 300dp slot's available text width and 100dp (five lines) in the 220dp slot's available text width, with the existing 0.5dp tolerance style. These are the controller-amended values from Ruling 3: the original 70/98 figures were measured with the fallback test font, not the real Orbitron the test harness loads; the implementer verified the real-Orbitron metrics on the VM harness across three independent checks. At 300 the painted rect height must equal the natural height, proving no scale-down there; at 220 the painted height may be smaller because the slot's intended vertical scale-down engages, but every glyph must still be present and inside the strip.

Line-count expectations after the Ruling 3 correction: three lines at the 300dp slot's actual text-column width after the flag/icon/chevron chrome, and five at 220dp. The test must load the real Orbitron font exactly like the harness's existing metric tests do, because the fallback test font measures five/seven lines instead and must not be allowed to satisfy the oracle.

- [ ] **Step 2: Run the real-copy test and verify it fails**

Run: `flutter test test/mining/presentation/mining_next_goal_strip_test.dart --plain-name 'real commission guidance paints complete in narrow landscape slots'`
Expected: FAIL because the slot detail is capped at two lines and the trailing glyphs have no boxes.

- [ ] **Step 3: Remove the slot detail's line cap**

In `lib/mining/presentation/mining_next_goal_strip.dart`, remove `maxLines` and `TextOverflow.ellipsis` from only `MiningNextGoalStripLayout.slot`'s detail `Text`, leaving it to wrap as many lines as the authored copy needs. The slot's existing bounded-width/unbounded-height column and outer `FittedBox(scaleDown)` are the designed constraint: wide slots paint at ambient scale, while the narrowest slot scales the complete copy instead of ellipsizing it. Update the nearby two-line comment. Do not change the slot height, padding, title-row scaling, standard layout, or compact layout.

- [ ] **Step 4: Run the real-copy and existing slot tests**

Run: `flutter test test/mining/presentation/mining_next_goal_strip_test.dart`
Expected: PASS. If the measured natural heights differ materially from Step 1, stop and report the actual width/height/line metrics rather than silently weakening the oracle.

- [ ] **Step 5: Write the failing compact-overflow regression test**

Add `extreme compact suffixes scale without flex overflow` using a compact width of 220, text scale 1.3, a long Motherlode title, `rewardCash: 90000000`, and a large cash/cost pair. Assert no exception, reward and cash both exist, neither suffix `didExceedMaxLines`, both suffixes paint inside the strip's right edge, and the detail still renders on its own line.

- [ ] **Step 6: Run the compact regression and verify it fails or is proven already fixed**

Run the new test. If it passes without a production change, keep it as the regression proof and do not rewrite the compact row merely for style. If it fails with `RenderFlex` overflow or suffix loss, implement the smallest fix: use the same bounded `SizedBox(width: constraints.maxWidth) → FittedBox(scaleDown) → Row(mainAxisSize.min)` title-row shape as the slot for the compact title row, factoring a private shared title-row widget only if both call sites remain shorter/clearer. Do not cap the suffixes with ellipsis and do not change compact height or detail maxLines.

- [ ] **Step 7: Update the design note**

In the spec's Next goal section, state that the map slot does not line-cap the guidance: wide slots paint every wrapped line at ambient scale, while the narrowest fixed slot scales the complete copy down rather than ellipsizing it.

- [ ] **Step 8: Run task verification**

Run:
`flutter test test/mining/presentation/mining_next_goal_strip_test.dart`
and then the same file on Chrome:
`CHROME_EXECUTABLE=/opt/google/chrome/chrome flutter test test/mining/presentation/mining_next_goal_strip_test.dart --platform chrome`
Expected: PASS with existing web skips.

- [ ] **Step 9: Commit**

```bash
git add lib/mining/presentation/mining_next_goal_strip.dart test/mining/presentation/mining_next_goal_strip_test.dart docs/superpowers/specs/2026-12-24-horo-35-world-map-design.md
git commit -m "fix(HORO-35): fit complete slot guidance"
```

### Task 3: Decode memory bound and honest layout API

**Files:**
- Modify: `lib/mining/presentation/world_map_screen.dart`
- Modify: `lib/mining/presentation/mining_shell.dart`
- Modify: `lib/mining/world_map_layout.dart`
- Modify: `test/mining/presentation/world_map_screen_test.dart`
- Modify: `test/mining/world_map_layout_test.dart`
- Modify: `CLAUDE.md`
- Possibly regenerate: `test/mining/presentation/goldens/world_map_430x932.png`
- Possibly regenerate: `test/mining/presentation/goldens/world_map_874x402.png`

**Interfaces:**
- Consumes: the Task 1 compact-aware `WorldMapLayout` and `_MapImage` call site.
- Produces: `_MapImage(logicalWidth: ...)` internally; no public screen API change. `worldMapCanvasLayout` is deleted; later code must use `WorldMapLayout.map` directly for shell bounds.

- [ ] **Step 1: Write the failing decode-size tests**

Extend `_pumpMap` in `test/mining/presentation/world_map_screen_test.dart` with an optional `devicePixelRatio` parameter defaulting to 1. Scale the physical size and fake view padding by that ratio so the logical size stays unchanged.

Add `the map image decode width is bounded by display density`:

- pump 430×932 with existing padding at DPR 1;
- inspect `tester.widget<Image>(find.byKey(const Key('world-map-image'))).image`;
- assert it is a `ResizeImage`, `width == 1536`, and `height == null` (the logical art width is 1215, so the first-mip floor binds);
- pump the same logical geometry at DPR 2 and assert `width == 2430` (1215 × 2), proving physical-pixel scaling.

- [ ] **Step 2: Run the decode tests and verify they fail**

Run the new test. Expected: FAIL because the provider is the plain asset provider with no resize bound.

- [ ] **Step 3: Implement DPR-aware width-only decode sizing**

Pass `layout.image.width` into `_MapImage` at its one call site. In `_MapImage`, use `cacheWidth` equal to:

`max(1536, ceil(logicalWidth × MediaQuery.devicePixelRatioOf(context)))`

Use a named constant and a short comment that 1536 is the first half-size mip of the 3072-wide Earth art, bounding worst-case decode memory while avoiding the quality loss of exact small-target decode resizing. Supply width only so the source aspect ratio is preserved; do not use `useLogicalCacheSize` because canonical Flutter 3.47.4 does not provide it. Do not add precaching, asset variants, a custom codec, or image quality changes.

- [ ] **Step 4: Run decode and image fallback tests**

Run:
`flutter test test/mining/presentation/world_map_screen_test.dart --plain-name 'the map image decode width is bounded by display density'`
plus the existing failed-image fallback test. Expected: PASS.

- [ ] **Step 5: Remove the misleading canvas-layout shape**

Delete `worldMapCanvasLayout` and its doc block from `lib/mining/world_map_layout.dart`. In `lib/mining/presentation/mining_shell.dart`, replace the two portrait-only uses with `mapLayout.map.top` and `mapLayout.map.bottom` respectively. Delete the now-invalid `canvas band` group from `test/mining/world_map_layout_test.dart` and remove the helper description from `CLAUDE.md`.

Do not introduce a replacement `WorldMapLayout`-returning helper. If a future overlay needs slot-free bounds, it can compute a plain rectangle then.

- [ ] **Step 6: Run layout and shell regression tests**

Run:
`flutter test test/mining/world_map_layout_test.dart`
and:
`flutter test test/mining/presentation/mining_shell_test.dart --plain-name 'map messages stay clear of the slot in both orientations'`
Expected: PASS with unchanged message geometry.

- [ ] **Step 7: Check canonical golden impact**

Run the two world-map golden tests using the canonical toolchain:
`/home/opc/opt/flutter-3.47.4-x64/flutter-x64 test test/mining/presentation/visual_parity_golden_test.dart --plain-name 'World map'`

If only the two world-map goldens differ, regenerate them with the same canonical command's `--update-goldens` mode and report checksums plus whether the visible difference is confined to image resampling. Do not regenerate unrelated goldens. If any non-golden test fails, fix the implementation rather than accepting the failure.

- [ ] **Step 8: Commit**

```bash
git add lib/mining/presentation/world_map_screen.dart lib/mining/presentation/mining_shell.dart lib/mining/world_map_layout.dart test/mining/presentation/world_map_screen_test.dart test/mining/world_map_layout_test.dart CLAUDE.md test/mining/presentation/goldens/world_map_430x932.png test/mining/presentation/goldens/world_map_874x402.png
git commit -m "perf(HORO-35): bound world map image decode"
```

### Task 4: Test realism, rendered-header geometry, and bounded clip oracle

**Files:**
- Modify: `test/mining/presentation/mining_site_controls_test.dart`
- Modify: `test/mining/presentation/mining_shell_test.dart`

**Interfaces:**
- Consumes: production behavior from Tasks 1-3; no production interface changes.
- Produces: a smaller controlled-tree first-line visibility oracle. Later reviewers should treat deliberate private-type-name collisions as the documented residual limitation, not as a request to prove arbitrary render trees.

- [ ] **Step 1: Make the pill guard test realistic**

In `test/mining/presentation/mining_site_controls_test.dart`, in `surveying one site then switching to another surveyed site accepts Build at once`, tap `site-card-carbonRidge-survey` immediately after the initial prospect pump, pump once, and assert `surveyed == [MiningSiteId.carbonRidge]` before repumping the explicit surveyed fixture. Keep the explicit repump because the harness records callbacks without mutating the fixture.

Run:
`flutter test test/mining/presentation/mining_site_controls_test.dart`
Expected: PASS.

- [ ] **Step 2: Compare the landscape message panel with the rendered header**

In the landscape branch of `map messages stay clear of the slot in both orientations` in `test/mining/presentation/mining_shell_test.dart`, import `SiteDeckLandscapeHeader` from `mining_site_controls.dart`, find its rendered rect, and assert `panel.top` is within 0.5dp of `header.bottom + 8`. Keep the existing constant-based assertion because it pins the specified 74+8 contract.

Run the focused test:
`flutter test test/mining/presentation/mining_shell_test.dart --plain-name 'map messages stay clear of the slot in both orientations'`
Expected: PASS.

- [ ] **Step 3: Write failing oracle controls for Stack and decoration behavior**

Add a control test proving the two `RenderStack` cases:

1. a direct child's layout geometry stays inside the Stack while paint (for example through `FractionalTranslation`) crosses the Stack bounds but remains inside the test viewport: pass the viewport-sized rectangle as `panelContent` so the line passes the content-bound check, and `_expectFirstLineVisible` must pass overall because Flutter's `RenderStack` does not clip mere paint overflow;
2. a positioned child's layout geometry overflows the Stack while the line still remains inside the test viewport: again pass the viewport-sized rectangle as `panelContent`; `_expectFirstLineVisible` must throw `TestFailure` specifically because `_hasVisualOverflow` activates the real Stack clip, not because the line left the content rect.

Add a decoration control: a custom `Decoration`/`BoxPainter` whose painter calls `canvas.clipRect` over only the top half without saving must make `_expectFirstLineVisible` throw. The existing production-panel positive test supplies the concrete background `BoxDecoration` case.

Run those controls. Expected: the first Stack leg and/or decoration negative control fail under the current conservative/blanket-whitelisted oracle.

- [ ] **Step 4: Harden and simplify the oracle**

In `test/mining/presentation/mining_shell_test.dart`:

- track `childOnPath` while walking ancestors and pass it to the exact-clip evaluator;
- special-case exact `RenderStack` using `describeApproximatePaintClip(childOnPath)`, accepting only a null clip or exactly the stack's bounds rect and failing closed otherwise; remove `RenderStack` from generic bounds clippers;
- remove blanket trust of `RenderDecoratedBox`: accept only `DecorationPosition.background` with exact runtime type `BoxDecoration`, and fail closed otherwise;
- remove `RenderListWheelViewport` and the other generalized bounds-clip entries not present in the controlled panel ancestor chain (`RenderAnimatedSize`, `RenderConstraintsTransformBox`, `RenderEditable`, `RenderFittedBox`, `RenderFlex`, `RenderFlow`, `RenderWrap`, `_RenderSingleChildViewport`) rather than maintaining a miniature rendering-engine audit;
- retain `_RenderTheater` as a bounds clipper and the existing fail-closed handling for custom, non-rect, sliver, shader-mask, and otherwise unknown render objects;
- remove imports orphaned by the pruning.

Do not try to solve deliberate private-type-name collisions; leave a concise comment that the oracle is scoped to the controlled test tree.

- [ ] **Step 5: Run focused oracle verification**

Run:
`flutter test test/mining/presentation/mining_shell_test.dart --plain-name 'a map message still shows a line at 360x640 text 1.3'`
`flutter test test/mining/presentation/mining_shell_test.dart --plain-name 'the first-line visibility check fails on a real clip'`
`flutter test test/mining/presentation/mining_shell_test.dart --plain-name 'the first-line visibility check fails closed on unverified paint'`
plus the new Stack/decoration controls.
Expected: PASS. Then run the full `test/mining/presentation/mining_shell_test.dart` file.

- [ ] **Step 6: Record analyzer-drift evidence without changing imports**

Run host `flutter analyze --no-pub` and canonical `/home/opc/opt/flutter-3.47.4-x64/flutter-x64 analyze --no-pub`. Report that the four branch-added Material-import infos are unavoidable host SDK migration noise and canonical analysis is clean. Make no source change for this item.

- [ ] **Step 7: Commit**

```bash
git add test/mining/presentation/mining_site_controls_test.dart test/mining/presentation/mining_shell_test.dart
git commit -m "test(HORO-35): harden deferred world map oracles"
```

## Final verification expected after all tasks

- Focused host VM suites for every touched test file.
- Focused Chrome suites with `CHROME_EXECUTABLE=/opt/google/chrome/chrome` for `world_map_screen_test.dart` and `mining_next_goal_strip_test.dart`.
- Canonical Linux x64 Flutter 3.47.4 format/analyze and the world-map golden suite.
- A visual review of any regenerated map golden plus a narrow-landscape/selected-pin browser capture before the PR body is updated.
- Push the resulting commits to the existing PR branch and wait for native CI; do not merge or close PR #77.
