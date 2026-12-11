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
| `presentation/fleet_dock.dart` (`_SpawnHex`, `_BayButton`) | Reuse hex, tier art and compact price; extract one private `_TierLabel` and share the existing tier-color rule with bay styling. No dock geometry or gesture change. |
| `next_goal_view.dart` (`_spawnGoal`, lines 750–775) | Discovered additional player-facing T1 assumption: use the same rule for the target planet's spawn cost in copy, cash gate and sell-to-afford projection. No other goal policy change. |

### Domain rule

`MiningSave.spawnTier(content, planet)` considers all four bays in `docks[planet]` plus all placements in the three authored sites from `content.planet(planet).sites`. Count dry/idle and working rigs alike, on any site (not just the open screen). Null bays and empty sites contribute nothing. It can short-circuit on a T5; otherwise returns T1. Implement the explicit T5 → T2 check only, not a general highest-tier arithmetic or progression system. The method takes an explicit planet to support goal projections, not an implicit global search.

No persisted change: recall, deploy, merge, planet travel and reload simply read current ownership. A T5 made by any supported merge/upgrade/build immediately changes that planet's next Spawn projection, and moving it from dock to site does not revert the tier. Relaunch uses the existing fresh state and returns to T1. The other planets remain independent.

### Controller and shell contract

Change signature to `Future<MiningActionResult> spawnRig({RigTier? tier})`. Inside the mutation, accrue once, determine active planet from candidate state, choose first empty bay as today, resolve `final purchasedTier = tier ?? candidate.state.spawnTier(content, planetId)`, and validate cash against `rigCost(planetId, purchasedTier)`. Debit that price and insert that tier in the same single save, publish after save. Preserve full/poor failure priority, unchanged state on rejection or failed persistence and existing result's filled bay ID. No extra save. No special handling for explicit T1 even when adaptive default is T2; the public explicit-tier API is intentionally still available.

The shell uses a common purchase handler with an optional explicit tier (e.g. `_spawnRig() => _spawnRigTier(null)` and `void _spawnRigTier(RigTier? tier)`), invoking `_controller.spawnRig()` when null and `spawnRig(tier: tier)` for Build. Keep the existing `_dragSource` guard and `_runSheetAction` handling. Avoid deriving the success toast from the next offer: the purchase itself may create the first T5 and change the offer. For **every** successful spawn (default or explicit), the controller sets `MiningActionResult.message` to `'${purchasedTier.name.toUpperCase()} rig spawned.'`. Remove the shell's duplicate `successMessage:` argument from `_spawnRigTier`; `_runSheetAction` already prefers `result.message`. No new action-result field or helper callback is needed. Switch the shell handler together with the view price and tier art in Step 2, so no intermediate commit advertises one tier and purchases another. Set the existing `_selectedBayId = result.dockBayId` and `_selectionFromSpawn = true` only through its guarded success callback; preserve one rig cue and late/failure behavior. The explicit Build callback remains `ValueChanged<RigTier>`.

### UI contract

Linear attachments: **Mockup: spawn tier follows best rig (PNG)** and **(HTML)**, C1/C2, base 390×844, crop starts y=560. Both the PNG and HTML have been inspected during review. The PNG's C2 overlay places a cyan T2 chip beside the rig near the right hex edge and '+ 50' in the existing price region. It is a conceptual overlay, not a new layout: the annotation bubble is not app UI, and C1/C2 reuse the same underlying dock capture. `MiningHex` clips to a pointy-top polygon, so a literal upper-right overlay can cross the clip. Re-open the PNG before UI work; preserve the visual intent, not the unsafe exact chip offset. The latest issue text explicitly refines Build to tiers strictly above Spawn; the older mockup note 'Build stays as it is' does not override that requirement.

