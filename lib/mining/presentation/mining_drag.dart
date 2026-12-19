import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

/// Neutral copy for a dock rig released on an empty dock bay. The release
/// cancels quietly (no reject cue); the same copy hints while hovering.
const emptyBayDropHint = 'Drop it on a cell or a matching rig.';

/// One in-flight mining rig drag, owned by MiningShell beside its tap
/// selection. A dock source carries the bay that stays committed until the
/// drop; a placed source carries the cell. Capture [tier] at start so a late
/// or competing completion can never act on a different rig.
class MiningRigDragSource {
  const MiningRigDragSource({
    required this.session,
    required this.pointer,
    required this.tier,
    required this.siteId,
    required this.planetId,
    this.bayId,
    this.cell,
  }) : assert((bayId == null) != (cell == null));

  /// Identity of the gesture. A completion whose session is not the shell's
  /// current owner is stale and must stay silent.
  final Object session;

  /// The initiating pointer, so unrelated fingers cannot cancel or dispatch.
  final int pointer;
  final RigTier tier;
  final MiningSiteId siteId;
  final MiningPlanetId planetId;

  /// The occupied dock bay of a dock source; null for a placed source.
  final DockBayId? bayId;

  /// The occupied grid cell of a placed source; null for a dock source.
  final MiningGridCell? cell;

  bool get isDockSource => bayId != null;

  /// Projected dock selection while this source drags: its own bay, or null
  /// for a placed source, which lights placed merges through the view rather
  /// than a projected bay.
  DockBayId? get projectedBayId => bayId;

  /// Whether [other] is the same gesture, even if rebuilt by a later frame.
  bool sameSession(MiningRigDragSource other) =>
      identical(session, other.session) &&
      pointer == other.pointer &&
      tier == other.tier &&
      siteId == other.siteId &&
      planetId == other.planetId &&
      bayId == other.bayId &&
      cell == other.cell;
}

/// The immutable binding of one rig drag to the gesture that started it: the
/// pointer the source's own recognizer accepted and the session token its
/// avatar carries. Minted once per gesture before the avatar is built and
/// never reassigned while that avatar lives.
@immutable
class MiningRigDragBinding {
  const MiningRigDragBinding({required this.pointer, required this.session});

  final int pointer;
  final Object session;
}

/// One source widget's live gesture. [bind] runs inside the source recognizer
/// before the avatar exists and [end] after its completion, so a finger that
/// later lands on the same bay or cell can never take over, impersonate, or
/// clear the binding a live avatar carries.
class MiningRigDragClaim {
  MiningRigDragBinding? _binding;

  /// The live avatar position of this claim's gesture. It belongs to the claim,
  /// not the hosting widget, so a cancelled drag whose finger is still down can
  /// never move the accumulated position of a newer gesture.
  final MiningRigDragPointer avatar = MiningRigDragPointer();

  MiningRigDragBinding? get binding => _binding;

  MiningRigDragBinding? bind(int pointer) {
    if (_binding != null) return null;
    return _binding = MiningRigDragBinding(pointer: pointer, session: Object());
  }

  void end() => _binding = null;
}

/// The payload carried by a rig [Draggable]. [binding] identifies the exact
/// gesture, so both drop targets resolve its token against the shell's
/// synchronous owner instead of a rebuilt bay/cell prop.
class MiningRigDragData {
  const MiningRigDragData.dock(this.binding, DockBayId this.bayId, this.tier)
    : cell = null;
  const MiningRigDragData.cell(
    this.binding,
    MiningGridCell this.cell,
    this.tier,
  ) : bayId = null;

  final MiningRigDragBinding binding;
  final DockBayId? bayId;
  final MiningGridCell? cell;
  final RigTier tier;
}

/// The ghost's live handle on the release copy and pointer. The pointer is
/// the only value stored here: the label and bay flag are derived from the
/// owner's live views each time the ghost rebuilds, so no release copy is ever
/// kept as a second source of truth. [refresh] rebuilds the ghost after the
/// derivation inputs change.
class MiningRigDragHint extends ChangeNotifier {
  MiningRigDragHint({required this.labelOf, required this.overBayOf});

