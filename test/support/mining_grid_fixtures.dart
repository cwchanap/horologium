import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';

/// Legal deploy cells for [site] through the sequential depth [openBands] with
/// no rigs deployed: the site's cached perimeter candidate union filtered
/// through the real placement evaluator, sorted row-major. Never scans the
/// full grid.
List<MiningGridCell> deployableMiningCells(
  MiningSiteDefinition site, {
  int openBands = 1,
}) {
  final candidates = <MiningGridCell>{
    for (final deposit in site.deposits)
      if (deposit.size <= openBands) ...site.perimeterCellsByDeposit[deposit]!,
  };
  final legal = candidates
      .where(
        (cell) => evaluateMiningPlacement(
          gridWidth: site.gridWidth,
          gridHeight: site.gridHeight,
          deposits: site.deposits,
          occupiedRigCells: const [],
          candidate: cell,
          openBands: openBands,
          maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
        ).isAllowed,
      )
      .toList();
  legal.sort((a, b) {
    final row = a.y.compareTo(b.y);
    return row != 0 ? row : a.x.compareTo(b.x);
  });
  return legal;
}

/// First row-major legal deploy cell for [site] through [openBands] (pockets
/// for a fresh site).
MiningGridCell firstPlayableCell(
  MiningSiteDefinition site, {
  int openBands = 1,
}) => deployableMiningCells(site, openBands: openBands).first;

/// Refilled exhaustion history for the first two authored deposits of every
/// finite band: the minimum legal history for an open Motherlode on [site].
/// Every other mine, including the Motherlode, stays pristine.
List<MineProgress> openMotherlodeHistory(MiningSiteDefinition site) {
  final mines = [...MineProgress.pristineList];
  for (final band in MiningBand.values) {
    if (band == MiningBand.motherlode) break;
    final indices = [
      for (var index = 0; index < site.deposits.length; index++)
        if (bandForDeposit(site.deposits[index]) == band) index,
    ];
    for (final index in indices.take(2)) {
      mines[index] = const MineProgress(everExhausted: true);
    }
  }
  return mines;
}