- `FleetDockView.spawnTier` is required, populated from the shared state read. Derive `spawnCost` with `rigCost`; keep busy > full > insufficient-cash order, normal hint 'Spawn a T2 rig for 50 cash.' and disabled 'Need 50 cash.' (formatMiningCash). Use `RigTier.values.skip(spawnTier.index + 1)` for Build candidates. Its existing hint/cost/visibility/disabled behavior otherwise stays.
- Keep C1 T1 look unchanged (existing icon/art and price, no extra chip required); C2 shows tier-matched existing T2 art plus a small visible cyan T2 chip and '+ 50'. Extract `_TierLabel(tier)` from `_BayButton` and share the tier-color rule (T1/T2 `MiningTheme.accent`, T3+ existing lavender) with the bay fill/border so its appearance stays unchanged. Reuse this label in `_SpawnHex` for T2 only. Prefer an inset lower-right overlay near the art, consistent with C2, or bottom-centre over the art as in the bays if needed for fit. Keep the entire label inside the clipped hex, separate from the price row, and exclude the Spawn chip from duplicate semantics because the hex already has the tier/price label. Preserve `fleet-dock-spawn` key, 60×44 portrait / 56×56 landscape target, compact price, drag geometry and selection interactions. Same widget in both axes; no new art or audio.
- Verify C1 and C2 at 390×844, plus 360×640 and 874×402 for fit and visibility; Frontier compact T2 costs must not clip, especially 80K/8.00M. Widget tests must locate the Spawn chip within its hex, transform its four painted bounds corners into the actual hex's local coordinates, and assert all four are inside `miningHexPath(hexSize)` (with room for the stroke); check the price remains visible and separate. Busy/full/poor controls keep disabled semantics and no duplicate Build offer.
- `MiningNextGoalView._spawnGoal` should compute `cost = content.rigCost(planet.id, state.spawnTier(content, planet.id))` and use it for the existing generic 'Spawn a rig for … cash' string and `_cashGoal` cost, preserving all navigation/recall/deploy priorities and wording otherwise. This narrow correction prevents Site Deck from saying Spawn is ready at an obsolete T1 price.

## Verification and boundaries

Regression tests cover the derived rule, T5 at any dock/site (including idle rigs), cross-planet isolation, queue ordering, explicit buys, first free bay, exact price and one save, failures, Build thresholds, next-goal affordability, chip/price/accessibility, shell success copy/selection and existing drag/tap interactions. Reuse the existing save/reload and Relaunch reset coverage (Relaunch produces `MiningSave.initial`); fresh-state rule tests establish T1 after reset without duplicate feature-specific reset tests. No new golden or baseline updates are expected: the current visual parity fixtures hold at most T2, and the shared bay label must render identically. No save migration, pricing or simulation changes, new tiers, new art/SFX, map widening, or map merges. The only intended behavior change is adaptive default purchase/offer and matching guidance. Fewer clicks are intended; no per-tier price or frozen journey policy change.

Keep `test/integration/merge_mining_journey_test.dart` unchanged: all purchases are explicit. Both existing cadences must pass, with Io 110.22h/312.22h and second-run ratios 0.728/0.750 on this baseline. If HPA-1184 lands first, take its approved frozen values on the new base instead, without modifying journey policy here. A later HPA-1185 merge into T5 is automatically covered by the state rule; neither ticket blocks this one.

End-to-end acceptance: use browser MCP on one served Flutter web build with just two validated Homeworld fixtures (C1 no T5; C2 local T5). Capture both at 390×844, 360×640 and 874×402; compare dock crops and full screens with the PNG/HTML's visual contract, allowing the inset chip placement and different seeded bay occupancy. At the reference viewport tap real Spawn once per fixture, verify actual tier/debit/selection, and check the C2 persisted result on reload. Assert the seeded cash/dock state before purchase to detect silent recovery. Leave affordability edges, travel, Relaunch, Build/merge transitions and Site Deck policy to focused automated tests. No human approval criterion or native E2E duplication; repository-required native compile gates still apply. See implementation plan for pass/fail checks and commands.
