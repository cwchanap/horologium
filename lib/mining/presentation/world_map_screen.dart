import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_action_pill.dart';
import 'package:horologium/mining/presentation/mining_dashed_border.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_next_goal_strip.dart';
import 'package:horologium/mining/presentation/mining_site_controls.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/world_map_layout.dart';
import 'package:horologium/mining/world_map_view.dart';

/// The world map home view: every site a pin on the body's map art, the
/// shared goal/site-sheet slot under it, and the same header and navigation
/// chrome as the Site Deck so switching views never moves them. The screen
/// owns the selected pin and the scroll position; every action is a
/// callback — it derives no legality of its own.
class WorldMapScreen extends StatefulWidget {
  const WorldMapScreen({
    super.key,
    required this.view,
    required this.cash,
    required this.onEnterSite,
    required this.onSurveySite,
    required this.onBuildSite,
    required this.onSellCargo,
    required this.onShowSiteDeck,
    required this.onDestinationSelected,
    this.selectedDestination = MiningNavigationDestination.siteDeck,
    this.nextGoal,
    this.onGoalSelected,
    this.initialSiteId,
    this.reducedMotion = false,
  });

  final SiteDeckView view;
  final int cash;
  final ValueChanged<MiningSiteId> onEnterSite;
  final ValueChanged<MiningSiteId> onSurveySite;
  final ValueChanged<MiningSiteId> onBuildSite;
  final VoidCallback onSellCargo;

  /// The Sites toggle: the shell swaps this view for the Site Deck.
  final VoidCallback onShowSiteDeck;
  final ValueChanged<MiningNavigationDestination> onDestinationSelected;
  final MiningNavigationDestination selectedDestination;

  /// The shared next goal shown in the slot while no pin is selected.
  final MiningNextGoalView? nextGoal;

  /// Receives every goal target except a site step, which the map consumes
  /// itself by selecting the pin, scrolling to it and opening its sheet.
  final ValueChanged<MiningGoalTarget>? onGoalSelected;

  /// The site the portrait map opens centred on; null falls back to the
  /// body's first site.
  final MiningSiteId? initialSiteId;

  /// Scrolls to pins by jumping instead of animating.
  final bool reducedMotion;

  @override
  State<WorldMapScreen> createState() => _WorldMapScreenState();
}

class _WorldMapScreenState extends State<WorldMapScreen> {
  final _scroll = ScrollController();
  ScrollPosition? _position;
  MiningSiteId? _selectedId;

  /// The scroll offset the pin overlay is currently drawn at; the pins are
  /// siblings of the scroll view, not children, so the scrollable's own
  /// semantics stay excludable.
  double _pixels = 0;

