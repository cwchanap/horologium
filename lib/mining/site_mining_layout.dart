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

/// Why [evaluateRigMove] rejected a same-site move.
enum RigMoveRejection {
  /// The source cell holds no rig.
  noSource,

  /// Source and destination are the same cell.
  sameCell,

  /// The shared grid placement predicate blocked the destination.
  placement,

  /// Geometry allows the move, but exact stored cargo exceeds the smaller
  /// post-move capacity.
  cargo,
}

/// One shared same-site move legality result: measured by the controller,
/// move highlights, semantics actions and next-goal guidance.
class RigMoveEvaluation {
  const RigMoveEvaluation.allowed(this.target, this.placements)
    : rejection = null,
      placement = null;
  const RigMoveEvaluation.rejected(
    this.rejection, {
    this.target,
    this.placement,
  }) : placements = null;

  final MiningDepositDefinition? target;

  /// The replacement placement list on [RigMoveEvaluation.allowed], with the
  /// source rig replaced at its original list index.
  final List<MiningRigPlacement>? placements;

  /// The shared grid predicate result when [RigMoveRejection.placement] blocked
  /// the destination.
  final MiningPlacementResult? placement;
  final RigMoveRejection? rejection;

  bool get isAllowed => rejection == null;
  bool get cargoBlocked => rejection == RigMoveRejection.cargo;
}

/// The one atomic same-site move rule. The source rig leaves the occupied set
/// so a full site or capped mine can relocate its own rig, then it replaces
/// itself at its original list index for the weighted post-move capacity.
///
/// The cargo verdict depends only on the source rig and the destination's
/// unique target deposit (each placement is weighted by its adjacent deposit),
/// never on the exact destination cell. A caller probing many cells for one
/// source over unchanged progress may pass one [cargoBlockedByTarget] memo for
/// that source so the exact cargo comparison runs once per target deposit.
RigMoveEvaluation evaluateRigMove({
  required MiningContentRegistry content,
  required MiningSiteDefinition site,
  required SiteProgress progress,
  required TechnologyLevels technology,
  required MiningGridCell from,
  required MiningGridCell to,
  Map<MiningDepositDefinition, bool>? cargoBlockedByTarget,
}) {
  final sourceIndex = progress.rigPlacements.indexWhere(
    (placement) => placement.cell == from,
  );
  if (sourceIndex < 0) {
    return const RigMoveEvaluation.rejected(RigMoveRejection.noSource);
  }
  if (from == to) {
    return const RigMoveEvaluation.rejected(RigMoveRejection.sameCell);
  }

  final placement = evaluateMiningPlacement(
    gridWidth: site.gridWidth,
    gridHeight: site.gridHeight,
    deposits: site.deposits,
    occupiedRigCells: [
      for (var index = 0; index < progress.rigPlacements.length; index++)
        if (index != sourceIndex) progress.rigPlacements[index].cell,
    ],
    candidate: to,
    openBands: SiteMiningLayout.openBandsOf(site: site, progress: progress),
    maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
  );
  final target = placement.target;
  if (!placement.isAllowed) {
    return RigMoveEvaluation.rejected(
      RigMoveRejection.placement,
      target: target,
      placement: placement,
    );
  }

  final placements = [
    for (var index = 0; index < progress.rigPlacements.length; index++)
      if (index == sourceIndex)
        MiningRigPlacement(tier: progress.rigPlacements[index].tier, cell: to)
      else
        progress.rigPlacements[index],
  ];
  final cached = target == null ? null : cargoBlockedByTarget?[target];
  final cargoBlocked =
      cached ??
      progress.cargoExceeds(
        content.effectiveSiteCapacity(
          site.id,
          miningRigContributions(site: site, placements: placements),
          technology.logistics,
        ),
      );
  if (cached == null && target != null) {
    cargoBlockedByTarget?[target] = cargoBlocked;
  }
  if (cargoBlocked) {
    return RigMoveEvaluation.rejected(RigMoveRejection.cargo, target: target);
  }
  return RigMoveEvaluation.allowed(target, placements);
}

/// The one placed-rig merge rule, used by the controller and `MineSiteView`.
/// The target placement advances one tier at its own index, the source is
/// removed, and exact cargo must fit the weighted post-merge capacity.
({String? failure, List<MiningRigPlacement>? placements}) evaluateRigMerge({
  required MiningContentRegistry content,
  required MiningSiteDefinition site,
  required SiteProgress progress,
  required TechnologyLevels technology,
  required MiningGridCell from,
  required MiningGridCell to,
}) {
  final sourceIndex = progress.rigPlacements.indexWhere(
    (placement) => placement.cell == from,
  );
  final targetIndex = progress.rigPlacements.indexWhere(
    (placement) => placement.cell == to,
  );
  if (sourceIndex < 0 || targetIndex < 0) {
    return (failure: 'Grid cell is empty.', placements: null);
  }
  if (from == to) {
    return (failure: 'Choose a different grid cell.', placements: null);
  }

  final sourceTier = progress.rigPlacements[sourceIndex].tier;
  final targetTier = progress.rigPlacements[targetIndex].tier;
  final mergeFailure = rigMergeFailure(sourceTier, targetTier);
  if (mergeFailure != null) {
    return (failure: mergeFailure, placements: null);
  }

  final placements = [
    for (var index = 0; index < progress.rigPlacements.length; index++)
      if (index != sourceIndex)
        index == targetIndex
            ? MiningRigPlacement(
                tier: RigTier.values[targetTier.index + 1],
                cell: to,
              )
            : progress.rigPlacements[index],
  ];
  if (progress.cargoExceeds(
    content.effectiveSiteCapacity(
      site.id,
      miningRigContributions(site: site, placements: placements),
      technology.logistics,
    ),
  )) {
    return (failure: 'Sell cargo before merging these rigs.', placements: null);
  }
  return (failure: null, placements: placements);
}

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