  /// The current release copy, derived on demand; null shows no label.
  final String? Function() labelOf;

  /// Whether the pointer is over a dock bay. The art sits over the dock's own
  /// hint row there, so the portrait ghost carries the copy above the art.
  final bool Function() overBayOf;

  Offset _pointer = Offset.zero;

  Offset get pointer => _pointer;

  set pointer(Offset value) {
    if (value == _pointer) return;
    _pointer = value;
    notifyListeners();
  }

  /// The derived copy may have changed; rebuild the listening ghost.
  void refresh() => notifyListeners();
}

/// The drag avatar's real global position. Flutter's first update after
/// acceptance reports the down point while the avatar has already advanced by
/// the accumulated slop delta, so sum the reported deltas instead of trusting
/// [DragUpdateDetails.globalPosition]. A drag `affinity` only picks the
/// initiating recognizer; the avatar itself follows both axes, so both deltas
/// accumulate.
class MiningRigDragPointer {
  Offset _position = Offset.zero;

  /// [position] is the down point passed to `dragAnchorStrategy`.
  Offset anchor(Offset position) => _position = position;

  /// The avatar position after this update.
  Offset advance(DragUpdateDetails details) => _position += details.delta;
}

/// A [Draggable] whose avatar data is minted per gesture: when its recognizer
/// accepts, the actual pointer is bound to [claim] and the avatar carries that
/// immutable binding. [claim] must stay the same object for the widget's life.
class MiningRigDraggable extends Draggable<MiningRigDragData>
    with _MiningRigDraggable {
  MiningRigDraggable({
    super.key,
    required this.claim,
    required this.dataBuilder,
    this.onClaim,
    this.onDragAborted,
    required super.child,
    required super.feedback,
    super.childWhenDragging,
    super.affinity,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.dragAnchorStrategy,
  }) : super(data: null, feedbackOffset: Offset.zero, rootOverlay: true);

  @override
  final MiningRigDragClaim claim;
  @override
  final MiningRigDragData Function(MiningRigDragBinding binding) dataBuilder;
  @override
  final bool Function(MiningRigDragBinding binding)? onClaim;
  @override
  final void Function(MiningRigDragBinding binding)? onDragAborted;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    final recognizer = switch (affinity) {
      Axis.horizontal => _RigHorizontalRecognizer(),
      Axis.vertical => _RigVerticalRecognizer(),
      null => _RigImmediateRecognizer(),
    };
    recognizer.onStart = (position) =>
        _bindAndStart(recognizer.takeAcceptedPointer(), position, onStart);
    return recognizer;
  }
}

/// The long-press variant of [MiningRigDraggable]. Its delayed recognizer
/// marks the pointer of the per-finger state whose timer actually fired, so a
/// second finger that moved first cannot own the placed rig's lift.
class MiningRigLongPressDraggable extends LongPressDraggable<MiningRigDragData>
    with _MiningRigDraggable {
  MiningRigLongPressDraggable({
    super.key,
    required this.claim,
    required this.dataBuilder,
    this.onClaim,
    this.onDragAborted,
    required super.child,
    required super.feedback,
    super.childWhenDragging,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDragEnd,
    super.dragAnchorStrategy,
  }) : super(data: null, feedbackOffset: Offset.zero, rootOverlay: true);

  @override
  final MiningRigDragClaim claim;
  @override
  final MiningRigDragData Function(MiningRigDragBinding binding) dataBuilder;
  @override
  final bool Function(MiningRigDragBinding binding)? onClaim;
  @override
  final void Function(MiningRigDragBinding binding)? onDragAborted;

  @override
  DelayedMultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) {
    final recognizer = _RigDelayedRecognizer(delay: delay);
    recognizer.onStart = (position) {
      final drag = _bindAndStart(
        recognizer.takeAcceptedPointer(),
        position,
        onStart,
      );
      if (drag != null && hapticFeedbackOnStart) {
        HapticFeedback.selectionClick();
      }
      return drag;
    };
    return recognizer;
  }
}

