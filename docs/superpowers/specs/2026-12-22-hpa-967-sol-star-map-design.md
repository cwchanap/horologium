# HPA-967 — Sol system as a graph with body surveys: design

**Status:** design for review. This commit changes no runtime code.  
**Linear:** [HPA-967](https://linear.app/cwchanap/issue/HPA-967/star-map-sol-system-as-a-graph-with-body-surveys)  
**Baseline:** main at `8c417bb` (HPA-960 stockpile and HPA-962 survey then build are merged).  
**Mockup:** frames A1 and A2 on the ticket, plus `star-map-hpa-967-mockup.png` and `.html`, also on the ticket. The second set is authoritative where they differ: it shows today's names and requirements, travel, Relaunch, 360×640 and landscape.  
**Delivery:** this draft PR becomes the single implementation PR for HPA-967.

## Goal

Today's planet list becomes a map. The five Sol bodies are nodes joined by routes. A body next to one you hold can be surveyed for cash, which reveals its resources and what reaching it takes. The launch projects (HPA-968) and the interstellar Stellar Map (HPA-970) build on this.

### In scope

- Authored routes and map positions, and an authored survey price per body.
- A saved set of surveyed bodies and one new mutation, `surveyPlanet`.
- The graph screen and its body sheet, in portrait and landscape.
- The rename from "Stellar Map" to "Star map", in the interface and in code.
- Next-goal strip copy, the mastery card, the journey's survey step, tests and `CLAUDE.md`.

### Non-goals

- Launch projects, the Mars to Io route, the STARS tab, new bodies and new art.
- Renaming bodies. The ticket's mockup says Earth, Moon and Mars. HPA-966 renames Homeworld, so this ticket keeps today's names.
- Map pan, zoom or animation. Five nodes fit one screen, and a still map meets reduced motion by itself.
- Save migration. An old save fails the strict decoder and resets through the existing recovery boundary.

## Body states

| State | Rule | Node | Sheet |
| --- | --- | --- | --- |
| Unknown | no route to a held body | faint dashed `?`, no name | cannot be opened |
| Detected | a route to a held body, not surveyed | dimmed art, dashed ring, name | radar pill with the survey price, one `?` tile per site |
| Surveyed | in `surveyedPlanetIds` | full art, gold ring, name | resource tiles, requirement chips, rocket button |
| Reached | in `unlockedPlanetIds` | full art, cyan ring, name, commission pips | resource tiles, sites, rate, and play or a "you are here" marker |

Only Surveyed is new saved data. One pure function on the content and state derives the four states. The controller, the save validator, the next-goal strip and the screen all call it, so the adjacency rule exists once.

## Prices

The survey is 5% of today's unlock cash and the unlock price drops by the same amount. Both are authored. Nothing computes them at runtime.

| Body | Today's unlock | Survey | Unlock |
| --- | ---: | ---: | ---: |
| Lunar Frontier | 200,000 | 10,000 | 190,000 |
| Mars Frontier | 10,000,000 | 500,000 | 9,500,000 |
| Ceres Frontier | 30,000,000 | 1,500,000 | 28,500,000 |
| Io Frontier | 90,000,000 | 4,500,000 | 85,500,000 |

**The Io reward stays 90,000,000.** Today one constant feeds both Io's unlock price and its mastery reward, so lowering the price alone would lower the reward too. The two get separate values, and a test holds the reward equal to survey plus unlock.

## Content, state and save

- `MiningPlanetDefinition` gains `surveyCost` and a normalized `mapPosition`. The registry gains `routes`, a list of undirected pairs: Homeworld–Lunar, Lunar–Mars, Mars–Ceres, Ceres–Io.
- `MiningSave` gains `surveyedPlanetIds`, the bodies surveyed but not yet reached. The constructor defaults it to empty, so existing fixtures keep compiling.
- The save gains one required root key, `surveyedPlanetIds`, a list that may be empty. The decoder rejects:
  - an unknown or repeated id;
  - a body that is already unlocked;
  - a body with no route to a held one.
- Reaching a body removes it from the set. Relaunch starts from a fresh state, so it clears the set without special code.

Storing "surveyed, not yet reached" keeps every body in one state. The alternative, keeping reached bodies in the set as well, needs a rule that the two sets agree and adds nothing.

## Mutations

`surveyPlanet(id)` has the shape of today's site survey: accrue, guard, charge, persist. It runs inside the mutation queue, so a queued repeat cannot charge twice.

| Order | `surveyPlanet` fails with | `unlockPlanet` fails with |
| --- | --- | --- |
| 1 | `Planet already unlocked.` | `Planet already unlocked.` |
| 2 | `Planet already surveyed.` | `Planet cannot be unlocked.` |
| 3 | `No route to this planet yet.` | **`Survey the planet first.`** (new) |
| 4 | `Not enough cash.` | mastery, Surveying level, cash, as today |

A survey needs only a route and cash. Mastery and the Surveying level gate reaching the body, not looking at it. A player can therefore survey the Moon early and see what it takes. `switchPlanet` does not change.

## Read model

`StarMapView` moves from `mining_progression_views.dart` to `lib/mining/star_map_view.dart`, beside the other one-screen views. It holds:

- all five bodies in content order, with state, position, resources (each flagged when it is not mined yet), commission count, rate and `canAct`;
- the routes, each held–held, held–next or unknown;
- one blocked reason per body, in the controller's order;
- requirements as kind, have, need and met. Today's screen parses numbers back out of label strings, and that goes away;
- `suggestedBodyId`, the body the sheet opens on:
  1. another held body that is not mastered yet;
  2. otherwise the surveyed or detected body;
  3. otherwise the active body.

A detected body exposes one requirement, its survey price. The mastery card reads the same list, so after mastery it shows the survey and does not reveal what the survey is meant to reveal.

Aliases and per-site cargo fields that no widget reads are deleted.

## Screen

**Structure.** The screen has two parts: a map canvas and a sheet slot. In portrait the slot sits above the navigation. In landscape it docks right. The slot has one height for every state, scaled with text, so selecting a body never moves the map. If the canvas would be shorter than its minimum height, as on a 568×320 phone, the content scrolls instead of overlapping.

**Map.** One painter draws the routes under positioned node buttons:
- solid cyan between held bodies;
- dashed gold to the next body;
- faint dashes elsewhere.

A location pin marks the active body and a halo marks the selected one.

**Sheet.** It follows the ticket's text rule and reuses HPA-962's compact step pill, chip and tap-bubble styles.
- A requirement chip shows a tick when met and a progress bar when short. The numbers open in a bubble on tap. This replaces `_RequirementRow`. The agent notes suggest reusing that row, but the approved A2 frame shows chips.
- A blocked rocket is dimmed. The short chip shows the cause, and the button's tooltip and semantics give the reason in words.
- A gold star marks a resource that is not in `discoveredResources`.

**Selection** is transient screen state and is never saved. It falls back to the suggestion if the selected body becomes unknown, as after Relaunch.

**Relaunch** becomes a compact pill under the title with the next sale multiplier. It opens today's Relaunch sheet. The current multiplier sits beside the title once a run has been relaunched.

**Semantics.** Every node is a named button with its state, such as "Mars Frontier, detected" or "Lunar Frontier, reached, 1 of 3 sites commissioned, you are here". An unknown node is a disabled button named "Unknown body".

**Shell messages.** The message panel is bounded by the navigation today, so it could cover the new sheet and its action. It is bounded by the sheet slot instead: above it in portrait, left of it in landscape. The screen and the shell read the slot from one shared function, as they do for the navigation now. Taps still pass through the panel.

## Next goal and mastery card

After a planet is mastered, the strip asks for the survey first, then any missing Surveying level, then the unlock. All three lead to the Star map or Technology through today's targets. "Survey Mars Frontier" is a new goal kind, `surveyPlanet`.

## Rename

"Star map" is the map inside a system and "Stellar Map" is the one between stars. The screen title, navigation label, mastery button and goal copy change, and so do file names, class names, enum values and widget keys. Leaving the old names in code would collide with HPA-970. The rename is its own first commit with no behaviour change. The navigation icon stays, so no other golden moves.

## Pacing

Neutral by construction: survey plus unlock equals today's unlock price. The journey waits for the sum and pays both at the same instant, so its frozen numbers must not move: Io at 104.22h (2h visits) and 312.22h (6h visits), with second-run ratios 0.750 and 0.712.

## Trade-offs

- **Authored positions, not a layout algorithm.** Five numbers in content are simpler than a graph layout, and the overlap test catches a bad one.
- **Routes as data, although the chain equals the mastery order today.** HPA-968 adds Mars–Io, which mastery order cannot express.
- **A fixed sheet slot, not a draggable sheet.** It leaves some empty space for a detected body in return for a map that does not jump.
