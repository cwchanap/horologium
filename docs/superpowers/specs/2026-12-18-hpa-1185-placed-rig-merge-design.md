# HPA-1185 — Merge placed rigs by drag on the Mine Site: design

**Status:** design for review. This commit changes no runtime code.  
**Linear:** [HPA-1185](https://linear.app/cwchanap/issue/HPA-1185/mining-ux-merge-placed-rigs-by-dragging-one-onto-another-on-the-mine)  
**Baseline:** main at `a0fa5e7` (HPA-1240 drag and drop, HPA-1183 adaptive spawn and HPA-1184 wide mine are merged).  
**Mockup:** the Linear PNG/HTML attachments (frames A1 today, A2 hover, A3 release), drawn over 390×844 renders of main.  
**Delivery:** this draft PR becomes the single implementation PR for HPA-1185.

## Goal

Today a placed rig can be moved or recalled, and a dock rig can be dropped on a placed rig to upgrade it. A placed rig dropped on another placed rig only reports "Grid cell is already occupied." This ticket adds that last pairing: long-press a placed rig and release it on a placed rig of the same tier on the same site. The two rigs merge in place, in one save.

### In scope

- One rule for "placed rig onto placed rig". The controller, the gold rings, the release copy, the drop dispatcher and the semantics actions all use it.
- One new atomic controller mutation, `mergePlacedRigs`, persisted through the repository.
- Placed-rig drag: gold rings on legal merge targets, the `RELEASE TO MERGE · Tn + Tn → Tn+1` copy, and dispatch through the existing shell drop path.
- The existing merge reward, tier pop and merge sound at the target cell, with the existing reduced-motion variant.
- One custom semantics merge action per legal target on each placed-rig node.
- `CLAUDE.md` updates (mutation list, drop dispatcher list, semantics actions, save note).

### Non-goals

- Merging across sites or planets, or into the dock. Recall then merge already does the dock case.
- A tap-then-tap placed merge mode. It would be new selection state; drag plus the semantics action cover it.
- Drag auto-scroll near the map edge. A drag still starts and ends in one viewport.
- New art, sound, save fields, migration, or any economy retune.
- Hardening beyond the existing rules. The source/session liveness checks, busy guard and stale-result handling of HPA-1240 are reused as they are.

## The rule

A placed source released on cell `to` of its own site:

| `to` holds | Outcome | Copy |
| --- | --- | --- |
| nothing | move (unchanged) | `RELEASE TO MOVE HERE` or the move rejection |
| the source itself | blocked (unchanged) | `Choose a different grid cell.` |
| another rig of a different tier | blocked | `Rigs must be the same tier.` |
| another T5, source T5 | blocked | `T5 rigs cannot merge.` |
| another rig of the same tier, but exact cargo would not fit the post-merge capacity | blocked | `Sell cargo before merging these rigs.` |
| another rig of the same tier, cargo fits | **merge** | `RELEASE TO MERGE · T2 + T2 → T3` |

Busy, locked site and inactive planet keep their existing blocked copy and are checked first, as they are for move.

A legal merge:

- Replaces the target placement in its list position with the next tier on the same cell. It removes the source placement. The merged rig keeps its position relative to every other rig, so production order is stable.
- Projects exact cargo against the post-merge weighted capacity with `_projectCargo`, as upgrade does. It never changes the exact amount.
- Never touches cash, dock bays, `commissioned`, mastery, mine HP, refill deadlines or `everExhausted`. A merge is not an arrival, so it never calls `_persistRigArrival`.
- Saves once.

Each placement is weighted by its deposit's size / 4, so the merge direction matters. The ticket's note that a merge "always lowers" capacity holds only between deposits of the same size: two T2 on pockets have 2 × 1.5 × ¼ = 0.75 base capacity, and one T3 on a pocket has 0.5. Across deposit sizes the result depends on the target. On a commissioned Landing Basin (base capacity 3,600, base tech) with one T2 on a pocket and one T2 on the Motherlode, capacity is 6,750:

- Merging onto the Motherlode gives one T3 there: capacity 7,200, and rate rises from 1.875× to 2.25× base.
- Merging onto the pocket gives one T3 there: capacity 1,800.

The refusal is therefore common when merging onto the smaller deposit near full storage. The ticket accepts this: the copy tells the player what to do, and the other direction may still be legal.

## Architecture

```text
drag (no intent) / semantics action (announced intent)
  -> MiningShell._handleSiteGridCellTap(to, moveFrom: from, intent: …)   (existing single entry)
     -> MineSiteView.moveOutcome(from, to)                     (move | merge | blocked)
        -> evaluateRigMerge(...)  when `to` holds another rig  (new, beside evaluateRigMove)
        -> evaluateRigMove(...)   otherwise                     (unchanged)
     -> MiningController.mergePlacedRigs(siteId, from, to)     (new mutation)
        -> evaluateRigMerge(...) on freshly accrued state      (same rule)
```

### Reuse survey

| Existing seam on main | Change |
| --- | --- |
| `rigMergeFailure` in `mining_content.dart` | Reused unchanged for the tier rule. |
| `evaluateRigMove` / `miningRigContributions` in `site_mining_layout.dart` | Add `evaluateRigMerge` beside it. It returns a record: `({String? failure, List<MiningRigPlacement>? placements})`. Same inputs as `evaluateRigMove`. |
| `MiningController.upgradePlacedRig` / `moveRig` / `_projectCargo` | Add `mergePlacedRigs(siteId, from, to)`: accrue, active-planet check, then the same `!progress.unlocked` → `Unlock this site first.` guard as `moveRig` and `moveOutcome`, then evaluate, `_projectCargo`, save once, publish. It does not touch dock or cash. |
| `MineSiteMoveOutcome` / `MineSiteView.moveOutcome` | Add `MineSiteMoveAction.merge` and `MineSiteMoveOutcome.merge(target)` with `isMerge`. `moveOutcome` sends an occupied, non-source `to` to `evaluateRigMerge`. `MineSiteView` stores no `content`, `progress` or `technology`, so `MineSiteView.from` captures a private `_evaluateMerge` closure beside the existing `_evaluateMove`. The name stays: it is the outcome of a placed rig released on a cell. |
| `MineSiteView.upgradeableCells` (gold rings, gold `T2→T3` chip, gold hover) | While `movingFrom` is set it becomes `mergeCellsFor(movingFrom)`. It is a `late final`, so it is built only on a placed drag. A placed drag already projects no dock selection, so the two sources never mix. |
| new `MineSiteView.mergeCellsFor(rigCell)` | The rigs where `moveOutcome(rigCell, rig.cell).isMerge`, in placement order. There are at most four rigs per site, so no cache is needed. |
| `MineSiteScreenState.dragReleaseHint` / `dragHoverHint` | The hover hint already reads `moveOutcome(...).message`, so it needs no change. For a placed source over a cell, the release hint reads the same `moveOutcome(source.cell!, cell)`: merge copy when `isMerge`, else `RELEASE TO MOVE HERE`. It does not read `upgradeableCells`, because the shell can resolve a live drag source before the painted view carries `movingFrom`. The steady-state placed hint `RELEASE TO MOVE OR RECALL` and `FleetDock._landscapeHint` stay unchanged. |
| `MiningGridMap` `legalHovered` | For a placed source, a cell is legal if it is a move cell **or** in `upgradeableCells`. The painter already draws a gold hover on upgradeable cells. |
| `MiningGridMap._rigActionNode` (`firstMoveCellsFor` move actions) | Under the same `canAddMoves` gate, add one action per `mergeCellsFor` target: `Merge with T2 rig on Pockets 3`. When two targets would share a label (same tier, same deposit), both labels add the target cell in the rig label's wording: `Merge with T2 rig at (1,14) on Seams 1`. Every legal target keeps its own action. Actions dispatch through `onRigMove(from, to, intent)`: move actions pass `MineSiteMoveAction.move`, merge actions pass `.merge`. `enabled` keeps the selected-bay branch: `selectedRig != null ? rig.canUpgradeWithSelection : rig.canRecall \|\| moves.isNotEmpty \|\| merges.isNotEmpty`. |
| `onRigMove` callback type (`MiningGridMap`, `MineSiteScreen` and its two inner widgets) | Gains a third positional `MineSiteMoveAction intent`, so the shell knows what the screen reader announced. Physical drops do not use this callback, so they still resolve by occupancy. |
| `_moveActionLabel` | Pull out `_depositName(deposit)` (`Pockets 3`, `Motherlode`), shared by the move and merge labels. |
| `MiningShell._handleSiteGridCellTap` `moveFrom` branch | Take an optional `MineSiteMoveAction? intent`. If it is set and the fresh outcome is legal but a different action, reject before any controller call: `Grid cell is already occupied.` for an announced move, `Grid cell is empty.` for an announced merge. A blocked outcome keeps its own copy, as today. Add a `case MineSiteMoveAction.merge:` that calls `_runSheetAction(() => _controller.mergePlacedRigs(siteId, moveFrom, cell), successMessage: 'Rigs merged.', sound: GameSound.merge, onReward: () => _showMergeReward(cell: cell))`. It passes no `placedCell`, because there is no commissioning message. |
| `MiningMergeReward` / `_showMergeReward(cell:)` | Reused unchanged. It reads the committed tier after save, does nothing for a stale or failed result, and keeps the reduced-motion static label. |

### Save contract

There is no new key, field or shape. A merge rewrites the existing `rigPlacements` (one fewer entry, one tier higher) and may re-encode the cargo remainder through the same capacity projection that upgrade and recall use. Mine entries are untouched. A merged state is a valid state under the existing decoder: same cells, open bands, at most four rigs. The `CLAUDE.md` save section gains one line next to the move note.

### Decisions and trade-offs

- **Gold rings show legal merges only.** A same-tier target whose merge is cargo-blocked shows no ring, like a cargo-blocked move cell, which is not teal. Hovering it shows `Sell cargo before merging these rigs.` and releasing it rejects with that copy. This meets the ticket's "only same-tier placed rigs show the gold ring" and keeps one legality source.
- **Merge goes through `moveOutcome`, not a second outcome type.** The hover hint, the dispatcher and the semantics path already call it with `(from, to)`. Adding a branch there is the smallest change and keeps one entry point. A rename to "placed drop outcome" would touch many tests for no behaviour change, so the name stays.
- **A record, not a class, for the merge evaluation.** It has two fields and two callers. `RigMoveEvaluation` is a class because it also has a deposit memo, which merge does not need.
- **Every legal target keeps its own semantics action.** Ticket decision 7 asks for one merge action per legal target. Two cells, such as (0,14) and (1,14), can both mine Seams 1. So when two targets share a tier and a deposit, both labels add the target cell, using the coordinates of the existing rig label. Otherwise the label stays the ticket's short form.
- **A semantics action does only what it announced.** A captured action carries only two cells. If occupancy changes before it is invoked, a stale "Move to …" could otherwise merge the source away, or a stale "Merge with …" could become a move. The callback passes its intent, and the shell rejects a changed legal action before any controller call. This extends the existing rule that a stale captured action revalidates against fresh state. A drag is live input, so it still resolves by what is under the pointer at release.
- **Steady-state placed hint stays.** While a placed rig is lifted but not over a target, the copy stays `RELEASE TO MOVE OR RECALL`. The merge copy appears over a legal target, which is what the mockup shows. Changing the steady copy would also need a new `FleetDock._landscapeHint` mapping, which is not worth it here.
- **HPA-1183 interaction.** A map merge can create a planet's first T5. `MiningSave.spawnTier` already reads placed rigs, so the next default Spawn becomes T2 with no extra code. One controller assertion pins it.
- **HPA-1184 interaction.** The 12-column grid has merged. Drops hit-test by cell, so the rule does not change. The existing 360×640 long-press reach tests stay the guard for the smaller cells.

## Acceptance (from the ticket)

1. A long-press placed rig released on a same-tier placed rig on the same site merges them in one save. The target cell holds the next tier, the source cell is empty, and the merged rig keeps the target's place in the order.
2. During a placed drag, only legal same-tier targets on that site show the gold ring: never the source, never a T5. Over them the hint reads `RELEASE TO MERGE · Tn + Tn → Tn+1`.
3. Releasing on a different-tier rig plays the reject cue once, restores the previous selection and makes no controller call.
4. A cargo-blocked merge is refused with `Sell cargo before merging these rigs.` and the save is unchanged.
5. A merge never changes commissioned flags, mastery, cash, dock bays, or any mine's HP, refill deadline or history, and it survives a reload.
6. The burst, tier pop and merge sound play at the target cell. With reduced motion only the static tier label shows.
7. Teal move cells, dock recall and dock-rig upgrade behave as today, and a plain swipe over a placed rig still scrolls the map.
8. A screen reader can merge two placed rigs through a custom action on the rig node.
9. The public-action journey is unchanged and passes, and every `CLAUDE.md` gate passes.

The implementation plan maps each item to automated tests and to an agent-run MCP browser check: [plan](../plans/2026-12-18-hpa-1185-placed-rig-merge.md).