mixin _MiningRigDraggable on Draggable<MiningRigDragData> {
  MiningRigDragClaim get claim;
  MiningRigDragData Function(MiningRigDragBinding binding) get dataBuilder;

  /// Runs before the avatar exists; a false claim keeps the competing source
  /// from ever drawing a ghost or feeding the shared pointer notifier.
  bool Function(MiningRigDragBinding binding)? get onClaim;

  /// Runs when [onClaim] accepted but the framework declined to create the
  /// avatar (a stale `maxSimultaneousDrags`), so the source ends its claim and
  /// rolls the shell owner back silently instead of stranding it.
  void Function(MiningRigDragBinding binding)? get onDragAborted;

  @override
  MiningRigDragData? get data {
    final binding = claim.binding;
    return binding == null ? null : dataBuilder(binding);
  }

  Drag? _bindAndStart(
    int? pointer,
    Offset position,
    GestureMultiDragStartCallback onStart,
  ) {
    final binding = pointer == null ? null : claim.bind(pointer);
    if (binding == null) return null;
    final gate = onClaim;
    if (gate != null && !gate(binding)) {
      claim.end();
      return null;
    }
    final drag = onStart(position);
    // The recognizer accepted but the draggable refused another avatar.
    if (drag == null) {
      final abort = onDragAborted;
      if (abort != null) {
        abort(binding);
      } else {
        claim.end();
      }
    }
    return drag;
  }
}

/// Records the pointer of the arena entry that [acceptGesture] just accepted.
/// The immediate and directional recognizers call their starter synchronously
/// from there, so the start callback reads exactly that pointer.
mixin _AcceptedPointer on MultiDragGestureRecognizer {
  int? _acceptedPointer;

  @override
  void acceptGesture(int pointer) {
    _acceptedPointer = pointer;
    super.acceptGesture(pointer);
  }

  int? takeAcceptedPointer() {
    final pointer = _acceptedPointer;
    _acceptedPointer = null;
    return pointer;
  }
}

class _RigImmediateRecognizer extends ImmediateMultiDragGestureRecognizer
    with _AcceptedPointer {}

class _RigHorizontalRecognizer extends HorizontalMultiDragGestureRecognizer
    with _AcceptedPointer {}

class _RigVerticalRecognizer extends VerticalMultiDragGestureRecognizer
    with _AcceptedPointer {}

/// A delayed recognizer whose per-pointer state owns its pointer, including
/// when the arena accepted it before the long-press timer fired.
class _RigDelayedRecognizer extends DelayedMultiDragGestureRecognizer {
  _RigDelayedRecognizer({super.delay});

  int? _acceptedPointer;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _RigDelayedPointerState(
        event.position,
        event.kind,
        gestureSettings,
        delay,
        event.pointer,
        (pointer) => _acceptedPointer = pointer,
      );

  int? takeAcceptedPointer() {
    final pointer = _acceptedPointer;
    _acceptedPointer = null;
    return pointer;
  }
}

/// Mirrors Flutter's delayed pointer state so the starter can carry the
/// state's own pointer. Only [accepted] differs: it marks that pointer
/// immediately before the starter runs.
class _RigDelayedPointerState extends MultiDragPointerState {
  _RigDelayedPointerState(
    super.initialPosition,
    super.kind,
    super.gestureSettings,
    this.delay,
    this.pointer,
    this.markPointer,
  ) {
    _timer = Timer(delay, _delayPassed);
  }

  final Duration delay;
  final int pointer;
  final void Function(int pointer) markPointer;
  Timer? _timer;
  void Function()? _starter;

