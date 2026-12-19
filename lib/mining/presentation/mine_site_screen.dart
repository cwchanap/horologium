import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/fleet_dock.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_merge_reward.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

// Mine Site chrome placement shared by the Stack children and the
// unoccluded scroll clearance handed to MiningGridMap.viewportInsets: every offset
// that hides the cavern has exactly one constant, so chrome cannot silently
// cover legal grid cells. Heights reference the fixed sizes owned by
// MiningCashChip, _MineChromeButton, MiningNavigationBar, and the
// horizontal FleetDock.
const double _portraitCashChipTop = 54;
const double _portraitBackTop = 146;
const double _idleHintTop = 4;
const double _idleHintGap = 4;
const EdgeInsets _idleHintPadding = EdgeInsets.fromLTRB(8, 5, 10, 5);

/// Minimum hit height of the idle strip, which is a button.
const double _idleHintMinHitHeight = 44;
const double _portraitBackLeft = 14;
const double _portraitBackWidth = _MineChromeButton.width;
const double _portraitCargoTop = 50;
const double _portraitCargoRight = 12;
const double _portraitCargoSize = 84;
const double _portraitDockHorizontalMargin = 12;
const double _portraitDockBottom = 100;
const double _portraitDockHeight = FleetDock.horizontalHeight;
const double _portraitSellDockGap = 8;
const double _portraitNavHeight = MiningNavigationBar.height;
const double landscapeMineTopChromeTop = 52;
const double _landscapeCashChipTop = landscapeMineTopChromeTop;
const double _landscapeCargoTop = landscapeMineTopChromeTop;
const double _landscapeCargoRight = 14;
const double _landscapeCargoSize = 74;
const double _landscapeToolbarLeft = 12;
const double _landscapeToolbarBottom = 16;
const double _landscapeToolbarWidth = 252;
const double _landscapeToolbarHeight = MiningNavigationBar.compactHeight;

/// Width of the landscape dock rail. Shared with MiningShell so the
/// pass-through result panel keeps its rendered right edge left of the rail.
const double landscapeRightRailWidth = 104;
const double _landscapeSellBottom = 78;
const double _portraitSellRight = 18;
const double _portraitSellHexWidth = 64;
const double _sellLabelGap = 5;
const double _sellHexHeightPortrait = 70;
const double _sellHexHeightLandscape = 62;

/// Screen-space gap below the Sell column that the map's bottom scroll
/// padding clears.
const double _mapSellGap = 4;

/// Larger gap kept between the depth rail and the portrait Sell column, so
/// the bottom map row stays reachable below the rail at maximum scroll.
const double _portraitRailSellGap = 12;

/// Gap between the depth rail and the cavern's right edge (plus safe area).
const double _mineRailRight = 8;

/// Copy of the compact idle strip. A long press is the direct move gesture,
/// so old recall-only guidance stays out of the strip.
String mineSiteIdleHintLabel(int idleRigCount) =>
    '$idleRigCount RIG${idleRigCount == 1 ? '' : 'S'} IDLE - '
    'LONG-PRESS TO MOVE';

/// Screen-reader label of the idle strip, which is a button that scrolls to
/// the next idle rig.
String mineSiteIdleHintSemantics(int idleRigCount) =>
    '$idleRigCount ${idleRigCount == 1 ? 'rig' : 'rigs'} idle. '
    'Long-press a rig to move it. Find the next idle rig.';

