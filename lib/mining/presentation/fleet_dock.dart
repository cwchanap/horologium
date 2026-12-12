import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_merge_reward.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';

enum FleetDockAxis { horizontal, vertical }

class FleetDock extends StatefulWidget {
  const FleetDock({
    super.key,
    required this.view,
    required this.onBayTap,
    required this.onSpawnRig,
    required this.onBuildRig,
    required this.siteId,
    required this.planetId,
    this.axis = FleetDockAxis.horizontal,
    this.dragSource,
    this.mergeReward,
    this.reducedMotion = false,
    this.legalHoveredBayId,
    this.dragHint,
    this.dragHintListenable,
    this.recallGlow = false,
    this.onDragStart,
    this.onDragEnd,
    this.onDragPointer,
    this.onHoverBay,
    this.onBayDrop,
    this.resolveDragSource,
    this.visibleDragSession,
  });

  final FleetDockView view;
  final ValueChanged<DockBayId> onBayTap;
  final VoidCallback onSpawnRig;
  final ValueChanged<RigTier> onBuildRig;
  final MiningSiteId siteId;
  final MiningPlanetId planetId;
  final FleetDockAxis axis;

  /// The shell-owned drag session, read-only here.
  final MiningRigDragSource? dragSource;

  /// The shell's one confirmed merge/upgrade reward; only the target bay
  /// mounts it.
  final MiningMergeReward? mergeReward;

  /// MediaQuery.disableAnimations for the reward's static-label mode.
  final bool reducedMotion;

  /// The hovered bay only while it is a legal drop target; blocked targets keep
  /// the raw hover for their copy but no target styling.
  final DockBayId? legalHoveredBayId;

  /// Release copy override for the existing hint row / FLEET label.
  final String? dragHint;

  /// Live release copy for the landscape ghost label, which the 56dp FLEET
  /// rail has no room to show at a readable size.
  final MiningRigDragHint? dragHintListenable;

  /// A placed rig can recall, so the bay strip glows as a legal target.
  final bool recallGlow;

  final bool Function(MiningRigDragSource source)? onDragStart;
  final void Function(MiningRigDragSource source)? onDragEnd;

  /// Raw pointer of the live drag, for the clamped ghost label.
  final ValueChanged<Offset>? onDragPointer;

  /// The raw bay under the owner's pointer, or null on exit/scroll. The
  /// resolved source is carried so the screen keeps a pre-repaint hover.
  final void Function(MiningRigDragSource? source, DockBayId? bayId)?
  onHoverBay;
  final void Function(MiningRigDragSource source, DockBayId bay)? onBayDrop;

  /// Resolves a payload's per-gesture token against the shell's synchronous
  /// owner. Targets use this instead of their rebuilt [dragSource], so a drop
  /// that finishes before the shell repaints still belongs to the avatar that
  /// started it.
  final MiningRigDragSource? Function(Object session)? resolveDragSource;

  /// The shell's visible drag session: a forced cancellation hides the
  /// matching root-overlay ghost immediately.
  final ValueListenable<Object?>? visibleDragSession;

  static const double horizontalHeight = 96;

  @override
  State<FleetDock> createState() => _FleetDockState();
}

class _FleetDockState extends State<FleetDock> {
  final Map<DockBayId, GlobalKey> _bayKeys = {
    for (final id in DockBayId.values) id: GlobalKey(),
  };
  final GlobalKey _scrollViewportKey = GlobalKey();

  /// One claim per bay, referenced by its avatar payload. The claim mints the
  /// per-gesture binding from the recognizer's actual pointer; it must stay the
  /// same object for the bay's lifetime.
  final Map<DockBayId, MiningRigDragClaim> _bayClaims = {
    for (final id in DockBayId.values) id: MiningRigDragClaim(),
  };

  ScrollController? _scrollController;
  bool _verticalOverflow = false;

  /// The affinity the mounted recognizer was created with. It only changes
  /// once no drag is live: replacing a Draggable mid-drag loses its onDragEnd.
  Axis? _appliedAffinity;

