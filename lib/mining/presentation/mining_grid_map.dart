import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/animated_mining_grid_visual_layer.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_merge_reward.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

const double miningGridCellSize = 56;
const double miningGridSceneWidth =
    MiningContentRegistry.mineGridWidth * miningGridCellSize;
const double miningGridSceneHeight =
    MiningContentRegistry.mineGridHeight * miningGridCellSize;

/// Gold shared by the rig upgrade chip and the upgrade-target ring.
const Color _upgradeGold = Color(0xFFF5B44C);

/// Dark ink that clears 4.5:1 contrast on [_upgradeGold].
const Color _upgradeInk = Color(0xFF04121A);

/// Fixed scene-space height of the top-anchored rig chip.
const double miningRigChipHeight = 18;

/// Widest label box that still leaves the whole chip inside one cell: cell
/// width minus the chip's 2px side padding, 1px border, and 1px of slack.
const double _rigChipLabelMaxWidth = miningGridCellSize - 7;

/// Vertical room above a rig cell that a damage label needs so the rig's
/// top-anchored tier chip cannot cover it: the chip's full height plus a
/// small gap.
const double miningRigChipClearance = miningRigChipHeight + 2;

/// Preferred depth-rail target size, and its width at every size.
const double _depthRailTargetSize = 44;

/// Width of the depth-rail column, shared with the shell so its result panel
/// stays left of the jump buttons.
const double miningDepthRailWidth = _depthRailTargetSize;

/// Shortest a vertical-column target may get before the rail gives up the
/// column: it keeps the 30dp marker and a thumb-sized hit region.
const double _depthRailMinTargetHeight = 36;
const double _depthRailMarkerSize = 30;

/// Dry static deposits are desaturated and dimmed rather than showing fake HP;
/// refill removes the treatment with the real HP state.
const List<double> _dryDepositGrey = <double>[
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0.2126,
  0.7152,
  0.0722,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
];

/// Height of the bounded IDLE badge at the bottom of an idle rig cell.
const double _rigIdleChipHeight = 13;

/// How long the ring around the idle rig an idle-strip tap just framed stays.
const Duration _idleRigHighlightDuration = Duration(seconds: 1);

/// Deposit chrome sits just inside the authored footprint, so a 1x1 pocket at
/// either edge never paints into its neighbour or the cavern gutter.
const EdgeInsets _depositChromePadding = EdgeInsets.all(2);

/// Rail targets read top-to-bottom as the map scrolls: Motherlode at the top,
/// pockets at the bottom. The compact horizontal row keeps that same order.
const List<MiningBand> _depthRailBands = [
  MiningBand.motherlode,
  MiningBand.lodes,
  MiningBand.seams,
  MiningBand.pockets,
];

/// One layout-derived band header: ore yield and the deposit's rig capacity.
/// The Motherlode is the authored unlimited band, so it keeps its own
/// never-dry copy instead of a finite rig count.
String _bandYieldLabel(MiningBand band) => band == MiningBand.motherlode
    ? '${band.label.toUpperCase()} ×${band.footprint} ore · never runs dry'
    : '${band.label.toUpperCase()} ×${band.footprint} ore · '
          '${band.footprint} rig${band.footprint == 1 ? '' : 's'} each';

typedef _RailGeometry = ({
  double left,
  double top,
  double width,
  double height,
  List<({MiningBand band, Rect rect, Rect marker})> targets,
});

typedef _JumpInputs = ({
  Size size,
  EdgeInsets viewportInsets,
  Rect? upperHudHitRect,
  double railTop,
  double railBottom,
  double? placementSafeY,
  double railRight,
  double? railClearRight,
  double? railBelowClearRight,
  double? railBelowLeft,
  double? railBelowBottom,
});

/// Oversized deposit art edge, keyed by the deposit's logical footprint in
/// cells. The art is centered over the logical footprint so hit-testing and
/// overlay rects stay on authored grid coordinates.
double depositVisualSize(int footprint) => switch (footprint) {
  1 => 80,
  2 => 120,
  3 => 168,
  4 => 224,
  _ => throw ArgumentError.value(footprint),
};

/// Stable overlay/visual key derived from the deposit's authored geometry:
/// banded-grid resources key by footprint, not by list position.
String _depositKey(MiningDepositDefinition definition) =>
    '${definition.x}-${definition.y}-${definition.size}';

/// The on-screen rect of scene [cell], scroll and scale included, measured
/// through the [MiningGridMap.surfaceKey] given to the map; null until that
/// surface has laid out.
Rect? miningGridCellRect(GlobalKey surfaceKey, MiningGridCell cell) {
  final box = surfaceKey.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Rect.fromLTWH(
      cell.x * miningGridCellSize,
      cell.y * miningGridCellSize,
      miningGridCellSize,
      miningGridCellSize,
    ),
  );
}

class MiningGridMap extends StatefulWidget {
  const MiningGridMap({
    super.key,
    required this.view,
    required this.onCellTap,
    required this.impactSequence,
    this.impactEpoch = 0,
    this.onMiningImpact,
    required this.reducedMotion,
    this.viewportInsets = EdgeInsets.zero,
    this.upperHudHitRect,
    this.hudHitKeys = const [],
    this.dropBlockerHitKeys = const [],
    this.railTop = 0,
    this.railBottom = double.infinity,
    this.placementSafeY,
    this.railRight = 8,
    this.railClearRight,
    this.railBelowClearRight,
    this.railBelowLeft,
    this.railBelowBottom,
    this.bandLabelClearLeft,
    this.bandLabelClearRight,
    this.dragSource,
    this.mergeReward,
    this.resolveDragSource,
    this.visibleDragSession,
    this.hoveredCell,
    this.onDragStart,
    this.onDragEnd,
    this.onDragPointer,
    this.onGridDrop,
    this.onDragHover,
    this.dragHintListenable,
    this.onRigMove,
    this.findIdleRig,
    this.surfaceKey,
    this.scrim,
  });

  final MineSiteView view;
  final ValueChanged<MiningGridCell> onCellTap;
  final int impactSequence;

  /// Bumped by the shell on a background transition; invalidates transient
  /// strikes/beats without acting as a production impact.
  final int impactEpoch;
  final VoidCallback? onMiningImpact;
  final bool reducedMotion;

  /// Vertical scroll clearance around the map scene. The left value is also
  /// the compact depth rail's safe left edge; the right value is ignored
  /// because the map keeps the full viewport width so the full-width scene
  /// can scale down instead of shrinking under HUD columns.
  final EdgeInsets viewportInsets;

  /// Actionable upper-chrome bounds in the map's local coordinates. Chrome
  /// inside [viewportInsets.top] is already clear of the preferred frame; this
  /// rect is for a control such as portrait Back that reaches below it.
  final Rect? upperHudHitRect;

  /// Actionable HUD controls measured in place, including controls fully inside
  /// [viewportInsets.top]: deep scrolls can move placement centres underneath
  /// them even when the preferred frame starts below the top chrome.
  final List<GlobalKey> hudHitKeys;

  /// Controls that only block a drag release, such as Sell. They never move a
  /// depth-rail jump: [hudHitKeys] alone describes where jumps may land.
  final List<GlobalKey> dropBlockerHitKeys;

  /// Vertical span and right inset of the depth rail in the map's local
  /// coordinates, supplied by the screen so the rail stays between the cargo
  /// gauge and the Sell/bottom chrome.
  final double railTop;
  final double railBottom;

  /// Bottom edge of the lowest chrome a placement tap must clear. Portrait
  /// passes the Sell top; other layouts use the bottom viewport inset.
  final double? placementSafeY;
  final double railRight;

  /// Right edge available to a horizontal rail row in the map's local
  /// coordinates: the landscape Sell column's left edge, supplied by the
  /// screen. A compact row shrinks its gaps to fit between the safe left edge
  /// and this limit instead of reaching the Sell.
  final double? railClearRight;

  /// Right edge available to the below-grid fallback row: the Sell column's
  /// left edge, whichever chrome shares that strip. The portrait Sell column
  /// sits in it stacked above the map, so a row reaching under it would sell
  /// cargo on a rail tap. Defaults to [railClearRight] when unset.
  final double? railBelowClearRight;

  /// Left edge available to the below-grid fallback row. The strip is below
  /// the Back chrome, so it starts at the safe-area edge rather than the map
  /// content's wider left clearance.
  final double? railBelowLeft;

  /// Bottom edge available to the below-grid fallback row: the nearest bottom
  /// chrome that horizontally overlaps that row, such as the landscape
  /// toolbar. Defaults to the viewport edge for a strip with no such chrome.
  final double? railBelowBottom;

  /// Left edge of the Sell column in map-local coordinates, measured from the
  /// actual projected-value label (not the worst-case guard used by the rail).
  /// The heading placement intersects the actual Sell span with the scene.
  final double? bandLabelClearLeft;

  /// Right edge of the Sell column in map-local coordinates. Together with
  /// [bandLabelClearLeft] it lets a band heading choose the wider free span
  /// beside the Sell instead of shrinking into the narrow left strip.
  final double? bandLabelClearRight;

  /// The shell-owned drag session, read-only here. It decides whether the
  /// grid target transports a drop and which highlights are legal.
  final MiningRigDragSource? dragSource;

  /// The shell's one confirmed upgrade reward, mounted over its target cell.
  final MiningMergeReward? mergeReward;

  /// Resolves a payload's per-gesture token against the shell's synchronous
  /// owner, so a drop that completes before the shell repaints still belongs
  /// to its own gesture.
  final MiningRigDragSource? Function(Object session)? resolveDragSource;

  /// The shell's visible drag session: a forced cancellation hides the
  /// matching root-overlay ghost before its source pointer lifts.
  final ValueListenable<Object?>? visibleDragSession;

  /// Raw hovered cell owned by the screen; painted as the hovered outline.
  final MiningGridCell? hoveredCell;

  /// Claims a placed-rig long-press synchronously; false when busy/owned.
  final bool Function(MiningRigDragSource source)? onDragStart;

  /// Completion outside every target, for the shell's one dispatcher.
  final void Function(MiningRigDragSource source)? onDragEnd;

  /// Raw pointer of the live drag, for the clamped ghost label.
  final ValueChanged<Offset>? onDragPointer;

  /// A grid-target release, forwarded to the shell's explicit-source action.
  final void Function(MiningRigDragSource source, MiningGridCell cell)?
  onGridDrop;

  /// Raw hovered cell of the owner's drag, with the shell-resolved source so
  /// the screen keeps a pre-repaint hover; null clears it.
  final void Function(MiningRigDragSource? source, MiningGridCell? cell)?
  onDragHover;

  /// Live release copy for the landscape ghost label.
  final MiningRigDragHint? dragHintListenable;

  /// A legal direct move or merge chosen from the per-rig semantics actions.
  final void Function(
    MiningGridCell from,
    MiningGridCell to,
    MineSiteMoveAction intent,
  )?
  onRigMove;

  /// Each notification scrolls to the next idle rig, cycling in scene reading
  /// order. The screen's idle strip raises it; the map owns where it lands.
  final Listenable? findIdleRig;

  /// Key of the scene surface, supplied by an owner that needs a cell's
  /// on-screen rect through [miningGridCellRect]. The map makes its own when
  /// none is supplied.
  final GlobalKey? surfaceKey;

  /// Non-interactive shading the screen paints over the scene and under the
  /// depth rail, so edge gradients darken the cavern without dimming the jump
  /// buttons they sit beside.
  final Widget? scrim;

  @override
  State<MiningGridMap> createState() => _MiningGridMapState();
}

class _MiningGridMapState extends State<MiningGridMap> {
  final ScrollController _scrollController = ScrollController();
  final Map<MiningBand, GlobalKey> _railHitKeys = {
    for (final band in _depthRailBands) band: GlobalKey(),
  };

  /// Scene-local hit box of the scaled grid surface, used to map a drag
  /// pointer through the same FittedBox transform as a physical tap.
  final GlobalKey _ownSurfaceKey = GlobalKey();
  GlobalKey get _surfaceHitKey => widget.surfaceKey ?? _ownSurfaceKey;

  /// One claim per placed cell, referenced by its avatar payload. The claim
  /// mints the per-gesture binding from the recognizer's actual pointer.
  final Map<MiningGridCell, MiningRigDragClaim> _cellClaims = {};

  bool _framed = false;
  bool _initialFrameVisible = false;
  double _sceneScale = 1;
  double _sceneLeft = 0;
  MiningBand? _railJumpBand;
  int _railJumpSeq = 0;
  _JumpInputs? _jumpInputs;

  /// The idle rig the map last framed, so each find continues from there.
  MiningGridCell? _lastIdleFocus;

