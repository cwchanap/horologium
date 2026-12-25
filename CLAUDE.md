# Horologium repository guidance

This file is the active architecture and workflow reference for the Flutter
merge-mining game. Keep it aligned with the implementation; do not reintroduce
the retired Flame mining world or the pre-release sector/save contracts.

## Active ownership boundary

```text
MainMenu -> MiningShell -> MiningController -> MiningSimulation / MiningSaveRepository
                         -> Flutter Site Deck / World map / Mine Site / Star map
```

- `MainMenu` starts the mining flow and does not interpret or migrate saves.
- `MiningShell` owns initialization, presentation state, the one-second
  foreground refresh, lifecycle checkpoints, audio, reduced-motion
  propagation, and Flutter navigation/action sheets.
- Planet mastery feedback is a transient shell card driven by `MiningActionResult.masteredPlanetId`; it is not persisted.
- `MiningController` is the sole public mutation boundary. Survey, build,
  spawn, merge, deploy, recall, upgrade, move, placed merge, sale,
  `setKeepThreshold`, technology, planet survey (`surveyPlanet`), unlock/travel,
  and lifecycle checkpoint operations accrue current state, mutate in order,
  and persist through the repository. `surveySite(id)` and `buildSite(id)` share
  one mutation shape: accrue, reject a site not on the active planet, apply the
  stage guard (survey: `Site already surveyed.`, `Build the previous site
  first.`, `Requires Surveying n.`; build: `Survey the site first.`, `Site
  already built.`), reject `Not enough cash.`, charge the authored
  `surveyCost` or `buildCost`, set the stage to `surveyed` or `built`, and
  persist. Both read the stage and cash from the accrued state inside the
  mutation queue, so a queued action cannot double-charge or skip a step and
  a failure writes nothing. `surveyPlanet(id)` accrues, rejects an unlocked
  body (`Planet already unlocked.`), a surveyed body (`Planet already
  surveyed.`), a body with no route to a held body (`No route to this planet
  yet.`), and `Not enough cash.`, charges the authored planet `surveyCost`,
  adds the body to `surveyedPlanetIds`, and persists. `unlockPlanet` rejects
  an unlocked body, a body that cannot be unlocked (`Planet cannot be
  unlocked.`), an unsurveyed body (`Survey the planet first.`), then mastery,
  Surveying, and cash, and removes the body from `surveyedPlanetIds` on
  arrival. Deploy, move, and placed merge require a built
  site; recall has no site guard, and `unlockPlanet` sets the planet's starter
  site to `built`. `setKeepThreshold(resource, keep)` accrues, rejects
  an undiscovered resource or a negative threshold, and otherwise replaces
  that resource's keep (`null` = ALL) and persists. Move is one atomic
  same-site mutation: it keeps the rig's tier and placement order, never
  touches a dock bay or charges cash, and shares deploy's Motherlode
  arrival/mastery/reward path. Placed merge is one atomic same-site mutation,
  never an arrival: it advances the target rig one tier in its list position,
  removes the source, and shares upgrade's cargo projection without touching a
  dock bay, cash or mines. `relaunch` is the deliberate exception: it gates on
  the current state's commissioned flags and resets immediately without
  accruing, because accrual cannot change mastery and the reset discards
  accrued cargo anyway. `refresh()` accrues and publishes the current state in
  memory for the foreground timer; it does not persist per second.
- `MiningSimulation` is deterministic economy logic. It accrues one supplied
  UTC window over every unlocked planet, applies technology and rig effects,
  advances between depletion, refill, and cargo-full boundaries, and reports
  per-planet production plus flat full-site IDs without reading Flutter or
  device state. One pure per-site advance routine owns per-mine HP, two-hour
  refill deadlines, and shared cargo; `projectTimeToFull` calls the same
  routine. The kernel interprets existing rate/limit doubles using their
  shortest decimal text and integrates exact elapsed time, HP, and cargo.
  Positive durations stay exact; only the reported UTC timestamp is ceiled.
  Projection horizons and refill deadlines saturate at Dart's maximum
  representable UTC instant instead of overflowing, and accrual compares the
  clock against the saved anchor before subtracting, so an extreme saved stamp
  is a zero or capped window instead of a wrapped span.
- `MiningSaveRepository` exclusively owns the mining-save SharedPreferences
  key, strict decoding, current-save validation, and missing/invalid
  recovery.
- The active mining presentation is Flutter code: Site Deck, World map, Mine
  Site, Fleet Dock, Star map, Technology, Stockpile, Settings, and
  offline-return surfaces. There is no Flame runtime in this ownership path.
  The Stockpile sheet is the fifth navigation destination between Technology
  and Star map (`MiningNavigationDestination.stockpile`, box icon), hosted by
  the existing live sheet scene; `StockpileSheetView` reads `MiningSalePlan`
  and `discoveredResources` without owning state.