  void _delayPassed() {
    assert(_timer != null);
    assert(pendingDelta != null);
    _timer = null;
    if (_starter != null) {
      _starter!();
      _starter = null;
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) {
    assert(_starter == null);
    void start() {
      markPointer(pointer);
      starter(initialPosition);
    }

    if (_timer == null) {
      start();
    } else {
      _starter = start;
    }
  }

  @override
  void checkForResolutionAfterMove() {
    if (_timer == null) {
      assert(_starter != null);
      return;
    }
    if (pendingDelta!.distance > computeHitSlop(kind, gestureSettings)) {
      resolve(GestureDisposition.rejected);
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// The single pointer-transparent tier ghost under an active rig drag.
class MiningRigDragGhost extends StatelessWidget {
  const MiningRigDragGhost({
    super.key,
    required this.tier,
    this.hint,
    this.showHintLabel = true,
    this.claim,
    this.visibleSession,
  });

  final RigTier tier;

  /// Live release copy and pointer. Landscape draws the full label beside the
  /// art; the portrait dock keeps that copy in its own hint row.
  final MiningRigDragHint? hint;

  /// Whether [hint] always draws its label beside the art. Without it the
  /// label only shows while the pointer is over a dock bay, whose hint row
  /// the art would otherwise cover.
  final bool showHintLabel;

  /// The source claim whose session must match [visibleSession].
  final MiningRigDragClaim? claim;

  /// The shell-owned visible session: a forced cancellation hides the
  /// matching root-overlay avatar before its source pointer lifts.
  final ValueListenable<Object?>? visibleSession;

  @override
  Widget build(BuildContext context) {
    final visibleSession = this.visibleSession;
    final claim = this.claim;
    if (visibleSession == null || claim == null) return _ghost();
    return ValueListenableBuilder<Object?>(
      valueListenable: visibleSession,
      builder: (context, session, _) =>
          session != null && claim.binding?.session == session
          ? _ghost()
          : const SizedBox.shrink(),
    );
  }

  /// The art always sits this far above the pointer, so it keeps one offset
  /// from the finger over the dock, the map, and the gap between them.
  static const _artLift = -1.1;

  Widget _ghost() => SizedBox(
    key: const Key('mining-rig-drag-ghost'),
    width: 64,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        FractionalTranslation(
          translation: const Offset(-.5, _artLift),
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset(
                    MiningVisuals.rigAsset(tier),
                    width: 56,
                    height: 56,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => const Icon(
                      Icons.precision_manufacturing_rounded,
                      color: MiningTheme.accent,
                      size: 40,
                    ),
                  ),
                  Text(
                    tier.name.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF04121A),
                      backgroundColor: MiningTheme.accent,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (hint != null) _GhostHintLabel(hint: hint!, always: showHintLabel),
      ],
    ),
  );
}

/// The full release copy beside the ghost. The feedback's origin is the
/// pointer, so the label is clamped into the viewport from the live pointer
/// instead of extending off-screen at an edge.
class _GhostHintLabel extends StatelessWidget {
  const _GhostHintLabel({required this.hint, required this.always});

  final MiningRigDragHint hint;

  /// Shows the label anywhere; otherwise only over a dock bay.
  final bool always;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: hint,
    builder: (context, _) {
      final label = hint.labelOf();
      if (label == null || !(always || hint.overBayOf())) {
        return const SizedBox.shrink();
      }
      final pointer = hint.pointer;
      final viewport = MediaQuery.sizeOf(context);
      final width = math.min(168.0, viewport.width - 16);
      final left = (pointer.dx - width / 2).clamp(
        8.0,
        math.max(8.0, viewport.width - width - 8),
      );
      // Above the ghost unless the pointer is too close to the top.
      final top = (pointer.dy >= 128 ? pointer.dy - 120 : pointer.dy + 24)
          .clamp(8.0, math.max(8.0, viewport.height - 48));
      return Positioned(
        left: left - pointer.dx,
        top: top - pointer.dy,
        width: width,
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xE6060A10),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: MiningTheme.accent.withValues(alpha: .6),
              ),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9,
                fontWeight: FontWeight.w800,
                letterSpacing: .3,
                height: 1.2,
              ),
            ),
          ),
        ),
      );
    },
  );
}
