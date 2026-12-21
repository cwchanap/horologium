# HPA-962 — Survey a site, then build it: design

**Status:** design for review. This commit changes no runtime code.  
**Linear:** [HPA-962](https://linear.app/cwchanap/issue/HPA-962/mining-sites-survey-a-site-then-build-it)  
**Baseline:** main at `603cf02` (HPA-960 stockpile is merged).  
**Mockup:** the Linear PNG `site-deck-survey-build.png` and the HTML mockup, frame D ("Site Deck, survey then build").  
**Delivery:** this draft PR becomes the single implementation PR for HPA-962.

## Goal

Today a locked site opens with one unlock payment. The ticket replaces that payment with two steps on today's 15 sites: **Survey**, then **Build**. Both are paid in cash, and together they cost exactly today's unlock price. The world map (HPA-964) and Earth's 50 sites (HPA-966) build on this later.

### In scope

- A per-site stage (`prospect`, `surveyed`, `built`) that replaces the `unlocked` flag in state and in the save.
- Two controller mutations, `surveySite` and `buildSite`, that replace `unlockSite`.
- Authored survey and build prices that sum to today's unlock price.
- Every reader of "unlocked" now reads Built: production, technology gates, Mine Site, Stellar Map, offline return, stockpile discovery and the next-goal strip.
- Site Deck card states and actions from frame D, in portrait and landscape.
- Copy for the next-goal strip and the technology gate, including the Technology sheet's gate label.
- Tests, a two-line journey change, `CLAUDE.md`.

### Non-goals

- The world map, grades, prices that follow the number of sites, and new sites. These are HPA-964 and HPA-966.
- A survey timer or an optional survey. The ticket rejects both.
- A new look for built cards. They keep today's art, pips, time to full and play button, which already carry what frame D shows.
- Save migration. An old save fails the strict decoder and resets through the existing recovery boundary.
- New art. Every icon is a built-in Material icon.

## Site stages

| Stage | Saved as | Meaning | Card at rest (frame D) |
| --- | --- | --- | --- |
| Prospect | `prospect` | Not surveyed yet | yield `?`, sale `+N`, radar pill with the survey price |
| Surveyed | `surveyed` | Survey paid; the yield is revealed | yield `0.75/s`, sale `+N`, tools pill with the build price |
| Built | `built` | Today's "unlocked" | today's built card (pips, time to full, play) |

`commissioned` stays a separate flag that only a Built site can hold. Starter sites (the first site of each planet) are Built when their planet unlocks. They never show Survey or Build.

The gates are the same as today's unlock rule, in the same order:
1. The previous site (`requiredSite`) is built.
2. The Surveying level is met.
3. The player has enough cash.

Survey checks all three. Build checks only cash.

The ticket's "Locked" is not a separate state, a saved value or a card look. It is a prospect whose first failing gate is the Surveying level. A card shows **one** blocker, the first gate that fails in the order above, and it shows it on the pill:
- Previous site not built: padlock, tools icon and that site's name.
- Surveying level not met: padlock, Surveying icon and `LV n`.
- Not enough cash: the price on a dimmed pill.

For example, Helium Mare on a fresh Lunar Frontier at Surveying 3 fails both the previous-site gate and the Surveying gate. It shows only the site, Titanium Highlands.

## Prices

Survey costs 15% of today's unlock price, rounded to one significant figure. Build costs the rest. Both prices are authored, so `unlockCost` is deleted and nothing computes them at runtime.

| Site | Today's unlock | Survey | Build |
| --- | ---: | ---: | ---: |
| Carbon Ridge | 250 | 40 | 210 |
| Granite Crater | 700 | 100 | 600 |
| Titanium Highlands | 250,000 | 40,000 | 210,000 |
| Helium Mare | 650,000 | 100,000 | 550,000 |
| Silica Dunes | 6,000,000 | 900,000 | 5,100,000 |
| Cobalt Chasm | 15,000,000 | 2,000,000 | 13,000,000 |
| Platinum Rift | 18,000,000 | 3,000,000 | 15,000,000 |
| Iridium Spire | 45,000,000 | 7,000,000 | 38,000,000 |
| Cinnabar Vents | 55,000,000 | 8,000,000 | 47,000,000 |
| Osmium Caldera | 135,000,000 | 20,000,000 | 115,000,000 |
| Five starter sites | 0 | 0 | 0 |

Carbon Ridge's 40 and 210 match the mockup. Pacing is neutral by construction: the journey pays survey and build back to back at the instant it used to unlock, so its frozen numbers cannot move.

## Architecture

The ownership chain is unchanged: `MiningShell → MiningController → MiningSimulation / MiningSaveRepository`. No new owner, file or layer is added.

### State (`mining_state.dart`)

- `enum MiningSiteStage { prospect, surveyed, built }`.
- `SiteProgress.unlocked` (bool) becomes `SiteProgress.stage`, with a getter `bool get isBuilt => stage == MiningSiteStage.built`. The constructor, `copyWith`, `toJson` (`'stage': stage.name`), `==`, `hashCode` and `_copySites` follow.
- `MiningSave.initial` makes Landing Basin `built` and every other site `prospect`.

### Content (`mining_content.dart`)

- `MiningSiteDefinition.unlockCost` becomes two authored fields, `surveyCost` and `buildCost`, using the values in the table above.
- `_technologyGateTarget` decides, in one place, between the planet verb and the site verb:
  - `technologyGateUnlockLabel` is renamed `technologyGateLabel`. It returns the whole short label: `Unlock Lunar Frontier` for a locked planet's starter site, or `Build Carbon Ridge` for a site.
  - `technologyGateUnlockMessage` returns `Unlock Lunar Frontier first.` or `Build the Carbon Ridge site first.`.
  - `TechnologyTrackView.gateUnlockLabel` is renamed `gateLabel`.
  - The Technology sheet (`technology_sheet.dart:330`) renders `gateLabel` as is, and stops prefixing `Unlock `.

### Controller (`mining_controller.dart`)

`unlockSite` is deleted. It is replaced by two mutations that share one private helper (accrue, check the active planet, charge, set the stage, persist), shaped like every other action:

| Mutation | Fails with (in order) | On success |
| --- | --- | --- |
| `surveySite(id)` | another planet's site (existing active-planet check); `Site already surveyed.` (stage ≠ prospect); `Build the previous site first.`; `Requires Surveying n.`; `Not enough cash.` | stage `surveyed`, cash − `surveyCost` |
| `buildSite(id)` | another planet's site; `Survey the site first.` (prospect); `Site already built.`; `Not enough cash.` | stage `built`, cash − `buildCost` |

- Both guards read the stage and cash from the state they accrue inside the mutation queue, never from the state at tap time. A survey queued behind another survey of the same site therefore fails with `Site already surveyed.` once the first payment has landed. A build without enough cash writes nothing.
- `unlockPlanet` sets the starter site to `built`.
- The technology gate reads `isBuilt`.
- The site guards in `deployRig`, `moveRig` and `mergePlacedRigs` read `isBuilt`. `recallRig` has no site guard.

### Readers that switch from `unlocked` to `isBuilt`

These are mechanical one-token changes. Their logic does not change.
- `mining_simulation.dart` (accrual and projection skip).
- `site_mining_layout.dart`. Its `unlocked:` parameter is renamed `built:`, and a non-built site still has 0 open bands.
- `mine_site_view.dart`.
- `mining_progression_views.dart`: the technology gate, the Surveying effect list, and the Stellar Map indicator's `isUnlocked`, which is renamed `isBuilt`.
- `mining_stockpile.dart`. Discovery means a built site produces the resource. This keeps today's rule.
- `offline_return_sheet.dart`: the "Needs you" scan and "2 OF 3 SITES".
- `next_goal_view.dart`.

### Site Deck view (`site_deck_view.dart`)

`MiningSiteCardView` drops `isUnlocked`, `canUnlock`, `unlockCost` and `unlockDisabledReason`. `canEnter` stays as is (built; the widget still adds `!isBusy`). The card gains:

- `stage` (`MiningSiteStage`) and `bool get isBuilt`. Widgets switch on `stage` exhaustively. There is no second "step" enum mirroring it.
- `stepCost`: `surveyCost` for a prospect, `buildCost` for a surveyed site, 0 for a built site.
- `canStep` and `stepBlockedReason`, for non-built cards only:
  - A built card has `canStep == false` and a null reason. Its play button keeps today's `canEnter && !isBusy` rule.
  - For a non-built card, the reason is the first failing check in this order: busy (`Finishing previous action…`), then the previous site (`Build Carbon Ridge first.`), then Surveying (`Requires Surveying 3.`), then cash (`Need 40 cash.`).
  - `canStep` is true exactly when that reason is null.
  - The reason doubles as the pill's semantics label and tooltip while the pill is disabled.
- **One** active gate, derived from the controller's order (previous site, then Surveying), so the two fields can never both be set or disagree with the reason:
  - `waitsForSite` (`MiningSiteId?`) is set only when the previous site is the first failing gate.
  - `waitsForSurveyingLevel` (`int?`) is set only when the previous site is built and the Surveying level is short.
  - The pill draws its padlock variant from whichever field is set.
  - Neither field reflects busy or cash.
- `revealedYield` (`double?`): the site's `baseRatePerSecond` once surveyed, and null for a prospect.
- `unitSaleValue` (`double`): `MiningContentRegistry.resourceValue(resource, MiningAmount.integer(1), relaunchCount)`, the same value the Stockpile row uses.

`MiningSiteCardState.locked` keeps meaning "not built", so Stellar Map and the card colours are unchanged.

### Site Deck screen (`site_deck_screen.dart`)

The two non-built bodies are replaced by one shared row, used by both the portrait card (`_PrototypeSiteCard`) and the landscape card (`_SiteCard`). The non-built bodies are `_LockedSite`, `_AvailableSiteMetrics`, the `UNLOCK · price` button and the landscape status text.

The shared row is `_SiteStepRow`:
- **Yield chip:** `Icons.speed_rounded` and `${revealedYield!.toStringAsFixed(2)}/s`, the formatter the landscape status line uses today. Before the survey it shows `?`. Do not use `formatMiningUnits` here, because it truncates 0.75 to 0.7. Flutter has no built-in pickaxe icon, so `speed_rounded` is the closest Material icon for a rate.
- **Sale chip:** `MiningVisuals.cashIcon` and `+N`, formatted as the Stockpile price chip is (`formatMiningUnits(v, hpPrecision: true)`). That gives `+3`, `+4.5` and `+1,575`.
- **Compact step pill** at the right end, at least 44dp tall. It shows the one blocker from "Site stages":
  - Survey: `Icons.radar_rounded` and the price.
  - Build: `Icons.handyman_rounded` and the price.
  - Blocked by a site: `Icons.lock_rounded`, `Icons.handyman_rounded` and the site name.
  - Blocked by Surveying: `Icons.lock_rounded`, `Icons.biotech_rounded` (today's Surveying icon on the locked card) and `LV n`.
  - Short of cash: the price on a dimmed pill.

  The pill's price uses `formatMiningCompact`, the tight-chrome formatter the dock's Build and Spawn costs already use: `40`, `210`, `40K`, `550K`, `115.00M`. Semantics and tooltips keep `formatMiningCash` (`Survey for 40,000`).
- **Width:** both chips keep their intrinsic width. The pill is `Flexible`, and its text is `maxLines: 1` with an ellipsis. A long gating name such as `Titanium Highlands` therefore shortens inside the pill instead of overflowing the row at 360dp.

**Portrait layout of a non-built card.** Today's third portrait card is a fixed 104dp `Stack`, with the resource pill pinned at `top: 11` and the title block at `bottom: 6`. A 44dp row would overlap the two. Non-built cards therefore:
- drop the top resource pill, and show the resource name as a subtitle under the title, as frame D does;
- lay out title, resource and `_SiteStepRow` as one padded `Column` inside `ConstrainedBox(minHeight: height)`, with the art and gradient as a `Positioned.fill` background.

The card grows instead of colliding at any text scale. Built cards keep today's fixed-height `Stack`. Non-built cards have no warning row and no depth row, because `openBands` is 0.

Interaction follows the existing Stockpile patterns:
- Each chip is a `Tooltip(triggerMode: tap)` bubble with its exact phrase, such as "Yield 0.75 Coal per second" or "Sells for 3 cash each".
- The pill is a `Tooltip` (long-press, or hover on web) naming the action.
- Its semantics label is the full phrase, such as `Survey for 40` or `Build for 210`, or the blocked reason.
- Card semantics: `_siteCardLabel` replaces only `LOCKED`, the label for a non-built card, with the stage (`PROSPECT` or `SURVEYED`). `AVAILABLE`, `IDLE`, `OPERATIONAL` and `FULL` describe built sites and stay as they are. Why a step is blocked lives only in the pill's label, so the card label cannot disagree with it.
- The landscape card drops its state chip for non-built cards, because frame D has no state chips.

Keys: `site-card-<id>-survey`, `site-card-<id>-build`, `site-card-<id>-yield` and `site-card-<id>-sale`. They replace `site-card-<id>-unlock`.

`SiteDeckScreen.onUnlockSite` is replaced by `onSurveySite` and `onBuildSite`. The shell wires them to `_runSheetAction` with `Site surveyed.` and `Site built.`, and both play today's unlock sound.

### Next-goal strip (`next_goal_view.dart`)

`MiningGoalKind.unlockSite` is replaced by `surveySite` and `buildSite`.

For the next uncommissioned site, checked in this order:
- Built: the Motherlode path.
- Surveyed: `Build <site>` with the build price. This is checked before Surveying, because Build is cash-only.
- Surveying unmet: the research goal.
- Prospect: `Survey <site>` with the survey price.

The details read "Survey it on its site card." and "Build it on its site card.", plus the existing ready and sell variants. The defensive `_surveying` fallback calls the same site-step goal. The goal still only navigates and never mutates.

## Save contract

- The site keys are exactly `stage, commissioned, storedAmount, rigPlacements, mines, accrualRemainders`. `stage` is one of `prospect`, `surveyed` or `built`; any other value is invalid.
- Validation keeps today's rules with "unlocked" read as Built:
  - A non-built site is pristine: no commission, cargo, rigs, mine progress or remainders.
  - Every site on a locked planet is `prospect`.
  - The starter site of an unlocked planet is `built`.
  - A commissioned site is built.
  - A `surveyed` or `built` site whose `requiredSite` is not built is invalid.
- A save with the old `unlocked` key fails the exact-key check and clean-resets through the recovery boundary with the recovered-load flag. There is no migration.
- Relaunch writes a fresh initial state, so every site returns to its initial stage.

## Decisions and trade-offs

- **Authored prices, not a runtime 15% formula.** The values are visible and greppable, and one test pins survey + build to today's table. A formula would need a rounding helper that nothing else uses.
- **One `stage` enum, not `surveyed` plus `unlocked` bools.** A single field cannot be both prospect and built. The decoder rejects unknown stages instead of reconciling two flags.
- **Keep `MiningSiteCardState.locked` as "not built".** Stellar Map and the colour switches stay untouched. The card shows the finer stage through `stage` alone.
- **One active blocker in the view model, not one field per gate.** The view model works out the controller's gate order once. The pill, the tooltip and the semantics then all read the same answer, and no widget repeats the precedence.
- **Two callbacks (`onSurveySite`, `onBuildSite`) rather than one "advance" callback.** The screen asks for exactly the action it drew. The controller still rejects a stale stage, so a double tap cannot skip a step.
- **Built cards stay as they are.** Frame D's built card shows rig pips, time to full and play, which today's card already has. Redrawing its art frame is out of scope.
- **Yield icon is `speed_rounded`.** This is the one deliberate departure from the mockup's pickaxe, because the ticket requires built-in Material icons.

## Acceptance (from the ticket)

- A prospect shows its resource and a Survey price. Surveying charges that price and reveals the yield and the Build price.
- Building charges the Build price and opens the mine exactly as unlocking does today.
- Survey plus Build equals today's unlock price for every site. Starter sites need neither.
- A site that cannot be unlocked today cannot be surveyed, and its card says why.
- Technology gates, production and the next-goal strip treat Built as today's unlocked.
- Stages survive a reload. An old save resets cleanly.
- The journey passes with its current numbers (Io 104.22h and 312.22h; second-run ratios 0.750 and 0.712).
- All repository gates in `CLAUDE.md` pass.
