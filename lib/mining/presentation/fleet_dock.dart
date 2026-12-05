import 'package:flutter/material.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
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
    this.hoveredBayId,
    this.dragHint,
    this.recallGlow = false,
    this.onDragStart,
    this.onDragEnd,
    this.onHoverBay,
    this.onBayDrop,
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

  /// Raw hovered bay owned by the screen.
  final DockBayId? hoveredBayId;

  /// Release copy override for the existing hint row / FLEET label.
  final String? dragHint;

  /// A placed rig can recall, so the bay strip glows as a legal target.
  final bool recallGlow;

  final bool Function(MiningRigDragSource source)? onDragStart;
  final void Function(MiningRigDragSource source)? onDragEnd;
  final ValueChanged<DockBayId?>? onHoverBay;
  final void Function(MiningRigDragSource source, DockBayId bay)? onBayDrop;

  static const double horizontalHeight = 96;

  @override
  State<FleetDock> createState() => _FleetDockState();
}

class _FleetDockState extends State<FleetDock> {
  final Map<DockBayId, GlobalKey> _bayKeys = {
    for (final id in DockBayId.values) id: GlobalKey(),
  };
  final GlobalKey _scrollViewportKey = GlobalKey();

  /// Initiating pointer per bay, recorded on pointer down so a same-frame
  /// competing start can never reuse another finger's identity.
  final Map<DockBayId, int> _bayPointers = {};

  /// Bay sources claimed here before the shell's rebuild projects them.
  final Map<DockBayId, MiningRigDragSource> _localSources = {};

  ScrollController? _scrollController;
  bool _verticalOverflow = false;
  bool _overflowCheckScheduled = false;
  DockBayId? _hoveredBayId;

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
    if (widget.axis != FleetDockAxis.vertical && _verticalOverflow) {
      _verticalOverflow = false;
    }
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

  bool get _canStartDrag =>
      !widget.view.isBusy && widget.dragSource == null && _localSources.isEmpty;

