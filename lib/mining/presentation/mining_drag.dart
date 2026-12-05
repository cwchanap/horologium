import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';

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
