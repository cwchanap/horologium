import 'package:flutter/foundation.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/site_mining_layout.dart';

class MineSiteDepositView {
  const MineSiteDepositView({
    required this.definition,
    required this.minerCount,
    required this.slotCount,
    required this.isOpen,
    required this.maxHp,
    required this.remainingHp,
    required this.refillAtUtc,
    required this.refillsIn,
    required this.refillWaitExceedsDuration,
  });
  final MiningDepositDefinition definition;
  final int minerCount;

  /// Authored rig capacity (the deposit width), never the perimeter length.
  final int slotCount;

  /// True when this deposit's band is open at the site's current depth.
  final bool isOpen;

  /// Authored finite max HP; null for an unlimited mine.
  final double? maxHp;

  /// Effective remaining HP: the saved value or the authored max while full;
  /// null for an unlimited mine.
  final double? remainingHp;

  /// Refill deadline; null unless [isExhausted].
  final DateTime? refillAtUtc;

  /// Wait from the saved accrual anchor until [refillAtUtc], clamped at zero;
  /// null unless [isExhausted]. Derived from the save timestamp, never from a
  /// forward production projection. A future span outside Duration's range is
  /// saturated and marked by [refillWaitExceedsDuration].
  final Duration? refillsIn;

  /// Whether [refillsIn] is saturated because the deadline span exceeds the
  /// positive Duration range.
  final bool refillWaitExceedsDuration;

  bool get isExhausted => remainingHp == 0;
}

class MineSiteRigView {
  const MineSiteRigView({
    required this.placement,
    required this.target,
    required this.canRecall,
    required this.disabledReason,
    required this.canUpgradeWithSelection,
    required this.upgradeFailure,
    required this.isIdle,
    required this.drainPerSecond,
  });
  final MiningRigPlacement placement;
  final MiningDepositDefinition target;
  final bool canRecall;
  final String? disabledReason;
  final bool canUpgradeWithSelection;
  final String? upgradeFailure;

  /// True while the rig's finite mine is dry; full storage is not idleness.
  final bool isIdle;

  /// Actual HP drained per second by this rig: null on an unlimited mine and
  /// zero while [isIdle].
  final double? drainPerSecond;
}

enum MineSiteGridTapAction { deploy, recall, upgrade, blocked }

class MineSiteGridTapOutcome {
  const MineSiteGridTapOutcome.deploy()
    : action = MineSiteGridTapAction.deploy,
      message = null;
  const MineSiteGridTapOutcome.recall()
    : action = MineSiteGridTapAction.recall,
      message = null;
  const MineSiteGridTapOutcome.upgrade()
    : action = MineSiteGridTapAction.upgrade,
      message = null;
  const MineSiteGridTapOutcome.blocked(this.message)
    : action = MineSiteGridTapAction.blocked;

  final MineSiteGridTapAction action;
  final String? message;
}

enum MineSiteMoveAction { move, blocked }

class MineSiteMoveOutcome {
  const MineSiteMoveOutcome.move(this.target)
    : action = MineSiteMoveAction.move,
      message = null;
  const MineSiteMoveOutcome.blocked(this.message)
    : action = MineSiteMoveAction.blocked,
      target = null;

  final MineSiteMoveAction action;
  final MiningDepositDefinition? target;
  final String? message;

  bool get isLegal => action == MineSiteMoveAction.move;
}

class MineSiteView {
  MineSiteView({
    required this.siteId,
    required this.planetId,
    required this.definition,
    required this.isUnlocked,
    required this.layout,
    required this.deposits,
    required this.rigs,
    required this.deployedRigs,
    required this.rate,
    required this.capacity,
    required this.cargo,
    required this.projectedSale,
    required this.activePlanetCargo,
    required this.activePlanetProjectedSale,
    required this.sale,
    required this.isActivePlanet,
    required this.selectedBayId,
    required this.selectedRig,
    required this.isBusy,
    this.movingFrom,
    required Set<MiningGridCell> deployableCells,
    required Set<MiningGridCell> upgradeableCells,
    required Map<MiningGridCell, Set<MiningGridCell>> movableCellsByRig,
    required Map<MiningGridCell, Map<MiningDepositDefinition, MiningGridCell>>
    firstMoveCellByDeposit,
    required RigMoveEvaluation Function(MiningGridCell from, MiningGridCell to)
    evaluateMove,
  }) : deployableCells = Set.unmodifiable(deployableCells),
       upgradeableCells = Set.unmodifiable(upgradeableCells),
       movableCellsByRig = Map.unmodifiable(movableCellsByRig),
       firstMoveCellByDeposit = Map.unmodifiable(firstMoveCellByDeposit),
       _evaluateMove = evaluateMove;