  @override
  void initState() {
    super.initState();
    // The first frame must lay out before the scroll extent exists. An
    // initial id that is not one of the body's pins falls back to the
    // first pin, the same as no id at all.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _position = _scroll.position..addListener(_syncPixels);
      // Landscape opens at scroll offset zero: a compact map's pins are
      // already in view, and centring would drag them back under the
      // slot. A normal landscape extent is zero, so skipping is a no-op.
      if (!_layout().landscape) {
        final pins = WorldMapView.from(widget.view).pins;
        final requested = widget.initialSiteId;
        final id = pins.any((pin) => pin.id == requested)
            ? requested
            : pins.firstOrNull?.id;
        if (id != null) _scrollToSite(id, animate: false);
      }
      _syncPixels();
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_syncPixels);
    _scroll.dispose();
    super.dispose();
  }

  void _syncPixels() {
    if (!_scroll.hasClients) return;
    final pixels = _scroll.position.pixels;
    if (pixels != _pixels) setState(() => _pixels = pixels);
  }

  WorldMapLayout _layout() => worldMapLayout(
    MediaQuery.sizeOf(context),
    MediaQuery.paddingOf(context),
    MediaQuery.textScalerOf(context),
  );

  /// Scrolls [id]'s pin into view. Portrait centres it in the whole
  /// viewport; landscape centres it in the slot-clear horizontal band —
  /// the strip of map right of the docked slot — so a compact map's scroll
  /// brings low pins fully clear. A normal landscape extent of zero makes
  /// either a no-op.
  void _scrollToSite(MiningSiteId id, {bool animate = true}) {
    if (!_scroll.hasClients) return;
    final layout = _layout();
    final pin = WorldMapView.from(
      widget.view,
    ).pins.where((pin) => pin.id == id).firstOrNull;
    if (pin == null) return;
    final pinX = worldMapPinOffset(pin.location, layout).dx;
    // Landscape anchors in the slot-clear band — the strip of map right
    // of the docked slot — so a compact map's scroll brings low pins
    // fully clear; a degenerate band or portrait centres in the window.
    final band = _slotClearBand(layout);
    final anchorX = band != null && band.right > band.left
        ? (band.left + band.right) / 2
        : layout.map.width / 2;
    final target = (pinX - anchorX).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    if (animate && !widget.reducedMotion) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  /// The map's own scroll semantics: the real scrollable is excluded so
  /// this node is the only scrollable in the tree. It follows the stock
  /// LTR contract — scrollLeft is the forward action, increasing the
  /// offset toward the eastern edge — and each action is exposed only
  /// while the map can actually move that way.
  ///
  /// Landscape pages by the slot-clear band's width rather than the
  /// viewport's: a viewport-sized step can stride over the whole band and
  /// leave offsets that never reveal a pin parked under the slot. Steps
  /// at or below the band width tile the extent, so every pin position
  /// has a reachable offset that clears it. Portrait keeps the stock
  /// page — its band is the whole window, so the framework's own step
  /// already covers it.
  void _semanticScroll(int direction) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final band = _slotClearBand(_layout());
    final page = band != null && band.right > band.left
        ? (band.right - band.left) * .8
        : position.viewportDimension * .8;
    final target = (position.pixels + direction * page).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (widget.reducedMotion) {
      position.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onGoalTarget(MiningGoalTarget target) {
    final siteId = target.siteId;
    if (target.kind == MiningGoalTargetKind.siteStep && siteId != null) {
      // The map consumes site steps: select the pin, bring it into view and
      // open its sheet. The goal itself is never forwarded.
      setState(() => _selectedId = siteId);
      _scrollToSite(siteId);
      return;
    }
    widget.onGoalSelected?.call(target);
  }

  void _selectPin(MiningSiteId id) =>
      setState(() => _selectedId = _selectedId == id ? null : id);

  void _closeSheet() {
    if (_selectedId == null) return;
    setState(() => _selectedId = null);
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout();
    final mapView = WorldMapView.from(widget.view);
    final pad = MediaQuery.paddingOf(context);
    final landscape = layout.landscape;
    // The slot docks over the map's bottom-left corner in landscape, but
    // the painted window, image, pins and scroll viewport all keep the
    // full computed projection — the slot's opaque panel simply covers
    // whatever it overlaps.
    final contentWidth = math.max(
      layout.map.width,
      layout.image.left + layout.image.width,
    );
    final toggle = widget.view.hasMap
        ? MiningViewToggle(
            icon: Icons.grid_view_rounded,
            label: 'Sites',
            buttonKey: const Key('world-map-sites-toggle'),
            minWidth: miningViewToggleWidth(context),
            onTap: widget.onShowSiteDeck,
          )
        : null;
    // Scroll actions mirror the stock scrollable: each is offered only
    // while the offset can actually move that way.
    final canScrollForward =
        _scroll.hasClients &&
        _scroll.position.pixels < _scroll.position.maxScrollExtent;
    final canScrollBackward =
        _scroll.hasClients &&
        _scroll.position.pixels > _scroll.position.minScrollExtent;
    return ColoredBox(
      color: landscape ? const Color(0xFF07111E) : const Color(0xFF060A10),
      child: Stack(
        children: [
          if (landscape)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: SiteDeckLandscapeHeader(
                  view: widget.view,
                  cash: widget.cash,
                  onSellCargo: widget.onSellCargo,
                  mapToggle: toggle,
                ),
              ),
            )
          else
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: layout.map.top,
              child: SiteDeckPortraitHeader(
                view: widget.view,
                cash: widget.cash,
                onSellCargo: widget.onSellCargo,
                mapToggle: toggle,
              ),
            ),
          // The canvas marker is the painted map window in full: the slot
          // docks over its bottom-left corner in landscape, so part of the
          // window is intentionally covered there.
          Positioned.fromRect(
            rect: layout.map,
            child: IgnorePointer(
              child: SizedBox.expand(key: const Key('world-map-canvas')),
            ),
          ),
          Positioned.fromRect(
            rect: layout.map,
            child: ClipRect(
              child: Semantics(
                container: true,
                label: 'Map',
                onScrollLeft: canScrollForward
                    ? () => _semanticScroll(1)
                    : null,
                onScrollRight: canScrollBackward
                    ? () => _semanticScroll(-1)
                    : null,
                child: Stack(
                  children: [
                    // The scrollable's own semantics are excluded so the
                    // canvas node above is the tree's only scrollable; the
                    // empty-canvas tap is meaningless to screen readers.
                    // ScrollMetricsNotification covers what the pixel
                    // listener cannot: extent and viewport changes (rotation,
                    // resize) that leave the offset untouched still have to
                    // re-evaluate which scroll actions the canvas offers —
                    // and correctBy corrections never notify listeners, so
                    // the overlay resyncs from the corrected position here.
                    // The notice lands in a microtask after the frame, when
                    // pixels already holds the corrected offset.
                    ExcludeSemantics(
                      child: NotificationListener<ScrollMetricsNotification>(
                        onNotification: (_) {
                          _syncPixels();
                          setState(() {});
                          return false;
                        },
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _closeSheet,
                          child: SingleChildScrollView(
                            key: const Key('world-map-scroll'),
                            scrollDirection: Axis.horizontal,
                            controller: _scroll,
                            child: SizedBox(
                              width: contentWidth,
                              height: layout.map.height,
                              child: Stack(
                                children: [
                                  Positioned.fromRect(
                                    rect: layout.image,
                                    child: _MapImage(
                                      mapAsset: mapView.mapAsset,
                                      logicalWidth: layout.image.width,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Pins ride above the scroll view and track its offset, so
                    // the scrollable's semantics can be excluded and replaced
                    // by the canvas node's scroll actions.
                    for (final pin in mapView.pins)
                      _MapPin(
                        pin: pin,
                        card: widget.view.cards[pin.id],
                        selected: pin.id == _selectedId,
                        layout: layout,
                        scrollPixels: _pixels,
                        onTap: () => _selectPin(pin.id),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned.fromRect(rect: layout.slot, child: _slotContent()),
          Positioned(
            // Landscape navigation sits inside the horizontal safe area,
            // the same inset the Site Deck's SafeArea gives its bar, so a
            // view switch never moves the targets; portrait keeps the
            // full-width bar both home views share.
            left: landscape ? pad.left : 0,
            right: landscape ? pad.right : 0,
            bottom: pad.bottom,
            child: MiningNavigationBar(
              selected: widget.selectedDestination,
              onDestinationSelected: widget.onDestinationSelected,
              compact: landscape,
            ),
          ),
        ],
      ),
    );
  }

  /// The one slot under the map: the next goal at rest, the site sheet once
  /// a pin is selected. Both fill the same rectangle so the map never moves.
  Widget _slotContent() {
    final card = _selectedId == null ? null : widget.view.cards[_selectedId];
    if (card != null) {
      return _SiteSheet(
        card: card,
        onEnter: () => widget.onEnterSite(card.id),
        onSurvey: () => widget.onSurveySite(card.id),
        onBuild: () => widget.onBuildSite(card.id),
      );
    }
    final goal = widget.nextGoal;
    if (goal == null) return const _EmptySlot();
    // A site step is consumed locally; every other target needs the
    // caller's handler, so without one the strip stays informational.
    final consumable =
        goal.target.kind == MiningGoalTargetKind.siteStep ||
        widget.onGoalSelected != null;
    return MiningNextGoalStrip(
      key: const Key('world-map-next-goal'),
      goal: goal,
      layout: MiningNextGoalStripLayout.slot,
      onSelected: consumable ? _onGoalTarget : null,
    );
  }
}

/// The horizontal strip of map-local x where a pin's whole 44dp target
/// clears the docked slot and stays inside the map's right edge: right
/// of the slot's right edge plus the target's 22dp half, up to the map's
/// right edge minus the same. Landscape only — portrait's slot is a
/// bottom strip the map window already ends above, so there is no side
/// band to compute.
({double left, double right})? _slotClearBand(WorldMapLayout layout) {
  if (!layout.landscape) return null;
  return (
    left: layout.slot.right - layout.map.left + 22,
    right: layout.map.width - 22,
  );
}

/// The map art with a plain dark panel behind a failed load; pins are
/// siblings in the same stack, so they keep working either way.
class _MapImage extends StatelessWidget {
  const _MapImage({required this.mapAsset, required this.logicalWidth});

  final String? mapAsset;

  /// The painted width of the art in logical pixels; the decode bound
  /// scales it by the display's pixel density.
  final double logicalWidth;

  /// The Earth art's own width: [ResizeImage] never decodes past the
  /// source, so requesting more would only mint a pointless cache key.
  static const _sourceWidth = 3072;

  /// The first half-size mip of the 3072-wide art: decoding below it
  /// would trade visible quality for memory, so the bound never goes
  /// under it no matter how small the logical target is.
  static const _minDecodeWidth = 1536;

  /// Decode requests round up to 512px steps so a continuous resize reuses
  /// one of four cache keys (1536/2048/2560/3072) instead of minting a new
  /// multi-megabyte entry per requested width.
  static const _decodeWidthStep = 512;

  @override
  Widget build(BuildContext context) {
    final asset = mapAsset;
    if (asset == null) {
      return const ColoredBox(color: Color(0xFF0A1420));
    }
    // Width only, so the source's aspect ratio is preserved. The bound
    // tracks physical pixels — logical width times the device pixel ratio —
    // rounded up to a cache-key step and clamped to the source width.
    final physicalWidth = logicalWidth * MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = math.min(
      _sourceWidth,
      math.max(
        _minDecodeWidth,
        (physicalWidth / _decodeWidthStep).ceil() * _decodeWidthStep,
      ),
    );
    return Image.asset(
      key: const Key('world-map-image'),
      asset,
      fit: BoxFit.fill,
      // The decode width follows the display, so a resize or rotation swaps
      // the image stream; keep the last decoded frame painted until the
      // replacement arrives instead of blanking the map under the pins.
      gaplessPlayback: true,
      cacheWidth: cacheWidth,
      errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF0A1420)),
    );
  }
}

/// One site pin: a 44dp button centred on its lon/lat point. The keyed
/// widget is the whole target, so its centre is always the pin position.
/// Pins live in an overlay that tracks the scroll offset, keeping them out
/// of the excluded scrollable's semantics subtree.
class _MapPin extends StatelessWidget {
  const _MapPin({
    required this.pin,
    required this.card,
    required this.selected,
    required this.layout,
    required this.scrollPixels,
    required this.onTap,
  });

  final WorldMapPinView pin;
  final MiningSiteCardView? card;
  final bool selected;
  final WorldMapLayout layout;
  final double scrollPixels;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final offset = worldMapPinOffset(pin.location, layout);
    return Positioned(
      left: offset.dx - scrollPixels - 22,
      top: offset.dy - 22,
      width: 44,
      height: 44,
      child: _PinButton(
        key: Key('world-map-pin-${pin.id.name}'),
        pin: pin,
        card: card,
        selected: selected,
        diameter: layout.pinSize,
        onTap: onTap,
      ),
    );
  }
}

/// The pin's accessible button plus its painted marker: state ring, alert
/// tag and the selected halo. Children are excluded so the node's label is
/// the whole "Name, state, alert" announcement.
class _PinButton extends StatelessWidget {
  const _PinButton({
    super.key,
    required this.pin,
    required this.card,
    required this.selected,
    required this.diameter,
    required this.onTap,
  });

  final WorldMapPinView pin;
  final MiningSiteCardView? card;
  final bool selected;
  final double diameter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final alert = pin.alert;
    final label = StringBuffer(pin.name)
      ..write(', ')
      ..write(switch (pin.state) {
        WorldMapPinState.locked => 'locked',
        WorldMapPinState.prospect => 'prospect',
        WorldMapPinState.surveyed => 'surveyed',
        WorldMapPinState.built => 'built',
        WorldMapPinState.commissioned => 'commissioned',
      });
    if (alert != null) {
      label
        ..write(', ')
        ..write(alert == WorldMapPinAlert.full ? 'full' : 'idle');
    }
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      selected: selected,
      label: label.toString(),
      onTap: onTap,
      child: GestureDetector(
        // Translucent only reaches the scrollable when the painted marker
        // does not hit-test; the pin target itself still receives taps.
        behavior: HitTestBehavior.translucent,
        onTap: onTap,
        child: IgnorePointer(
          child: SizedBox.expand(
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: _PinMarker(
                    pin: pin,
                    card: card,
                    selected: selected,
                    diameter: diameter,
                  ),
                ),
                if (alert != null)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: _PinTag(alert: alert, siteId: pin.id),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The painted marker inside a pin's 44dp target: a dark disc whose ring
/// carries the pin state, the resource art or padlock at its centre, the
/// dashed prospect ring, the commissioned double ring, and the selected
/// halo and quarter-size growth.
class _PinMarker extends StatelessWidget {
  const _PinMarker({
    required this.pin,
    required this.card,
    required this.selected,
    required this.diameter,
  });

  final WorldMapPinView pin;
  final MiningSiteCardView? card;
  final bool selected;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final alert = pin.alert;
    final ringColor = alert != null
        ? MiningTheme.gate
        : switch (pin.state) {
            WorldMapPinState.locked => const Color(0xFF46586B),
            WorldMapPinState.prospect => MiningTheme.accent,
            WorldMapPinState.surveyed => Colors.white70,
            WorldMapPinState.built => MiningTheme.accent,
            WorldMapPinState.commissioned => MiningTheme.warning,
          };
    final dashed = pin.state == WorldMapPinState.prospect && alert == null;
    final doubleRing =
        pin.state == WorldMapPinState.commissioned && alert == null;
    final d = diameter;
    final siteCard = card;
    final glyph = pin.state == WorldMapPinState.locked || siteCard == null
        ? Icon(Icons.lock_rounded, size: d * .55, color: MiningTheme.mutedText)
        : MiningResourceIcon(
            resource: siteCard.definition.resource,
            content: MiningContentRegistry.stellarMining(),
            size: d * .55,
          );
    Widget marker = SizedBox(
      width: d,
      height: d,
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xE60A1420),
                border: dashed
                    ? null
                    : Border.all(color: ringColor, width: 1.8),
              ),
            ),
          ),
          if (dashed)
            Positioned.fill(
              child: CustomPaint(
                foregroundPainter: MiningDashedRoundedBorderPainter(
                  color: ringColor,
                  radius: d / 2,
                  strokeWidth: 1.6,
                ),
              ),
            ),
          if (doubleRing)
            Center(
              child: Container(
                width: d * .78,
                height: d * .78,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: MiningTheme.warning, width: 1.2),
                ),
              ),
            ),
          Center(child: glyph),
        ],
      ),
    );
    if (selected) {
      marker = Transform.scale(scale: 1.25, child: marker);
    }
    return SizedBox(
      width: d * (selected ? 1.25 : 1),
      height: d * (selected ? 1.25 : 1),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // The 1.7 halo is larger than the grown 1.25 marker: the equal
          // negative overhang centres it on the marker and Clip.none lets
          // it bloom past the marker's own box — the same negative-position
          // pattern the Star map's selected ring uses.
          if (selected)
            Positioned(
              left: -d * (1.7 - 1.25) / 2,
              top: -d * (1.7 - 1.25) / 2,
              width: d * 1.7,
              height: d * 1.7,
              child: Container(
                key: Key('world-map-pin-${pin.id.name}-halo'),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ringColor.withAlpha(48),
                ),
              ),
            ),
          marker,
        ],
      ),
    );
  }
}