  /// Bays with a live avatar. A bay leaves this set when its drag ends, or
  /// when its rig vanishes mid-drag (the unmounted Draggable then never
  /// reports the end).
  final Set<DockBayId> _activeBayDrags = {};
  bool _overflowCheckScheduled = false;

  ScrollController get _verticalScrollController =>
      _scrollController ??= ScrollController()..addListener(_handleScroll);

  @override
  void initState() {
    super.initState();
    if (widget.axis == FleetDockAxis.vertical) {
      _verticalScrollController;
    }
  }

  @override
  void didUpdateWidget(covariant FleetDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.axis == FleetDockAxis.vertical && _scrollController == null) {
      _verticalScrollController;
    }
    if (oldWidget.axis != widget.axis) {
      for (final claim in _bayClaims.values) {
        claim.end();
      }
      _activeBayDrags.clear();
    }
    if (widget.axis != FleetDockAxis.vertical && _verticalOverflow) {
      _verticalOverflow = false;
      _appliedAffinity = null;
    }
    // A source rig that disappeared mid-drag unmounted its Draggable, so the
    // claim and the active count would never be released. Free them here so
    // the bay can be dragged again and the recognizer swap is not blocked.
    var released = false;
    for (final id in DockBayId.values) {
      if (widget.view.bay(id).rig == null) {
        _bayClaims[id]!.end();
        if (_activeBayDrags.remove(id)) released = true;
      }
    }
    if (released) _applyAffinityChange();
  }

  @override
  void dispose() {
    _scrollController?.dispose();
    super.dispose();
  }

  /// A vertical dock that actually overflows may only start a rig drag
  /// sideways: a straight vertical swipe must keep scrolling the dock.
  Axis? get _affinity =>
      widget.axis == FleetDockAxis.vertical && _verticalOverflow
      ? Axis.horizontal
      : null;

  bool get _canStartDrag => !widget.view.isBusy && widget.dragSource == null;

  void _handleScroll() {
    widget.onHoverBay?.call(null, null);
  }

  void _scheduleOverflowCheck() {
    if (widget.axis != FleetDockAxis.vertical || _overflowCheckScheduled) {
      return;
    }
    _overflowCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overflowCheckScheduled = false;
      if (!mounted) return;
      final controller = _scrollController;
      final overflow =
          controller != null &&
          controller.hasClients &&
          controller.position.maxScrollExtent > .5;
      if (overflow != _verticalOverflow) {
        setState(() {
          _verticalOverflow = overflow;
          _applyAffinityChange();
        });
      }
    });
  }

  /// Moves the mounted recognizer to the measured affinity, but never during a
  /// drag: a replaced Draggable loses the onDragEnd that finalizes the session.
  void _applyAffinityChange() {
    if (_activeBayDrags.isEmpty) _appliedAffinity = _affinity;
  }

  /// Claims the shell session before the avatar exists, so a losing source in
  /// a same-frame race never builds a ghost or feeds the pointer notifier. The
  /// rig is read from the live view: the recognizer outlives builds.
  bool _claimBayDrag(DockBayId id, MiningRigDragBinding binding) {
    final rig = widget.view.bay(id).rig;
    if (rig == null) return false;
    final source = MiningRigDragSource(
      session: binding.session,
      pointer: binding.pointer,
      tier: rig,
      siteId: widget.siteId,
      planetId: widget.planetId,
      bayId: id,
    );
    return widget.onDragStart?.call(source) ?? true;
  }

  void _startBayDrag(DockBayId id) {
    _activeBayDrags.add(id);
  }

  void _endBayDrag(DockBayId id) {
    final claim = _bayClaims[id]!;
    final binding = claim.binding;
    final source = binding == null
        ? null
        : widget.resolveDragSource?.call(binding.session);
    claim.end();
    _activeBayDrags.remove(id);
    if (mounted && _activeBayDrags.isEmpty && _appliedAffinity != _affinity) {
      // The drag that blocked the recognizer swap is over; recreate it now.
      setState(_applyAffinityChange);
    }
    if (source != null) widget.onDragEnd?.call(source);
  }

  Rect? _bayRect(DockBayId id) {
    final box = _bayKeys[id]!.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final viewport = widget.axis == FleetDockAxis.vertical
        ? _scrollViewportRect()
        : null;
    // A bay scrolled past the viewport edge is not a visible target.
    return viewport == null ? rect : rect.intersect(viewport);
  }

  Rect? _scrollViewportRect() {
    final box = _scrollViewportKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  DockBayId? _bayAt(Offset global) {
    final dockBox = context.findRenderObject();
    if (dockBox is! RenderBox || !dockBox.hasSize) return null;
    if (!(dockBox.localToGlobal(Offset.zero) & dockBox.size).contains(global)) {
      return null;
    }
    for (final id in DockBayId.values) {
      final rect = _bayRect(id);
      if (rect != null && rect.contains(global)) return id;
    }
    return null;
  }

  void _updateHover(Offset global, MiningRigDragSource source) {
    widget.onHoverBay?.call(source, widget.view.isBusy ? null : _bayAt(global));
  }

  void _acceptBayDrop(MiningRigDragBinding binding, Offset global) {
    final source = widget.resolveDragSource?.call(binding.session);
    if (source == null) return;
    final bay = widget.view.isBusy ? null : _bayAt(global);
    if (bay == null) {
      // Spawn/Build/gaps are not the bay strip: an outside release rejects
      // once through the shell's finalizer.
      widget.onDragEnd?.call(source);
      return;
    }
    widget.onBayDrop?.call(source, bay);
  }

  @override
  Widget build(BuildContext context) {
    _scheduleOverflowCheck();
    return DragTarget<MiningRigDragData>(
      key: const Key('fleet-dock-drag-target'),
      // Transport accepts every rig drag; the drop gates on the matching
      // gesture and a concrete blocked outcome.
      onWillAcceptWithDetails: (_) => true,
      onMove: (details) {
        final source = widget.resolveDragSource?.call(
          details.data.binding.session,
        );
        if (source == null) return;
        _updateHover(details.offset, source);
      },
      onLeave: (data) {
        // A non-owner leaving must not erase the owner's hover.
        final session = data?.binding.session;
        if (session == null) return;
        final source = widget.resolveDragSource?.call(session);
        if (source != null) widget.onHoverBay?.call(source, null);
      },
      onAcceptWithDetails: (details) =>
          _acceptBayDrop(details.data.binding, details.offset),
      builder: (context, _, _) => Container(
        key: const Key('fleet-dock'),
        height: widget.axis == FleetDockAxis.horizontal
            ? FleetDock.horizontalHeight
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        color: Colors.transparent,
        child: widget.axis == FleetDockAxis.vertical
            ? SizedBox.expand(
                child: SingleChildScrollView(
                  key: _scrollViewportKey,
                  controller: _verticalScrollController,
                  reverse: true,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: _verticalChildren(),
                  ),
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: _horizontalChildren(),
              ),
      ),
    );
  }

  List<Widget> _horizontalChildren() => [
    SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.dragHint ?? widget.view.dockHint,
              key: const Key('fleet-dock-hint'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white54,
                fontSize: 9,
                fontWeight: FontWeight.w700,
                height: 1.2,
                letterSpacing: .6,
              ),
            ),
          ),
          if (widget.view.bestAffordableTier != null) ...[
            const SizedBox(width: 7),
            SizedBox(
              width: 96,
              height: 44,
              child: _BuildPill(
                view: widget.view,
                onBuildRig: widget.onBuildRig,
              ),
            ),
          ],
        ],
      ),
    ),
    const SizedBox(height: 4),
    Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        SizedBox(
          width: 60,
          height: 44,
          child: _SpawnHex(
            view: widget.view,
            onSpawnRig: widget.onSpawnRig,
            showRig: true,
          ),
        ),
        for (final bayId in DockBayId.values)
          SizedBox(width: 60, height: 44, child: _bay(bayId)),
      ],
    ),
  ];

  /// The 56dp FLEET row keeps the target's action legible instead of scaling
  /// the full release sentence down to a few pixels. A blocked target's full
  /// sentence stays in the ghost label; the rail only says it is blocked.
  String get _landscapeHint {
    final hint = widget.dragHint;
    if (hint == null) return 'FLEET';
    // The empty-bay copy is neutral guidance, not a blocked target.
    if (hint == emptyBayDropHint) return 'DRAG';
    const prefix = 'RELEASE TO ';
    if (!hint.startsWith(prefix)) return 'BLOCKED';
    final rest = hint.substring(prefix.length);
    if (rest == 'PLACE, UPGRADE, OR MERGE' || rest == 'MOVE OR RECALL') {
      return 'DRAG';
    }
    return rest.split(' · ').first.replaceAll(' HERE', '');
  }

  List<Widget> _verticalChildren() => [
    _FleetLabel(text: _landscapeHint),
    if (widget.view.bestAffordableTier != null) ...[
      const SizedBox(height: 6),
      SizedBox(
        width: 96,
        height: 44,
        child: _BuildPill(view: widget.view, onBuildRig: widget.onBuildRig),
      ),
    ],
    const SizedBox(height: 6),
    SizedBox(
      width: 56,
      height: 56,
      child: _SpawnHex(
        view: widget.view,
        onSpawnRig: widget.onSpawnRig,
        showRig: true,
      ),
    ),
    const SizedBox(height: 4),
    for (final bayId in DockBayId.values) ...[
      SizedBox(width: 56, height: 56, child: _bay(bayId)),
      if (bayId != DockBayId.values.last) const SizedBox(height: 4),
    ],
  ];

  Widget _bay(DockBayId bayId) {
    final claim = _bayClaims[bayId]!;
    final rig = widget.view.bay(bayId).rig;
    final bay = _BayButton(
      view: widget.view.bay(bayId),
      onTap: () => widget.onBayTap(bayId),
      hovered: widget.legalHoveredBayId == bayId,
      dragSource: widget.dragSource?.bayId == bayId,
      goldMergeTarget:
          widget.dragSource?.isDockSource == true &&
          widget.view.bay(bayId).canMergeWithSelection,
      recallTarget: widget.recallGlow,
      reward: widget.mergeReward?.bayId == bayId ? widget.mergeReward : null,
      reducedMotion: widget.reducedMotion,
    );
    final measured = _bayKeys[bayId]!;
    if (rig == null) {
      return KeyedSubtree(key: measured, child: bay);
    }
    return KeyedSubtree(
      key: measured,
      child: KeyedSubtree(
        key: ValueKey<String>('fleet-bay-affinity-${_appliedAffinity?.name}'),
        child: MiningRigDraggable(
          key: ValueKey<String>('fleet-bay-drag-${bayId.name}'),
          claim: claim,
          dataBuilder: (binding) => MiningRigDragData.dock(binding, bayId, rig),
          onClaim: (binding) => _claimBayDrag(bayId, binding),
          onDragAborted: (_) => _endBayDrag(bayId),
          affinity: _appliedAffinity,
          maxSimultaneousDrags: _canStartDrag ? 1 : 0,
          dragAnchorStrategy: (draggable, context, position) {
            widget.onDragPointer?.call(claim.avatar.anchor(position));
            return Offset.zero;
          },
          onDragUpdate: (details) {
            final session = claim.binding?.session;
            if (session == null) return;
            // Every delta advances this gesture's own position; only the
            // shell's current owner may publish it, so an old cancelled drag
            // cannot drag the label of the live one.
            final position = claim.avatar.advance(details);
            final resolve = widget.resolveDragSource;
            final owned = resolve != null
                ? resolve(session) != null
                : widget.dragSource == null ||
                      identical(widget.dragSource?.session, session);
            if (owned) widget.onDragPointer?.call(position);
          },
          feedback: MiningRigDragGhost(
            tier: rig,
            hint: widget.dragHintListenable,
            showHintLabel: widget.axis == FleetDockAxis.vertical,
            claim: claim,
            visibleSession: widget.visibleDragSession,
          ),
          onDragStarted: () => _startBayDrag(bayId),
          onDragEnd: (_) => _endBayDrag(bayId),
          childWhenDragging: Opacity(opacity: .35, child: bay),
          child: bay,
        ),
      ),
    );
  }
}