  final MiningSiteId siteId;
  final MiningPlanetId planetId;
  final MiningSiteDefinition definition;
  final bool isUnlocked;
  final SiteMiningLayout layout;
  final List<MineSiteDepositView> deposits;
  final List<MineSiteRigView> rigs;
  final Set<MiningGridCell> deployableCells;
  final Set<MiningGridCell> upgradeableCells;

  /// Legal move destinations per placed rig cell from the shared exact
  /// evaluator; empty while busy, locked, or off the active planet.
  final Map<MiningGridCell, Set<MiningGridCell>> movableCellsByRig;

  /// First legal destination cell per other deposit, per placed rig, in
  /// authored deposit order. Same-deposit relocation stays legal by physical
  /// drag but is not a gameplay-value destination.
  final Map<MiningGridCell, Map<MiningDepositDefinition, MiningGridCell>>
  firstMoveCellByDeposit;
  final List<RigTier> deployedRigs;
  final double rate;
  final double capacity;
  final double cargo;
  final int projectedSale;
  final double activePlanetCargo;
  final int activePlanetProjectedSale;

  /// Sale affordance aggregated across every unlocked planet, so cargo on
  /// an inactive planet still enables the sale.
  final MiningSaleAffordance sale;
  final bool isActivePlanet;
  final DockBayId? selectedBayId;
  final RigTier? selectedRig;
  final bool isBusy;

  /// The placed rig cell currently being dragged, or null. Presentation-only:
  /// it marks/dims the source without changing tap or move legality.
  final MiningGridCell? movingFrom;

  final RigMoveEvaluation Function(MiningGridCell from, MiningGridCell to)
  _evaluateMove;

  String get name => definition.name;

  /// 0 for a locked site, then 1-4 as bands open sequentially.
  int get openBands => layout.openBands;

  /// Band-progress copy for a locked deposit or perimeter cell.
  String bandLockMessage(MiningBand band) =>
      isUnlocked ? layout.bandLockMessage(band) : 'Unlock this site first.';

  MineSiteRigView? rigAt(MiningGridCell cell) {
    for (final rig in rigs) {
      if (rig.placement.cell == cell) return rig;
    }
    return null;
  }

  MiningPlacementResult placementAt(MiningGridCell cell) =>
      evaluateMiningPlacement(
        gridWidth: definition.gridWidth,
        gridHeight: definition.gridHeight,
        deposits: definition.deposits,
        occupiedRigCells: rigs.map((rig) => rig.placement.cell),
        candidate: cell,
        openBands: openBands,
        maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
      );

  String _placementMessage(MiningPlacementResult placement) {
    final target = placement.target;
    return placement.rejection == MiningPlacementRejection.bandLocked &&
            target != null
        ? bandLockMessage(bandForDeposit(target))
        : miningPlacementRejectionMessage(placement);
  }