  /// The idle rig the strip just framed, ringed for a second so a tap whose
  /// target is already on screen still answers. Transient: a new strip tap,
  /// the timer or dispose ends it, and a rebuild never restarts it.
  MiningGridCell? _idleHighlight;
  int _idleHighlightSeq = 0;
  Timer? _idleHighlightTimer;
  final Map<MiningBand, FocusNode> _railFocusNodes = {
    for (final band in MiningBand.values) band: FocusNode(),
  };

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleDragScroll);
    widget.findIdleRig?.addListener(_focusNextIdleRig);
  }

  @override
  void didUpdateWidget(covariant MiningGridMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.findIdleRig != widget.findIdleRig) {
      oldWidget.findIdleRig?.removeListener(_focusNextIdleRig);
      widget.findIdleRig?.addListener(_focusNextIdleRig);
    }
    // A rig that vanished mid-drag unmounts its Draggable, which then never
    // reports the drag's end: release its claim here so a rig placed on that
    // cell later can still be dragged.
    for (final entry in _cellClaims.entries) {
      if (entry.value.binding != null && widget.view.rigAt(entry.key) == null) {
        entry.value.end();
      }
    }
  }

  @override
  void dispose() {
    widget.findIdleRig?.removeListener(_focusNextIdleRig);
    _idleHighlightTimer?.cancel();
    _scrollController.removeListener(_handleDragScroll);
    _scrollController.dispose();
    for (final node in _railFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// A moving grid invalidates the raw hover: the cell under the pointer is no
  /// longer the target the release hint described. This must not consult the
  /// painted source: a hover resolved synchronously before the owner repaint
  /// still belongs to a live drag.
  void _handleDragScroll() => widget.onDragHover?.call(null, null);

  MiningRigDragClaim _claimFor(MiningGridCell cell) =>
      _cellClaims.putIfAbsent(cell, MiningRigDragClaim.new);

  MiningRigDragSource? _resolve(Object session) =>
      widget.resolveDragSource?.call(session);

  /// Claims the shell session before the avatar exists, so a losing source in
  /// a same-frame race never builds a ghost or feeds the pointer notifier. The
  /// tier is read from the live view: the recognizer outlives builds.
  bool _claimCellDrag(MiningGridCell cell, MiningRigDragBinding binding) {
    final tier = widget.view.rigAt(cell)?.placement.tier;
    if (tier == null) return false;
    final source = MiningRigDragSource(
      session: binding.session,
      pointer: binding.pointer,
      tier: tier,
      siteId: widget.view.siteId,
      planetId: widget.view.planetId,
      cell: cell,
    );
    return widget.onDragStart?.call(source) ?? true;
  }

  void _endCellDrag(MiningGridCell cell) {
    final claim = _cellClaims[cell];
    if (claim == null) return;
    final binding = claim.binding;
    final source = binding == null ? null : _resolve(binding.session);
    claim.end();
    if (source != null) widget.onDragEnd?.call(source);
  }

  /// Resolves a global pointer to the visible grid cell beneath it, or null
  /// when it is clipped out, in the blank scene margin, or under measured
  /// HUD/rail chrome whose hit area may let the pointer fall through.
  MiningGridCell? _resolveGridCell(Offset globalPointer) {
    final surface = _surfaceHitKey.currentContext?.findRenderObject();
    final mapBox = context.findRenderObject();
    if (surface is! RenderBox ||
        !surface.hasSize ||
        mapBox is! RenderBox ||
        !mapBox.hasSize) {
      return null;
    }
    final mapPoint = mapBox.globalToLocal(globalPointer);
    if (!(Offset.zero & mapBox.size).contains(mapPoint)) return null;
    if (widget.upperHudHitRect?.contains(mapPoint) ?? false) return null;
    for (final rect in _measuredHitRects(widget.hudHitKeys, mapBox)) {
      if (rect.contains(mapPoint)) return null;
    }
    for (final rect in _measuredHitRects(widget.dropBlockerHitKeys, mapBox)) {
      if (rect.contains(mapPoint)) return null;
    }
    for (final rect in _measuredHitRects(_railHitKeys.values, mapBox)) {
      if (rect.contains(mapPoint)) return null;
    }
    final local = surface.globalToLocal(globalPointer);
    // Bounds before integer conversion so a point just outside the scene
    // cannot truncate into an authored edge cell.
    if (local.dx < 0 ||
        local.dy < 0 ||
        local.dx >= miningGridSceneWidth ||
        local.dy >= miningGridSceneHeight) {
      return null;
    }
    return MiningGridCell(
      local.dx ~/ miningGridCellSize,
      local.dy ~/ miningGridCellSize,
    );
  }

  void _updateGridHover(Offset globalPointer, MiningRigDragSource source) {
    widget.onDragHover?.call(source, _resolveGridCell(globalPointer));
  }

  void _acceptGridDrop(MiningRigDragBinding binding, Offset globalPointer) {
    final source = _resolve(binding.session);
    if (source == null) return;
    final cell = _resolveGridCell(globalPointer);
    if (cell == null) {
      // Chrome/clipping is an outside release: the shell's one finalizer
      // rejects once, and the draggable's own completion stays silent.
      widget.onDragEnd?.call(source);
      return;
    }
    widget.onGridDrop?.call(source, cell);
  }

  MiningBand _bandOf(MineSiteDepositView deposit) =>
      bandForDeposit(deposit.definition);

  Iterable<MineSiteDepositView> _depositsIn(MiningBand band) =>
      widget.view.deposits.where((deposit) => _bandOf(deposit) == band);

  // Footprint equals band index + 1, so the open-depth count is the one band
  // predicate shared with the grid evaluator and decoder.
  bool _isBandOpen(MiningBand band) => band.footprint <= widget.view.openBands;

  /// Highest open band.
  MiningBand _highestOpenBand() {
    for (final band in MiningBand.values.reversed) {
      if (_depositsIn(band).isNotEmpty && _isBandOpen(band)) return band;
    }
    return MiningBand.values.first;
  }

  /// Deepest unique-perimeter row in [band]. This authored geometry stays
  /// fixed while rig selection or occupancy changes, so jump targets do not
  /// move underneath the pointer during a mutation.
  int _bottomPlacementRow(MiningBand band) {
    var row = 0;
    for (final deposit in _depositsIn(band)) {
      for (final cell
          in widget.view.definition.perimeterCellsByDeposit[deposit
              .definition]!) {
        row = math.max(row, cell.y);
      }
    }
    return row;
  }

  Rect? _rectInMap(GlobalKey key, RenderBox mapBox) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final topLeft = mapBox.globalToLocal(box.localToGlobal(Offset.zero));
    final bottomRight = mapBox.globalToLocal(
      box.localToGlobal(Offset(box.size.width, box.size.height)),
    );
    return Rect.fromPoints(topLeft, bottomRight);
  }

  Iterable<Rect> _measuredHitRects(
    Iterable<GlobalKey> keys,
    RenderBox mapBox,
  ) sync* {
    for (final key in keys) {
      final rect = _rectInMap(key, mapBox);
      if (rect != null) yield rect;
    }
  }

  /// One scroll path for the once-per-entry frame and every rail tap. The
  /// preferred target is the scale-aware row offset `labelRow * 56 * scale`
  /// in scroll-content coordinates, where `scale` is the uniform
  /// `min(1, width / (miningGridWidth * 56))` scene fit. Because the
  /// scrollable child already starts after the top padding, that target
  /// places the label at viewportInsets.top rather than screen y=0. When that
  /// leaves an open band's deepest placement row in the bottom HUD clearance,
  /// scroll farther until that row clears it; on a short viewport the label
  /// may leave the top clearance, but a visible placement tap cannot sell. A
  /// locked band has no deployable row to rescue, so it keeps the label and
  /// its depth-band copy at the preferred frame. Open-band targets then prefer
  /// the nearest clamped scroll offset whose placement centres clear the upper
  /// chrome and the actual depth-rail target rectangles. Bottom clearance and
  /// rows visible in that frame are hard constraints: when no rail-clear
  /// offset satisfies them, the jump prefers the bottom-safe offset whose
  /// framed centres still clear the actionable upper chrome (Back, HUD,
  /// drop-blockers) — a rail-covered centre is acceptable at that one offset
  /// because the cell stays reachable at another — and only when even that is
  /// impossible keeps the bottom-safe frame instead of hiding a placement row
  /// or putting a placement tap on Sell.
  void _scrollToBand(MiningBand band, {required bool animate}) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final maxTarget = math.max(0.0, position.maxScrollExtent);
    final cellSize = miningGridCellSize * _sceneScale;
    final labelTarget = band.labelRow * cellSize;
    final bottomClearY =
        position.viewportDimension - widget.viewportInsets.bottom;
    final open = _isBandOpen(band);
    var placementBottomTarget = double.negativeInfinity;
    var placementCenterTarget = double.negativeInfinity;
    var target = labelTarget;
    if (open) {
      final bottomRow = _bottomPlacementRow(band);
      placementBottomTarget =
          widget.viewportInsets.top + (bottomRow + 1) * cellSize - bottomClearY;
      placementCenterTarget =
          widget.viewportInsets.top +
          (bottomRow + .5) * cellSize -
          (widget.placementSafeY ?? bottomClearY);
      target = math.max(labelTarget, placementBottomTarget);
    }
    final mapBox = context.findRenderObject();
    final railRects = mapBox is RenderBox && mapBox.hasSize
        ? _measuredHitRects(_railHitKeys.values, mapBox).toList()
        : const <Rect>[];
    final chromeRects = [
      if (widget.upperHudHitRect != null) widget.upperHudHitRect!,
      if (mapBox is RenderBox && mapBox.hasSize)
        ..._measuredHitRects(widget.hudHitKeys, mapBox),
    ];
    final hitRects = [...chromeRects, ...railRects];
    if (open && hitRects.isNotEmpty) {
      final centers = <Offset>[];
      for (final deposit in _depositsIn(band)) {
        for (final cell
            in widget.view.definition.perimeterCellsByDeposit[deposit
                .definition]!) {
          centers.add(
            Offset(
              _sceneLeft + (cell.x + .5) * cellSize,
              widget.viewportInsets.top + (cell.y + .5) * cellSize,
            ),
          );
        }
      }
      final collisions = <({double start, double end})>[];
      final chromeCollisions = <({double start, double end})>[];
      for (final center in centers) {
        void addCollisions(Iterable<Rect> rects, {required bool chrome}) {
          for (final hitRect in rects) {
            if (center.dx < hitRect.left || center.dx >= hitRect.right) {
              continue;
            }
            final collision = (
              start: center.dy - hitRect.bottom,
              end: center.dy - hitRect.top + 1,
            );
            collisions.add(collision);
            if (chrome) chromeCollisions.add(collision);
          }
        }

        addCollisions(chromeRects, chrome: true);
        addCollisions(railRects, chrome: false);
      }
      bool clearsCollisions(double value) => collisions.every(
        (collision) => value <= collision.start || value >= collision.end,
      );
      bool clearsChromeCollisions(double value) => chromeCollisions.every(
        (collision) => value <= collision.start || value >= collision.end,
      );
      final preferredTarget = target;
      final preferredFrameTarget = preferredTarget
          .clamp(0.0, maxTarget)
          .toDouble();
      const tolerance = 0.001;
      final visibleCenterDys = <double>[
        for (final center in centers)
          if ((center.dy - preferredFrameTarget) >= -tolerance &&
              (center.dy - preferredFrameTarget) <=
                  position.viewportDimension + tolerance)
            center.dy,
      ];
      bool keepsPlacementFrame(double value) {
        if (value + tolerance < placementCenterTarget) return false;
        return visibleCenterDys.every((centerDy) {
          final y = centerDy - value;
          return y >= -tolerance && y <= position.viewportDimension + tolerance;
        });
      }

      final candidates =
          <double>{
                0,
                maxTarget,
                preferredTarget,
                for (final collision in collisions) ...[
                  collision.start,
                  collision.end,
                ],
              }
              .map((value) => value.clamp(0.0, maxTarget).toDouble())
              .where(
                (value) =>
                    clearsCollisions(value) && keepsPlacementFrame(value),
              )
              .toList()
            ..sort();
      if (candidates.isNotEmpty) {
        target = candidates.reduce(
          (best, value) =>
              (value - preferredFrameTarget).abs() <=
                  (best - preferredFrameTarget).abs()
              ? value
              : best,
        );
      } else {
        // No collision-free offset can keep the bottom-safe rows visible.
        // The rail is reachable at another offset, so prefer the candidate
        // that still keeps every framed cell centre clear of the actionable
        // upper chrome (Back, HUD, drop-blockers) over restoring a frame
        // that parks a placement tap on Back; only when even that is
        // impossible does the jump preserve the bottom-safe frame and let
        // the player scroll manually around any remaining chrome overlap.
        final chromeClearCandidates =
            <double>{
                  0,
                  maxTarget,
                  preferredTarget,
                  for (final collision in collisions) ...[
                    collision.start,
                    collision.end,
                  ],
                }
                .map((value) => value.clamp(0.0, maxTarget).toDouble())
                .where(
                  (value) =>
                      clearsChromeCollisions(value) &&
                      keepsPlacementFrame(value),
                )
                .toList();
        if (chromeClearCandidates.isNotEmpty) {
          target = chromeClearCandidates.reduce(
            (best, value) =>
                (value - preferredFrameTarget).abs() <=
                    (best - preferredFrameTarget).abs()
                ? value
                : best,
          );
        } else {
          target = preferredFrameTarget;
        }
      }
    }
    final clampedTarget = target.clamp(0.0, maxTarget).toDouble();
    if (animate && !widget.reducedMotion) {
      // Track the in-flight jump so a mid-animation viewport change can
      // re-target the band's new offset; completion or a canceled jump
      // clears it, so an idle map never reframes on its own.
      _railJumpBand = band;
      final seq = ++_railJumpSeq;
      _scrollController
          .animateTo(
            clampedTarget,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (seq == _railJumpSeq) _railJumpBand = null;
          });
    } else {
      _scrollController.jumpTo(clampedTarget);
    }
  }

  /// Scroll offset that preserves the old viewport centre across a layout
  /// change. Edge-pinned positions stay pinned instead: their centre includes
  /// content the player was not necessarily looking at, while the edge itself
  /// is the meaningful anchor (for example a locked band label at row zero).
  double? _resizeScrollTarget(_JumpInputs previousInputs, _JumpInputs inputs) {
    if (!_scrollController.hasClients) return null;
    final position = _scrollController.position;
    final scale = math.min(1.0, inputs.size.width / miningGridSceneWidth);
    final contentHeight =
        inputs.viewportInsets.top +
        miningGridSceneHeight * scale +
        inputs.viewportInsets.bottom;
    final maxTarget = math.max(0.0, contentHeight - inputs.size.height);
    const tolerance = 0.001;
    if (position.pixels <= position.minScrollExtent + tolerance) return 0;
    if (position.pixels >= position.maxScrollExtent - tolerance) {
      return maxTarget;
    }
    final previousScale = math.min(
      1.0,
      previousInputs.size.width / miningGridSceneWidth,
    );
    final focalSceneY =
        (position.pixels +
            previousInputs.size.height / 2 -
            previousInputs.viewportInsets.top) /
        previousScale;
    return (focalSceneY * scale +
            inputs.viewportInsets.top -
            inputs.size.height / 2)
        .clamp(0.0, maxTarget)
        .toDouble();
  }

  /// Re-targets an in-flight rail jump after a layout change: the band's
  /// scale-aware offset moved, so the stale animation target would land the
  /// label off-screen. Re-animating re-arms tracking, so a multi-frame
  /// resize keeps chasing the moving target until the jump finishes.
  void _retargetPendingJump() {
    final band = _railJumpBand;
    if (band == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _railJumpBand == band) {
        _scrollToBand(band, animate: true);
      }
    });
  }

  /// Idle rig cells in scene reading order (top to bottom, then left to
  /// right): the order the idle strip cycles through.
  List<MiningGridCell> _idleCells() => [
    for (final rig in widget.view.rigs)
      if (rig.isIdle) rig.placement.cell,
  ]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));

  /// Frames the next idle rig after the one framed last, wrapping around.
  void _focusNextIdleRig() {
    final idle = _idleCells();
    if (idle.isEmpty || !_scrollController.hasClients) return;
    final last = _lastIdleFocus;
    final next = last == null
        ? idle.first
        : idle.firstWhere(
            (cell) => cell.y > last.y || (cell.y == last.y && cell.x > last.x),
            orElse: () => idle.first,
          );
    // Ring the rig once the map has settled on it; a newer tap supersedes.
    final seq = ++_idleHighlightSeq;
    _idleHighlightTimer?.cancel();
    if (_idleHighlight != null) setState(() => _idleHighlight = null);
    _scrollToCell(next, animate: true, keepIfClear: true).then((_) {
      if (!mounted || seq != _idleHighlightSeq) return;
      setState(() => _idleHighlight = next);
      _idleHighlightTimer = Timer(_idleRigHighlightDuration, () {
        if (mounted) setState(() => _idleHighlight = null);
      });
    });
  }

  /// Scrolls so [cell] sits fully inside the band between the top HUD and the
  /// bottom chrome (the dock, Sell, and Build clearance in the bottom inset),
  /// centred where possible and never under a measured HUD, Sell or depth-rail
  /// control. The rail owns the right edge, so a right-column cell lands in
  /// the strip reserved below it. A drag never auto-scrolls the map, so
  /// [alsoShowRows] lists scene rows (best first) that should stay fully below
  /// the top HUD together with [cell]: the first one that fits the same clear
  /// band is framed with [cell], and a [cell] alone is framed when none does.
  /// With [keepIfClear] a map that already shows [cell] clear stays put.
  /// Presentation only: nothing is persisted.
  Future<void> _scrollToCell(
    MiningGridCell cell, {
    required bool animate,
    List<int> alsoShowRows = const [],
    bool keepIfClear = false,
  }) {
    _lastIdleFocus = cell;
    final target =
        alsoShowRows
            .map((row) => _cellFrame(cell, alsoShowRow: row))
            .nonNulls
            .firstOrNull ??
        _cellFrame(cell, keepIfClear: keepIfClear)!;
    if (animate && !widget.reducedMotion) {
      return _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    _scrollController.jumpTo(target);
    return SynchronousFuture<void>(null);
  }

  /// The scroll offset that frames [cell], or null when [alsoShowRow] cannot be
  /// framed with it. With [alsoShowRow], the pair is centred as one window and
  /// the row stays fully below the top HUD. With [keepIfClear], the current
  /// offset is the frame when it already shows [cell] clear of every control.
  double? _cellFrame(
    MiningGridCell cell, {
    int? alsoShowRow,
    bool keepIfClear = false,
  }) {
    final position = _scrollController.position;
    final maxTarget = math.max(0.0, position.maxScrollExtent);
    final cellSize = miningGridCellSize * _sceneScale;
    final insets = widget.viewportInsets;
    final clearBottom = position.viewportDimension - insets.bottom;
    // The cell's top in viewport space at scroll 0.
    final cellTop = insets.top + cell.y * cellSize;
    var centered = cellTop + cellSize / 2 - (insets.top + clearBottom) / 2;
    final lowest = math.max(0.0, cellTop + cellSize - clearBottom);
    var highest = math.min(maxTarget, cellTop - insets.top);
    if (alsoShowRow != null) {
      final rowTop = insets.top + alsoShowRow * cellSize;
      if (cellTop + cellSize - rowTop > clearBottom - insets.top) return null;
      centered = (rowTop + cellTop + cellSize - insets.top - clearBottom) / 2;
      highest = math.min(highest, rowTop - insets.top);
    }
    final left = _sceneLeft + cell.x * cellSize;
    final centerX = left + cellSize / 2;
    final mapBox = context.findRenderObject();
    final hitRects = [
      if (widget.upperHudHitRect != null) widget.upperHudHitRect!,
      if (mapBox is RenderBox && mapBox.hasSize) ...[
        ..._measuredHitRects(widget.hudHitKeys, mapBox),
        ..._measuredHitRects(widget.dropBlockerHitKeys, mapBox),
      ],
    ];
    final railRects = mapBox is RenderBox && mapBox.hasSize
        ? _measuredHitRects(_railHitKeys.values, mapBox)
        : const <Rect>[];
    // Scroll values that would park the cell under a control. The rail only
    // blocks the cell it covers the centre of, as in [_scrollToBand].
    final blocked = <({double start, double end})>[
      for (final rect in hitRects)
        if (left < rect.right && left + cellSize > rect.left)
          (start: cellTop - rect.bottom, end: cellTop + cellSize - rect.top),
      for (final rect in railRects)
        if (rect.left <= centerX && centerX < rect.right)
          (start: cellTop - rect.bottom, end: cellTop + cellSize - rect.top),
    ];
    bool allowed(double value) =>
        value >= lowest &&
        value <= highest &&
        blocked.every((range) => value <= range.start || value >= range.end);
    if (keepIfClear && allowed(position.pixels)) return position.pixels;
    final candidates = <double>{
      centered,
      lowest,
      highest,
      for (final range in blocked) ...[range.start, range.end],
    }.map((value) => value.clamp(0.0, maxTarget).toDouble()).where(allowed);
    if (candidates.isEmpty) {
      return alsoShowRow == null
          ? centered.clamp(0.0, maxTarget).toDouble()
          : null;
    }
    return candidates.reduce(
      (best, value) =>
          (value - centered).abs() < (best - centered).abs() ? value : best,
    );
  }

  /// Scene rows the opening frame keeps below the top HUD beside the first
  /// idle rig, best first: the open Motherlode's top row, then its lowest
  /// placement row, the nearest drop target for a rig idling below it.
  List<int> _motherlodeRows() {
    final deposits = _depositsIn(MiningBand.motherlode);
    if (!_isBandOpen(MiningBand.motherlode) || deposits.isEmpty) {
      return const [];
    }
    return [
      deposits.first.definition.y,
      _bottomPlacementRow(MiningBand.motherlode),
    ];
  }

  /// Frames the site once, after the scroll view has laid out: the first idle
  /// rig when any rig idles, so it never hides under the bottom controls (with
  /// the open Motherlode's drop target when both fit one screen), and the
  /// highest open band otherwise. Depth-band progress and one-second
  /// refreshes rebuild the view behind the same key and never move the scroll
  /// position.
  void _scheduleInitialFrame() {
    if (_framed) return;
    _framed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final idle = _idleCells();
      if (idle.isEmpty) {
        _scrollToBand(_highestOpenBand(), animate: false);
      } else {
        unawaited(
          _scrollToCell(
            idle.first,
            animate: false,
            alsoShowRows: _motherlodeRows(),
          ),
        );
      }
      if (!_initialFrameVisible) {
        setState(() => _initialFrameVisible = true);
      }
    });
  }

  Widget _objectLayer() {
    final view = widget.view;
    final frames = MiningVisuals.depositFramesFor(view.siteId);
    if (frames != null) {
      return AnimatedMiningGridVisualLayer(
        key: Key(
          '${MiningVisuals.siteKeyPrefix(view.siteId)}-grid-visual-layer',
        ),
        view: view,
        frames: frames,
        impactSequence: widget.impactSequence,
        impactEpoch: widget.impactEpoch,
        onMiningImpact: widget.onMiningImpact,
        reducedMotion: widget.reducedMotion,
        cellSize: miningGridCellSize,
      );
    }
    return _StaticMiningGridVisualLayer(
      key: const Key('static-mining-grid-visual-layer'),
      view: view,
      cellSize: miningGridCellSize,
    );
  }

  /// Full-bleed repeating cavern behind the scroll view, so landscape,
  /// tablet margins and vertical scroll padding never expose flat side bars.
  Widget _background() {
    return Image.asset(
      widget.view.definition.cavernAsset,
      key: const Key('mining-grid-background'),
      fit: BoxFit.none,
      alignment: Alignment.topLeft,
      repeat: ImageRepeat.repeat,
      errorBuilder: (context, error, stackTrace) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF1D2B3D), Color(0xFF0B1420)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Center(
          child: Icon(Icons.terrain_rounded, color: Colors.white24, size: 48),
        ),
      ),
    );
  }

  /// One static gold halo behind the object layer for every site. Reduced
  /// motion removes it; the rail then jumps instead of animating.
  Iterable<Widget> _motherlodeHalo() sync* {
    if (widget.reducedMotion) return;
    for (final deposit in widget.view.deposits) {
      final definition = deposit.definition;
      if (definition.size != MiningBand.motherlode.footprint) continue;
      final size = depositVisualSize(definition.size) * 1.45;
      yield Positioned(
        key: const Key('mining-motherlode-halo'),
        left:
            (definition.x + definition.size / 2) * miningGridCellSize -
            size / 2,
        top:
            (definition.y + definition.size / 2) * miningGridCellSize -
            size / 2,
        width: size,
        height: size,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  _upgradeGold.withValues(alpha: .34),
                  _upgradeGold.withValues(alpha: .12),
                  _upgradeGold.withValues(alpha: 0),
                ],
                stops: const [0, .55, 1],
              ),
            ),
          ),
        ),
      );
    }
  }

  /// Shade over each locked band's rows below its heading, so closed depth
  /// reads as unavailable while the heading keeps its unlock rule legible.
  Iterable<Widget> _lockedBandDim() sync* {
    for (final band in MiningBand.values) {
      if (_isBandOpen(band)) continue;
      final top = (band.labelRow + 1) * miningGridCellSize;
      yield Positioned(
        key: Key('mining-band-dim-${band.name}'),
        left: 0,
        top: top,
        width: miningGridSceneWidth,
        height: _bandBottom(band) - top,
        child: const IgnorePointer(
          child: ColoredBox(color: Color.fromRGBO(6, 10, 16, .5)),
        ),
      );
    }
  }

  /// Scene y where [band]'s rows end: the next heading down the scene, or the
  /// grid bottom.
  double _bandBottom(MiningBand band) {
    final next = _depthRailBands.indexOf(band) + 1;
    return next < _depthRailBands.length
        ? _depthRailBands[next].labelRow * miningGridCellSize
        : miningGridSceneHeight;
  }

  /// Non-interactive band label and locked-band depth chip on the empty
  /// gutter rows 0/7/13/18.
  Iterable<Widget> _bandLabels(
    double viewportHeight,
    _RailGeometry rail,
  ) sync* {
    for (final band in MiningBand.values) {
      final open = _isBandOpen(band);
      yield Positioned(
        key: Key('mining-band-label-${band.name}'),
        left: 0,
        top: band.labelRow * miningGridCellSize,
        width: miningGridSceneWidth,
        height: miningGridCellSize,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color.fromRGBO(6, 10, 16, .58),
                border: Border.symmetric(
                  horizontal: BorderSide(
                    color: Colors.white.withValues(alpha: .12),
                  ),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: AnimatedBuilder(
                  animation: _scrollController,
                  // The heading row is inside the scroll content, so its
                  // screen row changes under the fixed Sell column. Reserve
                  // only the Sell's span and use the wider free area beside
                  // it, so a longer yield/cap label stays full size.
                  builder: (context, child) => Padding(
                    padding: _bandLabelInsets(band, viewportHeight, rail),
                    child: child,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _bandYieldLabel(band),
                          style: const TextStyle(
                            color: MiningTheme.primaryText,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            // Orbitron has no middle dot; keep the separator
                            // in the body face instead of a platform
                            // fallback.
                            fontFamilyFallback: ['IBM Plex Mono'],
                          ),
                        ),
                        if (!open) ...[
                          const SizedBox(height: 4),
                          Text(
                            widget.view.bandLockMessage(band),
                            key: Key('mining-band-lock-${band.name}'),
                            style: const TextStyle(
                              color: MiningTheme.warning,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              // Same missing middle dot as the heading.
                              fontFamilyFallback: ['IBM Plex Mono'],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
  }

  /// Scene-space horizontal insets for a band heading whose screen row
  /// overlaps the bottom chrome band (where the Sell column lives) or the
  /// depth rail. The row keeps its full dark background; only its text content
  /// moves into the wider free span beside the actual Sell column and the
  /// rail, so the heading stays as large as that span allows instead of
  /// shrinking into the narrow left strip.
  EdgeInsets _bandLabelInsets(
    MiningBand band,
    double viewportHeight,
    _RailGeometry rail,
  ) {
    final base = _sellClearInsets(band, viewportHeight);
    if (!_scrollController.hasClients) return base;
    final scale = _sceneScale;
    final rowTop =
        widget.viewportInsets.top -
        _scrollController.position.pixels +
        band.labelRow * miningGridCellSize * scale;
    final rowBottom = rowTop + miningGridCellSize * scale;
    if (rowBottom <= rail.top || rowTop >= rail.top + rail.height) return base;
    final sceneRight = _sceneLeft + miningGridSceneWidth * scale;
    final railRight = rail.left + rail.width;
    final sell = _sellSpanBesideHeading(band, viewportHeight);
    if (sell != null && rail.left < sceneRight && railRight > _sceneLeft) {
      // The Sell column and the rail both cover this row. Layering their
      // one-sided reservations can leave no text width, so take the widest
      // span the two leave free and pad only against what borders it.
      final obstacles = [
        (left: sell.left, right: sell.right, pad: 2.0),
        (left: rail.left, right: railRight, pad: 4.0),
        // Sentinel so the span after the last obstacle is considered too.
        (left: sceneRight, right: sceneRight, pad: 0.0),
      ]..sort((a, b) => a.left.compareTo(b.left));
      var cursor = _sceneLeft;
      var cursorPad = 0.0;
      var best = (left: cursor, right: cursor, leftPad: 0.0, rightPad: 0.0);
      var bestWidth = double.negativeInfinity;
      for (final obstacle in obstacles) {
        final right = math.min(obstacle.left, sceneRight);
        if (right - cursor > bestWidth) {
          bestWidth = right - cursor;
          best = (
            left: cursor,
            right: right,
            leftPad: cursorPad,
            rightPad: obstacle.pad,
          );
        }
        if (obstacle.right > cursor) {
          cursor = obstacle.right;
          cursorPad = obstacle.pad;
        }
      }
      return EdgeInsets.only(
        left: (best.left - _sceneLeft) / scale + best.leftPad,
        right: (sceneRight - best.right) / scale + best.rightPad,
      );
    }
    // A heading row beside the depth rail keeps its text on the wider free
    // side of it: left of the right-edge column, right of a compact row that
    // starts at the left edge.
    if (sceneRight - railRight > rail.left - _sceneLeft) {
      final reserve = (railRight - _sceneLeft) / scale + 4;
      if (reserve <= base.left) return base;
      return EdgeInsets.only(left: reserve, right: base.right);
    }
    final reserve = (sceneRight - rail.left) / scale + 4;
    if (reserve <= base.right) return base;
    return EdgeInsets.only(left: base.left, right: reserve);
  }

  EdgeInsets _sellClearInsets(MiningBand band, double viewportHeight) {
    final sell = _sellSpanBesideHeading(band, viewportHeight);
    if (sell == null) return const EdgeInsets.symmetric(horizontal: 10);
    final scale = _sceneScale;
    final sceneRight = _sceneLeft + miningGridSceneWidth * scale;
    final leftFree = sell.left - _sceneLeft;
    final rightFree = sceneRight - sell.right;
    if (rightFree >= leftFree) {
      return EdgeInsets.only(left: (sell.right - _sceneLeft) / scale + 2);
    }
    return EdgeInsets.only(right: (sceneRight - sell.left) / scale + 2);
  }

  /// The Sell column's screen-x span inside the scene when [band]'s heading
  /// row reaches the bottom chrome band, else null. A Sell entirely outside
  /// the scene (wide desktop, or a very narrow phone) leaves the heading the
  /// whole scene.
  ({double left, double right})? _sellSpanBesideHeading(
    MiningBand band,
    double viewportHeight,
  ) {
    final sellLeft = widget.bandLabelClearLeft;
    final sellRight = widget.bandLabelClearRight;
    if (sellLeft == null ||
        sellRight == null ||
        !_scrollController.hasClients) {
      return null;
    }
    final scale = _sceneScale;
    if (scale <= 0) return null;
    final rowTop =
        widget.viewportInsets.top -
        _scrollController.position.pixels +
        band.labelRow * miningGridCellSize * scale;
    final rowBottom = rowTop + miningGridCellSize * scale;
    if (rowBottom <= viewportHeight - widget.viewportInsets.bottom) {
      return null;
    }
    final sceneRight = _sceneLeft + miningGridSceneWidth * scale;
    final left = math.max(sellLeft, _sceneLeft);
    final right = math.min(sellRight, sceneRight);
    return left < right ? (left: left, right: right) : null;
  }

  /// Four depth-rail targets on the viewport's right edge, or below the grid
  /// when the HUD-clear band cannot hold the compact row. The column is sized
  /// to its buttons so the rest of the rail region is pointer transparent,
  /// and each target keeps a full 44dp hit region.
  /// Map-local geometry of the four depth-rail targets. The deposit chrome
  /// uses the same bounds for its corner choice, so a landscape map with a
  /// narrower cavern cannot be mistaken for the full screen width.
  _RailGeometry _railGeometry(double viewportHeight, double viewportWidth) {
    final top = widget.railTop.clamp(0.0, viewportHeight);
    final requestedBottom = widget.railBottom.isFinite
        ? widget.railBottom
        : viewportHeight;
    final bottom = requestedBottom.clamp(top, viewportHeight);
    final height = bottom - top;
    final railLeft = viewportWidth - widget.railRight - _depthRailTargetSize;
    final sceneRight = (viewportWidth + miningGridSceneWidth * _sceneScale) / 2;
    final cellSize = miningGridCellSize * _sceneScale;
    final sceneBottom = math.min(
      widget.viewportInsets.top + miningGridSceneHeight * _sceneScale,
      viewportHeight - widget.viewportInsets.bottom,
    );
    final bottomRowReserve = railLeft < sceneRight
        ? math.max(cellSize, bottom - (sceneBottom - cellSize / 2))
        : 0.0;
    final targetHeight = math.max(0.0, height - bottomRowReserve);
    // One column on the right edge whenever four targets fit above the
    // reserved bottom row: full 44dp targets with spreading gaps when roomy,
    // shrinking toward the 36dp floor on a short portrait screen. Only below
    // that floor does the compact row fallback below take over.
    final vertical = targetHeight >= 4 * _depthRailMinTargetHeight;
    final targetExtent = vertical
        ? (targetHeight / 4).clamp(
            _depthRailMinTargetHeight,
            _depthRailTargetSize,
          )
        : _depthRailTargetSize;
    final clearRight =
        widget.railClearRight ?? viewportWidth - widget.railRight;
    final rowSpace = math.max(0.0, clearRight - widget.viewportInsets.left);
    final gap = vertical
        ? ((targetHeight - 4 * _depthRailTargetSize) / 3).clamp(0.0, 16.0)
        : ((rowSpace - 4 * _depthRailTargetSize) / 3).clamp(0.0, 8.0);
    final railWidth = vertical
        ? _depthRailTargetSize
        : 4 * _depthRailTargetSize + 3 * gap;
    final railHeight = vertical
        ? 4 * targetExtent + 3 * gap
        : _depthRailTargetSize;
    final stripClearRight =
        widget.railBelowClearRight ??
        widget.railClearRight ??
        viewportWidth - widget.railRight;
    final belowTop = math.max(top, sceneBottom);
    var belowLeft = widget.railBelowLeft ?? widget.viewportInsets.left;
    final upperHud = widget.upperHudHitRect;
    if (upperHud != null &&
        belowTop < upperHud.bottom &&
        belowTop + _depthRailTargetSize > upperHud.top &&
        belowLeft < upperHud.right) {
      belowLeft = upperHud.right;
    }
    final stripRowSpace = math.max(0.0, stripClearRight - belowLeft);
    final belowGap = ((stripRowSpace - 4 * _depthRailTargetSize) / 3).clamp(
      0.0,
      8.0,
    );
    final belowRailWidth = 4 * _depthRailTargetSize + 3 * belowGap;
    final belowStripFits =
        sceneBottom + _depthRailTargetSize <=
            (widget.railBelowBottom ?? viewportHeight) &&
        stripRowSpace >= 4 * _depthRailTargetSize;
    final belowScene = !vertical && belowStripFits;
    final left = belowScene
        ? belowLeft
        : vertical
        ? viewportWidth - widget.railRight - railWidth
        : clearRight - railWidth;
    final railTop = belowScene ? belowTop : top;
    final railHeightFinal = belowScene ? _depthRailTargetSize : railHeight;
    final spacing = belowScene ? belowGap : gap;
    final targets = <({MiningBand band, Rect rect, Rect marker})>[];
    for (final (index, band) in _depthRailBands.indexed) {
      final rect = belowScene || !vertical
          ? Rect.fromLTWH(
              left + index * (_depthRailTargetSize + spacing),
              railTop,
              _depthRailTargetSize,
              _depthRailTargetSize,
            )
          : Rect.fromLTWH(
              left,
              railTop + index * (targetExtent + spacing),
              _depthRailTargetSize,
              targetExtent,
            );
      targets.add((
        band: band,
        rect: rect,
        marker: Rect.fromCenter(
          center: rect.center,
          width: _depthRailMarkerSize,
          height: _depthRailMarkerSize,
        ),
      ));
    }
    return (
      left: left,
      top: railTop,
      width: belowScene ? belowRailWidth : railWidth,
      height: railHeightFinal,
      targets: targets,
    );
  }

  Widget _depthRail(_RailGeometry geometry) {
    return Positioned(
      key: const Key('mining-depth-rail'),
      top: geometry.top,
      left: geometry.left,
      width: geometry.width,
      height: geometry.height,
      child: Stack(
        children: [
          for (final target in geometry.targets)
            Positioned(
              left: target.rect.left - geometry.left,
              top: target.rect.top - geometry.top,
              child: _depthRailButton(target.band, target.rect.height),
            ),
        ],
      ),
    );
  }

  Widget _depthRailButton(MiningBand band, double height) {
    final open = _isBandOpen(band);
    final label = open
        ? 'Jump to ${band.label} band'
        : 'Jump to ${band.label} band. ${widget.view.bandLockMessage(band)}';
    return Semantics(
      key: Key('mining-depth-rail-${band.name}'),
      container: true,
      button: true,
      enabled: true,
      label: label,
      onTap: () => _scrollToBand(band, animate: true),
      excludeSemantics: true,
      child: SizedBox(
        key: _railHitKeys[band],
        width: _depthRailTargetSize,
        height: height,
        // One focus stop per band: the IconButton owns traversal, the built-in
        // focus highlight, and Enter/Space activation.
        child: IconButton(
          key: Key('mining-depth-rail-button-${band.name}'),
          focusNode: _railFocusNodes[band],
          padding: EdgeInsets.zero,
          iconSize: 20,
          onPressed: () => _scrollToBand(band, animate: true),
          icon: _depthRailMarker(band, open),
        ),
      ),
    );
  }

  /// One distinguishable marker per band; the Motherlode keeps its sparkle,
  /// the other three use the mockup's compact letter badges. The dark disc
  /// keeps every marker legible over the full-bleed cavern.
  Widget _depthRailMarker(MiningBand band, bool open) {
    final color = !open
        ? Colors.white70
        : band == MiningBand.motherlode
        ? _upgradeGold
        : MiningTheme.accent;
    final key = Key('mining-depth-marker-${band.name}');
    return Container(
      key: Key('mining-depth-disc-${band.name}'),
      width: _depthRailMarkerSize,
      height: _depthRailMarkerSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xCC060A10),
        border: Border.all(color: color.withValues(alpha: open ? .8 : .35)),
      ),
      child: band == MiningBand.motherlode
          ? Icon(Icons.auto_awesome, key: key, size: 16, color: color)
          : Text(
              band.name[0].toUpperCase(),
              key: key,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final insets = widget.viewportInsets;
    final movingFrom = view.movingFrom;
    final movingCells = movingFrom == null
        ? const <MiningGridCell>{}
        : view.movableCellsFor(movingFrom);
    final hovered = widget.hoveredCell;
    // Only a legal destination shows the hovered outline.
    final legalHovered =
        hovered != null &&
            (movingFrom != null
                ? movingCells.contains(hovered) ||
                      view.upgradeableCells.contains(hovered)
                : view.deployableCells.contains(hovered) ||
                      view.upgradeableCells.contains(hovered))
        ? hovered
        : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scrollBehavior = ScrollConfiguration.of(context);
        _sceneScale = math.min(
          1.0,
          constraints.maxWidth / miningGridSceneWidth,
        );
        _sceneLeft =
            (constraints.maxWidth - miningGridSceneWidth * _sceneScale) / 2;
        _scheduleInitialFrame();
        final jumpInputs = (
          size: Size(constraints.maxWidth, constraints.maxHeight),
          viewportInsets: insets,
          upperHudHitRect: widget.upperHudHitRect,
          railTop: widget.railTop,
          railBottom: widget.railBottom,
          placementSafeY: widget.placementSafeY,
          railRight: widget.railRight,
          railClearRight: widget.railClearRight,
          railBelowClearRight: widget.railBelowClearRight,
          railBelowLeft: widget.railBelowLeft,
          railBelowBottom: widget.railBelowBottom,
        );
        if (_jumpInputs != jumpInputs) {
          final previousInputs = _jumpInputs;
          final layoutChanged =
              previousInputs != null &&
              (previousInputs.size != jumpInputs.size ||
                  previousInputs.viewportInsets != jumpInputs.viewportInsets);
          final resizeTarget =
              previousInputs == null ||
                  !layoutChanged ||
                  _railJumpBand != null ||
                  !_initialFrameVisible
              ? null
              : _resizeScrollTarget(previousInputs, jumpInputs);
          if (resizeTarget != null && _scrollController.hasClients) {
            // Apply here rather than in the physics: the viewport only asks
            // the physics to correct when its extents or size change, but
            // padding can trade space without either, and the overlay below
            // must paint from the same offset as the scroll view.
            _scrollController.position.correctPixels(resizeTarget);
          }
          _jumpInputs = jumpInputs;
          _retargetPendingJump();
          if (widget.dragSource != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && widget.dragSource != null) {
                widget.onDragHover?.call(null, null);
              }
            });
          }
        }
        final railGeometry = _railGeometry(
          constraints.maxHeight,
          constraints.maxWidth,
        );
        return DragTarget<MiningRigDragData>(
          key: const Key('mining-grid-drag-target'),
          // Transport accepts every rig drag even when no source is projected
          // yet or the destination is illegal; the drop gates on the matching
          // session and a concrete blocked outcome.
          onWillAcceptWithDetails: (_) => true,
          onMove: (details) {
            // A non-owner's move must neither set nor clear the owner's hover.
            final source = _resolve(details.data.binding.session);
            if (source == null) return;
            _updateGridHover(details.offset, source);
          },
          onLeave: (data) {
            // A non-owner leaving must not erase the owner's hover.
            final session = data?.binding.session;
            if (session == null) return;
            final source = _resolve(session);
            if (source != null) widget.onDragHover?.call(source, null);
          },
          onAcceptWithDetails: (details) =>
              _acceptGridDrop(details.data.binding, details.offset),
          builder: (context, _, _) => Stack(
            key: const Key('mining-grid-map'),
            children: [
              Positioned.fill(child: _background()),
              Positioned.fill(
                child: Opacity(
                  key: const Key('mining-grid-initial-frame-opacity'),
                  opacity: _initialFrameVisible ? 1 : 0,
                  child: IgnorePointer(
                    ignoring: !_initialFrameVisible,
                    child: ScrollConfiguration(
                      // No glow/stretch: the scene is the map itself, and a
                      // transient overscroll scale would distort cell hit mapping.
                      behavior: scrollBehavior.copyWith(
                        overscroll: false,
                        dragDevices: {
                          ...scrollBehavior.dragDevices,
                          PointerDeviceKind.mouse,
                        },
                      ),
                      child: SingleChildScrollView(
                        key: const Key('mining-grid-scroll'),
                        controller: _scrollController,
                        // This is a precise tap surface: a bounce would paint cells
                        // past the extent while the screen-space action rects stay
                        // clamped, so the visible cell and the hitbox would diverge.
                        physics: const ClampingScrollPhysics(
                          parent: RangeMaintainingScrollPhysics(),
                        ),
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: insets.top,
                            bottom: insets.bottom,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              key: const Key('mining-grid-surface'),
                              width: miningGridSceneWidth,
                              height: miningGridSceneHeight,
                              child: KeyedSubtree(
                                key: _surfaceHitKey,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  // A gesture semantics tap is synthesized at this
                                  // surface's centre, so it can never carry the tapped
                                  // cell. Keep physical taps here and expose the exact
                                  // per-cell actions below instead.
                                  excludeFromSemantics: true,
                                  onTapUp: (details) => widget.onCellTap(
                                    MiningGridCell(
                                      details.localPosition.dx ~/
                                          miningGridCellSize,
                                      details.localPosition.dy ~/
                                          miningGridCellSize,
                                    ),
                                  ),
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      ..._motherlodeHalo(),
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: _objectLayer(),
                                        ),
                                      ),
                                      ..._lockedBandDim(),
                                      ..._bandLabels(
                                        constraints.maxHeight,
                                        railGeometry,
                                      ),
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: CustomPaint(
                                            painter: MiningGridPainter(
                                              width: view.definition.gridWidth,
                                              height:
                                                  view.definition.gridHeight,
                                              deployableCells:
                                                  view.deployableCells,
                                              upgradeableCells:
                                                  view.upgradeableCells,
                                              moveCells: movingCells,
                                              hoveredCell: legalHovered,
                                            ),
                                          ),
                                        ),
                                      ),
                                      // Shared deposit chrome lives above both
                                      // object layers and below the rig chips, so
                                      // static and animated sites read the same
                                      // real HP, slots and refill countdown. The
                                      // corner choice follows the scroll offset, so
                                      // this layer rebuilds while the map moves.
                                      Positioned.fill(
                                        child: AnimatedBuilder(
                                          animation: _scrollController,
                                          builder: (context, _) {
                                            // Deposit order is stable, so a
                                            // later block can avoid blocks
                                            // already placed in this pass.
                                            final chromeClaims = <Rect>[];
                                            return Stack(
                                              clipBehavior: Clip.none,
                                              children: [
                                                for (final deposit
                                                    in view.deposits)
                                                  if (deposit.isOpen)
                                                    _depositChrome(
                                                      deposit,
                                                      railGeometry,
                                                      constraints.maxHeight,
                                                      chromeClaims,
                                                    ),
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                      // Only visuals live inside the scaled scroll
                                      // content. Actionable semantics overlays are
                                      // positioned in screen space outside the
                                      // FittedBox, because Flutter web can report
                                      // scaled scrolled semantics hit areas away from
                                      // their visible cells.
                                      for (final rig in view.rigs)
                                        Positioned(
                                          key: Key(
                                            'mining-rig-chip-'
                                            '${rig.placement.cell.x}-'
                                            '${rig.placement.cell.y}',
                                          ),
                                          left:
                                              rig.placement.cell.x *
                                              miningGridCellSize,
                                          top:
                                              rig.placement.cell.y *
                                              miningGridCellSize,
                                          width: miningGridCellSize,
                                          child: IgnorePointer(
                                            child: ExcludeSemantics(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: _rigChip(rig),
                                              ),
                                            ),
                                          ),
                                        ),
                                      for (final rig in view.rigs)
                                        if (rig.isIdle) _rigIdleChip(rig),
                                      if (movingFrom != null)
                                        _rigSourceOverlay(movingFrom),
                                      if (widget.mergeReward case final reward?
                                          when reward.cell != null)
                                        Positioned(
                                          left:
                                              reward.cell!.x *
                                              miningGridCellSize,
                                          top:
                                              reward.cell!.y *
                                              miningGridCellSize,
                                          width: miningGridCellSize,
                                          height: miningGridCellSize,
                                          child: MiningMergeRewardOverlay(
                                            reward: reward,
                                            reducedMotion: widget.reducedMotion,
                                          ),
                                        ),
                                      if (_idleHighlight case final cell?
                                          when view.rigAt(cell)?.isIdle == true)
                                        Positioned(
                                          left: cell.x * miningGridCellSize,
                                          top: cell.y * miningGridCellSize,
                                          width: miningGridCellSize,
                                          height: miningGridCellSize,
                                          child: _IdleRigHighlight(
                                            sequence: _idleHighlightSeq,
                                            reducedMotion: widget.reducedMotion,
                                          ),
                                        ),
                                      for (final rig in view.rigs)
                                        _rigLongPress(rig),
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
                ),
              ),
              Positioned.fill(
                child: Opacity(
                  opacity: _initialFrameVisible ? 1 : 0,
                  child: _screenSpaceSemantics(
                    constraints.maxWidth,
                    constraints.maxHeight,
                  ),
                ),
              ),
              if (widget.scrim case final scrim?)
                Positioned.fill(child: IgnorePointer(child: scrim)),
              _depthRail(railGeometry),
            ],
          ),
        );
      },
    );
  }

  /// Actionable/deposit semantics in screen coordinates, above the scroll
  /// view. Flutter web can misplace semantics hit areas that live under a
  /// scaled [FittedBox] inside a scroll view, so keeping these overlays out of
  /// that transform makes each action's browser hit area match its visible
  /// cell at every scroll offset. The offset is clamped to the extent the
  /// current layout will adopt, and a resize correction is applied to the
  /// scroll position during build, so this overlay and the scroll view always
  /// read the same pixels.
  Widget _screenSpaceSemantics(double width, double height) => AnimatedBuilder(
    animation: _scrollController,
    builder: (context, _) {
      final view = widget.view;
      final selectedRig = view.selectedRig;
      final scale = _sceneScale;
      final cellSize = miningGridCellSize * scale;
      final sceneLeft = (width - miningGridSceneWidth * scale) / 2;
      final contentHeight =
          widget.viewportInsets.top +
          miningGridSceneHeight * scale +
          widget.viewportInsets.bottom;
      final maxScroll = math.max(0.0, contentHeight - height);
      final rawScroll = _scrollController.hasClients
          ? _scrollController.position.pixels
          : 0.0;
      final scroll = rawScroll.clamp(0.0, maxScroll);
      final sceneTop = widget.viewportInsets.top - scroll;
      double x(int cellX) => sceneLeft + cellX * cellSize;
      double y(int cellY) => sceneTop + cellY * cellSize;
      // This overlay is not clipped by the scroll viewport, so a cell that
      // scrolled out of view would keep an action that mutates a rig the
      // player cannot see. Deposit keys stay mounted for overlay geometry,
      // but their focusable labels follow the same visibility boundary.
      final viewport = Offset.zero & Size(width, height);
      bool onscreen(MiningGridCell cell) => Rect.fromLTWH(
        x(cell.x),
        y(cell.y),
        cellSize,
        cellSize,
      ).overlaps(viewport);
      bool depositOnscreen(MineSiteDepositView deposit) => Rect.fromLTWH(
        x(deposit.definition.x),
        y(deposit.definition.y),
        deposit.definition.size * cellSize,
        deposit.definition.size * cellSize,
      ).overlaps(viewport);
      final canAddMoves =
          selectedRig == null &&
          !view.isBusy &&
          widget.dragSource == null &&
          widget.onRigMove != null;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          // One label per authored deposit, exactly as inside the old overlay.
          for (final deposit in view.deposits)
            Positioned(
              key: Key('mining-deposit-${_depositKey(deposit.definition)}'),
              left: x(deposit.definition.x),
              top: y(deposit.definition.y),
              width: deposit.definition.size * cellSize,
              height: deposit.definition.size * cellSize,
              child: IgnorePointer(
                child: depositOnscreen(deposit)
                    ? Semantics(
                        label: _depositLabel(deposit),
                        child: const SizedBox.expand(),
                      )
                    : const SizedBox.expand(),
              ),
            ),
          // A legal target owns its exact assistive-tech action. The map
          // gesture surface exposes no tap action, so activation can never
          // fall back to a meaningless surface-centre cell.
          if (selectedRig != null)
            for (final cell in view.deployableCells.where(onscreen))
              Positioned(
                key: Key('mining-deploy-cell-${cell.x}-${cell.y}'),
                left: x(cell.x),
                top: y(cell.y),
                width: cellSize,
                height: cellSize,
                child: Semantics(
                  container: true,
                  button: true,
                  enabled: true,
                  label:
                      'Place ${selectedRig.name.toUpperCase()} rig at '
                      '(${cell.x},${cell.y}).',
                  onTap: () => widget.onCellTap(cell),
                  // Pointer transparency keeps physical taps on the map-level
                  // surface while the semantic action survives.
                  child: IgnorePointer(child: const SizedBox.expand()),
                ),
              ),
          for (final rig in view.rigs.where(
            (rig) => onscreen(rig.placement.cell),
          ))
            _rigActionNode(rig, x, y, cellSize, canAddMoves),
        ],
      );
    },
  );

  /// One placed-rig semantics node. Direct-move and merge actions appear only
  /// when no dock rig is selected, no mutation or drag is live, and a legal
  /// destination exists; the tap action always stays attached.
  Widget _rigActionNode(
    MineSiteRigView rig,
    double Function(int) x,
    double Function(int) y,
    double cellSize,
    bool canAddMoves,
  ) {
    final moves = canAddMoves
        ? widget.view.firstMoveCellsFor(rig.placement.cell)
        : const <MiningDepositDefinition, MiningGridCell>{};
    final merges = canAddMoves
        ? widget.view.mergeCellsFor(rig.placement.cell)
        : const <MiningGridCell>{};
    final mergeTier = rig.placement.tier.name.toUpperCase();
    final mergeDeposits = <MiningGridCell, String>{
      for (final targetCell in merges)
        targetCell: _depositName(widget.view.rigAt(targetCell)!.target),
    };
    final mergeBase = <MiningGridCell, String>{
      for (final entry in mergeDeposits.entries)
        entry.key: 'Merge with $mergeTier rig on ${entry.value}',
    };
    final mergeLabelCounts = <String, int>{};
    for (final label in mergeBase.values) {
      mergeLabelCounts[label] = (mergeLabelCounts[label] ?? 0) + 1;
    }
    String mergeLabel(MiningGridCell cell) {
      final base = mergeBase[cell]!;
      if (mergeLabelCounts[base]! == 1) return base;
      return 'Merge with $mergeTier rig at (${cell.x},${cell.y}) on '
          '${mergeDeposits[cell]}';
    }

    final selectedRig = widget.view.selectedRig;
    return Positioned(
      key: Key(
        'mining-rig-action-'
        '${rig.placement.cell.x}-'
        '${rig.placement.cell.y}',
      ),
      left: x(rig.placement.cell.x),
      top: y(rig.placement.cell.y),
      width: cellSize,
      height: cellSize,
      child: Semantics(
        button: true,
        enabled: selectedRig != null
            ? rig.canUpgradeWithSelection
            : rig.canRecall || moves.isNotEmpty || merges.isNotEmpty,
        label: _rigLabel(rig),
        onTap: () => widget.onCellTap(rig.placement.cell),
        customSemanticsActions: {
          for (final entry in moves.entries)
            CustomSemanticsAction(label: _moveActionLabel(entry.key)): () =>
                widget.onRigMove?.call(
                  rig.placement.cell,
                  entry.value,
                  MineSiteMoveAction.move,
                ),
          for (final targetCell in merges)
            CustomSemanticsAction(label: mergeLabel(targetCell)): () =>
                widget.onRigMove?.call(
                  rig.placement.cell,
                  targetCell,
                  MineSiteMoveAction.merge,
                ),
        },
        child: IgnorePointer(child: const SizedBox.expand()),
      ),
    );
  }

  String _depositLabel(MineSiteDepositView deposit) {
    final definition = deposit.definition;
    final resource = MiningContentRegistry
        .resourceSilhouettes[widget.view.definition.resource]!
        .name;
    final locked = deposit.isOpen
        ? ''
        : ' ${widget.view.bandLockMessage(bandForDeposit(definition))}';
    final freeSlots = deposit.slotCount - deposit.minerCount;
    final maxHp = deposit.maxHp;
    final remainingHp = deposit.remainingHp;
    final hp = !deposit.isOpen
        ? ''
        : maxHp == null
        ? ' Unlimited, never runs dry.'
        : remainingHp == null
        ? ''
        : deposit.isExhausted
        ? ' Exhausted, refills in '
              '${_refillCountdown(deposit.refillsIn).toLowerCase()}.'
        : ' HP ${formatMiningUnits(remainingHp, hpPrecision: true)} of '
              '${formatMiningUnits(maxHp, hpPrecision: true)}.';
    return '$resource resource ${definition.size}x${definition.size}, '
        '${deposit.minerCount} miners, '
        '$freeSlots of ${deposit.slotCount} slots free.$hp$locked';
  }

  String _rigLabel(MineSiteRigView rig) {
    final base =
        '${rig.placement.tier.name.toUpperCase()} rig at '
        '(${rig.placement.cell.x},${rig.placement.cell.y}) mining '
        'deposit (${rig.target.x},${rig.target.y}).';
    final idle = rig.isIdle ? ' Idle until the mine refills.' : '';
    if (widget.view.selectedRig != null) {
      if (rig.canUpgradeWithSelection) {
        final next = RigTier.values[rig.placement.tier.index + 1];
        return '$base$idle Upgrade to ${next.name.toUpperCase()}.';
      }
      return '$base$idle ${rig.upgradeFailure}';
    }
    final reason = rig.disabledReason;
    return '$base$idle${reason == null ? '' : ' $reason'}';
  }

  /// Shared HP/slot/refill chrome for one open deposit, bounded by the
  /// authored footprint. Depleted and damaged state reads identically on
  /// static and animated sites because both layers sit below this stack.
  Widget _depositChrome(
    MineSiteDepositView deposit,
    _RailGeometry railGeometry,
    double viewportHeight,
    List<Rect> chromeClaims,
  ) {
    final definition = deposit.definition;
    if (!deposit.isOpen) return const SizedBox.shrink();
    final compact = definition.size == 1;
    final maxHp = deposit.maxHp;
    final remainingHp = deposit.remainingHp;
    final exhausted = deposit.isExhausted;
    final countdown = _refillCountdown(deposit.refillsIn);
    final keySuffix = _depositKey(definition);
    final slotLabel = compact
        ? '${deposit.minerCount}/${deposit.slotCount}'
        : 'RIGS ${deposit.minerCount}/${deposit.slotCount}';
    final slotStyle = TextStyle(
      color: Colors.white70,
      fontSize: compact ? 8 : 9,
      fontWeight: FontWeight.w800,
      height: 1.1,
      shadows: const [Shadow(color: Colors.black, blurRadius: 2)],
    );
    // Keep the slot fraction inside the authored footprint, but compare both
    // top and bottom inside corners against the actual map-local rail
    // targets. A 1x1 pocket in the rail's column has no clear horizontal
    // corner; its bottom edge can still clear the rail's vertical target.
    final scroll = _scrollController.hasClients
        ? _scrollController.position.pixels
        : 0.0;
    final scale = _sceneScale;
    final cellScreenLeft =
        _sceneLeft + definition.x * miningGridCellSize * scale;
    final cellScreenTop =
        widget.viewportInsets.top -
        scroll +
        definition.y * miningGridCellSize * scale;
    final cellScreenWidth = definition.size * miningGridCellSize * scale;
    final cellScreenHeight = definition.size * miningGridCellSize * scale;
    // Measure the style the slot Text actually paints: [Text] merges its
    // inheriting [slotStyle] with the ambient DefaultTextStyle (and keeps
    // this widget's explicit no-scaling textScaler), so the clearance
    // candidates must apply the same merge to track the rendered label box.
    final painter = TextPainter(
      text: TextSpan(
        text: slotLabel,
        style: DefaultTextStyle.of(context).style.merge(slotStyle),
      ),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();
    final labelWidth = painter.width * scale;
    final labelHeight = painter.height * scale;
    painter.dispose();
    final labelTop = cellScreenTop + _depositChromePadding.top * scale;
    final labelBottom =
        cellScreenTop +
        cellScreenHeight -
        _depositChromePadding.bottom * scale -
        labelHeight;
    final labelLeft = cellScreenLeft + _depositChromePadding.left * scale;
    final labelRight =
        cellScreenLeft +
        cellScreenWidth -
        _depositChromePadding.right * scale -
        labelWidth;
    bool overlapsRailAt(double left, double top) => railGeometry.targets.any(
      (target) => target.rect.overlaps(
        Rect.fromLTWH(left, top, labelWidth, labelHeight),
      ),
    );
    bool overlapsMarkerAt(double left, double top) => railGeometry.targets.any(
      (target) => target.marker.overlaps(
        Rect.fromLTWH(left, top, labelWidth, labelHeight),
      ),
    );
    // The slot label and the bottom chrome (finite HP/countdown or the
    // unlimited tag) share the authored footprint, one at each vertical edge.
    // A label under the rail can only clear it at the bottom, so HP flips to
    // the top instead of accepting an overlap.
    final corners =
        <({bool atLeft, bool atBottom, bool clearsHit, bool clearsMarker})>[
          (
            atLeft: false,
            atBottom: false,
            clearsHit: !overlapsRailAt(labelRight, labelTop),
            clearsMarker: !overlapsMarkerAt(labelRight, labelTop),
          ),
          (
            atLeft: true,
            atBottom: false,
            clearsHit: !overlapsRailAt(labelLeft, labelTop),
            clearsMarker: !overlapsMarkerAt(labelLeft, labelTop),
          ),
          (
            atLeft: false,
            atBottom: true,
            clearsHit: !overlapsRailAt(labelRight, labelBottom),
            clearsMarker: !overlapsMarkerAt(labelRight, labelBottom),
          ),
          (
            atLeft: true,
            atBottom: true,
            clearsHit: !overlapsRailAt(labelLeft, labelBottom),
            clearsMarker: !overlapsMarkerAt(labelLeft, labelBottom),
          ),
        ];
    ({bool atLeft, bool atBottom})? chosen;
    for (final corner in corners) {
      if (corner.clearsHit) {
        chosen = (atLeft: corner.atLeft, atBottom: corner.atBottom);
        break;
      }
    }
    if (chosen == null) {
      // All 44dp hit targets collide. Prefer a corner that clears the actual
      // painted marker disc while keeping the 44dp target untouched.
      for (final corner in corners) {
        if (corner.clearsMarker) {
          chosen = (atLeft: corner.atLeft, atBottom: corner.atBottom);
          break;
        }
      }
    }
    // Every corner is hit- and marker-blocked (a multi-cell seam under the
    // rail column): keep an inside corner and slide the label vertically
    // past the painted discs. The invisible 44dp target overlap stays
    // accepted; a painted marker never is.
    double? slotSlideTop;
    ({double left, double top})? slide;
    if (chosen == null) {
      bool clearsMarkersAt(double left, double top) =>
          !overlapsMarkerAt(left, top);
      final slideCandidates = <({double left, double top})>[
        for (final left in [labelLeft, labelRight])
          for (final top in {
            labelTop,
            labelBottom,
            for (final target in railGeometry.targets) ...[
              target.marker.bottom + scale,
              target.marker.top - scale - labelHeight,
            ],
          })
            (left: left, top: top.clamp(labelTop, labelBottom).toDouble()),
      ];
      final clearSlides =
          slideCandidates
              .where(
                (candidate) => clearsMarkersAt(candidate.left, candidate.top),
              )
              .toList()
            ..sort((a, b) {
              final byDistance = (a.top - labelTop).abs().compareTo(
                (b.top - labelTop).abs(),
              );
              if (byDistance != 0) return byDistance;
              return a.left.compareTo(b.left);
            });
      slide = clearSlides.firstOrNull;
      if (slide != null) {
        slotSlideTop =
            (slide.top - cellScreenTop - _depositChromePadding.top * scale) /
            scale;
      }
    }
    final slotAtLeft = chosen?.atLeft ?? (slide?.left != labelRight);
    final slotAtBottom = chosen?.atBottom ?? false;
    final slotLeft = slotAtLeft ? labelLeft : labelRight;
    final slotTop = slotAtBottom ? labelBottom : labelTop;
    final slotRect = slide != null
        ? Rect.fromLTWH(slide.left, slide.top, labelWidth, labelHeight)
        : Rect.fromLTWH(slotLeft, slotTop, labelWidth, labelHeight);
    // The slot label already clears the rail at its corner. The opposite
    // readout block (HP/countdown or the unlimited tag) is full-width, so a
    // marker disc can still cover it. Move that block sideways inside its
    // footprint (or into the authored gutter for a 1x1), and if a horizontal
    // rail has no sideways room, slide it vertically to a clear position
    // inside the deposit. The painted marker and 44dp hit target stay put.
    final innerHeight =
        definition.size * miningGridCellSize - _depositChromePadding.vertical;
    final innerWidth =
        definition.size * miningGridCellSize - _depositChromePadding.horizontal;
    final blockHeight = maxHp == null
        ? 12.0
        : _depositHpChromeHeight(compact: compact, exhausted: exhausted);
    final innerLeft = cellScreenLeft + _depositChromePadding.left * scale;
    final innerWidthScreen = innerWidth * scale;
    final innerTopScreen = cellScreenTop + _depositChromePadding.top * scale;
    final innerBottomScreen =
        cellScreenTop + cellScreenHeight - _depositChromePadding.bottom * scale;
    final blockAtTop = slotAtBottom;
    var blockTop = blockAtTop ? 0.0 : innerHeight - blockHeight;
    var blockLeft = 0.0;
    var blockWidth = innerWidth;
    Rect blockRect(double topScreen) => Rect.fromLTWH(
      innerLeft + blockLeft * scale,
      topScreen,
      blockWidth * scale,
      blockHeight * scale,
    );
    bool clearsMarkers(Rect rect) =>
        railGeometry.targets.every((target) => !target.marker.overlaps(rect));
    // Keep a full screen pixel of real clearance over the slot label: the
    // candidate arithmetic can leave a sub-pixel gap that rendered text
    // boxes and transform rounding turn into a visible graze.
    bool clearsSlot(Rect rect) => !rect.overlaps(slotRect.inflate(1));
    bool clearsRigs(Rect rect) => widget.view.rigs.every((rig) {
      final cell = rig.placement.cell;
      final rigRect = Rect.fromLTWH(
        _sceneLeft + cell.x * miningGridCellSize * scale,
        widget.viewportInsets.top -
            scroll +
            cell.y * miningGridCellSize * scale,
        miningGridCellSize * scale,
        miningGridCellSize * scale,
      );
      return !rigRect.overlaps(rect);
    });
    bool blockClearsRect(Rect rect) =>
        clearsSlot(rect) &&
        clearsMarkers(rect) &&
        clearsRigs(rect) &&
        chromeClaims.every((claim) => !claim.overlaps(rect));
    bool blockClears(double topScreen) => blockClearsRect(blockRect(topScreen));

    final currentTopScreen = blockAtTop
        ? innerTopScreen
        : innerBottomScreen - blockHeight * scale;
    if (!blockClears(currentTopScreen)) {
      // Put the block in the clear strip left of the painted marker. Multi-cell
      // deposits keep it inside their own footprint, narrowed to the strip, so
      // it never lands on the legal rig cells above/below. A 1x1 has no usable
      // inside strip, so it shifts one footprint left into the authored
      // gutter.
      final overlappingMarkers = railGeometry.targets
          .where(
            (target) => target.marker.overlaps(blockRect(currentTopScreen)),
          )
          .toList();
      if (overlappingMarkers.isNotEmpty) {
        final markerLeft = overlappingMarkers
            .map((target) => target.marker.left)
            .reduce(math.min);
        final insideClearScreen = markerLeft - 2 * scale - innerLeft;
        if (insideClearScreen >= 30) {
          blockWidth = insideClearScreen / scale;
        } else {
          final shiftScreen = math.max(
            markerLeft - 2 * scale - (innerLeft + innerWidthScreen),
            -miningGridCellSize * scale,
          );
          if (innerLeft + shiftScreen >= _sceneLeft) {
            blockLeft = shiftScreen / scale;
          }
        }
      }
      if (!blockClears(currentTopScreen)) {
        blockLeft = 0;
        blockWidth = innerWidth;
        // Horizontal rail: the discs span the width, so use a clear vertical
        // position inside the deposit instead. Candidates are the two inside
        // edges, just above/below the slot label, and just above/below every
        // painted disc. Keep the one closest to the preferred edge.
        final preferredTop = blockAtTop
            ? innerTopScreen
            : innerBottomScreen - blockHeight * scale;
        final minTop = innerTopScreen;
        final maxTop = innerBottomScreen - blockHeight * scale;
        if (maxTop >= minTop) {
          final candidates = <double>{preferredTop, minTop, maxTop};
          void add(double value) {
            candidates.add(value.clamp(minTop, maxTop).toDouble());
          }

          final slotClearance = math.max(2 * scale, 1.0);
          add(slotRect.bottom + slotClearance);
          add(slotRect.top - slotClearance - blockHeight * scale);
          for (final target in railGeometry.targets) {
            add(target.marker.bottom + scale);
            add(target.marker.top - scale - blockHeight * scale);
          }
          final clearTops = candidates.where(blockClears).toList()
            ..sort(
              (a, b) =>
                  (a - preferredTop).abs().compareTo((b - preferredTop).abs()),
            );
          if (clearTops.isNotEmpty) {
            blockTop = (clearTops.first - innerTopScreen) / scale;
          } else {
            // Very short deposits (1x1) cannot fit the block between the slot
            // and a horizontal marker row. Use the free row just above or
            // below the deposit: the block may slide within that row and
            // narrow to the free span beside an obstruction, staying inside
            // the padded footprint plus the capped one-cell gutter on either
            // screen side. The block still never covers a rig cell (so the
            // tier/IDLE chips stay clear), a neighbouring deposit, the slot
            // label or a painted marker, and a rig or disc at one edge can
            // no longer force the blocked fall-through.
            final rowSpan = miningGridCellSize * scale;
            final viewportWidth = _sceneLeft + miningGridSceneWidth * scale;
            final footprintCenter = innerLeft + innerWidthScreen / 2;
            ({double left, double top, double width})? clearPlacementInRow(
              int row,
              double rowTop,
              double fallbackTop,
            ) {
              if (row < 0 || row >= widget.view.definition.gridHeight) {
                return null;
              }
              final rowMin = rowTop + _depositChromePadding.top * scale;
              final rowMax =
                  rowTop +
                  rowSpan -
                  _depositChromePadding.bottom * scale -
                  blockHeight * scale;
              if (rowMax < rowMin) return null;
              final spanLeft = math.max(_sceneLeft, innerLeft - rowSpan);
              final spanRight = math.min(
                viewportWidth,
                innerLeft + innerWidthScreen + rowSpan,
              );
              // Rigs and neighbouring deposits crossing this row bound the
              // horizontal candidates: each edge yields a placement flush
              // against its free side, narrowed to the free span when the
              // side leaves less room than the full block.
              final obstructions =
                  [
                        for (final rig in widget.view.rigs)
                          if (rig.placement.cell.y == row)
                            Rect.fromLTWH(
                              _sceneLeft + rig.placement.cell.x * rowSpan,
                              rowTop,
                              rowSpan,
                              rowSpan,
                            ),
                        for (final other in widget.view.deposits)
                          if (other.definition != definition)
                            Rect.fromLTWH(
                              _sceneLeft +
                                  other.definition.x *
                                      miningGridCellSize *
                                      scale,
                              widget.viewportInsets.top -
                                  scroll +
                                  other.definition.y *
                                      miningGridCellSize *
                                      scale,
                              other.definition.size *
                                  miningGridCellSize *
                                  scale,
                              other.definition.size *
                                  miningGridCellSize *
                                  scale,
                            ),
                      ]
                      .where(
                        (rect) =>
                            rect.bottom > rowMin &&
                            rect.top < rowTop + rowSpan &&
                            rect.right > spanLeft &&
                            rect.left < spanRight,
                      )
                      .toList();
              final placements = <({double left, double width})>[
                (left: innerLeft, width: innerWidthScreen),
                // One scale-aware narrowing floor for every strip: a
                // narrower sliver would collapse the HP/countdown text, but
                // a full pocket is only 27.86 screen px wide at 360dp, so a
                // literal 30px floor rejects even full-width placements.
                for (final rect in obstructions) ...[
                  if (spanRight - rect.right >= 30 * scale)
                    (
                      left: rect.right,
                      width: math.min(innerWidthScreen, spanRight - rect.right),
                    ),
                  if (rect.left - spanLeft >= 30 * scale)
                    (
                      left: math.max(spanLeft, rect.left - innerWidthScreen),
                      width: math.min(innerWidthScreen, rect.left - spanLeft),
                    ),
                ],
                // The strip between a span edge and the painted marker row,
                // narrowed to the same scale-aware floor.
                for (final target in railGeometry.targets) ...[
                  if (target.marker.left - 2 * scale - spanLeft >= 30 * scale)
                    (
                      left: spanLeft,
                      width: math.min(
                        innerWidthScreen,
                        target.marker.left - 2 * scale - spanLeft,
                      ),
                    ),
                  // The placement starts at the marker's right edge, so that
                  // edge must lie inside the capped span for the block to
                  // stay within the one-cell gutter bound.
                  if (target.marker.right >= spanLeft &&
                      spanRight - target.marker.right >= 30 * scale)
                    (
                      left: target.marker.right,
                      width: math.min(
                        innerWidthScreen,
                        spanRight - target.marker.right,
                      ),
                    ),
                ],
              ];
              final tops = <double>{
                fallbackTop.clamp(rowMin, rowMax).toDouble(),
                rowMin,
                rowMax,
              };
              void addTop(double value) {
                tops.add(value.clamp(rowMin, rowMax).toDouble());
              }

              for (final target in railGeometry.targets) {
                addTop(target.marker.bottom + scale);
                addTop(target.marker.top - scale - blockHeight * scale);
              }
              bool clearsFixedChrome(double topScreen) {
                final bottomScreen = topScreen + blockHeight * scale;
                return (widget.viewportInsets.top <= 0 ||
                        topScreen >= widget.viewportInsets.top) &&
                    (widget.viewportInsets.bottom <= 0 ||
                        bottomScreen <=
                            viewportHeight - widget.viewportInsets.bottom);
              }

              ({double left, double top, double width})? best;
              var bestDistance = double.infinity;
              for (final placement in placements) {
                if (placement.width <= 0) continue;
                // The placement must not overlap any obstruction in this
                // row; blockClearsRect re-checks rigs and markers at the
                // exact candidate rect below.
                final band = Rect.fromLTWH(
                  placement.left,
                  rowMin,
                  placement.width,
                  rowTop + rowSpan - rowMin,
                );
                if (obstructions.any((rect) => rect.overlaps(band))) continue;
                for (final topScreen in tops) {
                  if (!clearsFixedChrome(topScreen)) continue;
                  final candidate = Rect.fromLTWH(
                    placement.left,
                    topScreen,
                    placement.width,
                    blockHeight * scale,
                  );
                  if (!blockClearsRect(candidate)) continue;
                  final distance = (topScreen - preferredTop).abs();
                  final center = placement.left + placement.width / 2;
                  // A full-width safe candidate (the padded footprint width)
                  // ranks ahead of every narrowed one: the pre-wave rows only
                  // ever produced full-width placements, so "full-width first"
                  // keeps every accepted placement and narrows only when no
                  // full-width candidate is safe here.
                  final bestIsFullWidth =
                      best != null && best.width >= innerWidthScreen;
                  final isFullWidth = placement.width >= innerWidthScreen;
                  final better = isFullWidth != bestIsFullWidth
                      ? isFullWidth
                      : distance < bestDistance ||
                            (distance == bestDistance &&
                                best != null &&
                                (center - footprintCenter).abs() <
                                    (best.left +
                                            best.width / 2 -
                                            footprintCenter)
                                        .abs());
                  if (better) {
                    best = (
                      left: placement.left,
                      top: topScreen,
                      width: placement.width,
                    );
                    bestDistance = distance;
                  }
                }
              }
              return best;
            }

            final outside =
                [
                  ?clearPlacementInRow(
                    definition.y - 1,
                    cellScreenTop - rowSpan,
                    innerTopScreen - blockHeight * scale,
                  ),
                  ?clearPlacementInRow(
                    definition.y + definition.size,
                    cellScreenTop + cellScreenHeight,
                    innerBottomScreen,
                  ),
                ]..sort((a, b) {
                  // Full-width placements outrank narrowed ones across both
                  // adjacent rows before the distance and centre comparisons.
                  final byWidth = (b.width >= innerWidthScreen ? 1 : 0)
                      .compareTo(a.width >= innerWidthScreen ? 1 : 0);
                  if (byWidth != 0) return byWidth;
                  final byDistance = (a.top - preferredTop).abs().compareTo(
                    (b.top - preferredTop).abs(),
                  );
                  if (byDistance != 0) return byDistance;
                  final centerA = a.left + a.width / 2;
                  final centerB = b.left + b.width / 2;
                  return (centerA - footprintCenter).abs().compareTo(
                    (centerB - footprintCenter).abs(),
                  );
                });
            if (outside.isNotEmpty) {
              blockTop = (outside.first.top - innerTopScreen) / scale;
              blockLeft = (outside.first.left - innerLeft) / scale;
              blockWidth = outside.first.width / scale;
            }
          }
        }
      }
      final placedTopScreen = innerTopScreen + blockTop * scale;
      final placedRect = blockRect(placedTopScreen);
      if (!blockClearsRect(placedRect)) {
        // Last fallback before accepting a marker overlap: narrow the block
        // to a scaled-width strip beside the painted marker, trying left
        // first so every existing strip placement is unchanged.
        final overlappingMarkers = railGeometry.targets
            .where((target) => target.marker.overlaps(placedRect))
            .toList();
        if (overlappingMarkers.isNotEmpty) {
          final markerLeft = overlappingMarkers
              .map((target) => target.marker.left)
              .reduce(math.min);
          final insideClearScreen = markerLeft - 2 * scale - innerLeft;
          var stripAccepted = false;
          if (insideClearScreen >= 30 * scale) {
            blockWidth = insideClearScreen / scale;
            stripAccepted = blockClears(placedTopScreen);
            if (!stripAccepted) {
              blockWidth = innerWidth;
            }
          }
          if (!stripAccepted) {
            final markerRight = overlappingMarkers
                .map((target) => target.marker.right)
                .reduce(math.max);
            final rightClearScreen =
                innerLeft + innerWidthScreen - markerRight - 2 * scale;
            if (rightClearScreen >= 30 * scale) {
              blockLeft = (markerRight + 2 * scale - innerLeft) / scale;
              blockWidth = rightClearScreen / scale;
              if (!blockClears(placedTopScreen)) {
                blockLeft = 0;
                blockWidth = innerWidth;
              }
            }
          }
        }
      }
    }
    chromeClaims.add(
      Rect.fromLTWH(
        innerLeft + blockLeft * scale,
        innerTopScreen + blockTop * scale,
        blockWidth * scale,
        blockHeight * scale,
      ),
    );
    return Positioned(
      key: Key('mining-deposit-chrome-$keySuffix'),
      left: definition.x * miningGridCellSize,
      top: definition.y * miningGridCellSize,
      width: definition.size * miningGridCellSize,
      height: definition.size * miningGridCellSize,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Padding(
            padding: _depositChromePadding,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: slotSlideTop ?? (slotAtBottom ? null : 0),
                  bottom: slotSlideTop != null
                      ? null
                      : (slotAtBottom ? 0 : null),
                  left: slotAtLeft ? 0 : null,
                  right: slotAtLeft ? null : 0,
                  child: Text(
                    slotLabel,
                    key: Key('mining-deposit-slots-$keySuffix'),
                    textScaler: TextScaler.noScaling,
                    style: slotStyle,
                  ),
                ),
                if (maxHp == null)
                  Positioned(
                    left: blockLeft,
                    width: blockWidth,
                    top: blockTop,
                    child: FittedBox(
                      key: Key('mining-deposit-unlimited-$keySuffix'),
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.center,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.all_inclusive,
                            size: compact ? 9 : 10,
                            color: _upgradeGold,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            'NEVER DRY',
                            maxLines: 1,
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                              color: _upgradeGold,
                              fontSize: compact ? 8 : 9,
                              fontWeight: FontWeight.w900,
                              height: 1.1,
                              shadows: const [
                                Shadow(color: Colors.black, blurRadius: 2),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (remainingHp != null)
                  Positioned(
                    left: blockLeft,
                    width: blockWidth,
                    top: blockTop,
                    child: _depositHpChrome(
                      keySuffix: keySuffix,
                      compact: compact,
                      remainingHp: remainingHp,
                      maxHp: maxHp,
                      exhausted: exhausted,
                      countdown: countdown,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Natural scene-space height of the HP/countdown block, used only to test
  /// whether a rail marker would cover it. The real widget sizes itself; the
  /// fixed text line boxes make this an exact upper bound.
  double _depositHpChromeHeight({
    required bool compact,
    required bool exhausted,
  }) {
    final line = (compact ? 8.0 : 9.0) * 1.1;
    return line + 2 + (compact ? 3 : 4) + (exhausted ? line : 0);
  }

  Widget _depositHpChrome({
    required String keySuffix,
    required bool compact,
    required double remainingHp,
    required double maxHp,
    required bool exhausted,
    required String countdown,
  }) {
    final remaining = formatMiningUnits(
      remainingHp,
      hpPrecision: true,
      compact: true,
    );
    final max = formatMiningUnits(maxHp, hpPrecision: true, compact: true);
    return Column(
      key: Key('mining-deposit-hp-$keySuffix'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            compact ? '$remaining/$max' : 'HP $remaining/$max',
            maxLines: 1,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              color: exhausted ? MiningTheme.warning : MiningTheme.primaryText,
              fontSize: compact ? 8 : 9,
              fontWeight: FontWeight.w900,
              height: 1.1,
              shadows: const [Shadow(color: Colors.black, blurRadius: 2)],
            ),
          ),
        ),
        const SizedBox(height: 2),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            key: Key('mining-deposit-hp-bar-$keySuffix'),
            minHeight: compact ? 3 : 4,
            value: exhausted ? 0 : (remainingHp / maxHp).clamp(0.0, 1.0),
            color: MiningTheme.warning,
            backgroundColor: Colors.black54,
          ),
        ),
        if (exhausted)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              compact ? 'DRY $countdown' : 'DRY - $countdown',
              key: Key('mining-deposit-refill-$keySuffix'),
              maxLines: 1,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                color: MiningTheme.warning,
                fontSize: compact ? 8 : 9,
                fontWeight: FontWeight.w800,
                height: 1.1,
                shadows: const [Shadow(color: Colors.black, blurRadius: 2)],
              ),
            ),
          ),
      ],
    );
  }

  /// Bounded IDLE badge at the bottom of an idle rig's cell; the tier or
  /// upgrade chip keeps the top of the same cell.
  Widget _rigIdleChip(MineSiteRigView rig) {
    final cell = rig.placement.cell;
    return Positioned(
      key: Key('mining-rig-idle-${cell.x}-${cell.y}'),
      left: cell.x * miningGridCellSize + 6,
      top: (cell.y + 1) * miningGridCellSize - _rigIdleChipHeight - 2,
      width: miningGridCellSize - 12,
      height: _rigIdleChipHeight,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xE6060A10),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: MiningTheme.warning.withValues(alpha: .7),
              ),
            ),
            child: const Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'IDLE',
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: MiningTheme.warning,
                    fontSize: 8,
                    fontWeight: FontWeight.w900,
                    letterSpacing: .5,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The long-press source for one placed rig. Only the real occupied cell is
  /// a hit region, so plain swipes and taps keep flowing to the map surface.
  Widget _rigLongPress(MineSiteRigView rig) {
    final cell = rig.placement.cell;
    final tier = rig.placement.tier;
    final claim = _claimFor(cell);
    return Positioned(
      key: Key('mining-rig-drag-${cell.x}-${cell.y}'),
      left: cell.x * miningGridCellSize,
      top: cell.y * miningGridCellSize,
      width: miningGridCellSize,
      height: miningGridCellSize,
      child: MiningRigLongPressDraggable(
        claim: claim,
        dataBuilder: (binding) => MiningRigDragData.cell(binding, cell, tier),
        onClaim: (binding) => _claimCellDrag(cell, binding),
        onDragAborted: (_) => _endCellDrag(cell),
        maxSimultaneousDrags: !widget.view.isBusy && widget.dragSource == null
            ? 1
            : 0,
        dragAnchorStrategy: (draggable, context, position) {
          widget.onDragPointer?.call(claim.avatar.anchor(position));
          return Offset.zero;
        },
        onDragUpdate: (details) {
          final session = claim.binding?.session;
          if (session == null) return;
          // Every delta advances this gesture's own position, including the
          // updates delivered before the owner repaint; only the shell's owner
          // may publish it to the label.
          final position = claim.avatar.advance(details);
          final resolve = widget.resolveDragSource;
          final owned = resolve != null
              ? resolve(session) != null
              : widget.dragSource == null ||
                    identical(widget.dragSource?.session, session);
          if (owned) widget.onDragPointer?.call(position);
        },
        feedback: MiningRigDragGhost(
          tier: tier,
          hint: widget.dragHintListenable,
          claim: claim,
          visibleSession: widget.visibleDragSession,
        ),
        onDragEnd: (_) => _endCellDrag(cell),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }

  /// Pointer-transparent dashed/dim marker over a placed drag's source cell,
  /// beside the untouched rig art and chips.
  Widget _rigSourceOverlay(MiningGridCell cell) => Positioned(
    key: Key('mining-rig-source-${cell.x}-${cell.y}'),
    left: cell.x * miningGridCellSize,
    top: cell.y * miningGridCellSize,
    width: miningGridCellSize,
    height: miningGridCellSize,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: CustomPaint(painter: _RigSourceOverlayPainter()),
      ),
    ),
  );

  String _depositName(MiningDepositDefinition deposit) {
    final band = bandForDeposit(deposit);
    final siblings = widget.view.definition.deposits
        .where((other) => other.size == deposit.size)
        .toList(growable: false);
    if (siblings.length == 1) return band.label;
    return '${band.label} ${siblings.indexOf(deposit) + 1}';
  }

  String _moveActionLabel(MiningDepositDefinition deposit) =>
      'Move to ${_depositName(deposit)}';

  String _refillCountdown(Duration? refillsIn) {
    if (refillsIn == null) return 'SOON';
    if (refillsIn <= Duration.zero) return '<1M';
    return formatMiningDuration(refillsIn).toUpperCase();
  }

  /// The one tier chip for a placed rig: its tier, or the gold `Tn→Tn+1` of
  /// the same chip when this rig's cell is already an upgrade target.
  Widget _rigChip(MineSiteRigView rig) {
    final upgradeable = widget.view.upgradeableCells.contains(
      rig.placement.cell,
    );
    final tier = rig.placement.tier;
    final label = upgradeable
        ? '${tier.name.toUpperCase()}→'
              '${RigTier.values[tier.index + 1].name.toUpperCase()}'
        : tier.name.toUpperCase();
    return Container(
      height: miningRigChipHeight,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: upgradeable ? _upgradeGold : MiningTheme.hudPanel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: upgradeable ? _upgradeGold : Colors.white24),
      ),
      // The label shrinks to fit the fixed anchor at large text scales; the
      // capped label box keeps the intrinsic chip narrower than the cell, so
      // the map's outer FittedBox never scales the chip's height down.
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _rigChipLabelMaxWidth),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: upgradeable ? _upgradeInk : MiningTheme.primaryText,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _StaticMiningGridVisualLayer extends StatelessWidget {
  const _StaticMiningGridVisualLayer({
    super.key,
    required this.view,
    required this.cellSize,
  });

  final MineSiteView view;
  final double cellSize;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      for (final deposit in view.deposits)
        Positioned(
          key: Key('static-deposit-${_depositKey(deposit.definition)}'),
          left: deposit.definition.x * cellSize,
          top: deposit.definition.y * cellSize,
          width: deposit.definition.size * cellSize,
          height: deposit.definition.size * cellSize,
          child: OverflowBox(
            maxWidth: depositVisualSize(deposit.definition.size),
            maxHeight: depositVisualSize(deposit.definition.size),
            alignment: Alignment.center,
            child: Builder(
              builder: (context) {
                final art = Image.asset(
                  view.definition.depositAsset,
                  width: depositVisualSize(deposit.definition.size),
                  height: depositVisualSize(deposit.definition.size),
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox(),
                  // Closed-band art dims so locked resources read differently
                  // from open peers without floating lock badges.
                  opacity: deposit.isOpen
                      ? null
                      : const AlwaysStoppedAnimation(.62),
                );
                if (!deposit.isExhausted) return art;
                return Opacity(
                  key: Key(
                    'static-deposit-exhausted-'
                    '${_depositKey(deposit.definition)}',
                  ),
                  opacity: .45,
                  child: ColorFiltered(
                    colorFilter: const ColorFilter.matrix(_dryDepositGrey),
                    child: art,
                  ),
                );
              },
            ),
          ),
        ),
      for (final rig in view.rigs)
        Positioned(
          left: rig.placement.cell.x * cellSize,
          top: rig.placement.cell.y * cellSize,
          width: cellSize,
          height: cellSize,
          child: OverflowBox(
            maxWidth: cellSize + 12,
            maxHeight: cellSize + 12,
            alignment: Alignment.center,
            child: Image.asset(
              MiningVisuals.rigAsset(rig.placement.tier),
              width: cellSize + 12,
              height: cellSize + 12,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const SizedBox(),
            ),
          ),
        ),
    ],
  );
}

