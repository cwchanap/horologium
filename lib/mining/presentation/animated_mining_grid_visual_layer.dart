import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

/// Stable deposit key derived from authored geometry, matching the grid
/// map's `x-y-size` contract for banded-grid resources.
String _depositKey(MiningDepositDefinition definition) =>
    '${definition.x}-${definition.y}-${definition.size}';

/// A rig eligible to swing for one impact sequence, snapshotted so a replaced,
/// recalled or moved rig cannot inherit the swing and an unlimited strike has
/// no fabricated damage number. [damage] is the observed HP loss apportioned to
/// this rig's previous drain; it is null for unlimited mines.
class MiningStrikeSnapshot {
  const MiningStrikeSnapshot({
    required this.target,
    required this.tier,
    required this.damage,
  });

  final MiningDepositDefinition target;
  final RigTier tier;
  final double? damage;
}

/// Presentation-only result of diffing two site views for one impact sequence.
class MiningImpactPlan {
  const MiningImpactPlan({
    required this.exhaust,
    required this.exhaustStartStages,
    required this.strikes,
  });

  final Set<MiningDepositDefinition> exhaust;
  final Map<MiningDepositDefinition, int> exhaustStartStages;
  final Map<MiningGridCell, MiningStrikeSnapshot> strikes;
}

int _stageForHp(double? maxHp, double? remainingHp) {
  if (maxHp == null || remainingHp == null || maxHp <= 0) return 1;
  final fraction = (remainingHp / maxHp).clamp(0.0, 1.0);
  if (fraction >= .75) return 1;
  if (fraction >= .5) return 2;
  if (fraction >= .25) return 3;
  return 4;
}

/// Derives one impact sequence from the previous and current views only: a rig
/// present in both with the same tier on a previously working mine. Unlimited
/// production requires actual cargo growth; finite production requires an
/// actual HP decrease, which includes the positive-to-zero final strike.
/// Finite strike damage uses the observed HP loss apportioned by the previous
/// working rigs' published drain rates, so a final dry strike never reads -0.
@visibleForTesting
MiningImpactPlan planMiningImpact({
  required MineSiteView previous,
  required MineSiteView current,
}) {
  final oldDeposits = {
    for (final deposit in previous.deposits) deposit.definition: deposit,
  };
  final newDeposits = {
    for (final deposit in current.deposits) deposit.definition: deposit,
  };
  final oldRigs = {for (final rig in previous.rigs) rig.placement.cell: rig};
  final cargoGrew = current.cargo > previous.cargo;
  final exhaust = <MiningDepositDefinition>{};
  final exhaustStartStages = <MiningDepositDefinition, int>{};
  final strikes = <MiningGridCell, MiningStrikeSnapshot>{};

  /// Previous working drain per finite deposit, used to split actual HP loss.
  final oldDrainByDeposit =
      <MiningDepositDefinition, Map<MiningGridCell, double>>{};
  for (final rig in previous.rigs) {
    final deposit = oldDeposits[rig.target];
    final drain = rig.drainPerSecond;
    if (deposit == null ||
        deposit.maxHp == null ||
        (deposit.remainingHp ?? 0) <= 0 ||
        drain == null ||
        drain <= 0) {
      continue;
    }
    (oldDrainByDeposit[rig.target] ??= {})[rig.placement.cell] = drain;
  }

  for (final rig in current.rigs) {
    final oldRig = oldRigs[rig.placement.cell];
    if (oldRig == null || oldRig.placement.tier != rig.placement.tier) {
      continue;
    }
    final oldDeposit = oldDeposits[rig.target];
    final newDeposit = newDeposits[rig.target];
    if (oldDeposit == null || newDeposit == null) continue;
    if (newDeposit.maxHp == null) {
      if (!cargoGrew) continue;
      strikes[rig.placement.cell] = MiningStrikeSnapshot(
        target: rig.target,
        tier: rig.placement.tier,
        damage: null,
      );
      continue;
    }
    final oldHp = oldDeposit.remainingHp;
    final newHp = newDeposit.remainingHp;
    // Null is full for a finite mine; a dry previous view cannot strike until
    // a later productive tick after refill.
    if (oldHp == null || newHp == null || oldHp <= 0 || newHp >= oldHp) {
      continue;
    }
    final losses = oldDrainByDeposit[rig.target] ?? const {};
    final totalDrain = losses.values.fold<double>(0, (sum, v) => sum + v);
    final oldDrain = losses[rig.placement.cell] ?? 0;
    final share = totalDrain > 0
        ? oldDrain / totalDrain
        : 1 / current.rigs.where((other) => other.target == rig.target).length;
    strikes[rig.placement.cell] = MiningStrikeSnapshot(
      target: rig.target,
      tier: rig.placement.tier,
      damage: (oldHp - newHp) * share,
    );
    if (newHp == 0) {
      exhaust.add(rig.target);
      exhaustStartStages[rig.target] = _stageForHp(oldDeposit.maxHp, oldHp);
    }
  }
  return MiningImpactPlan(
    exhaust: exhaust,
    exhaustStartStages: exhaustStartStages,
    strikes: strikes,
  );
}