  /// Exact same-site move legality, delegated to the one shared evaluator over
  /// the saved progress and Logistics; never derived from display cargo.
  MineSiteMoveOutcome moveOutcome(MiningGridCell from, MiningGridCell to) {
    if (isBusy) {
      return const MineSiteMoveOutcome.blocked('Finishing previous action…');
    }
    if (!isUnlocked) {
      return const MineSiteMoveOutcome.blocked('Unlock this site first.');
    }
    if (!isActivePlanet) {
      return const MineSiteMoveOutcome.blocked('Travel to this planet first.');
    }
    final evaluation = _evaluateMove(from, to);
    switch (evaluation.rejection) {
      case null:
        return MineSiteMoveOutcome.move(evaluation.target!);
      case RigMoveRejection.noSource:
        return MineSiteMoveOutcome.blocked(
          from == to ? 'Choose a different grid cell.' : 'Grid cell is empty.',
        );
      case RigMoveRejection.placement:
        return MineSiteMoveOutcome.blocked(
          _placementMessage(evaluation.placement!),
        );
      case RigMoveRejection.cargo:
        return const MineSiteMoveOutcome.blocked(
          'Sell cargo before moving this rig.',
        );
    }
  }

  MineSiteGridTapOutcome gridTapOutcome(MiningGridCell cell) {
    if (isBusy) {
      return const MineSiteGridTapOutcome.blocked('Finishing previous action…');
    }
    if (!isUnlocked) {
      return const MineSiteGridTapOutcome.blocked('Unlock this site first.');
    }

    final containing = definition.deposits
        .where((deposit) => deposit.contains(cell))
        .toList(growable: false);
    if (containing.length == 1 &&
        !isMiningBandOpen(
          footprint: containing.single.size,
          openBands: openBands,
        )) {
      return MineSiteGridTapOutcome.blocked(
        bandLockMessage(bandForDeposit(containing.single)),
      );
    }

    if (!isActivePlanet) {
      return const MineSiteGridTapOutcome.blocked(
        'Travel to this planet first.',
      );
    }

    final rig = rigAt(cell);
    if (rig != null) {
      if (selectedRig != null) {
        return rig.canUpgradeWithSelection
            ? const MineSiteGridTapOutcome.upgrade()
            : MineSiteGridTapOutcome.blocked(rig.upgradeFailure!);
      }
      if (rig.canRecall) return const MineSiteGridTapOutcome.recall();
      return MineSiteGridTapOutcome.blocked(
        rig.disabledReason ?? 'Finishing previous action…',
      );
    }

    if (selectedRig == null) {
      return const MineSiteGridTapOutcome.blocked(
        'Select a rig from the dock.',
      );
    }

    final placement = placementAt(cell);
    if (placement.isAllowed) return const MineSiteGridTapOutcome.deploy();

    return MineSiteGridTapOutcome.blocked(_placementMessage(placement));
  }

  /// True while the shell is not busy and cargo remains on any unlocked
  /// planet, even when its aggregate value floors to 0 cash.
  bool get canSell => sale.canSell;

