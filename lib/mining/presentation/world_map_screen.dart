import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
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
    required this.nextGoal,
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

  /// The shared next goal shown in the slot while no pin is selected.
  final MiningNextGoalView nextGoal;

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
  MiningSiteId? _selectedId;
  bool? _wasLandscape;
  Timer? _goalSheetTapGuard;
  var _ignoreGoalSheetTaps = false;

  @override
  void initState() {
    super.initState();
    _centerPortraitFocusAfterFrame();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final landscape = _layout().landscape;
    final wasLandscape = _wasLandscape;
    _wasLandscape = landscape;
    if (wasLandscape == true && !landscape) {
      _centerPortraitFocusAfterFrame();
    }
  }

  /// Centres portrait's focus pin after the frame that creates its scroll
  /// extent. Landscape no-ops so low pins stay clear of the slot on the
  /// first page; ordinary same-orientation rebuilds never call this.
  void _centerPortraitFocusAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _layout().landscape) return;
      final id = _portraitFocusSiteId();
      if (id != null) _scrollToSite(id, animate: false);
    });
  }

  @override
  void dispose() {
    _goalSheetTapGuard?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// The pin portrait centres on: the open sheet first, then the last
  /// entered site, then the body's first pin. Ids from another body fall
  /// through the same fallback as no id at all.
  MiningSiteId? _portraitFocusSiteId() {
    final selected = _selectedId;
    if (selected != null && widget.view.cards.containsKey(selected)) {
      return selected;
    }
    return widget.view.cards[widget.initialSiteId]?.id ??
        widget.view.sites.firstOrNull?.id;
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
    final location = widget.view.cards[id]?.definition.location;
    if (location == null) return;
    final pinX = worldMapPinOffset(location, layout).dx;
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

  void _onGoalTarget(MiningGoalTarget target) {
    final siteId = target.siteId;
    if (target.kind == MiningGoalTargetKind.siteStep && siteId != null) {
      // The map consumes site steps: select the pin, bring it into view and
      // open its sheet. The goal itself is never forwarded. Opening the
      // sheet can put its purchase pill under the same finger's second tap.
      _ignoreGoalSheetTaps = true;
      _goalSheetTapGuard?.cancel();
      _goalSheetTapGuard = Timer(kDoubleTapTimeout, () {
        _ignoreGoalSheetTaps = false;
      });
      setState(() => _selectedId = siteId);
      _scrollToSite(siteId);
      return;
    }
    widget.onGoalSelected?.call(target);
  }

  void _cancelGoalSheetTapGuard() {
    _goalSheetTapGuard?.cancel();
    _ignoreGoalSheetTaps = false;
  }

  void _selectPin(MiningSiteId id) {
    _cancelGoalSheetTapGuard();
    setState(() => _selectedId = _selectedId == id ? null : id);
  }

  void _closeSheet() {
    if (_selectedId == null) return;
    _cancelGoalSheetTapGuard();
    setState(() => _selectedId = null);
  }

  void _surveySite(MiningSiteId id) {
    if (_ignoreGoalSheetTaps) return;
    widget.onSurveySite(id);
  }

  void _buildSite(MiningSiteId id) {
    if (_ignoreGoalSheetTaps) return;
    widget.onBuildSite(id);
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
            onTap: widget.onShowSiteDeck,
          )
        : null;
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
          Positioned.fromRect(
            rect: layout.map,
            child: Semantics(
              container: true,
              label: 'Map',
              child: GestureDetector(
                key: const Key('world-map-canvas'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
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
                          child: _MapImage(mapAsset: mapView.mapAsset),
                        ),
                        for (final pin in mapView.pins)
                          _MapPin(
                            pin: pin,
                            selected: pin.id == _selectedId,
                            layout: layout,
                            onTap: () => _selectPin(pin.id),
                          ),
                      ],
                    ),
                  ),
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
              selected: MiningNavigationDestination.siteDeck,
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
        onSurvey: () => _surveySite(card.id),
        onBuild: () => _buildSite(card.id),
      );
    }
    final goal = widget.nextGoal;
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
  const _MapImage({required this.mapAsset});

  final String? mapAsset;

  @override
  Widget build(BuildContext context) {
    final asset = mapAsset;
    if (asset == null) {
      return const ColoredBox(color: Color(0xFF0A1420));
    }
    return Image.asset(
      key: const Key('world-map-image'),
      asset,
      fit: BoxFit.fill,
      errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF0A1420)),
    );
  }
}

/// One site pin: a 44dp button centred on its lon/lat point. The keyed
/// widget is the whole target, so its centre is always the pin position.
class _MapPin extends StatelessWidget {
  const _MapPin({
    required this.pin,
    required this.selected,
    required this.layout,
    required this.onTap,
  });

  final WorldMapPinView pin;
  final bool selected;
  final WorldMapLayout layout;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final offset = worldMapPinOffset(pin.location, layout);
    return Positioned(
      left: offset.dx - 22,
      top: offset.dy - 22,
      width: 44,
      height: 44,
      child: _PinButton(
        key: Key('world-map-pin-${pin.id.name}'),
        pin: pin,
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
    required this.selected,
    required this.diameter,
    required this.onTap,
  });

  final WorldMapPinView pin;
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
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.expand(
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Center(
                child: _PinMarker(
                  pin: pin,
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
    required this.selected,
    required this.diameter,
  });

  final WorldMapPinView pin;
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
    final glyph = pin.state == WorldMapPinState.locked
        ? Icon(Icons.lock_rounded, size: d * .55, color: MiningTheme.mutedText)
        : MiningResourceIcon(
            resource: pin.resource,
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
class _SiteSheet extends StatelessWidget {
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

  /// Row 1's fixed width: the 26dp resource art plus the two 4dp gaps.
  static const double _rowFixedWidth = 26 + 4 + 4;

  /// The site name keeps at least this much of row 1 before the pill
  /// yields: below it neither layout can show a readable prefix anyway.
  static const double _minNameWidth = 24;

  @override
  Widget build(BuildContext context) {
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
      card: card,
      compact: true,
      onSurvey: onSurvey,
      onBuild: onBuild,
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
                      onTap: card.canEnter ? onEnter : null,
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(
                          0,
                          constraints.maxWidth - _rowFixedWidth - _minNameWidth,
                        ),
                      ),
                      child: pill,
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
