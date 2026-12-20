# HPA-960 — Resource stockpile with a keep threshold per resource: design

**Status:** design for review. This commit changes no runtime code.  
**Linear:** [HPA-960](https://linear.app/cwchanap/issue/HPA-960/mining-economy-resource-stockpile-with-a-keep-threshold-per-resource)  
**Baseline:** main at `2604985` (HPA-1185 placed-rig merge is merged).  
**Mockup:** the Linear PNG `stockpile-keep-thresholds.png` and the HTML mockup, frame C ("Stockpile").  
**Delivery:** this draft PR becomes the single implementation PR for HPA-960.

## Goal

Today one Sell tap turns all cargo into cash, so no resource is ever held. Later tickets (launch projects, Earth sites) spend materials, so the player needs somewhere to hold them. This ticket adds one global stockpile and a player-set keep threshold per resource. A Sell tap fills each stock up to its threshold and sells the rest. With every threshold at 0, which is the default, a Sell tap pays exactly what it pays today.

### In scope

- Stock and threshold state on `MiningSave`, the strict save shape and validation, and the Relaunch reset.
- One pure sale plan that the controller, the Sell controls and the Stockpile sheet all read.
- The sale price moves from the site to the resource. No value changes.
- A `setKeepThreshold` controller mutation.
- The Stockpile sheet as a fifth navigation destination, in portrait and landscape.
- Tests and `CLAUDE.md`.

### Non-goals

- Spending stock, requirement rows and the Lunar Lander "needs" card. These come with the launch projects ticket (HPA-968). The mockup shows them for context only.
- Element tiles (Fe, Al, Ti). These come with the Earth elements ticket. This ticket uses today's resource icons and names.
- Storage caps, per-body stockpiles, shipping, moving prices, or a per-resource sell button.
- Migration. Old saves reset through the existing recovery boundary.
- Hardening beyond today's strict-save rules. Huge thresholds or stock values are plain `int`s with no cap.
- Any economy retune. The journey must not move.

## The sale rule

For each resource `r`:

- `S` is its stock (whole units).
- `C` is its exact cargo, summed over every site that produces `r` on an unlocked planet.
- `T` is its keep threshold. `null` means ALL.

The tap does this:

1. **Kept units.** `K = floor(S + C)` when `T` is ALL, otherwise `min(T, floor(S + C))`. After the tap, the stock is `K`.
2. **Where kept units come from.** First from the stock: `min(S, K)`. The rest, `K − min(S, K)`, comes from cargo, site by site in authored order (planet order, then site order). A site can give a fraction.
3. **What is sold.** Every unlocked-planet site ends with zero cargo, as it does today. Cargo that was not kept is sold. Its value is floored once per planet, with the Relaunch bonus applied, exactly as `MiningSave.saleValue` does today. Stock above `K` (`S − min(S, K)`) is sold too. That happens only after a threshold was lowered. Its value across all resources is one more floored total.
4. **Revenue.** The sum of the per-planet floors plus the stock floor.
5. **Kept by this tap.** The units this tap moves from cargo into the stock: `K − min(S, K)`. Only resources where that number is above 0 count as kept. Stock that was already held is not kept again, and selling excess stock keeps nothing. The Sell card's tiles, the Sell label and the result message all read this number.

A fraction of a unit can never enter the whole-unit stock, so it is always sold with the surplus. That includes ALL. For ALL, "never sells" means no whole unit is ever sold.

**Threshold 0 pays exactly today's cash.** With every `T` at 0, `S` stays 0, so `K` is 0. All cargo is sold and the stock floor is `floor(0)`. The per-planet floors are the same expressions as today's `saleValue`, so the revenue is identical. The plan's tests pin this equivalence.

**When the tap does nothing.** If no unlocked site has cargo and no stock is above its threshold, the tap fails with the existing `No cargo to sell.` Otherwise it succeeds, even when everything is kept and the revenue is 0.

**Preview and tap time.** Every preview (the Sell pills, labels and kept tiles) is the plan of the state the shell last published, once a second. The tap accrues again when it runs, as today's Sell does, and the plan of that newer state is what is paid. At the same accrued state the preview and the result are equal, and a fixed-clock test pins that. Production between the last refresh and the tap can change the result. Unlike today, it can also lower the cash: when cargo crosses a whole unit under a keep, that unit goes into the stock instead of being sold. The tap-time result is authoritative and its message reports what was actually paid. This ticket does not lock a quote.

## Architecture

```text
MiningContentRegistry.saleValuePerUnit(ResourceType)   price on the resource
        │
MiningSalePlan.of(content, state)   pure: revenue, stock after, kept, sold, isEmpty
   ├── MiningController.sellAllCargo      applies it: cash, stock, clears cargo, one save
   ├── MiningSaleAffordance               Site Deck / Mine Site / Stockpile / offline-return Sell
   └── StockpileSheetView                 sheet rows, Sell card
MiningController.setKeepThreshold(resource, keep)   accrue, validate, persist
```

### Reuse survey

| Need | Reused |
|---|---|
| Exact arithmetic and floors | `MiningAmount`, `SiteProgress.exactStoredAmount`, today's per-planet floor |
| Relaunch multiplier | `MiningContentRegistry.cargoValue`, which now delegates to the resource price |
| Live modal sheet | `_showMiningSceneSheet(destination:, builder:)` and `_displayNotifier`, as Technology uses them |
| Resource icon and name | `resourceSilhouettes` and the offline-return sheet's `_resourceIcon` (deposit art with a silhouette fallback), lifted into a shared `MiningResourceIcon` |
| Dashed "? +N" row | `mining_dashed_border.dart` |
| Tap or hover detail bubble, long-press action names | Flutter `Tooltip` (`triggerMode: TooltipTriggerMode.tap` for chips; the default long press or hover for buttons) |
| Sell flow, sounds, busy guard and messages | shell `_sellCargo` (the sheet's Sell button calls it) |
| Sheet action flow | shell `_runSheetAction` for threshold edits |
| Old-save reset | the existing exact-root-keys check and recovery boundary |
| Next-goal "sell would afford" | already reads `SiteDeckView.sale.projectedValue`, so it follows the plan for free |

### New code

- **`lib/mining/mining_stockpile.dart`** (new, pure Dart):
  - `MiningSalePlan.of(content, state)` with `revenue`, `stockAfter`, `kept` (`Map<ResourceType, int>`: the units this tap moves from cargo into the stock, only where that is above 0, in authored order), `soldFromStock` (`Map<ResourceType, int>`: the excess stock from rule 3, only where it is above 0), `sold` (units per resource) and `isEmpty`.
  - `discoveredResources(content, sites)`: the resources of unlocked sites, deduplicated, in first-seen authored site order. It takes the sites map, so the save decoder's validation and the sheet's rows share one derivation. A resource is discovered once a site producing it is open.
  - `StockpileSheetView.from(state, content, isBusy)`: the sale affordance, one row per discovered resource (name, held, keep, unit price, bar fraction) and the undiscovered count.
- **`lib/mining/presentation/stockpile_sheet.dart`** (new): the sheet widget. Its only local state is which row is open.
- **`MiningSave`**: `stock` (`Map<ResourceType, int>`) and `keep` (`Map<ResourceType, int?>`, where `null` is ALL). Both are complete over `ResourceType`. When omitted they default to shared static all-zero maps, the same way `MineProgress.pristineList` is shared. A map that is supplied must be complete, so an explicit `null` (ALL) is never mistaken for a missing entry and reset to 0. They are included in `copyWith`, `toJson`, `==` and `hashCode`. `MiningSave.initial` leaves them at 0, so Relaunch empties the stock and resets every threshold.
- **`MiningContentRegistry`**: `saleValuePerUnit(ResourceType)` is an exhaustive switch holding today's 15 numbers. `MiningSiteDefinition.saleValuePerUnit` is deleted. `resourceValue(resource, amount, relaunchCount)` is the valuation. `cargoValue(site, …)` keeps its signature as a one-line delegate, so its callers and the journey file stay unchanged.
- **`MiningController`**:
  - `sellAllCargo` applies the plan.
  - `setKeepThreshold(ResourceType, int? keep)` accrues and rejects an undiscovered resource (`Resource not discovered.`) or a negative value. Otherwise it persists.
  - `MiningSaleResult` gains `kept`, with the same meaning as the plan's.
- **`MiningSaleAffordance.from`** takes the plan:
  - `canSell = !isBusy && !plan.isEmpty`.
  - `projectedValue = plan.revenue`.
  - `kept` is the plan's `kept`.
  - The label is unchanged for an ordinary sale, one that keeps nothing and sells no stock (`Sell all cargo for X cash.`). Otherwise it is `Sell for X cash`, then one part per resource sold from stock (`300 Gold from stock`) and one per resource kept (`keep 12 Coal`), joined by commas. For example, `Sell for 1,200 cash, 300 Gold from stock.` or `Sell for 30 cash, keep 12 Coal.` There is no confirmation step.
  - All four Sell surfaces use this affordance: Site Deck, Mine Site, the Stockpile sheet and the offline-return sheet. The offline-return sheet builds `MiningSaleAffordance.from(isBusy: false, plan: …)` and binds its label and value, replacing its hardcoded label. Its away report stays fixed, but its Sell footer is live: the shell passes `_displayNotifier` and the footer rebuilds from it, as the live sheet scene does. The footer's semantics and button callbacks are bound to `sale.canSell`. An enabled tap still pops, then sells, and `_sellCargo` keeps its dispatch-time busy guard. Zero cargo with excess stock stays enabled. `saleValueAcrossUnlockedPlanets` loses its last library caller and is deleted. `saleValue(planet)` and `storedCargo…` stay, because the HUD gauges still show gross cargo value.
- **Navigation**: `MiningNavigationDestination.stockpile` sits between Technology and Stellar Map, as in the mockup. Its icon is `Icons.inventory_2_outlined`, the box that means Keep, and its label is `Stockpile`. The shell's `openStockpile()` mirrors `openTechnology()` and joins `openTechnology()` and `openSettings()` on `MiningShellHandles`.
- **Sheet actions report failures in front of the sheet.** Shell results render under modal sheets, so `openStockpile()` passes `initiatingRoute: ModalRoute.of(context)` for both actions, the way `_purchaseTechnology` does. On failure the sheet pops and the message shows.
  - `_sellCargo` gains an optional `initiatingRoute` that it forwards to `_showActionFailure`.
  - `onSetKeep` runs `_runSheetAction(() => _controller.setKeepThreshold(…), successMessage: null, sound: GameSound.tap, initiatingRoute: …)`.

### Stockpile sheet (frame C)

The sheet follows the owner's text rule: icons and numbers, no helper sentences, a screen-reader label on every icon, and detail on demand.

- **Header:** `STOCKPILE` and a close button, from the existing sheet frame.
- **Sell card:**
  - A box icon, then one tile per resource this tap keeps. Tapping a tile opens a bubble with its name and the units this tap adds.
  - A compact gold pill at the right end: a coin icon and `+4,210` (`plan.revenue`).
  - The pill is disabled when `!canSell`. Its screen-reader label is the affordance label, and a long press or hover shows `Sell`.
- **Column headers:** `HELD`, and `KEEP` with the box icon.
- **Rows:**
  - Each row has the resource icon, the name, the held amount (`formatMiningCash`) with a bar, and the KEEP pill (`formatMiningCash`, or `ALL`).
  - The bar shows held ÷ keep, clamped. It is full when the threshold is ALL and the resource is held, and empty when keep is 0.
  - Tapping a row opens it, and only one row is open at a time.
- **Open row:**
  - The unit price, as a coin and `+40`: `resourceValue(r, 1, relaunchCount)` formatted with `formatMiningUnits(…, hpPrecision: true)`, so ×1.5 prices show `+4.5`.
  - The exact threshold, grouped (`1,000,400`), in the editor and in its screen-reader label. The closed row keeps the compact `formatMiningCash` value, which reads `1.00M` for both 1,000,500 and 1,000,400, so a 100-unit step would otherwise be invisible at large values. The grouping helper `_groupThousands` in `mining_content.dart` becomes public for this.
  - The editor: `−`, quick values `0`, `500`, `1K`, `5K`, `ALL`, then `+`. Steps move by 100 and never go below 0. On ALL, `+` is disabled and `−` sets the held amount rounded down to a multiple of 100.
  - Each tap is one `setKeepThreshold` call through `_runSheetAction`, so it is busy-guarded and persisted. While the controller is busy, the editor is disabled.
- **Undiscovered row:** a dashed `? +N`, where `N` is `ResourceType.values.length` minus the discovered count.
- **Layout:** it fits 360×640 and landscape 874×402. The list scrolls when it overflows, and each control is at least 44dp tall.
- **Chrome:** the sheet is hosted by `MiningSheetScene`, like Technology and Settings. In portrait the sheet covers the bottom navigation and shows the scene's box hex tab and close button. In landscape the compact five-hex navigation stays visible with the box selected. Frame C draws the navigation under the sheet in portrait; this design keeps the existing sheet chrome instead.

The HUD Sell controls on Site Deck and Mine Site keep their current look. They show the plan's cash, and their screen-reader label names what is kept. The mockup puts the visible "what will be kept" on the Stockpile Sell card, so the tight Mine Site chrome and its goldens stay as they are.

## Save contract

- A new root key, `stockpile`, makes the root exactly `cash, lastAccruedAtUtc, technology, unlockedPlanetIds, activePlanetId, docks, sites, relaunchCount, stockpile`.
- `stockpile` maps exactly every `ResourceType` name to `{ "held": int ≥ 0, "keep": int ≥ 0 | null }`. A `null` keep is ALL, the same convention the save already uses for "null means unlimited" HP.
- A resource that is not discovered (no unlocked site produces it) must be `{held: 0, keep: 0}`. Anything else is invalid, like a non-pristine locked site.
- A save without `stockpile`, or with a malformed one, fails decoding. It clean-resets with the recovered-load flag. There is no migration.
- Relaunch writes `MiningSave.initial`, so the stockpile is all zeros and only `relaunchCount` carries over.

## Decisions and trade-offs

- **One pure plan, many readers.** The controller and every Sell readout use the same function, so the preview always matches the result. This follows the repo's rule of no second rules table.
- **Two maps on `MiningSave`, with no value class.** `stock` and `keep` are the whole model. A per-resource class would add equality code for no gain.
- **`null` means ALL.** ALL is a true unbounded threshold (the ticket says ALL never sells), not "keep the current amount". `null` matches the save's existing meaning of unlimited.
- **Sell controls outside the sheet stay visually unchanged.** This keeps tight chrome stable. The fifth navigation hex still changes all eight existing goldens, because every one of them renders the navigation.
- **The tap result wins over the preview.** Locking the last shown quote would need quote state and a second rule. Paying what the tap-time plan says matches today's Sell. Only the boundary case can now pay less than the preview showed.
- **`kept` means kept by this tap.** Counting held stock as kept would announce already-held resources on every Sell, and would announce a resource as kept while its excess is being sold.
- **Stockpile is a sheet, not a primary surface.** It matches Technology and Settings and reuses their live sheet scene, at the cost of the portrait navigation drawn under frame C.
- **Threshold edits accrue and persist one at a time**, like every other mutation. Each tap is one save, which is cheap.
- **The sheet lists only discovered resources.** Validation keeps undiscovered resources pristine, so a held resource always has a visible row.
- **Rejected:** a per-resource Keep switch (the owner chose thresholds), a per-resource sell button (lowering the threshold does that), and per-body stockpiles or caps (they add shipping and upgrades for no gain yet).

## Acceptance (from the ticket)

- [ ] With every threshold at 0, a Sell tap credits exactly today's cash and holds nothing.
- [ ] With a threshold of N, the stock after a Sell tap is the smaller of N and the whole units available, and the rest is sold.
- [ ] Lowering a threshold below the held amount sells the excess on the next Sell tap. ALL never sells a whole unit of that resource.
- [ ] The Sell control shows the cash it will pay and the resources it will keep, and both match the result.
- [ ] The Stockpile sheet lists each discovered resource with its held amount and threshold, and shows the price on the open row. Thresholds can be edited by steps and quick values at 360×640 and in landscape.
- [ ] Stock and thresholds survive a reload. An old save resets cleanly. Relaunch empties the stock and resets the thresholds.
- [ ] The journey is unchanged and passes with its current numbers: Io at 104.22h and 312.22h, and second-run ratios 0.750 and 0.712.
- [ ] Every repository gate in `CLAUDE.md` passes.
