# HPA-1244 — Mining balance and depth progression design

- Linear: [HPA-1244](https://linear.app/cwchanap/issue/HPA-1244/mining-balance-exponential-mine-hp-yield-by-mine-size-and-re-tuned)
- Prerequisites: [HPA-1243 / PR #57](https://github.com/cwchanap/horologium/pull/57), [HPA-1241 / PR #58](https://github.com/cwchanap/horologium/pull/58), both merged. Main already has the progressive 8×22 map, exact deterministic per-mine accrual, dry/idle UI, and persisted `everExhausted`; production max HP is still null.
- Related: HPA-1240 drag/drop is not a dependency; its later move action will use these final rules.
- Status: proposed design; numeric baseline and owner decisions are from Linear, not a measured Dart journey. Implementation remains in this same draft PR.

## 1. Outcome and boundaries

Digging, not Surveying, opens a site's depth. A fresh site exposes pockets. Exhaust two distinct mines in each preceding band, move the rigs deeper with the existing tap/recall/deploy flow, and reach the endless Motherlode. Production starts before commissioning; mastery still means all three sites commissioned. Earlier bands remain playable. Do not introduce new mechanics, state fields, another simulator, a currency, tutorial state, drag/drop, art or SFX. No save migration or legacy gameplay path.

Keep MainMenu → MiningShell → MiningController → MiningSimulation / MiningSaveRepository. Content owns numbers; the controller alone accrues, mutates and persists; state-derived views and the shell own presentation. Reuse the exact event kernel and existing audio, geometry, cap, and refill contracts from #58.

## 2. Authored numbers

Base units, not display units:

| Planet | Pocket HP | Seam HP | Lode HP | T1 pocket at Extraction 0 | Display scale |
| --- | ---: | ---: | ---: | --- | ---: |
| Homeworld | 900 | 3,600 | 14,400 | 90 s | 1 |
| Lunar Frontier | 72,000 | 288,000 | 1,152,000 | 2 h | 10 |
| Mars Frontier | 90,000 | 360,000 | 1,440,000 | 2.5 h | 100 |
| Ceres Frontier | 144,000 | 576,000 | 2,304,000 | 4 h | 1,000 |
| Io Frontier | 360,000 | 1,440,000 | 5,760,000 | 10 h | 10,000 |

All fifteen sites use their planet's pocket HP, multiplied by 1/4/16 for pocket/seam/lode; Motherlode max HP is null. Keep the same four/three/two/one authored deposit order, per-mine caps 1/2/3/4 and site cap four. Damage per second is the existing `10 × rigRateMultiplier(tier) × extractionRateMultipliers[level]` (10, 15, 22.5, 32.5, 45 at Extraction 0, doubled at 5); do not scale the kernel or save values. Refill is the existing fixed two hours; the 24-hour offline cap and full-storage pause (both yield and HP) stay.

Author one table of pocket HP in MiningContentRegistry and derive the finite values by band, no 135-entry manual table. Keep the existing test seam `stellarMining(maxMineHp: ...)` but make omitted override use production HP, explicitly supplied maps replace it (including explicit empty map for narrow unlimited-mechanics tests); no runtime feature toggle. Migrate legacy test fixtures to meaningful finite histories/explicit overrides rather than reintroducing Surveying gating or legacy economy modes.

| Band | Yield & capacity multiplier | Rig cap |
| --- | ---: | ---: |
| Pocket | 1 | 1 |
| Seam | 2 | 2 |
| Lode | 3 | 3 |
| Motherlode | 4 | 4 |

Divide all 15 authored base rates and capacities by four, keeping baseCapacity = baseRate × 7200 seconds. For each placement use its unique adjacent deposit's width as the band multiplier. Rate = new base rate × Extraction × sum(tier rate multiplier × band multiplier over working placements). Capacity = new base capacity × Logistics × sum(tier capacity multiplier × band multiplier over ALL placements, including dry). Four Motherlode rigs with identical tiers/tech match the pre-change site rate and capacity; four pockets with identical rigs yield one-quarter. Mixed tiers/bands are weighted individually, not by deepest band or a separate aggregate multiplier. Dry rigs contribute capacity but zero rate; full cargo stops production and drain but preserves nominal working rate. Storage window at T1 with no tech remains 2h if continuously working; dry mines may make FULL IN later or absent. Extraction/Logistics retain their existing independent multipliers.

Replace tier-only effectiveSiteRate/Capacity callers with placement-aware inputs, resolving target through existing uniqueAdjacentDeposit / SiteMiningLayout. Prefer one canonical calculation in MiningContentRegistry (typed placements or explicit tier+deposit size contributions; avoid introducing content→state import cycle). Use an existing layout grouping or small pure helper to assemble contributions and retain original placement order. Do not leave old runtime tier-only overloads. Update SiteMetrics, event kernel (working placements at each boundary), projection, full-site summary, controller recall/projectCargo/Logistics, MineSiteView recall affordance, decoder normalization, shell full-cargo cue, and journey investment estimates together. Keep _authoredDecimal normalization and exact MiningAmount remainder projection; no rounding per tick or change to boundary ordering. Sale clears cargo only and never affects HP/history.

Six price changes only (CAD-free in-game cash):

| Item | Old | New |
| --- | ---: | ---: |
| Mars unlock | 16,000,000 | 10,000,000 |
| Silica Dunes unlock | 10,000,000 | 6,000,000 |
| Cobalt Chasm unlock | 25,000,000 | 15,000,000 |
| Mars T1 | 4,000,000 | 1,000,000 |
| Ceres T1 | 7,500,000 | 3,000,000 |
| Io T1 | 22,500,000 | 8,000,000 |

Retain shared rigCost tier doubling, all other authored costs, Io unlock/reward 90M, +50% sale multiplier per relaunch. Price changes flow to all views/goals from content.

## 3. Depth, placement, commissioning and save

Derive a small immutable depth read model from the existing site definition and ordered MineProgress list (e.g. in mining_state.dart or a small adjacent pure helper). For each band count distinct indices with everExhausted=true, clamped to 2 for gate/label. Pockets are open for unlocked sites. Each next band requires all previous bands opened and at least two distinct previous-band mines ever exhausted. Repeated depletion of a single pocket does not count twice. Refill does not relock anything. Use this one derivation in controller, placement view, decoder, deck and goal; no persisted depth or progress counter. Remove per-deposit requiredSurveyingLevel and _surveyingProgressionLevels; retain Surveying on site and planet definitions. Geometry stays independent of save/state.

Update evaluateMiningPlacement in mining_grid.dart to take unlocked deposit eligibility (e.g. set of allowed authored deposits plus rejection context) rather than surveyingLevel. Keep existing spatial/cap rejection precedence, unique adjacency, free cells, dry mine legality and site/per-mine limits; new bandLocked rejection provides the same progress-based copy through miningPlacementRejectionMessage. Pass ALL deposits for geometry/ambiguity checks, never filter the geometry to unlocked ones. Controller evaluates after accrual; MineSiteView placementAt and deployableCells use the same derivation from display state. No new controller move action here.

In deployRig replace unconditional commissioned=true with previous commissioned OR target band == Motherlode. Extract only the existing arrival/commissioning/mastery calculation into a private shared helper for future HPA-1240 (no unused public move API). Result.masteredPlanetId and any existing reward follow the successful persistence and false→true transitions; no new reward or sound. Commissioned stays true if the Motherlode is later empty; a first Motherlode arrival is the only new commissioning event. Recall/upgrade keep history; the exact post-recall capacity check remains, and moving deeper via sell → recall → deploy works even when capacity shrinks during recall. A later HPA-1240 atomic move must validate weighted capacity and reuse the same arrival path.

Technology purchases require the existing gate site's unlocked flag, not commissioned, in both controller and TechnologySheetView; change disabled reason and remove deposit unlock lists from Surveying descriptions. unlockSite already checks previous site's unlocked flag, so leave that path unchanged. Planet unlock still requires previous planet mastery + Surveying + cash; planet mastery/relaunch reward remain unchanged. A player with no docked rigs can reuse the two free starter rigs after selling/recalling; no mandatory extra rig purchase or new freebies. A no-purchase test must prove depth reachability using only legal public actions.

CRITICAL: SiteMetrics currently chooses available before checking hasRigs. After this change use locked if !unlocked, operational if unlocked and staffed (even uncommissioned or all dry), idle if unlocked and previously staffed/commissioned only where state supports that distinction; use available for an uncommissioned empty site, commissioned empty remains idle. No new everStaffed flag. Keep card status independent from depth and mastery; metrics, FULL IN, storage alerts and stellar map operate on staffed sites even before Motherlode. Keep actual commissionedCount unchanged in mastery displays.

Save JSON keys and exact remainder contract stay identical. Decoder currently validates placements before reading mines because capacity is needed for remainders. Decode placement structure/tier/geometry/caps and weighted capacity first without guessing band access, decode and validate mine/HP and remainder payloads as today (including locked-site pristine checks before rational parsing), then validate depth eligibility via the same placement evaluator with actual decoded mine history. Avoid a second spatial rule: use the shared evaluator for structural validation with all deposits eligible, then the same evaluator with actual eligibility. Reject locked-band placements/history and commissioned sites without unlocked Motherlode; reject a Motherlode placement without commissioned=true, but accept commissioned empty Motherlode. Recovered invalid pre-release saves use the existing clean-reset path; no version field or special migration. Some old pristine/current-compatible saves may still be accepted, which is fine. Do not reinterpret or backfill old mastery or histories. Validate canonical remainders and exact weighted capacity; preserve existing normalizer policy for valid cargo with no remainder. Relaunch resets all progress.

## 4. UI contract — Linear map-mockup.html and screenshot A–D

Reuse native scroll, depth rail, existing rig cells, assets and HP/dry overlays; no grid redesign. The HTML mockup was inspected (fresh, digging, Motherlode, deck); the screenshot is the visual reference during implementation. Use existing HP/damage display with one shared compact formatter (formatMiningCash/formatMiningUnits convention: grouped below 1M, M/B two truncated decimals, no K; preserve small nonzero HP/damage indication and fractions where needed). Multiply display HP and actual observed finite-strike damage by planet display scale only at formatting. Do not change saved HP, damage-share math, stage fractions, drain or animation. Test an Io lode displays 57.60B max HP, Io T1 display rate 100,000, and identical base clear times. No fabricated damage numbers on unlimited Motherlode; mock C's decorative damage pop is intentionally not implemented (existing #58 contract). It shows “∞ Motherlode · never runs dry” and ×4 ore, four slots, no HP bar. Keep current dry countdown/IDLE, not a new effect.

A: only pockets open on fresh; lock chips, semantics and invalid placement text say e.g. “Exhaust 2 pockets to dig deeper · 0/2”. B: two distinct pockets exhausted, seam open, lodes still locked with next progress; headers “×2 ore · 2 rigs each”, etc. Rail remains tied to scroll position/open state. C: Motherlode unlocked after two lodes and first rig commissions. Existing cue plays once, no new toast/audio engine. Labels must be responsive to narrow cells and larger compact HP. No HP chrome for locked/unlimited deposits; keep accessible semantics.

D: on every unlocked Site Deck card preserve cargo line, percent and FULL IN/full state, then four depth segments (completed solid, current progress fraction based on distinct prior/current band history, future empty, gold Motherlode segment). Show “DEPTH 2/4 · SEAMS · 1/2 exhausted”; Motherlode-open state is DEPTH 4/4 and ∞, separately indicate commission if unstaffed. At 0/2 show zero fill, not illustrative mockup fraction; locked sites show locked/zero-depth state without implying access. Use real values instead of mockup placeholder amounts. Unstaffed available/idle cards retain existing empty-cargo treatment. Preserve deck layout, Sell, nav, dry warning and action hit targets on small/landscape screens. Use text/semantics in addition to color.

MiningNextGoalView stays stateless; retain existing navigation and cash/sale hints for actual unlock/research/relaunch goals. In a reachable uncommissioned site, title “Reach the <site> Motherlode” and detail “Exhaust 1 more seam to open the lodes” or “Deploy a rig on the Motherlode”; if no placed rig and no dock rig, guide recall from another site (sell first if needed) or optional spawn, not mandatory purchase. Prefer existing authored first-uncommissioned frontier order for one goal (does not prohibit parallel mining). If Surveying is needed, check unlocked gate not commissioned. Keep return-to-frontier, planet/relaunch ladder and final reward hint.

## 5. Pacing proof, not speculation

Start with owner-approved Linear baseline. Its attached Python planning model is not runtime code and its reported results are hypotheses (2h/6h Io mastery ~88h/258h, run2 ratios ~0.80/0.77). It rearranges rigs directly; Dart must actually sell/recall/deploy, manage shared four-slot dock, pay for purchases, and obey exact capacity and gates. Use the public-action injected-clock journey as the source of truth, not that model, not fixed arbitrary sleep, not seeded mastery. The existing journey hard-codes first-deploy commissioning and tier-only payback estimates; update the policy and assertions, not the bands.

| Gate | 2h visits | 6h visits |
| --- | --- | --- |
| Opening/Homeworld mastery | ≤20 min | ≤20 min |
| Mars mastery | 24–60h | 48–96h |
| Ceres mastery | 40–90h | 96–192h |
| Io mastery | 72–144h | 168–336h |
| Io phase / Ceres phase | 1.2–2.0 | 1.2–2.0 |
| Run2 Io / Run1 Io | ≤0.8 | <1 |

At each visit sell, redeploy existing rigs to frontier live mines prioritizing not-yet-exhausted deposits; balance two lodes, buy legal rigs/tiers using existing payback plus a simple dig-time benefit comparison. Use deterministic stable ordering, real controller costs/guards, no hidden state writes or synthetic capacity. Opening retains the existing minute-level active cadence. Carry across multiple sites; do not wait for commissioning to produce or research. Run 2 must start via actual relaunch and repeat through Io. Preserve reload, full/idle/refill, cross-planet accrual, one global sale, mastery and one reward per run checks. Separate no-purchase proof per planet/site uses free rigs, sell/recall, injected time and actual legal progression (not the pacing player).

If timing fails, tune ONLY approved content levers: first Io pocket HP 360k→400k if needed, then pocket HP per later planet and then Mars/Ceres/Io rig prices. Keep Homeworld 900/90s, x4 HP and x1..4 yield, refill and 24h cap; don't change owner pacing bands, manipulate the clock, hardcode visits, or add subsystems. Record final values, actual milestone table, any delta from proposed numbers and why. If no honest candidate passes, leave PR draft with failing evidence; no weakening acceptance.

## 6. Acceptance / exclusions

- Unit and controller tests cover production HP for every site, drain, display scaling, exact mixed-band rate/capacity, depletion/refill and partition equivalence, permanent distinct-history gates, rejection without mutation/save, weighted recall fit, first Motherlode-only commissioning/reward, technology unlock gating and all-dry/uncommissioned staffed projections.
- Save tests cover full current-shape round-trip incl. histories/remainders; reject locked deeper placements and false mastery, no migrations; reload and relaunch via public actions.
- Run existing injected-clock journey at both cadences through Io twice with unchanged bands, and deterministic free-starter reachability plus dry→idle→gate→refill assertions.
- Chrome DevTools MCP on normal production web release: fresh real UI, select/place T1 rigs in distinct Landing Basin pockets, capture HP and lock counts, wait for actual dry and seam unlock, sell/recall/deploy into seam, verify mixed-depth cargo/deck/goal and reload persistence. Also exercise a late-band state from a separately controller-generated test checkpoint (not a production dev flag) to see Motherlode, once-only commissioning, refill persistence and large-HP formatting. Compare captured screenshots to Linear frames A–D (visual parity for changed depth chrome, no unrelated restyle); narrow portrait plus normal portrait/landscape layout checks. Evidence outside repo, automated MCP screenshots and assertions, no human acceptance. One web platform is enough; repository build/test gates still run.
- No new art/SFX, new levels/planets, drag gestures, move controller action, notification expansion, save migration or backend service.
