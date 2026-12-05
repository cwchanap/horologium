import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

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
  /// so a placed rig never lights deploy/upgrade/merge targets.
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

/// One source widget's pointer claims. The avatar payload carries this stable
/// object; [begin] stores the session the source minted for the gesture, so a
/// target resolves the exact gesture instead of a bay/cell+tier a later finger
/// down on the same source could impersonate.
class MiningRigDragClaim {
  final List<int> _pending = <int>[];
  Object? _session;

  /// Records a pointer down on the source. The oldest still-down pointer owns
  /// the next drag, which is how a long press fires first for the first finger.
  void down(int pointer) => _pending.add(pointer);

  void up(int pointer) => _pending.remove(pointer);

  /// The pointer that owns a start now: the pointer whose move event is being
  /// dispatched when an ordinary drag wins the arena, else the oldest finger.
  int? nextPointer({int? moving}) {
    if (_pending.isEmpty) return null;
    return _pending.contains(moving) ? moving : _pending.first;
  }

  /// Binds the gesture to [session] at [pointer]; false while another gesture
  /// still owns the claim.
  bool begin(int pointer, Object session) {
    if (_session != null || !_pending.contains(pointer)) return false;
    _session = session;
    return true;
  }

  /// Releases the gesture; the avatar can never resolve this session again.
  void end() {
    _session = null;
  }

  bool owns(Object? session) =>
      _session != null && identical(_session, session);
}

/// The payload carried by a rig [Draggable]. [claim] ties the avatar to the
/// gesture that started it; the shell-owned [MiningRigDragSource] stays the
/// authority for the live pointer and captured tier.
class MiningRigDragData {
  const MiningRigDragData.dock(this.claim, DockBayId this.bayId, this.tier)
    : cell = null;
  const MiningRigDragData.cell(this.claim, MiningGridCell this.cell, this.tier)
    : bayId = null;

  final MiningRigDragClaim claim;
  final DockBayId? bayId;
  final MiningGridCell? cell;
  final RigTier tier;
}

/// The single pointer-transparent tier ghost under an active rig drag.
class MiningRigDragGhost extends StatelessWidget {
  const MiningRigDragGhost({super.key, required this.tier, this.hint});

  final RigTier tier;

  /// Live release copy for layouts whose label area cannot hold the full
  /// sentence (the landscape FLEET rail). Null hides the label.
  final ValueListenable<String?>? hint;

  @override
  Widget build(BuildContext context) {
    final hint = this.hint;
    return FractionalTranslation(
      translation: const Offset(-.5, -1.1),
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: SizedBox(
            key: const Key('mining-rig-drag-ghost'),
            width: 64,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Column(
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
                if (hint != null)
                  Positioned(
                    top: -24,
                    left: -52,
                    width: 168,
                    child: ValueListenableBuilder<String?>(
                      valueListenable: hint,
                      builder: (context, label, _) => label == null
                          ? const SizedBox.shrink()
                          : Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xE6060A10),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: MiningTheme.accent.withValues(
                                    alpha: .6,
                                  ),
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
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
