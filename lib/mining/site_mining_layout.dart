import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';

/// One instantaneous grouping of a site's rigs onto its authored deposits and
/// the mine HP each one sees. Shared by display metrics and the accrual kernel
/// so a dry mine idles in exactly one place.
class SiteMiningLayout {
  SiteMiningLayout._({
    required this.rigMineIndex,
    required this.maxHp,
    required this.remainingHp,
  });

  factory SiteMiningLayout.of({
    required MiningContentRegistry content,
    required MiningSiteDefinition site,
    required SiteProgress progress,
  }) {
    final deposits = site.deposits;
    final maxHp = [
      for (var index = 0; index < deposits.length; index++)
        content.maxMineHp(site.id, index),
    ];
    return SiteMiningLayout._(
      rigMineIndex: [
        for (final placement in progress.rigPlacements)
          switch (uniqueAdjacentDeposit(
            deposits: deposits,
            cell: placement.cell,
          )) {
            final deposit? => deposits.indexOf(deposit),
            null => -1,
          },
      ],
      maxHp: maxHp,
      remainingHp: [
        for (var index = 0; index < deposits.length; index++)
          if (maxHp[index] case final max?)
            progress.mines[index].remainingHp ?? max
          else
            null,
      ],
    );
  }

  /// Authored deposit index per rig placement, in placement order; -1 when
  /// the placement targets no unique deposit.
  final List<int> rigMineIndex;

  /// Authored finite max HP per deposit; null means unlimited.
  final List<double?> maxHp;

  /// Effective HP per deposit: the remaining value or the authored max; null
  /// is unlimited and zero is dry.
  final List<double?> remainingHp;

  bool isDry(int mineIndex) => remainingHp[mineIndex] == 0;

  bool isWorking(int mineIndex) {
    final hp = remainingHp[mineIndex];
    return hp == null || hp > 0;
  }
}