/// Worst-case rendered height of the idle hint strip at [textScaler]. The
/// strip is measured, not fixed, so large text reserves its real row instead
/// of covering the cash chip or cargo gauge.
double mineSiteIdleHintHeight(TextScaler textScaler, [TextStyle? baseStyle]) {
  final painter = TextPainter(
    text: TextSpan(
      text: mineSiteIdleHintLabel(4),
      style: (baseStyle ?? const TextStyle()).merge(_idleHintStyle),
    ),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height + _idleHintPadding.vertical;
}

/// Extra height the portrait top chrome moves down for the idle strip: only
/// the part of the strip (plus its gap) that actually reaches the baseline
/// cargo gauge. Zero at normal text sizes and on the shipped unlimited build,
/// so the cash/cargo/Back/rail positions only move when the strip would
/// otherwise cover them.
double mineSiteIdleHintShift({
  required int idleRigCount,
  required TextScaler textScaler,
  TextStyle? baseStyle,
}) => idleRigCount == 0
    ? 0
    : math.max(
        0,
        _idleHintTop +
            mineSiteIdleHintHeight(textScaler, baseStyle) +
            _idleHintGap -
            _portraitCargoTop,
      );

/// Extra height landscape chrome actually moves for the idle strip. The
/// strip usually ends above the baseline chrome, so reserving its whole height
/// would overstate the collision.
double mineSiteLandscapeIdleChromeShift({
  required int idleRigCount,
  required TextScaler textScaler,
  required double topInset,
  required double baseTop,
  TextStyle? baseStyle,
}) {
  if (idleRigCount == 0) return 0;
  final stripBottom =
      topInset + _idleHintTop + mineSiteIdleHintHeight(textScaler, baseStyle);
  return math.max(0, stripBottom + _idleHintGap - baseTop);
}

const TextStyle _idleHintStyle = TextStyle(
  color: MiningTheme.warning,
  fontSize: 11,
  fontWeight: FontWeight.w800,
  letterSpacing: .7,
);

class MineSiteScreen extends StatefulWidget {
  const MineSiteScreen({
    super.key,
    required this.view,
    required this.fleetDock,
    required this.onGridCellTap,
    required this.onBayTap,
    required this.onSpawnRig,
    required this.onBuildRig,
    required this.onSellCargo,
    required this.onBack,
    required this.onSettings,
    this.onDestinationSelected,
    this.onRigMove,
    this.gridSurfaceKey,
    this.dragSource,
    this.mergeReward,
    this.resolveDragSource,
    this.visibleDragSession,
    this.onDragStart,
    this.onDragEnd,
    this.onGridDrop,
    this.onBayDrop,
    this.cash = 0,
    this.reducedMotion = false,
    this.impactSequence = 0,
    this.impactEpoch = 0,
    this.onMiningImpact,
  });

  final MineSiteView view;
  final FleetDockView fleetDock;
  final ValueChanged<MiningGridCell> onGridCellTap;
  final ValueChanged<DockBayId> onBayTap;
  final VoidCallback onSpawnRig;
  final ValueChanged<RigTier> onBuildRig;
  final VoidCallback onSellCargo;
  final VoidCallback onBack;
  final VoidCallback onSettings;
  final ValueChanged<MiningNavigationDestination>? onDestinationSelected;

  /// A legal direct move or merge dispatched from a placed rig's semantics
  /// action.
  final void Function(
    MiningGridCell from,
    MiningGridCell to,
    MineSiteMoveAction intent,
  )?
  onRigMove;

  /// Names the map's scene surface so the shell can measure a cell's on-screen
  /// rect with [miningGridCellRect].
  final GlobalKey? gridSurfaceKey;

  /// The shell-owned drag source, read-only here. The screen keeps no second
  /// copy; hover geometry is local to the gesture targets.
  final MiningRigDragSource? dragSource;

  /// The shell's one confirmed merge/upgrade reward, read-only here.
  final MiningMergeReward? mergeReward;

  /// Resolves a payload's per-gesture token against the shell's synchronous
  /// owner, so a drop never depends on the screen having repainted first.
  final MiningRigDragSource? Function(Object session)? resolveDragSource;

  /// The shell's visible drag session: a forced cancellation hides the
  /// matching root-overlay ghost before its source pointer lifts.
  final ValueListenable<Object?>? visibleDragSession;

  /// Claims the drag synchronously; false when busy or another session owns it.
  final bool Function(MiningRigDragSource source)? onDragStart;

  /// Completion outside both drop targets, for the shell's one dispatcher.
  final void Function(MiningRigDragSource source)? onDragEnd;

  /// A grid-target release, forwarded to the shell's explicit-source action.
  final void Function(MiningRigDragSource source, MiningGridCell cell)?
  onGridDrop;

  /// A bay-strip release, forwarded to the shell's explicit-source action.
  final void Function(MiningRigDragSource source, DockBayId bayId)? onBayDrop;

  final int cash;
  final bool reducedMotion;
  final int impactSequence;

  /// Bumped by the shell when the app leaves the foreground, so any active or
  /// deferred impact is invalidated without inventing a production sequence.
  final int impactEpoch;
  final VoidCallback? onMiningImpact;

  @override
  State<MineSiteScreen> createState() => MineSiteScreenState();
}

/// Owns only the raw hover geometry of the live drag; legality and copy stay
/// derived from the current views, so a refresh never needs a second rule set.
class MineSiteScreenState extends State<MineSiteScreen> {
  final GlobalKey _cashChipHitKey = GlobalKey();
  final GlobalKey _cargoGaugeHitKey = GlobalKey();
  final GlobalKey _sellControlHitKey = GlobalKey();

  /// Live pointer handle for the landscape ghost label, which bypasses the
  /// widget tree and rebuilds from this notifier instead; no release copy or
  /// drag source is stored here.
  late final MiningRigDragHint _dragHint = MiningRigDragHint(
    labelOf: () => widget.dragSource == null ? null : dragReleaseHint,
    overBayOf: () => _hoveredBayId != null,
  );

  /// Raised by the idle strip; the map answers by scrolling to the next idle
  /// rig. Presentation only, never persisted.
  final ValueNotifier<int> _findIdleRig = ValueNotifier(0);

  MiningGridCell? _hoveredCell;
  DockBayId? _hoveredBayId;

  /// Raw hover geometry, or null when no target is hovered.
  MiningGridCell? get hoveredCell => _hoveredCell;
  DockBayId? get hoveredBayId => _hoveredBayId;

  /// The live source behind the hint copy: resolved synchronously from the
  /// shell's current session when supplied, or the painted prop otherwise.
  MiningRigDragSource? get _activeDragSource {
    final visibleSession = widget.visibleDragSession;
    final resolve = widget.resolveDragSource;
    if (visibleSession != null && resolve != null) {
      final session = visibleSession.value;
      return session == null ? null : resolve(session);
    }
    return widget.dragSource;
  }

  /// The blocked copy for the hovered raw target, derived from the current
  /// live view and the source's captured tier. Null while the drop is legal.
  String? get dragHoverHint {
    final source = _activeDragSource;
    if (source == null) return null;
    final cell = _hoveredCell;
    if (cell != null) {
      return source.cell == null
          ? widget.view.gridTapOutcome(cell).message
          : widget.view.moveOutcome(source.cell!, cell).message;
    }
    final bayId = _hoveredBayId;
    if (bayId == null) return null;
    // The dock view's busy copy wins over any bay-specific reason, matching
    // the release path's busy rejection for every bay drop.
    if (widget.fleetDock.isBusy) return 'Finishing previous action…';
    if (source.bayId != null) {
      if (bayId == source.bayId) return 'Choose two different dock bays.';
      final target = widget.fleetDock.bay(bayId);
      if (target.canMergeWithSelection) return null;
      final targetRig = target.rig;
      return targetRig == null
          ? emptyBayDropHint
          : rigMergeFailure(source.tier, targetRig) ?? 'Rigs cannot merge.';
    }
    final rig = widget.view.rigAt(source.cell!);
    if (rig == null) return 'Grid cell is empty.';
    return rig.canRecall
        ? null
        : rig.disabledReason ?? 'Finishing previous action…';
  }

  /// Hover never commits and never outlives its session.
  void hoverCell(MiningGridCell cell) {
    final owner = _activeDragSource;
    if (owner == null || _hoveredCell == cell) return;
    // A placed rig's own cell is never a drop target; lifting on it keeps the
    // steady release copy instead of a blocked hover.
    if (owner.cell == cell) {
      clearDragHover();
      return;
    }
    setState(() {
      _hoveredCell = cell;
      _hoveredBayId = null;
    });
    _syncDragHint();
  }

  void hoverBay(DockBayId bayId) {
    final owner = _activeDragSource;
    if (owner == null || _hoveredBayId == bayId) return;
    setState(() {
      _hoveredCell = null;
      _hoveredBayId = bayId;
    });
    _syncDragHint();
  }

  /// The dock target reports the raw bay under the pointer, or null when the
  /// pointer is over Spawn/Build/gaps/empty dock space.
  void hoverDockBay(DockBayId? bayId) {
    if (bayId != null) {
      hoverBay(bayId);
      return;
    }
    // A dock-side clear invalidates only the bay channel: a live grid hover
    // is a different target, so a dock scroll before the owner repaint must
    // not erase its outline or copy.
    if (_hoveredBayId == null) return;
    setState(() {
      _hoveredBayId = null;
    });
    _syncDragHint();
  }

  void hoverGridCell(MiningGridCell? cell) {
    if (cell != null) {
      hoverCell(cell);
      return;
    }
    // A grid-side clear invalidates only the grid cell: a live dock bay hover
    // is a different target, so a grid scroll before the owner repaint must
    // not erase its highlight or hint.
    if (_hoveredCell == null) return;
    setState(() {
      _hoveredCell = null;
    });
    _syncDragHint();
  }

  /// The release copy for the current raw hover, derived from the same
  /// outcomes the dispatch revalidates. Null while no drag is live.
  String? get dragReleaseHint {
    final source = _activeDragSource;
    if (source == null) return null;
    final blocked = dragHoverHint;
    if (blocked != null) return blocked;
    final tier = source.tier.name.toUpperCase();
    final cell = _hoveredCell;
    if (cell != null) {
      if (source.cell != null) {
        if (widget.view.moveOutcome(source.cell!, cell).isMerge) {
          final next = RigTier.values[source.tier.index + 1].name.toUpperCase();
          return 'RELEASE TO MERGE · $tier + $tier → $next';
        }
        return 'RELEASE TO MOVE HERE';
      }
      if (widget.view.upgradeableCells.contains(cell)) {
        final next = RigTier.values[source.tier.index + 1].name.toUpperCase();
        return 'RELEASE TO UPGRADE · $tier + $tier → $next';
      }
      final resource = MiningContentRegistry
          .resourceSilhouettes[widget.view.definition.resource]!
          .name
          .toUpperCase();
      return 'RELEASE TO PLACE · MINES $resource';
    }
    if (_hoveredBayId != null) {
      if (source.cell != null) return 'RELEASE TO RECALL';
      final next = RigTier.values[source.tier.index + 1].name.toUpperCase();
      return 'RELEASE TO MERGE · $tier + $tier → $next';
    }
    return source.cell != null
        ? 'RELEASE TO MOVE OR RECALL'
        : 'RELEASE TO PLACE, UPGRADE, OR MERGE';
  }

  /// Clears the raw geometry on target exit, scroll, or layout changes.
  void clearDragHover() {
    if (_hoveredCell == null && _hoveredBayId == null) return;
    setState(() {
      _hoveredCell = null;
      _hoveredBayId = null;
    });
    _syncDragHint();
  }

  void _syncDragHint() {
    // A pre-repaint hover has no projected dock selection yet; refresh once the
    // owner repaint supplies the live view instead of a stale target reason.
    if (widget.dragSource == null) return;
    _dragHint.refresh();
  }

  /// Keeps the ghost label clamped to the viewport as the pointer moves.
  void _updateDragPointer(Offset pointer) {
    _dragHint.pointer = pointer;
  }

  /// The idle strip's one tap: asks the map to frame the next idle rig.
  void _findNextIdleRig() => _findIdleRig.value++;

  @override
  void dispose() {
    _findIdleRig.dispose();
    _dragHint.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MineSiteScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.dragSource;
    final current = widget.dragSource;
    final live = _activeDragSource;
    // Keep a pre-repaint hover whose synchronous shell session is still live;
    // drop it only when no drag is active or the session changed.
    if (live == null ||
        (current != null &&
            previous != null &&
            !previous.sameSession(current)) ||
        (current != null && !current.sameSession(live))) {
      _hoveredCell = null;
      _hoveredBayId = null;
    }
    // Legality is derived from the live views, so a refresh tick updates the
    // landscape ghost copy without a second rules table. Deferred: notifying
    // the overlay now would mark it dirty during this build.
    scheduleMicrotask(() {
      if (mounted) _dragHint.refresh();
    });
  }

  void _navigate(MiningNavigationDestination destination) {
    if (destination == MiningNavigationDestination.settings) {
      widget.onSettings();
    } else if (widget.onDestinationSelected != null) {
      widget.onDestinationSelected!(destination);
    } else if (destination == MiningNavigationDestination.siteDeck) {
      widget.onBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final fleetDock = widget.fleetDock;
    final onGridCellTap = widget.onGridCellTap;
    final onBayTap = widget.onBayTap;
    final onSpawnRig = widget.onSpawnRig;
    final onBuildRig = widget.onBuildRig;
    final onSellCargo = widget.onSellCargo;
    final onBack = widget.onBack;
    final cash = widget.cash;
    final reducedMotion = widget.reducedMotion;
    final impactSequence = widget.impactSequence;
    final impactEpoch = widget.impactEpoch;
    final onMiningImpact = widget.onMiningImpact;
    final dragSource = widget.dragSource;
    final mergeReward = widget.mergeReward;
    final movingCell = dragSource?.cell;
    final recallGlow =
        movingCell != null && (view.rigAt(movingCell)?.canRecall ?? false);
    final dragHint = dragReleaseHint;
    // Blocked targets keep their raw hover for the copy but never light up as
    // if the drop were legal.
    final legalHoveredBayId = dragHoverHint == null ? _hoveredBayId : null;
    final pad = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape = constraints.maxWidth > constraints.maxHeight;
        final textScaler = MediaQuery.textScalerOf(context);
        final ambientTextStyle = Theme.of(context).textTheme.bodyMedium;
        final idleRigCount = view.rigs.where((rig) => rig.isIdle).length;
        final topChromeShift = mineSiteIdleHintShift(
          idleRigCount: idleRigCount,
          textScaler: textScaler,
          baseStyle: ambientTextStyle,
        );
        final idleHintBottom = idleRigCount == 0
            ? 0.0
            : pad.top +
                  _idleHintTop +
                  mineSiteIdleHintHeight(textScaler, ambientTextStyle);
        double landscapeChromeTop(double baseTop) => idleRigCount == 0
            ? baseTop
            : math.max(baseTop, idleHintBottom + _idleHintGap);
        final landscapeCashTop = landscapeChromeTop(_landscapeCashChipTop);
        final landscapeCargoTop = landscapeChromeTop(_landscapeCargoTop);
        final sellTop = landscape
            ? 0.0
            : portraitMineSellTop(
                constraints.maxHeight,
                pad.bottom,
                textScaler,
                ambientTextStyle,
              );
        final landscapeSellClearance = landscape
            ? constraints.maxHeight -
                  landscapeMineSellTop(
                    constraints.maxHeight,
                    textScaler,
                    ambientTextStyle,
                  ) +
                  _mapSellGap
            : 0.0;
        // Reserve well past the dock/nav in portrait: the Sell column sits
        // above the dock, so the bottom scroll padding must clear its scaled
        // label height too.
        final viewportInsets = landscape
            ? EdgeInsets.fromLTRB(
                pad.left,
                math.max(pad.top, landscapeCargoTop + _landscapeCargoSize),
                _landscapeCargoRight + _landscapeCargoSize,
                math.max(
                  pad.bottom +
                      _landscapeToolbarBottom +
                      _landscapeToolbarHeight,
                  landscapeSellClearance,
                ),
              )
            : EdgeInsets.fromLTRB(
                pad.left + _portraitBackLeft + _portraitBackWidth,
                pad.top +
                    _portraitCargoTop +
                    _portraitCargoSize +
                    topChromeShift,
                pad.right + _portraitCargoRight + _portraitCargoSize,
                math.max(
                  pad.bottom + _portraitNavHeight,
                  constraints.maxHeight - sellTop + _mapSellGap,
                ),
              );
        return ColoredBox(
          key: const Key('mine-site-screen'),
          color: landscape ? const Color(0xFF07111E) : const Color(0xFF0A1218),
          child: Stack(
            children: [
              // The map keeps this slot across the orientation breakpoint, so
              // a rotation never remounts it, reframes the scroll, or resets
              // the animated layer's transient strike state. Only the chrome
              // around it changes layout.
              Positioned(
                left: 0,
                top: 0,
                right: landscape ? landscapeRightRailWidth + pad.right : 0,
                bottom: 0,
                child: _CavernScene(
                  view: view,
                  landscape: landscape,
                  reducedMotion: reducedMotion,
                  impactSequence: impactSequence,
                  impactEpoch: impactEpoch,
                  onMiningImpact: onMiningImpact,
                  onGridCellTap: onGridCellTap,
                  onSellCargo: onSellCargo,
                  portraitTopInset: pad.top,
                  viewportInsets: viewportInsets,
                  topChromeShift: topChromeShift,
                  landscapeCargoTop: landscapeCargoTop,
                  cashChipHitKey: _cashChipHitKey,
                  cargoGaugeHitKey: _cargoGaugeHitKey,
                  sellControlHitKey: _sellControlHitKey,
                  dragSource: dragSource,
                  mergeReward: mergeReward,
                  hoveredCell: _hoveredCell,
                  onDragStart: widget.onDragStart,
                  onDragEnd: widget.onDragEnd,
                  onGridDrop: widget.onGridDrop,
                  onDragHover: (_, cell) => hoverGridCell(cell),
                  onDragPointer: _updateDragPointer,
                  dragHintListenable: _dragHint,
                  onRigMove: widget.onRigMove,
                  resolveDragSource: widget.resolveDragSource,
                  visibleDragSession: widget.visibleDragSession,
                  findIdleRig: _findIdleRig,
                  gridSurfaceKey: widget.gridSurfaceKey,
                ),
              ),
              if (idleRigCount > 0)
                Positioned(
                  key: const Key('mine-site-idle-hint'),
                  top: pad.top + _idleHintTop,
                  left: pad.left + 12,
                  right:
                      (landscape
                          ? landscapeRightRailWidth + pad.right
                          : pad.right) +
                      12,
                  child: Semantics(
                    container: true,
                    excludeSemantics: true,
                    button: true,
                    label: mineSiteIdleHintSemantics(idleRigCount),
                    onTap: _findNextIdleRig,
                    child: GestureDetector(
                      // The visible strip stays compact; transparent padding
                      // below it brings the hit region up to a 44dp target.
                      behavior: HitTestBehavior.opaque,
                      onTap: _findNextIdleRig,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: _idleHintMinHitHeight,
                        ),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Material(
                            color: const Color(0xD9060A10),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(
                                color: MiningTheme.warning.withValues(
                                  alpha: .55,
                                ),
                              ),
                            ),
                            child: InkWell(
                              onTap: _findNextIdleRig,
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: _idleHintPadding,
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.pause_circle_outline_rounded,
                                      color: MiningTheme.warning,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          mineSiteIdleHintLabel(idleRigCount),
                                          maxLines: 1,
                                          style: _idleHintStyle,
                                        ),
                                      ),
                                    ),
                                    const Icon(
                                      Icons.chevron_right_rounded,
                                      color: MiningTheme.warning,
                                      size: 14,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (landscape) ...[
                Positioned(
                  top: landscapeCashTop,
                  left: pad.left,
                  child: MiningCashChip(
                    key: _cashChipHitKey,
                    cash: cash,
                    compact: true,
                  ),
                ),
                Positioned(
                  left: _landscapeToolbarLeft + pad.left,
                  bottom: _landscapeToolbarBottom + pad.bottom,
                  width: _landscapeToolbarWidth,
                  height: _landscapeToolbarHeight,
                  child: SizedBox(
                    key: const Key('mine-site-toolbar'),
                    child: MiningNavigationBar(
                      compact: true,
                      selected: MiningNavigationDestination.siteDeck,
                      onDestinationSelected: _navigate,
                    ),
                  ),
                ),
                Positioned(
                  key: const Key('mine-site-right-rail'),
                  top: 0,
                  right: pad.right,
                  bottom: 0,
                  width: landscapeRightRailWidth,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color.fromRGBO(6, 10, 16, .92),
                      border: Border(
                        left: BorderSide(
                          color: Color.fromRGBO(83, 212, 232, .24),
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.only(bottom: pad.bottom),
                      child: FleetDock(
                        view: fleetDock,
                        axis: FleetDockAxis.vertical,
                        siteId: view.siteId,
                        planetId: view.planetId,
                        dragSource: dragSource,
                        mergeReward: mergeReward,
                        reducedMotion: reducedMotion,
                        legalHoveredBayId: legalHoveredBayId,
                        dragHint: dragHint,
                        dragHintListenable: _dragHint,
                        recallGlow: recallGlow,
                        onDragStart: widget.onDragStart,
                        onDragEnd: widget.onDragEnd,
                        onDragPointer: _updateDragPointer,
                        onHoverBay: (_, bay) => hoverDockBay(bay),
                        onBayDrop: widget.onBayDrop,
                        onBayTap: onBayTap,
                        onSpawnRig: onSpawnRig,
                        onBuildRig: onBuildRig,
                        resolveDragSource: widget.resolveDragSource,
                        visibleDragSession: widget.visibleDragSession,
                      ),
                    ),
                  ),
                ),
              ] else ...[
                Positioned(
                  top: _portraitCashChipTop + pad.top + topChromeShift,
                  left: 0,
                  child: MiningCashChip(key: _cashChipHitKey, cash: cash),
                ),
                Positioned(
                  top: _portraitBackTop + pad.top + topChromeShift,
                  left: _portraitBackLeft,
                  child: _MineChromeButton(
                    key: const Key('mine-site-back'),
                    icon: Icons.chevron_left_rounded,
                    label: 'Back to Site Deck',
                    onPressed: onBack,
                  ),
                ),
                Positioned(
                  left: _portraitDockHorizontalMargin,
                  right: _portraitDockHorizontalMargin,
                  bottom: _portraitDockBottom + pad.bottom,
                  child: FleetDock(
                    view: fleetDock,
                    axis: FleetDockAxis.horizontal,
                    siteId: view.siteId,
                    planetId: view.planetId,
                    dragSource: dragSource,
                    mergeReward: mergeReward,
                    reducedMotion: reducedMotion,
                    legalHoveredBayId: legalHoveredBayId,
                    dragHint: dragHint,
                    dragHintListenable: _dragHint,
                    recallGlow: recallGlow,
                    onDragStart: widget.onDragStart,
                    onDragEnd: widget.onDragEnd,
                    onDragPointer: _updateDragPointer,
                    onHoverBay: (_, bay) => hoverDockBay(bay),
                    onBayDrop: widget.onBayDrop,
                    onBayTap: onBayTap,
                    onSpawnRig: onSpawnRig,
                    onBuildRig: onBuildRig,
                    resolveDragSource: widget.resolveDragSource,
                    visibleDragSession: widget.visibleDragSession,
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: pad.bottom,
                  child: MiningNavigationBar(
                    selected: MiningNavigationDestination.siteDeck,
                    onDestinationSelected: _navigate,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _CavernScene extends StatelessWidget {
  const _CavernScene({
    required this.view,
    required this.landscape,
    required this.reducedMotion,
    required this.impactSequence,
    required this.impactEpoch,
    this.onMiningImpact,
    required this.onGridCellTap,
    required this.onSellCargo,
    this.portraitTopInset = 0,
    this.viewportInsets = EdgeInsets.zero,
    this.topChromeShift = 0,
    this.landscapeCargoTop = _landscapeCargoTop,
    required this.cashChipHitKey,
    required this.cargoGaugeHitKey,
    required this.sellControlHitKey,
    this.dragSource,
    this.mergeReward,
    this.resolveDragSource,
    this.visibleDragSession,
    this.hoveredCell,
    this.onDragStart,
    this.onDragEnd,
    this.onGridDrop,
    this.onDragHover,
    this.onDragPointer,
    this.dragHintListenable,
    this.onRigMove,
    this.findIdleRig,
    this.gridSurfaceKey,
  });

  final MineSiteView view;
  final bool landscape;
  final bool reducedMotion;
  final int impactSequence;
  final int impactEpoch;
  final VoidCallback? onMiningImpact;
  final ValueChanged<MiningGridCell> onGridCellTap;
  final VoidCallback onSellCargo;
  final double portraitTopInset;
  final EdgeInsets viewportInsets;
  final double topChromeShift;
  final double landscapeCargoTop;
  final GlobalKey cashChipHitKey;
  final GlobalKey cargoGaugeHitKey;
  final GlobalKey sellControlHitKey;
  final MiningRigDragSource? dragSource;
  final MiningMergeReward? mergeReward;
  final MiningRigDragSource? Function(Object session)? resolveDragSource;
  final ValueListenable<Object?>? visibleDragSession;
  final MiningGridCell? hoveredCell;
  final bool Function(MiningRigDragSource source)? onDragStart;
  final void Function(MiningRigDragSource source)? onDragEnd;
  final void Function(MiningRigDragSource source, MiningGridCell cell)?
  onGridDrop;
  final void Function(MiningRigDragSource? source, MiningGridCell? cell)?
  onDragHover;
  final ValueChanged<Offset>? onDragPointer;
  final MiningRigDragHint? dragHintListenable;
  final void Function(
    MiningGridCell from,
    MiningGridCell to,
    MineSiteMoveAction intent,
  )?
  onRigMove;
  final Listenable? findIdleRig;
  final GlobalKey? gridSurfaceKey;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final sellTop = landscape
            ? null
            : portraitMineSellTop(
                constraints.maxHeight,
                padding.bottom,
                MediaQuery.textScalerOf(context),
                Theme.of(context).textTheme.bodyMedium,
              );
        return Stack(
          children: [
            Positioned.fill(
              child: _MineCavern(
                view: view,
                landscape: landscape,
                reducedMotion: reducedMotion,
                impactSequence: impactSequence,
                impactEpoch: impactEpoch,
                onMiningImpact: onMiningImpact,
                onGridCellTap: onGridCellTap,
                viewportInsets: viewportInsets,
                topChromeShift: topChromeShift,
                cashChipHitKey: cashChipHitKey,
                cargoGaugeHitKey: cargoGaugeHitKey,
                sellControlHitKey: sellControlHitKey,
                dragSource: dragSource,
                mergeReward: mergeReward,
                hoveredCell: hoveredCell,
                onDragStart: onDragStart,
                onDragEnd: onDragEnd,
                onGridDrop: onGridDrop,
                onDragHover: onDragHover,
                onDragPointer: onDragPointer,
                dragHintListenable: dragHintListenable,
                onRigMove: onRigMove,
                findIdleRig: findIdleRig,
                gridSurfaceKey: gridSurfaceKey,
                resolveDragSource: resolveDragSource,
                visibleDragSession: visibleDragSession,
                cavernWidth: constraints.maxWidth,
                railTop: landscape
                    ? math.max(
                        padding.top,
                        landscapeCargoTop + _landscapeCargoSize,
                      )
                    : padding.top +
                          _portraitCargoTop +
                          _portraitCargoSize +
                          topChromeShift,
                railBottom: landscape
                    ? constraints.maxHeight - padding.bottom
                    : sellTop! - _portraitRailSellGap,
                railRight: landscape
                    ? _mineRailRight
                    : padding.right + _mineRailRight,
                railBelowBottom: landscape
                    ? constraints.maxHeight -
                          padding.bottom -
                          _landscapeToolbarBottom -
                          _landscapeToolbarHeight
                    : null,
              ),
            ),
            Positioned(
              top: landscape
                  ? landscapeCargoTop
                  : _portraitCargoTop + portraitTopInset + topChromeShift,
              right: landscape ? _landscapeCargoRight : _portraitCargoRight,
              child: KeyedSubtree(
                key: cargoGaugeHitKey,
                child: MiningCargoGauge(
                  containerKey: const Key('mine-site-cargo'),
                  cargo: view.cargo,
                  capacity: view.capacity,
                  projectedValue: view.activePlanetProjectedSale,
                  size: landscape ? _landscapeCargoSize : _portraitCargoSize,
                  rate: view.rate,
                ),
              ),
            ),
            Positioned(
              left: landscape
                  ? _landscapeX(236, .34, constraints.maxWidth)
                  : null,
              right: landscape ? null : _portraitSellRight,
              bottom: landscape
                  ? _landscapeSellBottom
                  : MediaQuery.paddingOf(context).bottom +
                        _portraitDockBottom +
                        _portraitDockHeight +
                        _portraitSellDockGap,
              child: _SellControl(
                key: sellControlHitKey,
                view: view,
                compact: landscape,
                onSellCargo: onSellCargo,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MineCavern extends StatelessWidget {
  const _MineCavern({
    required this.view,
    required this.landscape,
    required this.reducedMotion,
    required this.impactSequence,
    required this.impactEpoch,
    this.onMiningImpact,
    required this.onGridCellTap,
    this.viewportInsets = EdgeInsets.zero,
    this.topChromeShift = 0,
    required this.cashChipHitKey,
    required this.cargoGaugeHitKey,
    required this.sellControlHitKey,
    this.dragSource,
    this.mergeReward,
    this.resolveDragSource,
    this.visibleDragSession,
    this.hoveredCell,
    this.onDragStart,
    this.onDragEnd,
    this.onGridDrop,
    this.onDragHover,
    this.onDragPointer,
    this.dragHintListenable,
    this.onRigMove,
    this.findIdleRig,
    this.gridSurfaceKey,
    this.cavernWidth = 0,
    this.railTop = 0,
    this.railBottom = double.infinity,
    this.railRight = 8,
    this.railBelowBottom,
  });

  final MineSiteView view;
  final bool landscape;
  final bool reducedMotion;
  final int impactSequence;
  final int impactEpoch;
  final VoidCallback? onMiningImpact;
  final ValueChanged<MiningGridCell> onGridCellTap;
  final EdgeInsets viewportInsets;
  final double topChromeShift;
  final GlobalKey cashChipHitKey;
  final GlobalKey cargoGaugeHitKey;
  final GlobalKey sellControlHitKey;
  final MiningRigDragSource? dragSource;
  final MiningMergeReward? mergeReward;
  final MiningRigDragSource? Function(Object session)? resolveDragSource;
  final ValueListenable<Object?>? visibleDragSession;
  final MiningGridCell? hoveredCell;
  final bool Function(MiningRigDragSource source)? onDragStart;
  final void Function(MiningRigDragSource source)? onDragEnd;
  final void Function(MiningRigDragSource source, MiningGridCell cell)?
  onGridDrop;
  final void Function(MiningRigDragSource? source, MiningGridCell? cell)?
  onDragHover;
  final ValueChanged<Offset>? onDragPointer;
  final MiningRigDragHint? dragHintListenable;
  final void Function(
    MiningGridCell from,
    MiningGridCell to,
    MineSiteMoveAction intent,
  )?
  onRigMove;
  final Listenable? findIdleRig;
  final GlobalKey? gridSurfaceKey;
  final double cavernWidth;
  final double railTop;
  final double railBottom;
  final double railRight;
  final double? railBelowBottom;

  @override
  Widget build(BuildContext context) {
    // The compact rail row must stay left of the Sell column, so hand the
    // map the same anchor the Sell control is placed at. Landscape needs it
    // for the row's own band; portrait only bounds the below-grid strip the
    // relocated row shares with Sell, which is stacked above the map.
    final textScaler = MediaQuery.textScalerOf(context);
    final baseStyle = Theme.of(context).textTheme.bodyMedium;
    final boldText = MediaQuery.boldTextOf(context);
    final letterSpacing = MediaQuery.maybeLetterSpacingOverrideOf(context);
    final wordSpacing = MediaQuery.maybeWordSpacingOverrideOf(context);
    final sellLeft = landscape
        ? landscapeMineSellLeft(cavernWidth)
        : portraitMineSellLeft(
            cavernWidth,
            textScaler,
            baseStyle,
            boldText,
            letterSpacing,
            wordSpacing,
          );
    // The actual Sell column is at least its hex width and can grow with the
    // projected-value label. Reserve that whole span for a band heading so the
    // heading can use the wider free area on the other side at full size.
    final sellLabel = '+${formatMiningCash(view.sale.projectedValue)}';
    final sellWidth = landscape
        ? math.max(
            56.0,
            _sellLabelWidth(
              compact: true,
              textScaler: textScaler,
              baseStyle: baseStyle,
              label: sellLabel,
              boldText: boldText,
              letterSpacing: letterSpacing,
              wordSpacing: wordSpacing,
            ),
          )
        : math.max(
            _portraitSellHexWidth,
            _sellLabelWidth(
              compact: false,
              textScaler: textScaler,
              baseStyle: baseStyle,
              label: sellLabel,
              boldText: boldText,
              letterSpacing: letterSpacing,
              wordSpacing: wordSpacing,
            ),
          );
    final actualSellRight = landscape
        ? sellLeft + sellWidth
        : cavernWidth - _portraitSellRight;
    final actualSellLeft = actualSellRight - sellWidth;
    return Container(
      key: const Key('mine-site-cavern'),
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(color: Color(0xFF101C2A)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          MiningGridMap(
            key: ValueKey(view.siteId),
            view: view,
            onCellTap: onGridCellTap,
            impactSequence: impactSequence,
            impactEpoch: impactEpoch,
            onMiningImpact: onMiningImpact,
            reducedMotion: reducedMotion,
            viewportInsets: viewportInsets,
            hudHitKeys: [cashChipHitKey, cargoGaugeHitKey],
            // Sell blocks a drop but must not shift where a band jump lands.
            dropBlockerHitKeys: [sellControlHitKey],
            dragSource: dragSource,
            mergeReward: mergeReward,
            hoveredCell: hoveredCell,
            onDragStart: onDragStart,
            onDragEnd: onDragEnd,
            onGridDrop: onGridDrop,
            onDragHover: onDragHover,
            onDragPointer: onDragPointer,
            dragHintListenable: landscape ? dragHintListenable : null,
            onRigMove: onRigMove,
            findIdleRig: findIdleRig,
            surfaceKey: gridSurfaceKey,
            resolveDragSource: resolveDragSource,
            visibleDragSession: visibleDragSession,
            upperHudHitRect: landscape
                ? null
                : Rect.fromLTWH(
                    _portraitBackLeft,
                    _portraitBackTop +
                        MediaQuery.paddingOf(context).top +
                        topChromeShift,
                    _portraitBackWidth,
                    _MineChromeButton.height,
                  ),
            railTop: railTop,
            railBottom: railBottom,
            placementSafeY: landscape
                ? null
                : railBottom + _portraitRailSellGap,
            railRight: railRight,
            railClearRight: landscape ? sellLeft : null,
            railBelowClearRight: sellLeft,
            railBelowLeft: MediaQuery.paddingOf(context).left,
            railBelowBottom: railBelowBottom,
            bandLabelClearLeft: actualSellLeft,
            bandLabelClearRight: actualSellRight,
            scrim: landscape ? _landscapeScrim : _portraitScrim,
          ),
        ],
      ),
    );
  }
}

/// Edge shading over the cavern. The map paints it under the depth rail so the
/// jump buttons keep the same full-strength look in both orientations.
const Widget _portraitScrim = Stack(
  fit: StackFit.expand,
  children: [
    Positioned(
      left: 0,
      right: 0,
      top: 0,
      height: 180,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.fromRGBO(6, 10, 16, .85),
              Color.fromRGBO(6, 10, 16, .3),
              Color.fromRGBO(6, 10, 16, 0),
            ],
            stops: [0, .66, 1],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
      ),
    ),
    Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: 290,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color.fromRGBO(6, 10, 16, .95),
              Color.fromRGBO(6, 10, 16, .62),
              Color.fromRGBO(6, 10, 16, 0),
            ],
            stops: [0, .48, 1],
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
          ),
        ),
      ),
    ),
  ],
);

const Widget _landscapeScrim = DecoratedBox(
  decoration: BoxDecoration(
    gradient: LinearGradient(
      colors: [
        Color.fromRGBO(6, 10, 16, .9),
        Color.fromRGBO(6, 10, 16, .28),
        Color.fromRGBO(6, 10, 16, .32),
        Color.fromRGBO(6, 10, 16, .92),
      ],
      stops: [0, .24, .62, 1],
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
    ),
  ),
);

class _SellControl extends StatelessWidget {
  const _SellControl({
    super.key,
    required this.view,
    required this.compact,
    required this.onSellCargo,
  });

  final MineSiteView view;
  final bool compact;
  final VoidCallback onSellCargo;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    excludeSemantics: true,
    button: true,
    enabled: view.canSell,
    label: view.sale.label,
    onTap: view.canSell ? onSellCargo : null,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: compact ? 56 : _portraitSellHexWidth,
          height: compact ? _sellHexHeightLandscape : _sellHexHeightPortrait,
          child: MiningHex(
            fill: const Color(0xEB060A10),
            border: MiningTheme.warning,
            child: OutlinedButton(
              key: const Key('mine-site-sell'),
              onPressed: view.canSell ? onSellCargo : null,
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                fixedSize: Size(compact ? 56 : 64, compact ? 62 : 70),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                side: BorderSide.none,
                shape: const RoundedRectangleBorder(),
              ),
              child: Image.asset(
                MiningVisuals.cargoIcon,
                width: 38,
                height: 38,
              ),
            ),
          ),
        ),
        const SizedBox(height: _sellLabelGap),
        Text(
          '+${formatMiningCash(view.sale.projectedValue)}',
          style: _sellLabelStyle(compact: compact),
        ),
      ],
    ),
  );
}

// Keep the proven compact layout through 667px, then expand to the mock's
// percentage anchors at 874px. The 104px dock is outside cavernWidth.
double _landscapeX(double compact, double fraction, double cavernWidth) {
  if (cavernWidth <= 563) return compact;
  if (cavernWidth < 770) {
    final reference = 14 + 756 * fraction;
    return compact + (reference - compact) * (cavernWidth - 563) / 207;
  }
  return 14 + (cavernWidth - 14) * fraction;
}

/// Left edge of the landscape Sell control, whose cavern region spans from
/// x=0 to the dock rail. Shared with MiningShell so the pass-through result
/// panel can step right of the Sell when a multiline message would reach it.
double landscapeMineSellLeft(double cavernWidth) =>
    _landscapeX(236, .34, cavernWidth);

/// Minimum rendered width of the landscape Sell control: the 56px hex plus
/// room for the projected-value label. The label is measured at the current
/// text scale because it can outgrow this width.
const double landscapeMineSellWidth = 96;

/// Style of the Sell control's projected-value label, shared by the widget and
/// the result-panel clearance measurement so the two cannot drift.
TextStyle _sellLabelStyle({required bool compact}) => TextStyle(
  color: MiningTheme.warning,
  fontSize: compact ? 12 : 14,
  fontWeight: FontWeight.w800,
);

/// Longest label [formatMiningCash] emits for this game's cash range:
/// `+999,999`, `+999.99M`, or `+999.99B`.
const _worstCaseSellLabel = '+999.99M';

TextPainter _sellLabelPainter({
  required bool compact,
  required TextScaler textScaler,
  TextStyle? baseStyle,
  String? label,
  bool boldText = false,
  double? letterSpacing,
  double? wordSpacing,
}) {
  var style = (baseStyle ?? const TextStyle()).merge(
    _sellLabelStyle(compact: compact),
  );
  if (boldText) {
    style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  style = style.merge(
    TextStyle(letterSpacing: letterSpacing, wordSpacing: wordSpacing),
  );
  return TextPainter(
    text: TextSpan(text: label ?? _worstCaseSellLabel, style: style),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();
}

double _sellLabelHeight({
  required bool compact,
  required TextScaler textScaler,
  TextStyle? baseStyle,
}) {
  final painter = _sellLabelPainter(
    compact: compact,
    textScaler: textScaler,
    baseStyle: baseStyle,
  );
  final height = painter.height;
  painter.dispose();
  return height;
}

double _sellLabelWidth({
  required bool compact,
  required TextScaler textScaler,
  TextStyle? baseStyle,
  String? label,
  bool boldText = false,
  double? letterSpacing,
  double? wordSpacing,
}) {
  final painter = _sellLabelPainter(
    compact: compact,
    textScaler: textScaler,
    baseStyle: baseStyle,
    label: label,
    boldText: boldText,
    letterSpacing: letterSpacing,
    wordSpacing: wordSpacing,
  );
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Rendered width of the landscape Sell column at [textScaler], so the result
/// panel can step right of the label even when it outgrows the hex.
double landscapeMineSellGuardWidth(
  TextScaler textScaler, [
  TextStyle? baseStyle,
]) => math.max(
  landscapeMineSellWidth,
  _sellLabelWidth(compact: true, textScaler: textScaler, baseStyle: baseStyle),
);

/// Top edge of the landscape Sell control's column — its button top, hex and
/// projected-value label included — as far as the pass-through result panel
/// must stay clear. The control anchors to the viewport bottom without a
/// bottom safe-area inset, so [height] is the only input. The label's height
/// scales with [textScaler], so the guard is measured, not fixed. Shared with
/// MiningShell so the panel can step right of the Sell when a multiline
/// message would reach it.
double landscapeMineSellTop(
  double height,
  TextScaler textScaler, [
  TextStyle? baseStyle,
]) =>
    height -
    _landscapeSellBottom -
    (_sellHexHeightLandscape +
        _sellLabelGap +
        _sellLabelHeight(
          compact: true,
          textScaler: textScaler,
          baseStyle: baseStyle,
        ));

/// Top edge of the portrait Sell control's column, which sits above the dock.
/// [bottomInset] is the safe-area bottom the control is anchored above. Shared
/// with MiningShell so the result panel stays above the scalable label.
double portraitMineSellTop(
  double height,
  double bottomInset,
  TextScaler textScaler, [
  TextStyle? baseStyle,
]) =>
    height -
    bottomInset -
    _portraitDockBottom -
    _portraitDockHeight -
    _portraitSellDockGap -
    (_sellHexHeightPortrait +
        _sellLabelGap +
        _sellLabelHeight(
          compact: false,
          textScaler: textScaler,
          baseStyle: baseStyle,
        ));

/// Left edge of the portrait Sell column, which pins [_portraitSellRight]
/// off the viewport's right edge and is as wide as its hex or its scaled
/// label, whichever is wider. Shared with MiningShell so the pass-through
/// result panel's portrait fallback stays left of the column.
double portraitMineSellLeft(
  double width,
  TextScaler textScaler, [
  TextStyle? baseStyle,
  bool boldText = false,
  double? letterSpacing,
  double? wordSpacing,
]) =>
    width -
    _portraitSellRight -
    math.max(
      _portraitSellHexWidth,
      _sellLabelWidth(
        compact: false,
        textScaler: textScaler,
        baseStyle: baseStyle,
        boldText: boldText,
        letterSpacing: letterSpacing,
        wordSpacing: wordSpacing,
      ),
    );

/// Top edge of the portrait fleet dock, which sits above the navigation
/// bar. Shared with MiningShell so the result panel's portrait fallback
/// stays above it.
double portraitMineDockTop(double height, double bottomInset) =>
    height - bottomInset - _portraitDockBottom - _portraitDockHeight;

/// Bottom edge of the portrait back chrome button. Shared with MiningShell
/// so the result panel's portrait fallback starts below it — and below the
/// cash chip, which always ends higher (54 + 46 < 146 + 48).
double portraitMineBackBottom(double topInset, [double idleShift = 0]) =>
    topInset + _portraitBackTop + idleShift + _MineChromeButton.height;

/// Bottom edge of the landscape cargo gauge, which pins to the cavern's
/// right edge — inside the strip the pass-through result panel steps into.
/// Shared with MiningShell so a raised stepped panel stays below it.
const double landscapeMineCargoBottom =
    _landscapeCargoTop + _landscapeCargoSize;

/// Bottom edge of the landscape map's first band heading row at scroll zero:
/// the row under the cargo gauge, at the scene scale of a [cavernWidth]-wide
/// cavern. Shared with MiningShell so a result panel starts below it.
double landscapeMineHeaderBottom(double cavernWidth, [double idleShift = 0]) =>
    landscapeMineCargoBottom +
    idleShift +
    miningGridCellSize * math.min(1.0, cavernWidth / miningGridSceneWidth);

/// Left edge of the depth-rail column in a [cavernWidth]-wide cavern whose
/// right safe-area inset is [rightInset] (zero where the cavern already stops
/// before it, as in landscape). Shared with MiningShell so a result panel stays
/// left of the jump buttons.
double mineSiteDepthRailLeft(double cavernWidth, double rightInset) =>
    cavernWidth - rightInset - _mineRailRight - miningDepthRailWidth;

/// Bottom edge of the landscape cash chip, which pins to the safe-area left.
/// Shared with MiningShell so a result panel anchored left of the Sell stays
/// below it.
const double landscapeMineCashChipBottom =
    _landscapeCashChipTop + MiningCashChip.compactHeight;

/// Top edge of the landscape compact nav toolbar. Shared with MiningShell so
/// a result panel anchored left of the Sell stays above it.
double landscapeMineNavTop(double height, double bottomInset) =>
    height - bottomInset - _landscapeToolbarBottom - _landscapeToolbarHeight;

class _MineChromeButton extends StatelessWidget {
  const _MineChromeButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  static const double width = 44;
  static const double height = 48;

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: MiningHex(
      fill: const Color.fromRGBO(6, 10, 16, .82),
      border: const Color.fromRGBO(83, 212, 232, .32),
      onTap: onPressed,
      semanticLabel: label,
      child: Icon(icon, color: MiningTheme.accent, size: 22),
    ),
  );
}