  static MineSiteView from({
    required MiningSave state,
    required MiningContentRegistry content,
    required MiningSiteId siteId,
    required DockBayId? selectedBayId,
    required bool isBusy,
    MiningGridCell? movingFrom,
  }) {
    final definition = content.site(siteId);
    final planetId = content.planetForSite(siteId);
    final progress = state.sites[siteId]!;
    final active = planetId == state.activePlanetId;
    final activePlanetCargo = state.storedCargo(content, state.activePlanetId);
    final activePlanetProjectedSale = state.saleValue(
      content,
      state.activePlanetId,
    );
    final dock = state.docks[state.activePlanetId]!;
    final selectedRig = selectedBayId == null ? null : dock[selectedBayId];
    final hasEmptyDockBay = DockBayId.values.any((id) => dock[id] == null);
    final metrics = SiteMetrics.of(
      content: content,
      site: definition,
      progress: progress,
      technology: state.technology,
    );
    final layout = SiteMiningLayout.of(
      content: content,
      site: definition,
      progress: progress,
    );
    final anchor = state.lastAccruedAtUtc;

    final targetByRigCell = <MiningGridCell, MiningDepositDefinition>{};
    final mineIndexByRigCell = <MiningGridCell, int>{};
    final minerCountByDeposit = <MiningDepositDefinition, int>{};
    for (final placement in progress.rigPlacements) {
      final target = uniqueAdjacentDeposit(
        deposits: definition.deposits,
        cell: placement.cell,
      );
      if (target == null) {
        throw StateError(
          'Saved rig placement without a unique adjacent resource.',
        );
      }
      targetByRigCell[placement.cell] = target;
      mineIndexByRigCell[placement.cell] = definition.deposits.indexOf(target);
      minerCountByDeposit[target] = (minerCountByDeposit[target] ?? 0) + 1;
    }

    final deposits = List<MineSiteDepositView>.unmodifiable([
      for (var index = 0; index < definition.deposits.length; index++)
        MineSiteDepositView(
          definition: definition.deposits[index],
          minerCount: minerCountByDeposit[definition.deposits[index]] ?? 0,
          slotCount: definition.deposits[index].capacity,
          isOpen: isMiningBandOpen(
            footprint: definition.deposits[index].size,
            openBands: layout.openBands,
          ),
          maxHp: layout.maxHp[index],
          remainingHp: layout.remainingHp[index],
          refillAtUtc: progress.mines[index].refillAtUtc,
          refillsIn: _refillWait(
            progress.mines[index].refillAtUtc,
            anchor,
          )?.duration,
          refillWaitExceedsDuration:
              _refillWait(
                progress.mines[index].refillAtUtc,
                anchor,
              )?.exceedsDuration ??
              false,
        ),
    ]);

    final rigViews = List<MineSiteRigView>.unmodifiable([
      for (final placement in progress.rigPlacements)
        () {
          final recallCapacity = content.effectiveSiteCapacity(
            siteId,
            miningRigContributions(
              site: definition,
              placements: progress.rigPlacements,
              excludingCell: placement.cell,
            ),
            state.technology.logistics,
          );
          final cargoBlocked = progress.cargoExceeds(recallCapacity);
          final canRecall =
              !isBusy && active && hasEmptyDockBay && !cargoBlocked;
          final String? disabledReason = isBusy
              ? 'Finishing previous action…'
              : !active
              ? 'Travel to this planet first.'
              : cargoBlocked
              ? 'Sell cargo before recalling this rig.'
              : !hasEmptyDockBay
              ? 'Dock is full.'
              : null;
          final canUpgradeWithSelection =
              !isBusy &&
              active &&
              selectedRig != null &&
              rigMergeFailure(selectedRig, placement.tier) == null;
          final String? upgradeFailure = selectedRig == null
              ? null
              : isBusy
              ? 'Finishing previous action…'
              : !active
              ? 'Travel to this planet first.'
              : rigMergeFailure(selectedRig, placement.tier);
          final mineIndex = mineIndexByRigCell[placement.cell]!;
          final isIdle = layout.isDry(mineIndex);
          return MineSiteRigView(
            placement: placement,
            target: targetByRigCell[placement.cell]!,
            canRecall: canRecall,
            disabledReason: disabledReason,
            canUpgradeWithSelection: canUpgradeWithSelection,
            upgradeFailure: upgradeFailure,
            isIdle: isIdle,
            drainPerSecond: layout.maxHp[mineIndex] == null
                ? null
                : isIdle
                ? 0.0
                : content.mineDrainPerSecond(
                    planetId,
                    placement.tier,
                    state.technology.extraction,
                  ),
          );
        }(),
    ]);

    final canDeployAnywhere =
        !isBusy && progress.unlocked && active && selectedRig != null;
    final candidateCells = canDeployAnywhere
        ? <MiningGridCell>{
            for (final deposit in definition.deposits)
              if (isMiningBandOpen(
                footprint: deposit.size,
                openBands: layout.openBands,
              ))
                ...definition.perimeterCellsByDeposit[deposit]!,
          }
        : const <MiningGridCell>{};
    final deployableCells = <MiningGridCell>{
      if (canDeployAnywhere)
        for (final candidate in candidateCells)
          if (evaluateMiningPlacement(
            gridWidth: definition.gridWidth,
            gridHeight: definition.gridHeight,
            deposits: definition.deposits,
            occupiedRigCells: rigViews.map((rig) => rig.placement.cell),
            candidate: candidate,
            openBands: layout.openBands,
            maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
          ).isAllowed)
            candidate,
    };
    final upgradeableCells = <MiningGridCell>{
      for (final rig in rigViews)
        if (rig.canUpgradeWithSelection) rig.placement.cell,
    };

    RigMoveEvaluation evaluateMove(MiningGridCell from, MiningGridCell to) =>
        evaluateRigMove(
          content: content,
          site: definition,
          progress: progress,
          technology: state.technology,
          from: from,
          to: to,
        );

    final movableCellsByRig = <MiningGridCell, Set<MiningGridCell>>{};
    final firstMoveCellByDeposit =
        <MiningGridCell, Map<MiningDepositDefinition, MiningGridCell>>{};
    if (!isBusy && progress.unlocked && active) {
      final openDepositCells = <MiningDepositDefinition, List<MiningGridCell>>{
        for (final deposit in definition.deposits)
          if (isMiningBandOpen(
            footprint: deposit.size,
            openBands: layout.openBands,
          ))
            deposit: definition.perimeterCellsByDeposit[deposit]!.toList(
              growable: false,
            ),
      };
      for (final rig in rigViews) {
        final legal = <MiningGridCell>{};
        final firstByDeposit = <MiningDepositDefinition, MiningGridCell>{};
        for (final entry in openDepositCells.entries) {
          for (final candidate in entry.value) {
            if (!evaluateMove(rig.placement.cell, candidate).isAllowed) {
              continue;
            }
            legal.add(candidate);
            if (entry.key != rig.target) {
              firstByDeposit.putIfAbsent(entry.key, () => candidate);
            }
          }
        }
        movableCellsByRig[rig.placement.cell] = Set.unmodifiable(legal);
        firstMoveCellByDeposit[rig.placement.cell] = Map.unmodifiable(
          firstByDeposit,
        );
      }
    }

    return MineSiteView(
      siteId: siteId,
      planetId: planetId,
      definition: definition,
      isUnlocked: progress.unlocked,
      layout: layout,
      deposits: deposits,
      rigs: rigViews,
      deployableCells: deployableCells,
      upgradeableCells: upgradeableCells,
      movableCellsByRig: movableCellsByRig,
      firstMoveCellByDeposit: firstMoveCellByDeposit,
      evaluateMove: evaluateMove,
      deployedRigs: List<RigTier>.unmodifiable(metrics.deployedRigs),
      rate: metrics.rate,
      capacity: metrics.capacity,
      cargo: progress.storedAmount,
      projectedSale: active
          ? content
                .cargoValue(
                  siteId,
                  progress.exactStoredAmount,
                  state.relaunchCount,
                )
                .floor()
          : 0,
      activePlanetCargo: activePlanetCargo,
      activePlanetProjectedSale: activePlanetProjectedSale,
      sale: MiningSaleAffordance.from(
        isBusy: isBusy,
        cargo: state.storedCargoAcrossUnlockedPlanets(content),
        projectedValue: state.saleValueAcrossUnlockedPlanets(content),
      ),
      isActivePlanet: active,
      selectedBayId: selectedBayId,
      selectedRig: selectedRig,
      isBusy: isBusy,
      movingFrom: movingFrom,
    );
  }
}

final int _maxExactDurationMicros = kIsWeb
    ? 0x1fffffffffffff
    : int.parse('9223372036854775807');

({Duration duration, bool exceedsDuration})? _refillWait(
  DateTime? deadline,
  DateTime anchor,
) {
  if (deadline == null) return null;
  if (!deadline.isAfter(anchor)) {
    return (duration: Duration.zero, exceedsDuration: false);
  }
  final spanMicros =
      BigInt.from(deadline.microsecondsSinceEpoch) -
      BigInt.from(anchor.microsecondsSinceEpoch);
  if (spanMicros > BigInt.from(_maxExactDurationMicros)) {
    return (
      duration: Duration(microseconds: _maxExactDurationMicros),
      exceedsDuration: true,
    );
  }
  return (
    duration: Duration(microseconds: spanMicros.toInt()),
    exceedsDuration: false,
  );
}