class MiningGridPainter extends CustomPainter {
  MiningGridPainter({
    required this.width,
    required this.height,
    required this.deployableCells,
    required this.upgradeableCells,
    this.moveCells = const <MiningGridCell>{},
    this.hoveredCell,
  });

  final int width;
  final int height;
  final Set<MiningGridCell> deployableCells;
  final Set<MiningGridCell> upgradeableCells;

  /// Legal direct-move destinations for a placed drag, filled like deployables.
  final Set<MiningGridCell> moveCells;

  /// Legal hovered destination, outlined on top of the fill/rings.
  final MiningGridCell? hoveredCell;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = miningGridCellSize;
    final highlight = Paint()..color = const Color.fromRGBO(83, 212, 232, .16);
    for (final cellPos in {...deployableCells, ...moveCells}) {
      canvas.drawRect(
        Rect.fromLTWH(cellPos.x * cell, cellPos.y * cell, cell, cell),
        highlight,
      );
    }
    final upgradeRing = Paint()
      ..color = _upgradeGold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final cellPos in upgradeableCells) {
      canvas.drawRect(
        Rect.fromLTWH(
          cellPos.x * cell,
          cellPos.y * cell,
          cell,
          cell,
        ).deflate(1),
        upgradeRing,
      );
    }
    final hover = hoveredCell;
    if (hover != null) {
      final hoverRing = Paint()
        ..color = upgradeableCells.contains(hover)
            ? _upgradeGold
            : const Color(0xFF53D4E8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3;
      canvas.drawRect(
        Rect.fromLTWH(hover.x * cell, hover.y * cell, cell, cell).deflate(2),
        hoverRing,
      );
    }
    final line = Paint()
      ..color = Colors.white.withAlpha(20)
      ..strokeWidth = 1;
    for (var x = 0; x <= width; x++) {
      canvas.drawLine(
        Offset(x * cell, 0),
        Offset(x * cell, height * cell),
        line,
      );
    }
    for (var y = 0; y <= height; y++) {
      canvas.drawLine(
        Offset(0, y * cell),
        Offset(width * cell, y * cell),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(MiningGridPainter oldDelegate) =>
      oldDelegate.width != width ||
      oldDelegate.height != height ||
      oldDelegate.hoveredCell != hoveredCell ||
      !setEquals(oldDelegate.deployableCells, deployableCells) ||
      !setEquals(oldDelegate.upgradeableCells, upgradeableCells) ||
      !setEquals(oldDelegate.moveCells, moveCells);
}

/// The gold ring an idle-strip tap puts around the rig it framed. It zooms in
/// onto the cell, holds, then fades; reduced motion keeps a static ring with
/// no scale or fade. Pointer-transparent and semantics-excluded, so the rig
/// below stays tappable and long-pressable.
class _IdleRigHighlight extends StatelessWidget {
  const _IdleRigHighlight({
    required this.sequence,
    required this.reducedMotion,
  });

  final int sequence;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    Widget ring(double scale, double opacity) => Opacity(
      opacity: opacity,
      child: Transform.scale(
        scale: scale,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _upgradeGold.withValues(alpha: .16),
            border: Border.all(color: _upgradeGold, width: 3),
          ),
        ),
      ),
    );
    return IgnorePointer(
      key: const Key('mining-idle-rig-highlight'),
      child: ExcludeSemantics(
        child: reducedMotion
            ? ring(1, 1)
            : TweenAnimationBuilder<double>(
                key: ValueKey<int>(sequence),
                tween: Tween(begin: 0, end: 1),
                duration: _idleRigHighlightDuration,
                builder: (context, t, _) => ring(
                  1 + .6 * (1 - Curves.easeOut.transform(math.min(1, t / .4))),
                  t < .6 ? 1 : (1 - t) / .4,
                ),
              ),
      ),
    );
  }
}

/// Dashed/dim marker over a placed drag's source cell.
class _RigSourceOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = Colors.black.withValues(alpha: .28));
    final dash = Paint()
      ..color = const Color(0xFF53D4E8).withValues(alpha: .85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()..addRect(rect.deflate(1.5));
    const dashLength = 5.0;
    const gap = 3.5;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), dash);
        distance = end + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_RigSourceOverlayPainter oldDelegate) => false;
}