class _FleetLabel extends StatelessWidget {
  const _FleetLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 9,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.2,
      ),
    ),
  );
}

class _BuildPill extends StatelessWidget {
  const _BuildPill({required this.view, required this.onBuildRig});

  final FleetDockView view;
  final ValueChanged<RigTier> onBuildRig;

  @override
  Widget build(BuildContext context) {
    final tier = view.bestAffordableTier!;
    final enabled = view.canBuild;
    final VoidCallback? onTap = enabled ? () => onBuildRig(tier) : null;
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        'BUILD ${tier.name.toUpperCase()} · '
        '${formatMiningCompact(view.buildCost)}',
        maxLines: 1,
        style: TextStyle(
          color: enabled ? MiningTheme.highlight : Colors.white38,
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: .6,
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: view.buildHint,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const Key('fleet-dock-build'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Color.fromRGBO(24, 255, 255, enabled ? .14 : .06),
              border: Border.all(
                color: Color.fromRGBO(24, 255, 255, enabled ? .55 : .24),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(child: label),
          ),
        ),
      ),
    );
  }
}

class _SpawnHex extends StatelessWidget {
  const _SpawnHex({
    required this.view,
    required this.onSpawnRig,
    this.showRig = false,
  });

  final FleetDockView view;
  final VoidCallback onSpawnRig;
  final bool showRig;