- The Star map screen and the shell share `starMapSheetRect` as the one
  sheet-slot layout function; a landscape sheet narrower than its 320dp maximum
  gets a taller slot for its stacked header. The sheet's action footer stays
  pinned while only its header scrolls, and survey, unlock or travel keeps the
  acted-on body selected. Map label text is capped by canvas size so names never
  cover other bodies; the sheet names the selected body at full text scale. On
  the Star map the pass-through shell message panel ends above the slot in
  portrait (covering the sheet only when the message would not fit there) and
  left of the slot plus above the navigation in landscape; taps still pass
  through. `StarMapView` and
  `planetBodyState` derive each body's `unknown`/`detected`/`surveyed`/`reached`
  state from the saved sets and routes; the read model supplies the suggested
  selection and per-body requirements with the first controller-ordered
  `blockedReason`.
- A body with a map (`SiteDeckView.hasMap`, from the planet's authored
  `mapAsset`) hosts the world map under the site-deck destination; the
  `MiningViewToggle` in the shared Site Deck headers names the view it
  switches to ('Map' on the list, 'Sites' on the map) at one fixed
  rectangle, and a body without a map always shows the list with no
  toggle. Two transient shell fields own the choice: `_homeView`
  (`MiningHomeView.map`/`sites`, seeded from `initialHomeView` — map in
  production, sites in tests — swapped only by the toggle and kept for
  the shell's life across navigation and planet changes) and
  `_lastEnteredSiteId`, set by `_enterSite` on either surface and passed
  to the map as `initialSiteId`; it clears when a successful action
  changes `activePlanetId` or a Relaunch lands, and the portrait map
  reopens centred on it, falling back to the body's first pin. Neither
  field is persisted.
- `WorldMapView.from(SiteDeckView)` is the pure pin projection: it reads
  the same `MiningSiteCardView`s the list does and adds no legality, and
  the site sheet reads that same card. Pin state is the card stage — a
  prospect waiting on its previous site or a Surveying level is `locked`,
  any other prospect `prospect`, a surveyed site `surveyed`, and a built
  site `commissioned` once commissioned, else `built`.
  Only built pins carry an alert: FULL (full cargo) beats IDLE (rigs on
  a dry mine, or a commissioned site with no rigs — the Site Deck's
  idle), and either turns the ring orange over the state colour,
  commissioned gold included; a built uncommissioned site with no rigs
  has neither. Each pin is a 44dp button labelled "Name, state" plus
  ", full" or ", idle" when alerting, riding an overlay that tracks the
  horizontal scroll; the scrollable's own semantics are excluded and the
  canvas node offers the stock scroll actions only while the map can move
  that way. A missing or failed map asset paints a plain dark panel and
  the pins keep working; only Homeworld authors `mapAsset` today.
- `WorldMapScreen` owns the selected pin and the scroll position; every
  action is a shell callback. `worldMapLayout(size, padding, textScaler)`
  is the one pure layout the screen and the shell's message panel share,
  the same role `starMapSheetRect` plays for the Star map: the visible map
  window, the full 2:1 equirectangular image rectangle in map-local
  coordinates (the crop shows 78°N..58°S of the art's 90°N..90°S), the
  fixed-height slot that holds the next goal at rest — a site-step goal
  selects the pin, scrolls to it and opens its sheet, while the Site Deck
  leaves the same goal informational — and the site sheet once a pin is
  selected, plus the pin size (8% of map height, capped 30dp, 44dp
  target). `worldMapPinOffset` places a pin from the same image rectangle,
  so pins and art cannot drift; `worldMapCanvasLayout` clips the map to
  the slot-free band for overlays only — a bounds helper, not a render
  projection, since the screen paints the full layout and the slot's
  opaque panel covers the landscape overlap. Portrait scrolls the
  full-width map sideways and opens centred on the last entered site;
  landscape fits every longitude (height `min(free height, safe width ×
  136/360)`), right-aligns the art and docks the slot bottom-left over
  the empty South Pacific. A landscape or square window whose safe width
  is at most 440dp is the compact exception — `worldMapUsesLandscape` is
  the one orientation rule the map-capable Sites view shares, so the
  Map/Sites toggle never changes chrome families at a narrow square: the
  map fills the free height, scrolls sideways from offset zero instead of
  centring the initial site, and scrolls pin targets into the slot-clear
  band, while the shared landscape header switches to its fixed compact
  budget (compact cash chip, 4dp gaps, scaled toggle, 44dp gauge, 48dp
  Sell) down to a 320dp window. Pin reachability holds down to a total
  height of about 306dp without insets (insets consume the same height
  budget, so the floor is really about safe height) — below it the
  height-filled art cannot spread
  the leftmost pin clear of the slot at scroll offset zero and scrolling
  only pans leftward — so squatter windows, like widths under 320dp or
  heights too short for the chrome itself, still rely on the Sites list. On the map-capable home — either view —
  the pass-through shell message panel keeps the slot-free band clear
  under the same shared orientation: below the header and above the slot
  in portrait — covering the slot only when the message would not fit
  there, as on the Star map — and right of the slot under the 74dp
  header, above the compact navigation in landscape; taps still pass
  through.
- `MiningShell` owns the one transient drag source beside the tap-selected bay;
  `MineSiteScreen` holds only raw hover geometry. Both views rebuild from live
  display state, so legal targets and release copy come from the existing view
  outcomes, never from a stored preview or a second rules table. A dock drag
  lifts immediately; a placed rig lifts only on long-press, so a plain swipe
  over a placed rig still scrolls the map. One shell drop dispatcher consumes
  the matching session and calls the same validated action handlers
  (deploy/merge/upgrade/move/recall/placed merge); an invalid release restores
  committed state and the pre-drag tap selection, plays the reject cue once
  and makes no controller call. A dock rig released on an empty dock bay is
  not invalid: it cancels quietly with the neutral `emptyBayDropHint` message,
  no reject cue and no controller call. The drag avatar keeps one offset from
  the pointer over the dock and the map; over a bay a dock rig's ghost carries
  the release copy above the art, because the art covers the dock's own hint
  row. A vertical fleet dock uses unrestricted drag when its content fits and
  horizontal affinity only when it actually overflows, so a straight vertical
  bay merge works when it fits and a vertical swipe scrolls when it overflows.
- The shell's one transient `_selectionFromSpawn` marks a selection that a spawn
  or Build just made (the two-tap spawn-then-deploy flow). While it holds, a tap
  on another dock rig selects that rig instead of merging, and no bay offers a
  tap merge (`FleetDockView.from(mergeByTap: false)`); every other selection
  change clears it. A tap merge needs a rig the player picked, and a drag
  from the spawned bay still merges. It is never persisted.
- Legal drag targets reuse the grid painter's teal deployable cells and gold
  upgrade rings; for a placed drag, legal same-tier placed rigs get the gold
  ring through `MineSiteView.moveOutcome`. The source keeps its committed art
  with a dim/dashed presentation marker, hover is never persisted, and a drag
  survives the one-second refresh. The map and dock keep their native scroll,
  tap fallback and reduced motion. Each visible placed-rig node keeps tap and
  gains legal-only custom move actions (one per other deposit's first legal
  cell) plus one custom merge action per legal same-tier target (coordinates
  added only when labels collide) only while no dock rig is selected, no drag
  is active and no mutation is busy; those actions dispatch through the same
  shell paths, and a captured semantics action does only what it announced —
  the shell rejects a changed action before any controller call.
- `MiningNextGoalView` is a stateless Site Deck read model derived from the display state; the strip only navigates through existing shell paths and never mutates, persists, or adds tutorial state. Its same-site direct-move guidance uses the shared move evaluator and prefers a legal move before the cross-site recall/sell fallback; `_canMoveRigEventually` and `_otherHasMovableRig` still predict recall sequences, not move legality.
- A non-null `MiningVisuals.depositFramesFor` result identifies an approved animated mining site; other sites use the static layer. An animated site's transient shell-owned `impactSequence` presents passive one-second deterministic production; animation is not an economy clock.
- `MiningController`, `MiningSimulation`, `MineSiteView`, and `_displayState` remain authoritative. User-initiated mutations may publish their accrued state immediately and do not fabricate mining impacts.
- Animated-site robot/deposit animation never calls the controller or persists animation/variant state. Cold-load/resume production is never replayed as historical strikes.
- Real HP comes from the simulation and save. Dry art reads that real HP, while
  strikes and displayed damage apportion observed per-deposit view deltas as
  presentation feedback; animation never mutates or persists HP and never
  replays offline history.
- Mine Site renders real HP/slot/countdown chrome only for open finite
  deposits; unlimited deposits expose true slot fractions but never HP or
  damage. Dry deposits keep rubble art with a bounded DRY countdown and IDLE
  rig badges, and the shell shows a `RIG(S) IDLE - LONG-PRESS TO MOVE` strip
  with the count and pluralization. The strip is a button (44dp hit height
  under its compact look): each tap frames the next idle rig in scene reading
  order (cycling) and scrolls only when the map does not already show it clear
  of the chrome (the depth rail counts only over a cell's centre column), and
  a site with idle rigs opens framed on the first one, clear of the dock, Sell
  and Build controls, instead of its newest band (`MiningGridMap.findIdleRig`;
  presentation only, framed once so refreshes and user scrolling are left
  alone). A drag never auto-scrolls the map, so when the Motherlode is open
  that opening frame also keeps its drop target below the top HUD with the
  first idle rig: the whole deposit if both fit one clear band, else its lowest
  placement row, else the idle rig alone (the strip's taps always frame just
  the next idle rig). Every strip tap then
  rings that rig for a second once the map has settled (a static ring under
  reduced motion; pointer-transparent, never restarted by a refresh), so a
  rig already on screen still answers. Built Site Deck cards add a compact
  dry/idle warning, and an all-dry staffed card stays operational. All of that
  is presentation state, never persisted.
- Each planet authors pocket HP and baseline T1 HP drain per second in the
  same player-visible unit (no display multiplier or second HP unit); every
  site inherits those values, adds ×4.5 seam / ×16 lode HP over the actual
  pocket, and leaves the Motherlode unlimited. Depth opens from distinct exhaustion history, not
  Surveying. Omit `stellarMining(maxMineHp: ...)` for production content; a
  supplied map replaces the whole table, and `const {}` is a pocket-only
  unlimited mechanics fixture. Do not add runtime flags or player settings for
  mine HP.
- Add an animated site only with an approved frame family and a new `depositFramesFor` case; there is no visual registry.

Mine Site is a native vertical scroll over a deterministic 12×22 grid.
Every site shares the one authored banded layout: fourteen 1×1/2×2/3×3/4×4
deposits in four depth-gated bands — six 1×1 pockets, four 2×2 seams, three
3×3 lodes, one 4×4 Motherlode; geometry is not persisted. Rigs occupy one
cell and mine their unique orthogonally adjacent deposit; each deposit's rigs
work in parallel with every other deposit and all cargo shares one site pool.
Placement needs a free unique perimeter cell, a free site slot (four per
site), and a free deposit slot (the deposit's width, 1–4). A same-site move is
one atomic controller mutation, not recall plus deploy: the same placement
predicate runs with the source excluded from occupancy (so a full site or a
capped mine can relocate its own rig), then the source is reinserted at its
original list index for the weighted post-move capacity. It validates the
source and placement first; only then does it reject when the exact stored
cargo would not fit that capacity, and it preserves tier, order, per-mine
HP/refill/history and cargo without selling, healing or resetting. A full
dock never blocks it, and a first Motherlode arrival commissions and awards
mastery exactly like a deploy. Cross-site travel still
uses recall then deploy. Occupied slots
include rigs on a dry deposit; a dry deposit stays a legal target when a slot
is free, and its rig idles until refill. Static perimeter geometry is cached
with content, placement legality stays centralized in mining_grid.dart, and
production is per-deposit and deterministic in MiningSimulation. Animated
sites share one visual layer and only mined resources participate in its
per-frame animation builder. An invalid persisted placement resets the
complete mining save through the existing recovery boundary; there is no
migration.

- old rigByNode saves intentionally recover fresh through the invalid-save boundary
- `_displayNotifier` remains a shell rebuild channel for live modal HUDs, not state ownership
- PR #26 non-grid Mine Site chrome remains the presentation baseline
- Mine Site depth rail and messages: the four jump buttons are one right-edge
  column (44dp wide, 36-44dp target height) whenever four 36dp targets fit
  between the cargo gauge and the reserved bottom row; only a shorter clear
  band, such as a 360x640 phone with a status bar, falls back to the compact
  row. The edge scrims paint under the rail (`MiningGridMap.scrim`) so it looks
  the same in both orientations. A band heading's text moves into the widest
  free span beside the column or row and the Sell column, so a jump button
  never covers it (shrinking where that span is narrow). Locked bands are
  shaded below their heading, which keeps the existing unlock rule
  (`bandLockMessage`). The portrait idle strip moves the
  top chrome only when it would reach the cargo gauge. On Mine Site the
  pass-through shell message starts below Back (portrait) or the first band
  heading (landscape), still under the HUD and left of the rail. The gold
  commissioning message also moves clear of the cell the rig just filled when
  a run beside it holds a text line, else it stays put: the shell measures that
  cell once through the map's surface key (`miningGridCellRect`) when it shows
  the message, and the panel moves into the run above or below it (or the
  left-of-Sell region), ending with an ellipsis when short. The shell measures
  the band heading rows (one cell tall each) once with the cell; rows that are
  off screen cut nothing. Inside
  its region the panel keeps the cell and those headings clear whenever a run
  holds a text line, even moving the resting panel off a heading the cell is not
  under; otherwise a retry ignoring the headings keeps the cell clear if a run
  holds a line, and with no such run it stays put. Leaving the site drops the
  cell and headings; other messages keep their fixed placement.

Do not add a second state owner, direct widget/repository writes, a parallel
mutation path, or a speculative processing/sink/currency layer. The stockpile
is the approved material store; no other may be added.
Do not revive the city-era `Building`/`Resources`/recipe/worker/city-tick
architecture in mining; its docs were removed in `768d991` and remain in git
history.

## State and save contract

`MiningSaveRepository.saveKey` is the only mining key:
`horologium.mergeMining.save`. The current JSON document is intentionally strict
and unversioned. Its root keys are exactly:

```text
cash, lastAccruedAtUtc, technology, unlockedPlanetIds, surveyedPlanetIds, activePlanetId, docks, sites, relaunchCount, stockpile
```

`technology` has exactly `extraction`, `logistics`, and `surveying`. `sites` is
one flat map containing all fifteen authored `MiningSiteId` values. `docks` is
a separate map from each of the five authored `MiningPlanetId` values to four
`DockBayId` slots. Each site has exactly `stage`, `commissioned`,
`storedAmount`, `rigPlacements`, `mines`, and `accrualRemainders`. `stage` is
one of `prospect`, `surveyed`, or `built`; any other value is invalid. `mines`
is exactly fourteen entries in authored deposit order, each with `remainingHp`,
`refillAtUtc`, and `everExhausted`. Null HP means full or unlimited against the
authored max; zero HP requires a UTC deadline and `everExhausted` true;
nonzero or null HP has no deadline. Each dock stores a `RigTier` or null.
`stockpile` maps every `ResourceType` name to exactly `{held, keep}`: `held`
is an int >= 0, `keep` is an int >= 0 or null meaning ALL. A resource no
built site produces (undiscovered) must stay `{held: 0, keep: 0}`; a
missing or malformed `stockpile` invalidates the save and clean-resets through
the recovery boundary, with no migration. `surveyedPlanetIds` is a list that
may be empty; it rejects an unknown or repeated id, an id already in
`unlockedPlanetIds`, and a body with no route to a held body. Reaching a body
removes it, Relaunch clears it through the fresh state, and there is no
migration.

- Missing data creates and persists a fresh initial state.
- Malformed, incompatible, and pre-release mining data clean-reset to a fresh
  initial state and set the recovered-load flag; there is no migration table or
  compatibility reader. A save whose sites still carry the old `unlocked` key
  fails the exact-key check and clean-resets through the same boundary.
- Mining saves from every repository instance run on one serialized write chain,
  and reads wait for pending writes. Reads and writes of the mining key go to the
  platform store, reads with a mining-key allowlist. Neither path uses the legacy
  in-process cache: it publishes a candidate before the backend accepts it, and
  its first whole-map read fails on a malformed unrelated preference, which
  would break a mining load or block the first gameplay write. Every candidate a
  write did not get confirmed stays ambiguous until a confirmed observation
  resolves it; a pre-write snapshot of such a candidate confirms nothing either.
  While it is ambiguous the last confirmed value stands, and with no confirmed
  baseline both load and presence report storage unavailable instead of a
  missing save. A rejection never reloads or rewrites the store, so unrelated
  preferences and an independently accepted write survive. The guarantee covers
  a running process: the legacy store commits its whole map on every successful
  write (mining keeps no second key), so a candidate the Android adapter
  published before a failed commit can reach disk through a later unrelated
  write, and a process restarted after that commit reads it. Closing that needs
  an atomic per-key store; there is deliberately no compensating write.
- Relaunch replaces the save with a fresh initial state (empties the stockpile
  and resets every keep threshold) and keeps only `relaunchCount`.
- Move changes no key or shape: it rewrites the existing `rigPlacements` and
  keeps mine entries. The exact cargo amount is preserved, but the stored
  remainder may be re-encoded by the weighted capacity projection. A placed
  merge changes no key or shape either: it rewrites `rigPlacements` (one fewer
  entry, one tier higher), keeps mine entries, and preserves the exact cargo
  amount with the same remainder re-encoding. There is no drag, hover,
  selection or reward field anywhere in the save.
- `accrualRemainders` is null or a validated cargo remainder and sparse HP
  remainders, stored as reduced rational strings alongside the public
  doubles. No other owner, save key, or migration. Keep remainders on copies
  and checkpoints; sale clears cargo only, refill clears that mine's HP.
  Reproject cargo against capacity after deploy, recall, upgrade, move, placed
  merge or Logistics without changing the exact amount; the stored remainder
  may be re-encoded by the weighted capacity projection. Recall tests the
  exact cargo. Non-built site payloads and unlimited-mine HP remainders are
  rejected from that structural fact before their rationals are parsed, and
  every HP key, authored eligibility, and value type is checked for the whole
  site before any rational parses, so a present null or non-string HP value is
  invalid rather than absent.
- A non-built site is pristine: no commission, cargo, rigs, mine progress, or
  remainders, checked before HP normalization. Every site on a locked planet
  is `prospect` and pristine; an unlocked planet's starter site is `built`; a
  commissioned site is built; and a `surveyed` or `built` site whose
  `requiredSite` is not built is invalid. Relaunch drops all mine progress with
  the rest of the run and returns every site to its initial stage.
- A decoded placement or HP field must agree with the derived bands: placements
  into closed bands, non-pristine history in a closed band, and a commissioned
  site without an open Motherlode are invalid saves.
- A finite mine refills exactly two hours after depletion, on real UTC, even
  while away, unstaffed, or with full storage; only a deadline that would pass
  Dart's maximum representable UTC instant saturates there. Refill clears HP to
  null and the deadline but keeps `everExhausted`. Selling cargo never heals HP,
  and deploy, recall, and upgrade never reset HP or history.
- Remainder size is deliberately unbounded: valid transitions can grow
  denominator digits without a fixed cap. Crafted or very long-lived local
  saves can stall the UI while reducing and validating huge rationals. This is
  parked risk of the approved exact-accrual contract; do not cap, round, or
  drop remainders without an explicit contract change.
- Canonical exact cargo round-trips untouched. Without a remainder, the reader
  still clamps over-capacity cargo after applying saved Logistics.
- Legacy preference keys are ignored and never interpreted as mining state.
- Gameplay and lifecycle persistence goes through `MiningController` and
  `MiningSaveRepository` only.

## Economy and progression

`MiningContentRegistry` owns all authored numeric content. Three sites exist on
each of Homeworld, Lunar Frontier, Mars Frontier, Ceres Frontier, and Io
Frontier. Commissioning every site on a planet is its mastery condition.
Homeworld mastery plus Surveying 3, a 10,000 survey and 190,000 cash unlocks
Lunar Frontier; Lunar mastery plus Surveying 5, a 500,000 survey and 9,500,000
cash unlocks Mars Frontier; Mars mastery plus Surveying 5, a 1,500,000 survey
and 28,500,000 cash unlocks Ceres Frontier; Ceres mastery plus Surveying 5, a
4,500,000 survey and 85,500,000 cash unlocks Io Frontier. Each survey is 5% of
the former unlock price, and survey plus unlock equals it (200,000, 10,000,000,
30,000,000, 90,000,000). Io mastery grants the game's single 90,000,000 cash
completion reward once per run, equal to its survey plus unlock cost; Mars and
Ceres grant none. Io Frontier is the final authored planet, so mastering it
unlocks Relaunch, and mastering it again after Relaunch pays the reward again;
each relaunch adds +50% sale value through
`MiningContentRegistry.resourceValue(...)`, whose price comes from
`saleValuePerUnit(ResourceType)` (the 15 authored unit prices), and
`MiningSave.saleValue` for floored planet totals; `cargoValue(site, …)`
delegates to `resourceValue`.
`formatSaleMultiplier` is the display contract for the current run multiplier.
Newly unlocked planets start with their authored starter dock bays and starter
site built; starter sites never show Survey or Build.

Final values:

| Planet | Pocket HP | T1 drain/s (Extraction 0) | T1 rig price |
| --- | ---: | ---: | ---: |
| Homeworld | 600 | 10 | 25 |
| Lunar Frontier | 480,000 | 100 | 40,000 |
| Mars Frontier | 4,500,000 | 1,000 | 1,000,000 |
| Ceres Frontier | 96,000,000 | 10,000 | 3,000,000 |
| Io Frontier | 2,400,000,000 | 100,000 | 4,000,000 |

Mars survey and unlock cost 500,000 and 9,500,000; Silica Dunes totals
6,000,000 and Cobalt Chasm 15,000,000 across survey plus build. Every
non-starter site's authored `surveyCost` is 15% of its former unlock price
rounded to one significant figure, and its authored `buildCost` is the
remainder, so survey plus build equals the former unlock price (Carbon Ridge
40 + 210 = 250; Granite Crater 100 + 600 = 700); starter sites are 0 + 0. Both
prices are authored on `MiningSiteDefinition`, and nothing computes them at
runtime. The Io T1 rig price is the measured tuning. Pocket HP anchor: the
previously measured Mars pocket base 6,750,000 became the authored pocket
4,500,000 (×2/3); future retunes referring to the old base must preserve that
conversion.
The authored base rates and capacities are unchanged: each placement is
weighted by its unique adjacent deposit's size / 4 (pocket ¼, seam ½, lode ¾,
Motherlode 1) in both rate and capacity, with dry rigs still counting only
toward capacity. `SiteMiningLayout.openBands` derives depth from distinct
`everExhausted` mines per band; the next band opens at two, Surveying never
gates depth, and refill never relocks a band. Seam ×4.5 and lode ×16 keep
each band's total conserved against the old ten-mine layout (4P/12P/32P over
the old measured pocket base P; per deposit that is ×2/3 pocket, ×3 seam,
×10⅔ lode), but the two-distinct-exhaustions threshold to open the
Motherlode drops from 42P to 28⅔P (~31.7% less HP), so pacing there is
reduced, not unchanged.

Deploying a rig onto a site's Motherlode commissions that site on the first
arrival and only then; recall, upgrade, refill, and later Motherlode work do
not change the flag. Individual commission flags drive Star map progress and
portrait pips, so one pip can light before mastery; commissioning all three
sites on a planet is its mastery. Built Site Deck cards show four rig-slot
pips (deployed rigs out of four), and a commissioned card a COMMISSIONED tag.
Mastery is the prerequisite for the next
planet's unlock — which requires the survey first, then checks that mastery,
its Surveying level and cash — and for rewards and Relaunch. A staffed,
uncommissioned site is operational and produces, and landscape Site Deck
ONLINE counts those operational sites rather than commissioned ones.
Technology purchases require the gate site's `built` stage in both the
controller and the Technology sheet.
The gate label reads `Build <site>` (or `Unlock <planet>` for a planet-locked
starter site), and the refusal reason reads `Build the <site> site first.` (or
`Unlock <planet> first.`). An unsurveyed frontier's next goal uses
`MiningGoalKind.surveyPlanet`; until the body is surveyed, Technology's
Surveying effect line names it as `Needed for an unsurveyed body` or
`Permits an unsurveyed body`.

Rig tier and Extraction determine rate. `MiningContentRegistry.rigCost` is
the single rig-price formula (planet `rigSpawnCost` × 2^tier index), shared
by the controller, fleet dock, and journey. `spawnRig(tier:)` buys exactly
the requested tier into the first free dock bay; with no explicit tier it
uses the active planet's adaptive default from
`MiningSave.spawnTier`: T1 until any T5 the player holds on that planet —
in a dock bay or placed on any of its sites — flips the default to T2
(read inside the mutation, never persisted, and active-planet local, so
a planet's T5 does not change another planet's default). The fleet dock's
Build row offers exactly the tiers strictly above that default.
`upgradePlacedRig` raises a placed rig one
tier in its cell by consuming a same-tier dock rig under the shared
`rigMergeFailure` rule. Every deployed
rig, including one on a dry mine, counts toward capacity; only rigs on an
unlimited or positive-HP mine contribute rate, in original placement order.
Full storage keeps the nominal working rate but stops production and HP
drain. Each site's
`baseCapacity` is its base rate times `MiningContentRegistry.storageWindow`
(2 hours), so storage holds two hours of base production; Logistics extends
that window and Extraction shortens it. Offline accrual is capped at a fixed
24 hours (`offlineAccrualCap`) as a clock safety net; Logistics no longer
changes it. Player-visible cash goes through `formatMiningCash` (compact
`M`/`B` from one million) and resource amounts through `formatMiningUnits`,
with two display-only variants. Tight chrome (the Mine Site HP labels and the
dock's Build and Spawn costs) uses `formatMiningCompact`: truncated `K` from
10,000 (`720K`, `40K`), `formatMiningCash` from one million. The next-goal
strip's cash progress uses `formatMiningCashPair`, which keeps both sides in
one family and writes whole thousands as `200.00K` once either side reaches a
million (`150.00K / 30.00M`). HUD cash, messages and Sell keep
`formatMiningCash`.
Pacing is proven by the public-action journey on its injected clock, never
by a wall-clock playtest. The simulation stores cargo per flat site and
produces across all unlocked planets. `MiningSalePlan.of(content, state)` is
the one pure sale rule shared by `sellAllCargo`, the Sell affordances on Site
Deck, Mine Site, Stockpile and offline-return, and the Stockpile sheet: per
resource, `K` is the keep threshold (`null` = ALL) capped by
`floor(stock + cargo)`; kept units come from stock first, then from cargo in
authored planet/site order. Every unlocked planet's remaining cargo is emptied
and valued with the Relaunch multiplier, floored once per unlocked planet,
plus one floored stock total for excess above `K`. Threshold 0 with empty
stock equals the old sale. A tap with no cargo and no excess stock fails
`No cargo to sell.`; a sale whose exact resulting cash does not fit the
platform's exact integer range fails `Cash balance cannot hold this sale.`
before writing, and an ALL-kept stock balance that does not fit fails
`Stock balance cannot hold this sale.` before writing. `MiningSaleResult`
includes `kept` (units this tap moved
from cargo into stock) beside `revenue` and `sold`. `MiningSave.storedCargo`
totals one planet's cargo; `storedCargoAcrossUnlockedPlanets` iterates
unlocked planets only, and `MiningSave.saleValue(planet)` remains for gross
HUD gauges and planet totals, so Sell controls display the global plan total
while HUD gauges stay active-planet-local. `saleValueAcrossUnlockedPlanets`
is deleted.
A recall with cargo that cannot fit the replacement rig is rejected; the
user must sell before recalling. The shell's foreground timer refreshes the
controller once per second; initialization/lifecycle accrual remains
clock-based and deterministic. The offline-return sheet only surfaces for an
away interval of at least five minutes; shorter absences accrue silently. A
foreground return that produced nothing still surfaces it when a site needs the
player (`OfflineReturnSheet.needsAttention`, headed "Away" instead of
"Credited"); a cold start does the same under the same five-minute rule,
because initialization forwards any positive away interval to the shell. It
adds a "Needs you" block listing each built site with idle rigs, dry mines or
a band that opened while away (`OfflineProductionSummary.openedBands`, the
deepest band whose `SiteMiningLayout.openBandsOf` depth grew inside the window),
points its Next line at idle rigs before selling, and counts built sites
("2 OF 3 SITES"). The summary is never persisted and adds no notification.

`SiteMetrics` is the shared instantaneous read model: rate over working rigs,
capacity over all deployed rigs, and `dryMineCount`/`idleRigCount` (dry mines
count even without rigs; full storage is not idleness). Straight-line
time-to-full is gone: `MiningSimulation.projectTimeToFull` runs the same site
event routine from `lastAccruedAtUtc` and gives up beyond the 24-hour offline
horizon. Only Site Deck cards and `nextStorageFull` call it, and
`nextStorageFull` alone drives the single storage alert. There is no dry-mine
notification; an unfillable-in-24h site shows no FULL IN and arms no alert.

Resource identity is the exhaustive `ResourceType` enum in
`lib/game/resources/resource_type.dart`. Use enum keys and exhaustive switches;
do not add string resource IDs or a generic registry without an approved
contract change.

## Audio, accessibility, and assets

`AudioManager` owns music and SFX players plus `audio.musicEnabled`,
`audio.musicVolume`, and `audio.soundEnabled`, and the shell
loads preferences, forwards gestures/lifecycle events, supplies Settings, and
disposes it. Mining code must not create audio players independently.
`StorageAlerts` owns the `notifications.storageFullEnabled` and
`notifications.permissionAsked` preferences; neither belongs to the mining
save. The shell schedules the storage-full alert after a lifecycle checkpoint —
including when initialization itself finishes backgrounded — and cancels
it on initialization and resume; the newest shell owns the single pending
alert, so a superseded shell's late projection drops instead of rearming
the shared notification id. Writes to that id serialize on one shared
`StorageAlerts` chain across shell instances, so a superseded in-flight
write always lands ahead of the newest owner's cancel or fresh
projection. Mining logic never calls the notification plugin directly.
An unsupported platform projects nothing; with alerts turned off the shell
skips the forecast but still clears a stale pending alert on the same
serialized cancel path. The shell requests storage-alert permission once on the
first empty→staffed site placement, not on commissioning; first commissioning
independently triggers the milestone sound and, by deploy or move, shows the
gold shell message "<Site> commissioned. Motherlode never runs dry." once (the
shell diffs the commissioned flags, no controller field), while a resulting
mastery shows the mastery card instead.
An animated site's visual reports its visible strike through `onMiningImpact`;
the shell decides whether to play it. Cargo-full cues are foreground transitions,
and commissioning/mastery cues follow successful persistence. Taps and mining
must not interrupt action/milestone audio; offline accrual never replays SFX.
A successful merge or upgrade from tap or drag stages one shell-owned transient
reward at the target bay/cell: a brief gold burst and T2!–T5! tier pop after the
save resolves, with the existing merge cue. Reduced motion shows the static
tier label with no burst or scale. Nothing is persisted, and a rejected action,
failed save or late result on a superseded surface produces no reward or
selection.

Flutter's `MediaQuery.disableAnimations` is the reduced-motion source of truth.
The shell propagates it to presentation feedback. Do not query accessibility
state independently from widgets.

Use the existing asset constants and authored paths under
`assets/images/mining/`: planet, cavern, node, site-card, rig, icon, merge
effect, and offline-return art all resolve. Lunar resource silhouettes are
Material icons. Preserve a development fallback when an optional visual is
unavailable and update the asset manifest before wiring a new visual.

## Runtime assets (DVC)

Runtime art under `assets/images/` and `assets/audio/` is tracked by DVC:
Git holds only the `assets/images.dvc` / `assets/audio.dvc` pointers, and
the bytes live in Google Drive (`gdrive://` remote in `.dvc/config`) behind
the local cache. Hydration is shared: `tool/restore_assets.sh` is the only
restore path (cache mode offline from the local cache; viewer mode with a
temporary Viewer service account from `GDRIVE_CREDENTIALS_DATA`, disposable
checkouts only). Never write a second hydration path and never handle a
writer secret in agent code.

- Shared cache: every checkout (main clone and each linked worktree) points
  at one absolute cache directory outside the worktrees, e.g.
  `$HOME/.cache/horologium/dvc`, set per checkout with the pinned invocation
  (`uv run --no-project --python 3.12 --with-requirements
  requirements-dvc.txt dvc cache dir --local "$HOME/.cache/horologium/dvc"`).
  That writes only the gitignored `.dvc/config.local`; never commit an
  absolute cache path. `cache.type copy` (committed `.dvc/config`) keeps
  worktree edits from corrupting the shared cache.
- Before `flutter pub get` (and before pre-commit hooks, which run
  `flutter analyze --no-pub`): inspect with `dvc status` first, then hydrate
  cache-first via `tool/restore_assets.sh cache`; viewer mode is the
  fallback only in an explicitly disposable checkout. Cloud-agent setup
  (`.cursor/install.sh`) provisions uv/Python/DVC and applies the same
  rules; reruns skip silently when status is clean and the pointer set is
  complete, and dirty or ambiguous workspaces stop without overwriting.
- After switching branches run checkout THEN `dvc pull`: checking out a
  pointer commit in a worktree that still tracks the assets deletes the
  117 files until pull restores them.
- Publishing asset changes: `dvc add` the changed paths, then `dvc push`,
  and only then commit/push the updated `.dvc` pointers.
- Never run `dvc gc -w` (or any workspace-scoped prune) against the shared
  cache — it could delete objects sibling worktrees still need. CI's gc
  runs only on its isolated per-job cache. No force checkout/pull, no
  cloud GC, no shared-cache service.

## Verification workflow

Use injected clocks, repositories, and `SharedPreferences.setMockInitialValues`
in tests; avoid wall-clock, network, and existing preference state. Run focused
tests first, then the repository gates:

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

CI pins Flutter 3.47.4 (`.github/workflows/flutter_ci.yml`). Pixel golden
baselines are Linux x64-only and generated and verified with that pinned SDK;
the host SDK or CPU architecture may differ by renderer revision (arm64 Linux
shows small anti-aliasing diffs), so verify on the canonical x64 runner and
never regenerate baselines with the host SDK. Regenerate only the intentionally
changed frame there, confirm the pixel diff is confined to that change, and
keep every other baseline byte-identical. Normal widget/layout assertions stay
active on macOS and Chrome.

The public-action journey is
`test/integration/merge_mining_journey_test.dart`; it must initialize a fresh
save and use only controller actions to merge, commission, survey sites and
bodies, build, sell, research, unlock, travel, reward, and reload through Io
Frontier — the final authored planet — then relaunch and replay a complete,
faster second run through Io again. Each body unlock surveys and then unlocks
at the same instant as one purchase whose cost is `surveyCost +
unlockCashCost`; goal checks before the survey expect `Survey <planet>`; the
progression target keeps `Unlock <planet>`, while the purchase log records
`unlock <planet>`. Run both existing visit cadences (2h
and 6h) with their timing bands unchanged. On the frozen policy, run1 masters
Io at 104.22h with 2h visits and 312.22h with 6h visits; second-run ratios are
0.750 and 0.712.
The Io 4,000,000 T1 rig price and the pocket HP anchor above are the measured
tuning; do not retune the policy or those values without an approved design
change. The
journey stays unchanged and never uses move; move's public-action coverage with
a real repository and reload lives in the controller test suite.

`AGENTS.md` is the repository-relative symlink to this guidance file.
