import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';

/// Tier + unique-adjacent-deposit size for each placement, in placement
/// order. [excludingCell] drops one rig for a post-recall projection. A
/// placement with no unique target weighs zero; the decoder rejects those, so
/// invalid saved data can never add rate or capacity.
List<MiningRigContribution> miningRigContributions({
  required MiningSiteDefinition site,
  required Iterable<MiningRigPlacement> placements,
  MiningGridCell? excludingCell,
}) => [
  for (final placement in placements)
    if (placement.cell != excludingCell)
      (
        tier: placement.tier,
        depositSize:
            uniqueAdjacentDeposit(
              deposits: site.deposits,
              cell: placement.cell,
            )?.size ??
            0,
      ),
];

/// One instantaneous grouping of a site's rigs onto its authored deposits and
/// the mine HP each one sees. Shared by display metrics and the accrual kernel
/// so a dry mine idles in exactly one place.
class SiteMiningLayout {
  SiteMiningLayout._({
    required this.rigMineIndex,
    required this.rigContributions,
    required this.maxHp,
    required this.remainingHp,
    required this.exhaustedCounts,
    required this.openBands,
  });

  /// One sequential-depth derivation owned by the layout: exhaustion history
  /// alone, no placement geometry.
  static ({Map<MiningBand, int> counts, int openBands}) _depthOf({
    required List<MiningDepositDefinition> deposits,
    required List<MineProgress> mines,
    required bool unlocked,
  }) {
    final exhaustedCounts = <MiningBand, int>{
      for (final band in MiningBand.values) band: 0,
    };
    for (var index = 0; index < deposits.length; index++) {
      if (!mines[index].everExhausted) continue;
      final band = bandForDeposit(deposits[index]);
      exhaustedCounts[band] = exhaustedCounts[band]! + 1;
    }
    // A locked site has no depth; an unlocked one exposes pockets, and each
    // next band needs two distinct exhausted mines in the band immediately
    // before it. Refill clears HP but keeps everExhausted, so this never
    // relocks.
    var openBands = unlocked ? 1 : 0;
    while (openBands > 0 &&
        openBands < MiningBand.values.length &&
        exhaustedCounts[MiningBand.values[openBands - 1]]! >= 2) {
      openBands++;
    }
    return (counts: Map.unmodifiable(exhaustedCounts), openBands: openBands);
  }

  /// Derived depth without building a layout or resolving any placement's
  /// adjacent deposit. The decoder already holds validated targets and only
  /// needs this integer.
  static int openBandsOf({
    required MiningSiteDefinition site,
    required SiteProgress progress,
  }) => _depthOf(
    deposits: site.deposits,
    mines: progress.mines,
    unlocked: progress.unlocked,
  ).openBands;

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
    final rigMineIndex = [
      for (final placement in progress.rigPlacements)
        switch (uniqueAdjacentDeposit(
          deposits: deposits,
          cell: placement.cell,
        )) {
          final deposit? => deposits.indexOf(deposit),
          null => -1,
        },
    ];
    // Reuse the one mapping for contributions: no second adjacency pass.
    final rigContributions = [
      for (var index = 0; index < progress.rigPlacements.length; index++)
        (
          tier: progress.rigPlacements[index].tier,
          depositSize: switch (rigMineIndex[index]) {
            final mineIndex when mineIndex >= 0 => deposits[mineIndex].size,
            _ => 0,
          },
        ),
    ];
    final depth = _depthOf(
      deposits: deposits,
      mines: progress.mines,
      unlocked: progress.unlocked,
    );
    return SiteMiningLayout._(
      rigMineIndex: rigMineIndex,
      rigContributions: rigContributions,
      maxHp: maxHp,
      remainingHp: [
        for (var index = 0; index < deposits.length; index++)
          if (maxHp[index] case final max?)
            progress.mines[index].remainingHp ?? max
          else
            null,
      ],
      exhaustedCounts: depth.counts,
      openBands: depth.openBands,
    );
  }

  /// Authored deposit index per rig placement, in placement order; -1 when
  /// the placement targets no unique deposit.
  final List<int> rigMineIndex;

  /// Tier + target deposit size per rig placement, in placement order.
  final List<MiningRigContribution> rigContributions;

  /// Authored finite max HP per deposit; null means unlimited.
  final List<double?> maxHp;

  /// Effective HP per deposit: the remaining value or the authored max; null
  /// is unlimited and zero is dry.
  final List<double?> remainingHp;

  /// Distinct mines with exhaustion history per band; actual counts.
  final Map<MiningBand, int> exhaustedCounts;

  /// 0 for a locked site, then 1-4 as bands open sequentially.
  final int openBands;

  bool isDry(int mineIndex) => remainingHp[mineIndex] == 0;

  bool isWorking(int mineIndex) {
    final hp = remainingHp[mineIndex];
    return hp == null || hp > 0;
  }

  /// The only band-progress copy source: names the preceding band and clamps
  /// displayed progress to the two distinct mines a band needs.
  String bandLockMessage(MiningBand band) {
    if (openBands == 0 || band == MiningBand.pockets) {
      return 'Unlock this site first.';
    }
    final previous = band.index > openBands
        ? MiningBand.values[openBands - 1]
        : MiningBand.values[band.index - 1];
    final exhausted = exhaustedCounts[previous]!.clamp(0, 2);
    return 'Exhaust 2 ${previous.label.toLowerCase()} to dig deeper · '
        '$exhausted/2';
  }
}
