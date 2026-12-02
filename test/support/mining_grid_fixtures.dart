import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';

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
