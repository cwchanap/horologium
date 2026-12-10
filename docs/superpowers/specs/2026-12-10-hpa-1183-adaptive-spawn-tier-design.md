# HPA-1183 — Planet-local adaptive Spawn tier: design

**Status:** design for review; no runtime changes in this commit.  
**Linear:** [HPA-1183](https://linear.app/cwchanap/issue/HPA-1183/mining-economy-spawn-tier-follows-the-planets-best-rig-t5-spawn-t2)  
**Baseline:** main at `ac2c94adb3f2a26d7336c670a9bc6523e5a944fa` (HPA-1240 and HPA-1192 merged).  
**Delivery:** this draft PR becomes the single implementation PR for HPA-1183.

## Outcome

Reduce merge fodder after the player earns their first T5 on a planet. The normal Spawn action buys T1 until that planet holds a T5, then T2 at the existing T2 price. This is the owner-confirmed single step (Dec 9); it is not a selectable tier or an economy retune.

| Highest rig held on that planet | Default Spawn | Homeworld cost | Lunar cost | Build candidates |
| --- | --- | ---: | ---: | --- |
| None or T1–T4 | T1 | 25 | 40,000 | T2–T5 |
| T5 | T2 | 50 | 80,000 | T3–T5 |

Build still picks the highest affordable candidate, not necessarily the next tier. With a Homeworld T5 and 49 cash, Spawn is disabled (Need 50 cash.) and Build hidden. At 50–99, only Spawn is offered; at 100, Build T3 is also available. A full dock disables Spawn and hides Build; busy retains the existing disabled semantics. Never silently fall back to T1.

## Reuse survey and state ownership

| Existing seam (main) | Change |
| --- | --- |
| `MiningSave` in `lib/mining/mining_state.dart`: immutable docks and flat site progress, `storedCargo(content, planet)` already iterates `content.planet(planet).sites` | Add one pure read method `spawnTier(MiningContentRegistry content, MiningPlanetId planet)`; no new owner, field, cache or registry. |
| `MiningContentRegistry.rigCost` in `mining_content.dart` | Reuse unchanged (base T1 cost × 2^tier.index). |
| `MiningController.spawnRig` (lines 195–228) | Resolve omitted tier at execution inside the existing serialized accrue/validate/save mutation. Explicit tiers remain exact. |
| `FleetDockView.from` | Project the shared tier, price, disabled reason, hint and strictly-higher Build lower bound. |
| `presentation/mining_shell.dart` (`_spawnRig`, `_spawnRigTier`, `_runSheetAction`) | Default Spawn invokes omitted tier; Build keeps explicit tier. Preserve drag guard, busy, save-result, selection, SFX and navigation lifecycle. |
| `presentation/fleet_dock.dart` (`_SpawnHex`, `_BayButton`) | Reuse hex, tier art, compact price and existing tier chip styling; no dock geometry or gesture change. |
| `next_goal_view.dart` (`_spawnGoal`, lines 750–775) | Discovered additional player-facing T1 assumption: use the same rule for the target planet's spawn cost in copy, cash gate and sell-to-afford projection. No other goal policy change. |

### Domain rule

`MiningSave.spawnTier(content, planet)` considers all four bays in `docks[planet]` plus all placements in the three authored sites from `content.planet(planet).sites`. Count dry/idle and working rigs alike, on any site (not just the open screen). Null bays and empty sites contribute nothing. It can short-circuit on a T5; otherwise returns T1. This is exactly max(T1, highest tier − 3) for the current five-tier content. Do not implement an unrequested higher-tier progression system. The method takes an explicit planet to support goal projections, not an implicit global search.

No persisted change: recall, deploy, merge, planet travel and reload simply read current ownership. A T5 made by any supported merge/upgrade/build immediately changes that planet's next Spawn projection, and moving it from dock to site does not revert the tier. Relaunch uses the existing fresh state and returns to T1. The other planets remain independent.

### Controller and shell contract

Change signature to `Future<MiningActionResult> spawnRig({RigTier? tier})`. Inside the mutation, accrue once, determine active planet from candidate state, choose first empty bay as today, resolve `final purchasedTier = tier ?? candidate.state.spawnTier(content, planetId)`, and validate cash against `rigCost(planetId, purchasedTier)`. Debit that price and insert that tier in the same single save, publish after save. Preserve full/poor failure priority, unchanged state on rejection or failed persistence and existing result's filled bay ID. No extra save. No special handling for explicit T1 even when adaptive default is T2; the public explicit-tier API is intentionally still available.

The shell uses a common purchase handler with an optional explicit tier (e.g. `_spawnRig() => _spawnRigTier(null)` and `void _spawnRigTier(RigTier? tier)`), invoking `_controller.spawnRig()` when null and `spawnRig(tier: tier)` for Build. Keep the existing `_dragSource` guard and `_runSheetAction` handling. Avoid deriving the success toast from the next offer: the purchase itself may create the first T5 and change the offer. Use the already-supported successful `MiningActionResult.message` to return the actual purchased tier (e.g. 'T2 rig spawned.'); `_runSheetAction` already prefers result.message, so no new action-result field or helper callback is needed. Set the existing `_selectedBayId = result.dockBayId` and `_selectionFromSpawn = true` only through its guarded success callback; preserve one rig cue and late/failure behavior. The explicit Build callback remains `ValueChanged<RigTier>`.

### UI contract

Linear attachments: **Mockup: spawn tier follows best rig (PNG)** and **(HTML)**, C1/C2, base 390×844, crop starts y=560. The HTML describes a cyan T2 chip at the upper-right of the spawn art and '+ 50' in the existing price region. It is a conceptual overlay, not a new layout. The latest issue text explicitly refines Build to tiers strictly above Spawn; the older HTML note 'Build stays as it is' does not override that requirement.

- `FleetDockView.spawnTier` is required, populated from the shared state read. Derive `spawnCost` with `rigCost`; keep busy > full > insufficient-cash order, normal hint 'Spawn a T2 rig for 50 cash.' and disabled 'Need 50 cash.' (formatMiningCash). Use `RigTier.values.skip(spawnTier.index + 1)` for Build candidates. Its existing hint/cost/visibility/disabled behavior otherwise stays.
- Keep C1 T1 look unchanged (existing icon/art and price, no extra chip required); C2 shows tier-matched existing T2 art plus a small visible cyan T2 chip and '+ 50'. Use the existing _BayButton tier typography/colors as reference. Overlay the chip beside the art without stealing space from the price; exclude decorative chip from duplicate semantics because the hex already has the tier/price label. Preserve `fleet-dock-spawn` key, 60×44 portrait / 56×56 landscape target, compact price, drag geometry and selection interactions. Same widget in both axes; no new art or audio.
- Verify C1 and C2 at 390×844, plus 360×640 and 874×402 for fit and visibility; Frontier compact T2 costs must not clip, especially 80K/8.00M. Busy/full/poor controls keep disabled semantics and no duplicate Build offer.
- `MiningNextGoalView._spawnGoal` should compute `cost = content.rigCost(planet.id, state.spawnTier(content, planet.id))` and use it for the existing generic 'Spawn a rig for … cash' string and `_cashGoal` cost, preserving all navigation/recall/deploy priorities and wording otherwise. This narrow correction prevents Site Deck from saying Spawn is ready at an obsolete T1 price.

## Verification and boundaries

Regression tests cover derived rule and all planets, T5 at any dock/site (including idle rigs), cross-planet isolation, queue ordering, explicit buys, first free bay, exact price and one save/reload, failures, Relaunch, Build thresholds, next-goal affordability, chip/price/accessibility, shell success copy/selection and existing drag/tap interactions. No save migration, pricing or simulation changes, new tiers, new art/SFX, map widening, or map merges. The only intended behavior change is adaptive default purchase/offer and matching guidance. Fewer clicks are intended; no per-tier price or frozen journey policy change.

Keep `test/integration/merge_mining_journey_test.dart` unchanged: all purchases are explicit. Both existing cadences must pass, with Io 110.22h/312.22h and second-run ratios 0.728/0.750 on this baseline. If HPA-1184 lands first, take its approved frozen values on the new base instead, without modifying journey policy here. A later HPA-1185 merge into T5 is automatically covered by the state rule; neither ticket blocks this one.

End-to-end acceptance: execute the browser MCP workflow on one Flutter web build, using deterministic persisted fixtures to seed late-game and frontier cases and the real UI for purchase/travel/reload. Compare screenshots to Linear C1/C2 at 390×844 (crop dock only for comparison, full screen also checked) and capture portrait/landscape fit evidence. No human approval criterion and no native E2E duplication; repository-required native compile gates still apply. See implementation plan for the scenario matrix and commands.
