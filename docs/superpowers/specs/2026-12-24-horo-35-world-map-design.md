# HORO-35 — World map screen for choosing sites: design

**Status:** design for review. This commit changes no runtime code.  
**Plane:** [HORO-35](https://app.plane.so/cwchanap/browse/HORO-35/) (moved from Linear HPA-964)  
**Baseline:** main at `62090f4`, which has survey then build (HPA-962), the Star map (HPA-967) and the Earth map art (HORO-34, PR #73).  
**Mockup:** `world-map-horo-35-mockup.png`, seven frames, attached to the ticket, which also links the HTML version. It shows today's three sites and wins over frames B1 to B3 where they differ. B1 to B3 show the later 50-site Earth.  
**Delivery:** this draft PR becomes the single implementation PR.  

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

One pure function takes the screen size, safe area and text scale. It returns the map rectangle, the full image's rectangle, the pin size and the slot. The screen and the shell's message panel both use it, as `starMapSheetRect` does today.

| | Portrait | Landscape |
| --- | --- | --- |
| Map | full width, from the header to the slot, scrolls sideways | every longitude, right-aligned, between the header and the compact navigation |
| Slot | above the navigation, 14dp side margins | bottom left, just above the navigation, over the empty South Pacific, 220 to 300dp wide |
| Opens on | the last entered site, centred | no scrolling; the compact exception opens at offset zero and scrolls sideways |

- **Landscape height.** The map height is `H = min(free height, safe width × 136 / 360)`, so all longitudes fit at any window shape. When the width is the limit, the map is centred in the free height and the slot stays at the bottom of it. The compact exception below keeps the whole free height instead.
- **Crop.** The art is a full 2:1 equirectangular image, 90°N to 90°S. The map shows 78°N to 58°S, which trims 12° off the top and 32° off the bottom, so a centred `BoxFit.cover` would put every pin 10° off its land.
- **Image rectangle.** For a map of height `H` the image is `180 / 136 × H` tall, twice that wide, and starts `12 / 136 × H` above the map's top edge. It is painted at exactly that rectangle inside a clip.
- **Pin position.** `x = (lon + 180) / 360` of the image width and `y = (78 − lat) / 136` of the map height. Both come from the same function as the image rectangle, so pins and art cannot drift apart.
- **Slot height** is 64dp plus 40dp × text scale: 104dp at 1.0 and 116dp at 1.3.
- **Pin size** is 8% of the map height, at most 30dp, with a 44dp tap target.

These rules were measured in the HTML mockup with the real Orbitron font, also with HORO-37's 50 proposed coordinates:

| Viewport | Map height at 1.0 / 1.3 | Pin | 50 pins overlap | Pins under the slot |
| --- | --- | --- | --- | --- |
| 360×640, status bar | 236 / 224 | 19 / 18 | none | none |
| 390×844 | 383 / 371 | 30 | none | none |
| 430×932 | 459 / 447 | 30 | none | none |
| 874×402, side insets | 249 / 249 | 20 | none | none |
| 640×360 landscape | 228 / 228 | 18 | none | 3 to 5 of the 50, none of today's three |
| 360×320 compact | 188 / 188 | 15 | — | — |
| 360×360 compact | 228 / 228 | 18 | — | — |

The 640×360 row is accepted. It only matters once HORO-37 lands, and the Sites list still reaches every site. The two compact rows fill the free height and scroll sideways, so the 50-pin columns were not remeasured — reachability comes from the scroll itself.

**Compact landscape.** A landscape window — and a square window — whose safe width is at most 440dp is the exception: the map fills the whole free height rather than fitting the width, so the 2:1 art is wider than the window and scrolls sideways inside the same horizontal scroll view. It opens at scroll offset zero rather than centring the initial site, and a site-step goal scrolls its pin into the slot-clear band right of the docked slot. The measured landscape rows keep the fitted projection. The orientation itself is shared: `worldMapUsesLandscape` is the one rule the map-capable Sites view uses too, so the Map/Sites toggle never changes header or navigation families at a narrow square, and the shell's message panel bounds itself by the same home orientation on either view. At or below the same 440dp the shared landscape header switches to its compact form (below). Compact reachability also has a height floor: below a total window height of about 306dp (no insets) the height-filled art is too short to spread even the leftmost authored pin clear of the slot's fixed 232dp right edge at scroll offset zero — and horizontal scrolling can only pan pins leftward, never rightward, so no scroll targeting can rescue a pin that starts under the slot. Squatter windows that still fit the chrome render the map but can leave pins under the slot; like windows narrower than 320dp or too short for the compact chrome, they remain extreme resize territory served by the Sites list. No collapse control, leading gutter, vertical over-scaling or second header row is being added: the first degrades every supported window and the second breaks pin/art latitude registration, both to serve shapes no practical split-screen produces.

Two wider shapes are limited by width instead. With today's three sites, every 44dp target is clear of the slot at both text scales:

| Viewport, no insets | Map | Smallest gap to the slot |
| --- | --- | --- |
| 1024×768 | 1024×387 | 286dp |
| 600×500 | 600×227 | 92dp |

### Header

- Each orientation has one header widget, used by both views, so the toggle does not move when the view changes.
- **Portrait** is today's Site Deck header with the toggle left of Sell. To make room, the gauge shrinks from 80dp to 58dp and Sell moves under it.
- **Landscape** is today's whole row, `MiningHud` with Sell beside it, plus an optional toggle between the planet text and the gauge. The order stays cash, planet, toggle, gauge, Sell. The gauge shrinks from 72dp to 58dp, so the header is 74dp tall on both views. At 640×360 with text 1.3 and six-figure cash the planet name ellipsizes, which the HUD already allows.
- **Landscape compact** — safe width at most 440dp — keeps the same row order on a fixed budget that fits a 320dp window: the existing compact cash chip constrained to 100dp so its text scales instead of overflowing, 4dp gaps, the toggle pinned to an 80×44 box that scales its label down rather than widening, the display-only gauge at 44dp, and Sell held to its 48dp minimum square so its label and value scale. Cash, planet, toggle, cargo and Sell all stay present; above 440dp the row is unchanged. The header picks the form from its own constraints, so it applies on any landscape surface at that width — a body without a map keeps its dimensional orientation rules and only sees it in a real landscape.
- A body without a map gets no toggle; apart from the compact header budget, which the header's own constraints already apply to any landscape surface at or below 440dp safe width, it keeps today's geometry in both orientations.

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
- One sheet serves every pin, so the guard belongs to one site. It arms only when the same site goes from prospect to surveyed, and switching pins clears it. Otherwise tapping a prospect and then a surveyed pin would swallow the Build tap.

### Next goal

- Today a survey or build goal says "on its site card" and cannot be tapped. On the map it selects that site's pin and scrolls to it.
- The copy becomes true in both views: `Survey it next.` and `Ready to survey.`, and the same for Build.
- These goals get a site-step target that names the site. It replaces the empty `none` target, which then has no use and is deleted.
- On the Sites list the strip stays informational for these goals, as today, because the list passes no tap handler for them.
- The map slot paints every wrapped line of ordinary guidance at ambient scale; at the narrowest fixed widths the fixed slot scales the column down to fit. Guidance is capped at six wrapped lines — the legibility floor — so painted text never drops below readable size: at the narrowest slot width, any instruction needing more than six wrapped lines ellipsizes after six lines at no less than the legibility-floor scale. What the ellipsis cuts varies by copy and can include object nouns and refill deadlines — the ~124-char sell-and-recall sequence loses its "before its mine refills" urgency at 220dp — so this can cost consequential instruction detail, not just a trailing noun. The complete instruction always remains in the strip's semantics label. No other surface in the app paints such instructions in full at narrow widths — the Site Deck strips cap detail at one line (landscape compact) or two (portrait) — so deeper copy-length or typography redesign remains deferred out-of-scope work.

## Architecture

```text
MiningSave -> SiteDeckView (gains mapAsset) -> WorldMapView -> WorldMapScreen
                                           \-> SiteDeckScreen
MiningShell owns: which home view is showing, the last entered site
WorldMapScreen owns: the selected pin, the scroll position
```

- **Content.** `MiningPlanetDefinition` gains an optional `mapAsset` and `MiningSiteDefinition` an optional location. The location is a named record, `({double lon, double lat})`, so HORO-37's 50 sites cannot swap the two by accident. The planet's constructor asserts that a body with a map has a location inside the visible crop for every site.
- **One source for the map.** `SiteDeckView` carries `mapAsset` and derives `hasMap` from it. Both screens read that to decide on the toggle, so there is no separate flag and no list of bodies with maps.
- **Read model.** `WorldMapView.from(SiteDeckView)` needs nothing else. It turns the existing Site Deck cards into pins (state, alert, location). It adds no legality rule. The sheet reads the same card the list does.
- **Actions.** The screen calls the shell's existing enter, survey, build, sell and goal handlers. The controller, simulation and save are untouched.
- **Shared widgets.** The step pill with its double-tap guard, the yield and sale chips, the cargo bar and both headers move out of the Site Deck so the map reuses them. The Star map's square button joins the other generic buttons in `mining_action_pill.dart`. They look the same afterwards.
- **Shell.** Two transient fields: the home view (Map by default, kept while the shell lives) and the last entered site, which falls back to the body's first site. Back from a mine returns to the view the player left.
- **Clearing the last entered site.** It is cleared whenever the active body changes, which covers unlocking a body as well as travelling, and after a successful Relaunch, which can start and end on Homeworld.
- **Test seam.** `MiningShell` takes an optional starting view. The existing shell tests start on Sites, so about 270 tests need no rewrite.

### Site locations

| Site | Place | Longitude, latitude |
| --- | --- | --- |
| Landing Basin (gold) | Muruntau, Uzbekistan | 64.6, 41.5 |
| Carbon Ridge (coal) | Upper Silesia, Poland | 19.0, 50.2 |
| Granite Crater (stone) | Vredefort crater, South Africa | 27.5, −27.0 |

They are real deposits, and all three are in view when a portrait phone opens on Landing Basin. HORO-37 replaces them.

### Messages and accessibility

- Shell messages keep passing taps through, and their limits come from the layout function:
  - **Portrait:** below the header and above the slot. When a large text scale leaves no room there, the message may cover the slot, as it does on the Star map.
  - **Landscape:** right of the slot, from just under the 74dp header, because the map has no goal strip there, down to the compact 54dp navigation.
- Every pin is a button named with its site, state and alert, such as "Landing Basin, commissioned, full". A pin scrolled out of view can be scrolled back and activated with a screen reader. The Sites list stays the complete path.
- The shell passes its reduced-motion flag to the screen, as it does for the mine. Scrolling to a pin then jumps. Nothing else on the map moves.
- If the map image fails to load, a plain dark panel takes its place and the pins still work.

## Trade-offs

- **A second screen, not a mode inside `SiteDeckScreen`.** That file is already 1,869 lines, and the map shares only the header and the site controls with it.
- **Overlapping tap targets are left to HORO-37.** Three sites never compete for a tap. With 50, the 44dp targets overlap on small phones, and picking the nearest pin belongs with that content.