  @override
  Widget build(BuildContext context) {
    final cost = formatMiningCompact(view.spawnCost);
    // Three-glyph-plus compact prices ('40K', '8.00M') shrink onto the
    // pointy-top hex's sloping lower edges; the banded body keeps their row
    // inside the hex's full-width band. Two-glyph prices ('25', '50') fit
    // the centered row at ordinary text scale and stay on it (golden
    // baselines pin that look), but move to the band before large text can
    // overflow the fixed-height hex.
    final banded =
        showRig &&
        (cost.length > 2 || MediaQuery.textScalerOf(context).scale(9) > 12);
    return MiningHex(
      fill: const Color.fromRGBO(24, 255, 255, .1),
      border: const Color.fromRGBO(24, 255, 255, .55),
      onTap: view.canSpawn ? onSpawnRig : null,
      semanticLabel: view.spawnHint,
      child: SizedBox.expand(
        key: const Key('fleet-dock-spawn'),
        child: banded
            ? LayoutBuilder(
                builder: (context, constraints) {
                  // The art keeps its column position while the price row
                  // rides the band between the art and the lower slopes: a
                  // 12dp strip whose scaled glyphs never reach the edges in
                  // either orientation.
                  final artTop = (constraints.maxHeight - 42) / 2;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        top: artTop,
                        left: 0,
                        right: 0,
                        child: Center(child: _rigArt()),
                      ),
                      Positioned(
                        top: artTop + 21.6,
                        left: 6,
                        right: 6,
                        height: 12,
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _priceRow(iconSize: 12, fontSize: 9),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (showRig) _rigArt(),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _priceRow(
                      iconSize: showRig ? 12 : 18,
                      fontSize: showRig ? 9 : 8,
                      gap: showRig ? 2 : 0,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  /// The rig art with the decorative adaptive tier chip riding its right
  /// half, inset past the sloping upper edges in both orientations.
  Widget _rigArt() => Stack(
    clipBehavior: Clip.none,
    alignment: Alignment.center,
    children: [
      Image.asset(
        MiningVisuals.rigAsset(view.spawnTier),
        width: 24,
        height: 24,
      ),
      if (view.spawnTier != RigTier.t1)
        Positioned(
          left: 7,
          top: 6.5,
          // Decorative chip: pinned size regardless of system text scale,
          // so it cannot grow past the hex slope into the price strip.
          child: ExcludeSemantics(
            child: MediaQuery.withNoTextScaling(
              child: _TierLabel(view.spawnTier),
            ),
          ),
        ),
    ],
  );

  Widget _priceRow({
    required double iconSize,
    required double fontSize,
    double gap = 0,
  }) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.add_rounded, color: MiningTheme.highlight, size: iconSize),
      if (gap > 0) SizedBox(width: gap),
      Text(
        formatMiningCompact(view.spawnCost),
        style: TextStyle(
          color: MiningTheme.highlight,
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );
}

/// T1/T2 rigs wear the teal accent, T3+ the lavender bay tint.
Color _tierColor(RigTier? tier) =>
    tier != null && tier.index >= RigTier.t3.index
    ? const Color(0xFFC4AFFF)
    : MiningTheme.accent;

/// A bay's tier tag; the spawn hex reuses it for the adaptive T2 chip.
class _TierLabel extends StatelessWidget {
  const _TierLabel(this.tier);

  final RigTier tier;

  @override
  Widget build(BuildContext context) => Text(
    tier.name.toUpperCase(),
    style: TextStyle(
      color: const Color(0xFF04121A),
      backgroundColor: _tierColor(tier),
      fontSize: 8,
      fontWeight: FontWeight.w800,
    ),
  );
}

class _BayButton extends StatelessWidget {
  const _BayButton({
    required this.view,
    required this.onTap,
    this.hovered = false,
    this.dragSource = false,
    this.goldMergeTarget = false,
    this.recallTarget = false,
    this.reward,
    this.reducedMotion = false,
  });

  final FleetDockBayView view;
  final VoidCallback onTap;
  final bool hovered;
  final bool dragSource;

  /// A legal merge target of the live dock drag: gold outranks the generic
  /// teal hover. Tap-selected merge targets keep the tier-coloured style.
  final bool goldMergeTarget;
  final bool recallTarget;

  /// This bay's confirmed merge reward, or null.
  final MiningMergeReward? reward;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final bayName = view.id.name.toUpperCase();
    final rig = view.rig;
    final tierColor = _tierColor(rig);
    final isMergeTarget = view.canMergeWithSelection;
    final hex = Semantics(
      button: true,
      enabled: !view.isBusy,
      label: 'Dock bay $bayName: ${view.hint}',
      child: MiningHex(
        fill: view.isSelected || dragSource
            ? const Color.fromRGBO(24, 255, 255, .16)
            : goldMergeTarget
            ? MiningTheme.warning.withValues(alpha: .28)
            : isMergeTarget
            ? tierColor.withValues(alpha: .28)
            : rig == null
            ? const Color.fromRGBO(255, 255, 255, .05)
            : tierColor.withValues(alpha: .14),
        border: goldMergeTarget
            ? MiningTheme.warning
            : hovered
            ? MiningTheme.highlight
            : view.isSelected
            ? MiningTheme.highlight
            : isMergeTarget
            ? tierColor.withValues(alpha: .9)
            : rig == null
            ? const Color.fromRGBO(255, 255, 255, .16)
            : tierColor.withValues(alpha: .6),
        onTap: view.isBusy ? null : onTap,
        child: Container(
          key: ValueKey<String>(view.id.name),
          constraints: const BoxConstraints(minHeight: 44, minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (rig == null)
                Semantics(label: 'Empty bay', child: const SizedBox.expand())
              else
                SizedBox(
                  width: rig.index >= RigTier.t3.index ? 38 : 36,
                  height: rig.index >= RigTier.t3.index ? 38 : 36,
                  child: Image.asset(
                    MiningVisuals.rigAsset(rig),
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => const Icon(
                      Icons.precision_manufacturing_rounded,
                      color: MiningTheme.accent,
                      size: 27,
                    ),
                  ),
                ),
              if (rig != null) Positioned(bottom: 1, child: _TierLabel(rig)),
            ],
          ),
        ),
      ),
    );
    // The hex always occupies the same child slot so its InkWell keeps the
    // gesture that is already down when the reward expires mid-tap.
    final content = Stack(
      // The burst must escape MiningHex's own hex clipper.
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        hex,
        if (reward != null)
          Positioned.fill(
            child: MiningMergeRewardOverlay(
              reward: reward!,
              reducedMotion: reducedMotion,
            ),
          ),
      ],
    );
    if (!recallTarget) return content;
    // A bay-only halo: Spawn, Build and the hint row are never recall targets.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MiningTheme.accent.withValues(alpha: .75)),
        boxShadow: [
          BoxShadow(
            color: MiningTheme.accent.withValues(alpha: .25),
            blurRadius: 12,
          ),
        ],
      ),
      child: content,
    );
  }
}