/// HPA-451 authored art/animation for an animated mine site grid, drawn from
/// one [MiningDepositFrames] family. Owns only visuals: one impact controller,
/// one S1 idle controller, finite frame precache, the stalled-first-impact
/// drop, and the presentation-only strike snapshot for the live impact. Real
/// HP comes from the view; this layer never mutates or persists it.
class AnimatedMiningGridVisualLayer extends StatefulWidget {
  const AnimatedMiningGridVisualLayer({
    super.key,
    required this.view,
    required this.frames,
    required this.impactSequence,
    this.impactEpoch = 0,
    required this.reducedMotion,
    required this.cellSize,
    this.onMiningImpact,
  });

  final MineSiteView view;
  final MiningDepositFrames frames;
  final int impactSequence;

  /// Shell-owned background invalidation marker. A change stops any active or
  /// pending strike without firing a synthetic sequence.
  final int impactEpoch;
  final bool reducedMotion;
  final double cellSize;
  final VoidCallback? onMiningImpact;

  /// Renderer-dependent frame decode is skipped on web test platforms. Widget
  /// tests that assert impact composition set this to true so frame readiness
  /// is controlled without decoding assets. Production never sets it.
  @visibleForTesting
  static bool debugTreatFramesAsReady = false;

  @override
  State<AnimatedMiningGridVisualLayer> createState() =>
      _AnimatedMiningGridVisualLayerState();
}