/// The "needs you" tag riding above a full or idle pin.
class _PinTag extends StatelessWidget {
  const _PinTag({required this.alert, required this.siteId});

  final WorldMapPinAlert alert;
  final MiningSiteId siteId;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        key: Key('world-map-pin-${siteId.name}-tag'),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          color: const Color(0xE60A1420),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: MiningTheme.gate.withAlpha(200)),
        ),
        child: Text(
          alert == WorldMapPinAlert.full ? 'FULL' : 'IDLE',
          maxLines: 1,
          style: const TextStyle(
            color: MiningTheme.gate,
            fontSize: 8,
            fontWeight: FontWeight.w900,
            letterSpacing: .5,
          ),
        ),
      ),
    );
  }
}

/// The site sheet sharing the slot with the next goal: resource art, name
/// and the one action on the first row; the yield and sale chips before the
/// site is built, or the cargo bar with its time to full after. It reads
/// the same [MiningSiteCardView] the Site Deck list does, so every shipped
/// control — step pill with its double-tap guard, chips, cargo bar, Enter —
/// behaves identically here.
class _SiteSheet extends StatefulWidget {
  const _SiteSheet({
    required this.card,
    required this.onEnter,
    required this.onSurvey,
    required this.onBuild,
  });

  final MiningSiteCardView card;
  final VoidCallback onEnter;
  final VoidCallback onSurvey;
  final VoidCallback onBuild;