  void _handleScroll() {
    if (widget.dragSource != null) widget.onHoverBay?.call(null);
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
        setState(() => _verticalOverflow = overflow);
      }
    });
  }

  MiningRigDragSource? _sourceForData(MiningRigDragData data) {
    final projected = widget.dragSource;
    if (projected != null) {
      return data.matches(projected) ? projected : null;
    }
    for (final source in _localSources.values) {
      if (data.matches(source)) return source;
    }
    return null;
  }

  void _startBayDrag(DockBayId id) {
    final rig = widget.view.bay(id).rig;
    final pointer = _bayPointers[id];
    if (rig == null || pointer == null) return;
    final source = MiningRigDragSource(
      session: Object(),
      pointer: pointer,
      tier: rig,
      siteId: widget.siteId,
      planetId: widget.planetId,
      bayId: id,
    );
    if (widget.onDragStart?.call(source) ?? false) {
      setState(() => _localSources[id] = source);
    }
  }

  void _endBayDrag(DockBayId id) {
    final local = _localSources.remove(id);
    final source = widget.dragSource ?? local;
    if (source == null || source.bayId != id) return;
    widget.onDragEnd?.call(source);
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

  void _updateHover(Offset global) {
    final bay = widget.view.isBusy ? null : _bayAt(global);
    if (bay == _hoveredBayId) return;
    _hoveredBayId = bay;
    widget.onHoverBay?.call(bay);
  }

  void _acceptBayDrop(MiningRigDragData data, Offset global) {
    final source = _sourceForData(data);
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
      // session and a concrete blocked outcome.
      onWillAcceptWithDetails: (_) => true,
      onMove: (details) {
        if (widget.dragSource == null && _localSources.isEmpty) return;
        _updateHover(details.offset);
      },
      onLeave: (_) {
        _hoveredBayId = null;
        widget.onHoverBay?.call(null);
      },
      onAcceptWithDetails: (details) =>
          _acceptBayDrop(details.data, details.offset),
      builder: (context, _, _) => Container(
        key: const Key('fleet-dock'),
        height: widget.axis == FleetDockAxis.horizontal
            ? FleetDock.horizontalHeight
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        color: Colors.transparent,
        foregroundDecoration: widget.recallGlow
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: MiningTheme.accent.withValues(alpha: .75),
                ),
                boxShadow: [
                  BoxShadow(
                    color: MiningTheme.accent.withValues(alpha: .25),
                    blurRadius: 12,
                  ),
                ],
              )
            : null,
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
  /// the full release sentence down to a few pixels.
  String get _landscapeHint {
    final hint = widget.dragHint;
    if (hint == null) return 'FLEET';
    const prefix = 'RELEASE TO ';
    if (!hint.startsWith(prefix)) return hint;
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
    final bay = _BayButton(
      view: widget.view.bay(bayId),
      onTap: () => widget.onBayTap(bayId),
      hovered: widget.hoveredBayId == bayId,
      dragSource:
          widget.dragSource?.bayId == bayId || _localSources.containsKey(bayId),
    );
    final measured = _bayKeys[bayId]!;
    if (widget.view.bay(bayId).rig == null) {
      return KeyedSubtree(key: measured, child: bay);
    }
    return KeyedSubtree(
      key: measured,
      child: Listener(
        onPointerDown: (event) => _bayPointers[bayId] = event.pointer,
        // Draggable builds its gesture recognizer once, so an overflow
        // measurement that changes the affinity must recreate the state.
        child: KeyedSubtree(
          key: ValueKey<String>('fleet-bay-affinity-${_affinity?.name}'),
          child: Draggable<MiningRigDragData>(
            key: ValueKey<String>('fleet-bay-drag-${bayId.name}'),
            data: MiningRigDragData.dock(bayId, widget.view.bay(bayId).rig!),
            affinity: _affinity,
            maxSimultaneousDrags: _canStartDrag ? 1 : 0,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedbackOffset: Offset.zero,
            rootOverlay: true,
            feedback: MiningRigDragGhost(tier: widget.view.bay(bayId).rig!),
            onDragStarted: () => _startBayDrag(bayId),
            onDragEnd: (_) => _endBayDrag(bayId),
            childWhenDragging: Opacity(opacity: .35, child: bay),
            child: bay,
          ),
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
        '${formatMiningCash(view.buildCost)}',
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
  Widget build(BuildContext context) => MiningHex(
    fill: const Color.fromRGBO(24, 255, 255, .1),
    border: const Color.fromRGBO(24, 255, 255, .55),
    onTap: view.canSpawn ? onSpawnRig : null,
    semanticLabel: view.spawnHint,
    child: SizedBox.expand(
      key: const Key('fleet-dock-spawn'),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (showRig)
            Image.asset(
              MiningVisuals.rigAsset(RigTier.t1),
              width: 24,
              height: 24,
            ),
          // Frontier spawn costs (`40,000`, `4.00M`) scale down to fit the hex.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.add_rounded,
                  color: MiningTheme.highlight,
                  size: showRig ? 12 : 18,
                ),
                if (showRig) const SizedBox(width: 2),
                Text(
                  formatMiningCash(view.spawnCost),
                  style: TextStyle(
                    color: MiningTheme.highlight,
                    fontSize: showRig ? 9 : 8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _BayButton extends StatelessWidget {
  const _BayButton({
    required this.view,
    required this.onTap,
    this.hovered = false,
    this.dragSource = false,
  });

  final FleetDockBayView view;
  final VoidCallback onTap;
  final bool hovered;
  final bool dragSource;

  @override
  Widget build(BuildContext context) {
    final bayName = view.id.name.toUpperCase();
    final rig = view.rig;
    final tierColor = rig != null && rig.index >= RigTier.t3.index
        ? const Color(0xFFC4AFFF)
        : MiningTheme.accent;
    final isMergeTarget = view.canMergeWithSelection;
    return Semantics(
      button: true,
      enabled: !view.isBusy,
      label: 'Dock bay $bayName: ${view.hint}',
      child: MiningHex(
        fill: view.isSelected || dragSource
            ? const Color.fromRGBO(24, 255, 255, .16)
            : isMergeTarget
            ? tierColor.withValues(alpha: .28)
            : rig == null
            ? const Color.fromRGBO(255, 255, 255, .05)
            : tierColor.withValues(alpha: .14),
        border: hovered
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
              if (rig != null)
                Positioned(
                  bottom: 1,
                  child: Text(
                    rig.name.toUpperCase(),
                    style: TextStyle(
                      color: const Color(0xFF04121A),
                      backgroundColor: tierColor,
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
