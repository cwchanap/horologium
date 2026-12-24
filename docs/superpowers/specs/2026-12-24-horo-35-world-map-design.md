# HORO-35 — World map screen for choosing sites: design

**Status:** design for review. This commit changes no runtime code.  
**Plane:** [HORO-35](https://app.plane.so/cwchanap/browse/HORO-35/) (moved from Linear HPA-964)  
**Baseline:** main at `32ecfef` (HPA-962 survey then build and HPA-967 Star map are merged).  
**Mockup:** `world-map-horo-35-mockup.png`, seven frames, attached to the ticket, which also links the HTML version. It shows today's three sites and wins over frames B1 to B3 where they differ. B1 to B3 show the later 50-site Earth.  
**Delivery:** this draft PR becomes the single implementation PR.  
**Needs first:** art PR [#73](https://github.com/cwchanap/horologium/pull/73). HORO-34 is Done in Plane, but `assets/images/mining/maps/earth.png` is not on `main` until #73 merges.

## Goal

Homeworld opens on a world map. Every site is a pin, and tapping a pin opens a small sheet with Survey, Build or Enter. Today's Site Deck list stays one tap away.

### In scope

- The map view, its pins, the site sheet and the Map/Sites toggle, in portrait and landscape.
- An authored longitude and latitude for the three Homeworld sites, and the map asset with a fallback.
- The next goal on the map, message placement, semantics, tests and `CLAUDE.md`.

### Non-goals

- Earth's 50 sites, element tiles, grades and the Earth name (HORO-37). Maps for other bodies.
- Zoom, pin clustering, map animation, and any change to rules, prices, pacing or the save.
- Remembering the toggle or the last site between app starts.

## Screen

One slot under the map holds **the next goal at rest** and **the site sheet once a pin is selected**. The slot has one size for both, so the map never moves.

The ticket's frames leave the next goal out. Without it a new player lands on a map with no hint, and a separate strip would leave about 150dp of map at 360×640. Sharing the slot costs no space.

### Layout

One pure function takes the screen size, safe area and text scale. It returns the map rectangle, the image width, the pin size and the slot. The screen and the shell's message panel both use it, as `starMapSheetRect` does today.

| | Portrait | Landscape |
| --- | --- | --- |
| Map | full width, from the header to the slot, scrolls sideways | the whole map, right-aligned, from the header to the compact navigation |
| Slot | above the navigation, 14dp side margins | bottom left, over the empty South Pacific, 220 to 300dp wide |
| Opens on | the last entered site, centred | no scrolling |

- **Crop.** The art is a full 2:1 equirectangular image. The view shows 78°N to 58°S, so position is a straight line in both axes: `x = (lon + 180) / 360`, `y = (78 − lat) / 136`.
- **Slot height** is 64dp plus 40dp × text scale: 104dp at 1.0 and 116dp at 1.3.
- **Pin size** is 8% of the map height, at most 30dp, with a 44dp tap target.

These rules were measured in the HTML mockup with the real Orbitron font, also with HORO-37's 50 proposed coordinates:

| Viewport | Map height at 1.0 / 1.3 | Pin | 50 pins overlap | Pins under the slot |
| --- | --- | --- | --- | --- |
| 360×640, status bar | 236 / 224 | 19 / 18 | none | none |
| 390×844 | 383 / 371 | 30 | none | none |
| 430×932 | 459 / 447 | 30 | none | none |
| 874×402, side insets | 251 / 251 | 20 | none | none |
| 640×360 landscape | 230 / 230 | 18 | none | 4 to 6 of the 50, none of today's three |

The last row is accepted. It only matters once HORO-37 lands, and the Sites list still reaches every site.

### Header

- Both views share one header: cash, planet, toggle, Sell and cargo gauge. The toggle does not move when the view changes.
- In portrait the toggle fits because the gauge shrinks from 80dp to 58dp on a body that has a map. A body without a map gets no toggle and keeps today's geometry.
- Landscape Sites keeps today's HUD and gains the toggle after the planet name.

### Pins

| State | Rule | Look |
| --- | --- | --- |
| Locked | a prospect that waits for its previous site or a Surveying level | padlock |
| Prospect | can be surveyed, cash aside | dashed ring, resource art |
| Surveyed | stage is surveyed | white ring |
| Built | stage is built | cyan ring |
| Commissioned | the site is commissioned | gold double ring |

- **Needs you.** A built or commissioned pin turns orange with a tag. `FULL` means full cargo. `IDLE` means what the Site Deck calls idle: rigs on a dry mine, or a commissioned site with no rigs. `FULL` wins when both are true.
- **Orange beats gold.** Late in the game every site is commissioned, so a gold ring that hid the alert would hide all of them.
- A fresh game shows three states at once: Landing Basin built, Carbon Ridge prospect, Granite Crater locked behind Carbon Ridge.
- The selected pin grows by a quarter, gets a soft halo and keeps its state colour.

### Site sheet

- First row: resource art, site name, and one compact button at the right end.
- Second row: the yield and sale chips before the site is built, or the cargo bar with its time to full after.
- The button is the shipped pill for Survey, Build and every blocked reason, and the Star map's play button for Enter.
- There is no grade chip. Grades arrive with HORO-37.
- Tapping the selected pin again, or the empty map, closes the sheet and shows the goal.
- After a survey the pin stays selected and the button becomes Build. The shipped guard that ignores a double tap across that change is kept.

### Next goal

- Today a survey or build goal says "on its site card" and cannot be tapped. On the map it selects that site's pin and scrolls to it.
- The copy becomes true in both views: `Survey it next.` and `Ready to survey.`, and the same for Build.
- On the Sites list the strip stays informational for these goals, as today.

## Architecture

```text
MiningSave -> SiteDeckView (unchanged) -> WorldMapView -> WorldMapScreen
                                      \-> SiteDeckScreen
MiningShell owns: which home view is showing, the last entered site
WorldMapScreen owns: the selected pin, the scroll position
```

- **Content.** `MiningPlanetDefinition` gains an optional map asset and `MiningSiteDefinition` an optional location. A content test requires a location for every site on a body that has a map. Whether the asset is set decides whether the toggle shows, so there is no list of bodies with maps.
- **Read model.** `WorldMapView` turns the existing Site Deck cards into pins (state, alert, location). It adds no legality rule. The sheet reads the same card the list does.
- **Actions.** The screen calls the shell's existing enter, survey, build, sell and goal handlers. The controller, simulation and save are untouched.
- **Shared widgets.** The step pill with its double-tap guard, the yield and sale chips, the cargo bar, the portrait header and the square play button move out of their screens so the map reuses them. They look the same afterwards.
- **Shell.** Two transient fields: the home view (Map by default, kept while the shell lives) and the last entered site, which falls back to the body's first site. Back from a mine returns to the view the player left.
- **Test seam.** `MiningShell` takes an optional starting view. The existing shell tests start on Sites, so about 270 tests need no rewrite.

### Site locations

| Site | Place | Longitude, latitude |
| --- | --- | --- |
| Landing Basin (gold) | Muruntau, Uzbekistan | 64.6, 41.5 |
| Carbon Ridge (coal) | Upper Silesia, Poland | 19.0, 50.2 |
| Granite Crater (stone) | Vredefort crater, South Africa | 27.5, −27.0 |

They are real deposits, and all three are in view when a portrait phone opens on Landing Basin. HORO-37 replaces them.

### Messages and accessibility

- Shell messages stay above the slot in portrait, and right of the slot and above the navigation in landscape. Taps still pass through.
- Every pin is a button named with its site, state and alert, such as "Landing Basin, commissioned, full". Pins scrolled out of view stay reachable. The Sites list stays the complete path.
- Scrolling to a pin jumps when animations are disabled. Nothing else on the map moves.
- If the map image fails to load, a plain dark panel takes its place and the pins still work.

## Trade-offs

- **A second screen, not a mode inside `SiteDeckScreen`.** That file is already 1,869 lines, and the map shares only the header and the site controls with it.
- **Overlapping tap targets are left to HORO-37.** Three sites never compete for a tap. With 50, the 44dp targets overlap on small phones, and picking the nearest pin belongs with that content.