class _AnimatedMiningGridVisualLayerState
    extends State<AnimatedMiningGridVisualLayer>
    with TickerProviderStateMixin {
  late final AnimationController _impactController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
    animationBehavior: AnimationBehavior.preserve,
    value: 1,
  );

  late final AnimationController _idleController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
    animationBehavior: AnimationBehavior.preserve,
  );

  /// Maximum wait for the finite deposit frames to decode before dropping the
  /// first one-shot impact. Production decode for these small PNGs normally
  /// completes well under this budget, so the authored hit/exhaust frames are
  /// ready before the first impact. The cap only triggers when decode stalls
  /// (cold web, or headless tests where the platform asset channel does not
  /// pump); in that case the pending impact is dropped (kept static) rather
  /// than fired against unresolved frames. Readiness stays tied to actual
  /// [Future.wait] completion, so later impacts animate once the frames really
  /// decode. The visual never hangs waiting on images.
  static const Duration _firstImpactDeferBudget = Duration(milliseconds: 200);

  /// True while a precache attempt is in flight or has resolved ready. An
  /// attempt that settles failed flips this back so a later dependency
  /// change or deferred impact retries the family instead of leaving the
  /// layer quiet until the site is reopened.
  bool _framesPrecached = false;
  bool _framesReady = false;
  int? _pendingImpactSequence;

  bool get _effectiveFramesReady =>
      _framesReady || AnimatedMiningGridVisualLayer.debugTreatFramesAsReady;

  /// Deposits that actually exhausted during the current (or deferred) impact
  /// sequence. Only these play the authored exhaust beat; every dry deposit
  /// still renders its stage-4 plate from real HP.
  final Set<MiningDepositDefinition> _exhaustDeposits = {};
  final Set<MiningDepositDefinition> _pendingExhaustDeposits = {};
  final Map<MiningDepositDefinition, int> _exhaustStartStages = {};
  final Map<MiningDepositDefinition, int> _pendingExhaustStartStages = {};

  /// Rig cells eligible to swing for the current (or deferred) sequence, with
  /// the target/tier they had when the impact was detected. Unlimited strikes
  /// carry a null drain and render no damage label.
  final Map<MiningGridCell, MiningStrikeSnapshot> _strikingRigs = {};
  final Map<MiningGridCell, MiningStrikeSnapshot> _pendingStrikingRigs = {};

  /// Counts settled-failed precache attempts the family has recovered from.
  /// Keys every deposit frame [Image]: a mounted Image stays subscribed to
  /// its failed completer because [Image.didUpdateWidget] re-resolves only
  /// on provider inequality, and a rebuilt [AssetImage] of the same path is
  /// value-equal, so recovery must hand each frame widget a new key to make
  /// it subscribe to the valid completer.
  int _frameEpoch = 0;

  /// Whether the latest precache attempt settled failed. Gates
  /// [_frameEpoch]: only a recovery remounts the frame widgets; the common
  /// cold-decode settle leaves already-healthy Images on their streams.
  bool _frameFamilyFailed = false;

  /// Single contact latch for the current impact timeline: opened by a real
  /// impact, closed by the first valid strike tick. Gates both the arm swing
  /// and the SFX callback so one strike resolves exactly once.
  bool _impactContactHandled = true;

  /// The safety-cap timer for the deferred first impact. Tracked so it can be
  /// cancelled in [dispose]; otherwise a cold-cache deferral that outlives the
  /// widget (e.g. headless web tests where the asset channel never pumps)
  /// leaves a pending timer after the tree is torn down.
  Timer? _deferTimer;

  /// The grid map keys this layer per site, so a State never changes site.
  late final String _keyPrefix = MiningVisuals.siteKeyPrefix(
    widget.view.siteId,
  );

  @override
  void initState() {
    super.initState();
    _impactController.addListener(_notifyMiningImpact);
    _syncIdleController();
  }

  void _notifyMiningImpact() {
    if (_impactContactHandled || _impactController.value < .46) return;
    // A frame delayed past the strike (including background/resume) is a late
    // miss: it stays quiet and never marks handled, so no stale sound plays.
    if (_impactController.value >= .62) return;
    _impactContactHandled = true;
    if (!widget.reducedMotion && _strikingRigs.isNotEmpty) {
      widget.onMiningImpact?.call();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_framesPrecached) _precacheFrames();
  }

  void _precacheFrames() {
    _framesPrecached = true;
    final paths = widget.frames.all;
    final configuration = createLocalImageConfiguration(context);
    final providers = [for (final path in paths) AssetImage(path)];
    // If every frame is already cached and decoded (e.g. warmed by a prior
    // precache or another visual), mark ready synchronously. This avoids
    // relying on [Future.wait] completion in fake-async test environments where
    // [precacheImage] may not resolve during [tester.pump]; in production it
    // skips a redundant async round-trip when the cache is already warm.
    if (providers.every((p) => _isImageReady(p, configuration))) {
      _markFramesReady();
      return;
    }
    // A missing or undecodable frame is not a stall: the family's
    // errorBuilder fallbacks render while readiness stays false so impacts
    // keep deferring instead of firing against unresolved art. A decode
    // failure leaves the provider's failed completer pending in the image
    // cache, so evict it with the same configuration or every retry would
    // resolve the same errored stream instead of reloading.
    var failed = false;
    final future = Future.wait([
      for (final p in providers)
        precacheImage(
          p,
          context,
          onError: (Object _, StackTrace? _) {
            failed = true;
            unawaited(p.evict(configuration: configuration));
          },
        ),
    ]);
    unawaited(
      future.then((_) {
        if (!mounted || _framesReady) return;
        if (failed) {
          // Free the latch so a later dependency change or deferred impact
          // retries the family: a transient failure does not disable the
          // layer for the rest of the State's lifetime. Readiness stays
          // false either way, so unresolved art still never fires.
          _framesPrecached = false;
          _frameFamilyFailed = true;
          return;
        }
        _markFramesReady();
      }),
    );
  }

  /// Synchronously checks whether [provider] has a decoded image available in
  /// the [ImageCache]. The [ImageStreamListener] fires with
  /// `synchronousCall = true` when the completer already holds an [ImageInfo],
  /// which only happens for cache hits that have finished decoding.
  bool _isImageReady(ImageProvider provider, ImageConfiguration configuration) {
    final stream = provider.resolve(configuration);
    var ready = false;
    late ImageStreamListener listener;
    listener = ImageStreamListener((_, synchronousCall) {
      if (synchronousCall) ready = true;
    });
    stream.addListener(listener);
    stream.removeListener(listener);
    return ready;
  }

  void _fireImpact(
    Set<MiningDepositDefinition> exhaust,
    Map<MiningDepositDefinition, int> exhaustStartStages,
    Map<MiningGridCell, MiningStrikeSnapshot> strikes,
  ) {
    _impactContactHandled = false;
    _impactController.forward(from: 0);
    _exhaustDeposits
      ..clear()
      ..addAll(exhaust);
    _exhaustStartStages
      ..clear()
      ..addAll(exhaustStartStages);
    _strikingRigs
      ..clear()
      ..addAll(strikes);
  }

  void _deferImpact(
    int sequence,
    Set<MiningDepositDefinition> exhaust,
    Map<MiningDepositDefinition, int> exhaustStartStages,
    Map<MiningGridCell, MiningStrikeSnapshot> strikes,
  ) {
    _impactContactHandled = true;
    _pendingImpactSequence = sequence;
    _pendingExhaustDeposits
      ..clear()
      ..addAll(exhaust);
    _pendingExhaustStartStages
      ..clear()
      ..addAll(exhaustStartStages);
    _pendingStrikingRigs
      ..clear()
      ..addAll(strikes);
    // Park the controller at the start of the timeline so the resting stage
    // plate shows while the finite hit/exhaust frames finish decoding. Only
    // the forward that drives through those frames waits for decode.
    _exhaustDeposits.clear();
    _exhaustStartStages.clear();
    _strikingRigs.clear();
    _impactController.value = 0;
    _deferTimer?.cancel();
    _deferTimer = Timer(_firstImpactDeferBudget, () {
      if (!mounted || _framesReady) return;
      // Decode stalled past the safety budget. Drop this one impact and keep
      // the grid static instead of firing the one-shot against unresolved
      // frames. Readiness stays owned by the precache [Future.wait] completion
      // above, so later impacts animate correctly once the frames really
      // decode. No historical replay: the pending sequence is discarded.
      _deferTimer = null;
      _pendingImpactSequence = null;
      _pendingExhaustDeposits.clear();
      _pendingExhaustStartStages.clear();
      _pendingStrikingRigs.clear();
      _impactController.value = 1;
    });
    // A previous attempt that settled failed freed its latch: retry the
    // family while this impact waits out its defer budget. A fast success
    // flushes only this live pending sequence; impacts already dropped by
    // the timer above stay dropped and never replay.
    if (!_framesPrecached) _precacheFrames();
  }

  /// Marks the family decoded and replays a live pending impact. When the
  /// family is recovering from a settled-failed attempt, also remounts the
  /// frame Images under a new epoch key so they subscribe to the valid
  /// completer — a same-provider rebuild would keep each mounted Image on
  /// its errored stream (and its errorBuilder) indefinitely. The setState
  /// rebuild covers the static AnimatedBuilder.child subtree, which never
  /// recomposes on animation ticks.
  void _markFramesReady() {
    _framesReady = true;
    if (_frameFamilyFailed) {
      _frameFamilyFailed = false;
      setState(() => _frameEpoch++);
    }
    _flushPendingImpact();
  }

  void _flushPendingImpact() {
    final pending = _pendingImpactSequence;
    if (pending == null) return;
    _pendingImpactSequence = null;
    if (widget.impactSequence != pending || widget.view.rigs.isEmpty) {
      _pendingExhaustDeposits.clear();
      _pendingExhaustStartStages.clear();
      _pendingStrikingRigs.clear();
      return;
    }
    final exhaust = {..._pendingExhaustDeposits};
    final exhaustStartStages = {..._pendingExhaustStartStages};
    final strikes = {..._pendingStrikingRigs};
    _pendingExhaustDeposits.clear();
    _pendingExhaustStartStages.clear();
    _pendingStrikingRigs.clear();
    if (exhaust.isEmpty && strikes.isEmpty) return;
    _fireImpact(exhaust, exhaustStartStages, strikes);
  }

  /// Eligibility for one foreground impact sequence, derived only from the
  /// previous and current views via [planMiningImpact].
  MiningImpactPlan _impactEligibility(MineSiteView oldView) =>
      planMiningImpact(previous: oldView, current: widget.view);

  /// Drops snapshot entries whose rig was recalled, replaced or moved and
  /// exhaust beats whose mine refilled. A new impact sequence replaces both
  /// sets, so a stale beat never resumes later.
  void _pruneImpactState() {
    final liveRigs = {
      for (final rig in widget.view.rigs) rig.placement.cell: rig.placement,
    };
    void pruneStrikes(Map<MiningGridCell, MiningStrikeSnapshot> snapshot) {
      snapshot.removeWhere((cell, strike) {
        final placement = liveRigs[cell];
        return placement == null || placement.tier != strike.tier;
      });
    }

    pruneStrikes(_strikingRigs);
    pruneStrikes(_pendingStrikingRigs);
    final dryDeposits = {
      for (final deposit in widget.view.deposits)
        if (deposit.isExhausted) deposit.definition,
    };
    _exhaustDeposits.removeWhere(
      (definition) => !dryDeposits.contains(definition),
    );
    _exhaustStartStages.removeWhere(
      (definition, _) => !dryDeposits.contains(definition),
    );
    _pendingExhaustDeposits.removeWhere(
      (definition) => !dryDeposits.contains(definition),
    );
    _pendingExhaustStartStages.removeWhere(
      (definition, _) => !dryDeposits.contains(definition),
    );
  }

  /// Stops every active/deferred strike and returns to the resting frame. Used
  /// for an empty rig set and for a background transition (impact epoch).
  void _invalidateImpacts() {
    _impactContactHandled = true;
    _impactController.stop();
    _impactController.value = 1;
    _exhaustDeposits.clear();
    _exhaustStartStages.clear();
    _strikingRigs.clear();
    _pendingExhaustDeposits.clear();
    _pendingExhaustStartStages.clear();
    _pendingStrikingRigs.clear();
    _pendingImpactSequence = null;
    _deferTimer?.cancel();
    _deferTimer = null;
  }

  @override
  void didUpdateWidget(AnimatedMiningGridVisualLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.impactEpoch != oldWidget.impactEpoch) {
      _invalidateImpacts();
    } else if (widget.view.rigs.isEmpty) {
      _invalidateImpacts();
    } else if (widget.impactSequence != oldWidget.impactSequence) {
      final eligibility = _impactEligibility(oldWidget.view);
      if (eligibility.exhaust.isEmpty && eligibility.strikes.isEmpty) {
        _invalidateImpacts();
      } else if (_effectiveFramesReady) {
        _fireImpact(
          eligibility.exhaust,
          eligibility.exhaustStartStages,
          eligibility.strikes,
        );
      } else {
        _deferImpact(
          widget.impactSequence,
          eligibility.exhaust,
          eligibility.exhaustStartStages,
          eligibility.strikes,
        );
      }
    } else {
      _pruneImpactState();
    }
    _syncIdleController();
  }

  /// One positioned deposit body. Unmined deposits render the current stage
  /// plate dimmed; mined deposits render the animated frame for tick [t].
  Positioned _depositNode(MineSiteDepositView deposit, double cell, double t) =>
      Positioned(
        key: Key('$_keyPrefix-deposit-${_depositKey(deposit.definition)}'),
        left: deposit.definition.x * cell,
        top: deposit.definition.y * cell,
        width: deposit.definition.size * cell,
        height: deposit.definition.size * cell,
        child: OverflowBox(
          maxWidth: depositVisualSize(deposit.definition.size),
          maxHeight: depositVisualSize(deposit.definition.size),
          alignment: Alignment.center,
          child: Image.asset(
            _depositAsset(deposit, t),
            key: ValueKey('frame-$_frameEpoch'),
            width: depositVisualSize(deposit.definition.size),
            height: depositVisualSize(deposit.definition.size),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => const SizedBox(),
            // Mined art stays full; surveyed-but-unmined dims; unsurveyed
            // dims further so locked resources read differently from
            // surveyed peers without floating lock badges.
            opacity: deposit.minerCount > 0
                ? null
                : AlwaysStoppedAnimation(deposit.isSurveyed ? .62 : .35),
          ),
        ),
      );

  /// One damage label per eligible finite strike for a valid contact's
  /// post-contact tail (0.46 <= t < 1.0), anchored at the rig→target
  /// midpoint. Normal motion drifts upward and fades toward timeline end;
  /// reduced motion fades in place. Gated on the contact latch and the
  /// snapshot, so cold-drop, late-miss and unlimited strikes render nothing.
  Widget? _damageLabel(MineSiteRigView rig, double cell) {
    if (!_impactContactHandled) return null;
    final strike = _strikingRigs[rig.placement.cell];
    final damage = strike?.damage;
    if (strike == null || damage == null) return null;
    final t = _t;
    if (t < .46 || t >= 1.0) return null;
    final tail = (t - .46) / .54;
    // Keep every damage label inside its rig cell, below the top tier chip and
    // clear of the target's HP row. Rig-side placement keeps both the HP
    // fraction and the strike number readable at once.
    final drift = widget.reducedMotion ? 0.0 : tail * 10;
    final left = rig.placement.cell.x * cell + (cell - 48) / 2;
    final bottomLimit = (rig.placement.cell.y + 1) * cell - 14;
    final top = math.min(
      rig.placement.cell.y * cell + miningRigChipClearance + 4 + drift,
      rig.isIdle ? bottomLimit - 15 : bottomLimit,
    );
    return Positioned(
      key: Key(
        '$_keyPrefix-damage-'
        '${rig.placement.cell.x}-${rig.placement.cell.y}',
      ),
      left: left,
      top: top,
      width: 48,
      child: ExcludeSemantics(
        child: Opacity(
          opacity: (1 - tail).clamp(0.0, 1.0),
          child: Text(
            '-${_formatDamage(damage)}',
            textAlign: TextAlign.center,
            // Scene-space chrome like the chip it clears: text scale must not
            // grow the label past the fixed clearance above the chip band.
            textScaler: TextScaler.noScaling,
            style: const TextStyle(
              color: MiningTheme.primaryText,
              fontSize: 11,
              fontWeight: FontWeight.w900,
              shadows: [Shadow(color: Colors.black, blurRadius: 3)],
            ),
          ),
        ),
      ),
    );
  }

  String _formatDamage(double damage) {
    if (damage <= 0) return '0';
    // A real non-zero loss below one decimal must never render as -0.0.
    if (damage < .1) return '<0.1';
    return damage == damage.roundToDouble()
        ? damage.toStringAsFixed(0)
        : damage.toStringAsFixed(1);
  }

  @override
  Widget build(BuildContext context) {
    final cell = widget.cellSize;
    // Unmined resources never depend on the animation tick: they live in
    // AnimatedBuilder.child so a per-frame rebuild recomposes only the at
    // most four mined resources and the rigs. The RepaintBoundary moves the
    // static subtree into its own composited layer, so per-frame repaints of
    // the parent Stack composite the retained layer instead of re-painting
    // every unmined resource. Parent rebuilds caused by gameplay state
    // naturally reconstruct static vs animated membership.
    final staticResources = RepaintBoundary(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final deposit in widget.view.deposits)
            if (deposit.minerCount == 0) _depositNode(deposit, cell, 1),
        ],
      ),
    );
    return AnimatedBuilder(
      animation: Listenable.merge([_impactController, _idleController]),
      child: staticResources,
      builder: (context, staticLayer) => Stack(
        clipBehavior: Clip.none,
        children: [
          staticLayer!,
          for (final deposit in widget.view.deposits)
            if (deposit.minerCount > 0) _depositNode(deposit, cell, _t),
          for (final rig in widget.view.rigs)
            Positioned(
              left: rig.placement.cell.x * cell,
              top: rig.placement.cell.y * cell,
              width: cell,
              height: cell,
              child: OverflowBox(
                maxWidth: cell + 12,
                maxHeight: cell + 12,
                alignment: Alignment.center,
                child: _rigRobot(rig, _t, cell),
              ),
            ),
          for (final rig in widget.view.rigs)
            if (_damageLabel(rig, cell) case final label?) label,
        ],
      ),
    );
  }

  double get _t => _impactController.value.clamp(0.0, 1.0).toDouble();

  /// The robot mirrors horizontally only when its deposit sits to its right,
  /// so the articulated arm always strikes toward the resource. The chassis is
  /// never rotated vertically for deposits above or below.
  Widget _rigRobot(MineSiteRigView rig, double t, double cell) {
    final rigCenterX = rig.placement.cell.x + .5;
    final targetCenterX = rig.target.x + rig.target.size / 2;
    final mirror = targetCenterX > rigCenterX;
    final cellKey = '${rig.placement.cell.x}-${rig.placement.cell.y}';
    // Only a rig in the current sequence's snapshot swings; every other rig
    // rests at zero through the timeline.
    final striking = _strikingRigs.containsKey(rig.placement.cell);
    return Transform(
      key: Key('$_keyPrefix-robot-flip-$cellKey'),
      alignment: Alignment.center,
      transform: Matrix4.diagonal3Values(mirror ? -1 : 1, 1, 1),
      child: SizedBox(
        key: Key('$_keyPrefix-robot-$cellKey'),
        width: cell + 12,
        height: cell + 12,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            Transform(
              key: Key('$_keyPrefix-robot-body-transform-$cellKey'),
              transform: Matrix4.identity(),
              child: Image.asset(
                MiningVisuals.miningRobotBodyAsset(rig.placement.tier),
                width: cell + 12,
                height: cell + 12,
                errorBuilder: (context, error, stackTrace) => const SizedBox(),
              ),
            ),
            Transform.rotate(
              key: Key('$_keyPrefix-robot-arm-transform-$cellKey'),
              alignment: const Alignment(.33, -.24),
              angle: widget.reducedMotion || !striking ? 0 : _armAngle(t),
              child: Image.asset(
                MiningVisuals.miningRobotArmAsset(rig.placement.tier),
                width: cell + 12,
                height: cell + 12,
                errorBuilder: (context, error, stackTrace) => const SizedBox(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _depositAsset(MineSiteDepositView deposit, double t) {
    final stage = _stageForDeposit(deposit);
    if (deposit.minerCount == 0 || widget.reducedMotion) {
      return widget.frames.stage(stage);
    }
    if (_exhaustDeposits.contains(deposit.definition)) {
      final startStage = _exhaustStartStages[deposit.definition] ?? 3;
      if (t < .24) return widget.frames.stage(startStage);
      // The authored beat rebuilds stage 3 into stage 4. A deposit already at
      // stage 4 must not flash healthier intermediate art.
      if (startStage >= 4) return widget.frames.stage(4);
      if (t < .64) {
        final frame = ((t - .24) * 10).floor().clamp(0, 3).toInt() + 1;
        return widget.frames.exhaust(frame);
      }
      return widget.frames.stage(4);
    }
    final striking = _strikingRigs.values.any(
      (strike) => strike.target == deposit.definition,
    );
    if (striking && stage == 1 && t >= .24 && t < .49) {
      final frame = ((t - .24) * 12).floor().clamp(0, 2).toInt() + 1;
      return widget.frames.hit(frame);
    }
    if (stage == 1) {
      final frame = (_idleController.value * 4).floor() % 4 + 1;
      return widget.frames.idle(frame);
    }
    return widget.frames.stage(stage);
  }

  /// Authored art stage from real effective HP: a full mine is stage 1 and a
  /// dry one is stage 4. Unlimited mines have no HP and stay healthy.
  int _stageForDeposit(MineSiteDepositView deposit) =>
      _stageForHp(deposit.maxHp, deposit.remainingHp);

  void _syncIdleController() {
    final shouldAnimate =
        !widget.reducedMotion &&
        widget.view.deposits.any(
          (deposit) =>
              deposit.minerCount > 0 &&
              (deposit.maxHp == null || (deposit.remainingHp ?? 0) > 0) &&
              _stageForDeposit(deposit) == 1,
        );
    if (shouldAnimate) {
      if (!_idleController.isAnimating) {
        _idleController.value = 0;
        _idleController.repeat();
      }
    } else {
      _idleController.stop();
      _idleController.value = 0;
    }
  }

  double _armAngle(double t) {
    if (t <= .24) return _lerp(0, -.36, _easeOut(t / .24));
    if (t <= .46) {
      return _lerp(-.36, .45, _easeOut((t - .24) / .22));
    }
    if (t <= .62) return _lerp(.45, -.16, _easeOut((t - .46) / .16));
    if (t <= .78) return _lerp(-.16, 0, _easeOut((t - .62) / .16));
    return 0;
  }

  double _easeOut(double amount) {
    final inverse = 1 - amount;
    return 1 - inverse * inverse;
  }

  double _lerp(double start, double end, double amount) =>
      start + (end - start) * amount.clamp(0.0, 1.0);

  @override
  void dispose() {
    _deferTimer?.cancel();
    _deferTimer = null;
    _impactController.dispose();
    _idleController.dispose();
    super.dispose();
  }
}