  @override
  State<_SiteSheet> createState() => _SiteSheetState();
}

class _SiteSheetState extends State<_SiteSheet> {
  // The narrow fallback below swaps the pill's wrapper, which would remount
  // it and drop the survey guard armed inside. The GlobalKey reparents the
  // pill's element — State included — across the swap, the same trick
  // MiningSiteStepRow uses.
  final GlobalKey _pillKey = GlobalKey();

  /// Row 1's fixed width: the 26dp resource art plus the two 4dp gaps.
  static const double _rowFixedWidth = 26 + 4 + 4;

  /// The site name keeps at least this much of row 1 before the pill
  /// yields: below it neither layout can show a readable prefix anyway.
  static const double _minNameWidth = 24;

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final built = card.isBuilt;
    final icon = MiningResourceIcon(
      resource: card.definition.resource,
      content: MiningContentRegistry.stellarMining(),
      size: 26,
    );
    final name = Text(
      card.name,
      key: const Key('world-map-sheet-name'),
      // The ticket mockup wraps the name onto two lines rather than
      // demanding one; ellipsis stays as the last resort for windows too
      // narrow for even that.
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: MiningTheme.primaryText,
        // Explicit like the pill's: inherited theme families do not
        // resolve under test, and the painted-text checks need the real
        // Orbitron metrics.
        fontFamily: 'Orbitron',
        fontSize: 15,
        fontWeight: FontWeight.w800,
      ),
    );
    final pill = MiningSiteStepPill(
      key: _pillKey,
      card: card,
      compact: true,
      onSurvey: widget.onSurvey,
      onBuild: widget.onBuild,
    );
    final yieldChip = MiningSiteYieldChip(card: card);
    final saleChip = MiningSiteSaleChip(card: card);
    return Container(
      key: const Key('world-map-sheet'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: MiningTheme.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: MiningTheme.accent.withAlpha(110)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Spec order: row 1 is the resource art, the site name and the
          // one compact action at the right end; row 2 is the yield and
          // sale chips before the site is built, or the cargo bar after.
          // The pill keeps its natural width so a blocked reason paints
          // complete, the name wraps to a second line when it must, and
          // only a slot too narrow for even that (outside the spec sizes)
          // lets the pill yield width through Flexible — weighted toward
          // the pill so the blocker reason stays readable. The keyed pill
          // reparents across the swap so the survey-to-build guard
          // survives.
          final pillWidth = built
              ? 0.0
              : MiningSiteStepPill.naturalWidth(context, card, compact: true);
          final pillFits =
              !constraints.hasBoundedWidth ||
              constraints.maxWidth - _rowFixedWidth >=
                  pillWidth + _minNameWidth;
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  icon,
                  const SizedBox(width: 4),
                  Expanded(child: name),
                  const SizedBox(width: 4),
                  if (built)
                    MiningSquareAction(
                      buttonKey: Key('world-map-enter-${card.id.name}'),
                      icon: Icons.play_arrow_rounded,
                      enabled: card.canEnter,
                      semanticLabel: 'Enter ${card.name}',
                      onTap: card.canEnter ? widget.onEnter : null,
                    )
                  else if (pillFits)
                    pill
                  else
                    Flexible(
                      flex: 4,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: pill,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (built)
                MiningSiteCargoBar(card: card)
              else
                Row(children: [yieldChip, const SizedBox(width: 5), saleChip]),
            ],
          );
        },
      ),
    );
  }
}

/// The slot while neither a goal nor a sheet has anything to show: the same
/// panel chrome so the rectangle never changes shape.
class _EmptySlot extends StatelessWidget {
  const _EmptySlot();

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: MiningTheme.panel,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: MiningTheme.accent.withAlpha(110)),
    ),
  );
}
