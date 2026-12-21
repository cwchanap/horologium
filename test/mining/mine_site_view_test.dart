import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_mining_layout.dart';

import '../support/mining_grid_fixtures.dart';

final _landingSite = MiningContentRegistry.stellarMining().site(
  MiningSiteId.landingBasin,
);
final _frozenSite = MiningContentRegistry.stellarMining().site(
  MiningSiteId.frozenBasin,
);

/// A legal Landing Basin pocket deploy cell.
final _landingRigCell = firstPlayableCell(_landingSite);

/// A legal Frozen Basin pocket deploy cell.
final _frozenRigCell = firstPlayableCell(_frozenSite);

/// The resource mined from [_landingRigCell]: the surveyed target whose
/// deposit origin blocks deployment.
final _landingRigTarget = uniqueAdjacentDeposit(
  deposits: _landingSite.deposits,
  cell: _landingRigCell,
)!;

/// The first authored deposit in an unauthored band.
MiningDepositDefinition _depositInBand(MiningSiteDefinition site, int size) =>
    site.deposits.firstWhere(
      (deposit) =>
          deposit.size == size &&
          site.perimeterCellsByDeposit[deposit]!.isNotEmpty,
    );

/// First row-major cell that touches no authored resource.
final _landingClearCell = () {
  for (var y = 0; y < _landingSite.gridHeight; y++) {
    for (var x = 0; x < _landingSite.gridWidth; x++) {
      final cell = MiningGridCell(x, y);
      if (_landingSite.deposits.every(
        (deposit) =>
            !deposit.contains(cell) && !deposit.isOrthogonallyAdjacent(cell),
      )) {
        return cell;
      }
    }
  }
  throw StateError('Landing Basin has no cell clear of resources.');
}();

SiteProgress progress({
  MiningSiteStage stage = MiningSiteStage.built,
  bool commissioned = false,
  double storedAmount = 0,
  List<MiningRigPlacement> rigs = const [],
  List<MineProgress>? mines,
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: storedAmount,
  rigPlacements: rigs,
  mines: mines,
);

/// A mine list whose authored deposit [index] is the only non-pristine mine.
List<MineProgress> minesWith(int index, MineProgress mine) => [
  for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
    i == index ? mine : const MineProgress(),
];

MiningSave stateWith({
  SiteProgress? landing,
  SiteProgress? carbon,
  SiteProgress? frozen,
  Map<ResourceType, int>? stock,
  Map<ResourceType, int?>? keep,
}) {
  final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
  return initial.copyWith(
    sites: {
      ...initial.sites,
      if (landing != null) MiningSiteId.landingBasin: landing,
      if (carbon != null) MiningSiteId.carbonRidge: carbon,
      if (frozen != null) MiningSiteId.frozenBasin: frozen,
    },
    stock: stock == null ? null : {...initial.stock, ...stock},
    keep: keep == null ? null : {...initial.keep, ...keep},
  );
}

void main() {
  final content = MiningContentRegistry.stellarMining();

  final rigDepositIndex = _landingSite.deposits.indexOf(_landingRigTarget);
  final finiteContent = MiningContentRegistry.stellarMining(
    maxMineHp: {
      MiningSiteId.landingBasin: {rigDepositIndex: 20},
    },
  );

  MineSiteView viewFor(
    MiningSave state, {
    MiningSiteId siteId = MiningSiteId.landingBasin,
    DockBayId? selectedBayId,
    bool isBusy = false,
    MiningContentRegistry? registry,
    MiningGridCell? movingFrom,
  }) => MineSiteView.from(
    state: state,
    content: registry ?? content,
    siteId: siteId,
    selectedBayId: selectedBayId,
    isBusy: isBusy,
    movingFrom: movingFrom,
  );

  test('projects grid deployable cells and blocked tap outcomes', () {
    final site = content.site(MiningSiteId.landingBasin);
    final view = viewFor(
      stateWith(landing: progress()),
      selectedBayId: DockBayId.b1,
    );

    expect(view.isBuilt, isTrue);
    expect(view.openBands, 1);
    expect(view.deployableCells, deployableMiningCells(site).toSet());

    // Inside the still-locked seam band.
    final lockedDeposit = _depositInBand(site, 2);
    expect(
      view
          .gridTapOutcome(MiningGridCell(lockedDeposit.x, lockedDeposit.y))
          .message,
      'Exhaust 2 pockets to dig deeper · 0/2',
    );
    // Adjacent to the still-locked seam band.
    final lockedCell = site.perimeterCellsByDeposit[lockedDeposit]!.first;
    expect(
      view.gridTapOutcome(lockedCell).message,
      'Exhaust 2 pockets to dig deeper · 0/2',
    );
    expect(
      view.gridTapOutcome(_landingClearCell).message,
      'Place the rig next to a resource.',
    );
  });

  test('ambiguous shared-adjacency cells are ordinary blocked taps', () {
    final view = viewFor(
      stateWith(landing: progress()),
      selectedBayId: DockBayId.b1,
    );

    for (final cell in const [MiningGridCell(1, 20), MiningGridCell(2, 15)]) {
      expect(
        view.placementAt(cell).rejection,
        MiningPlacementRejection.ambiguousAdjacentDeposit,
        reason: '$cell',
      );
      final outcome = view.gridTapOutcome(cell);
      expect(outcome.action, MineSiteGridTapAction.blocked, reason: '$cell');
      expect(
        outcome.message,
        'Place the rig next to a single resource.',
        reason: '$cell',
      );
    }
  });

  test('deployable cells stay empty without a selected rig', () {
    final view = viewFor(stateWith(landing: progress()));

    expect(view.deployableCells, isEmpty);
    expect(
      view.gridTapOutcome(_landingRigCell).message,
      'Select a rig from the dock.',
    );
  });

  test('a placed drag exposes its moving source without dock projections', () {
    final view = viewFor(
      stateWith(
        landing: progress(
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      ),
      movingFrom: _landingRigCell,
    );

    expect(view.movingFrom, _landingRigCell);
    expect(view.selectedBayId, isNull);
    expect(view.selectedRig, isNull);
    expect(view.deployableCells, isEmpty);
    expect(view.upgradeableCells, isEmpty);
    expect(view.canSell, isFalse);
    // The source's own same-cell drop is still an ordinary blocked move.
    expect(
      view.moveOutcome(_landingRigCell, _landingRigCell).message,
      'Choose a different grid cell.',
    );
  });

  test('projects rig rate, capacity, cargo, and active-planet sale', () {
    final view = viewFor(
      stateWith(
        landing: progress(
          commissioned: true,
          storedAmount: 10,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      ),
    );

    expect(view.rate, 0.125);
    expect(view.capacity, 900);
    expect(view.cargo, 10);
    expect(view.projectedSale, 40);
    expect(view.sale.projectedValue, 40);
    expect(view.canSell, isTrue);
  });

  test('projects active-planet cargo and sale across two sites', () {
    final view = viewFor(
      stateWith(
        landing: progress(commissioned: true, storedAmount: 1.125),
        carbon: progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 0.5,
        ),
      ),
    );

    expect(view.activePlanetCargo, 1.625);
    // Landing Basin is 4.5 cash and Carbon Ridge is 1.5 cash; flooring the
    // combined gross value gives 6, while flooring each site first gives 5.
    expect(view.activePlanetProjectedSale, 6);
    expect(view.canSell, isTrue);
  });

  test('sells sub-1-cash cargo for a +0 sale', () {
    // 0.1 Gold at Landing Basin (4 cash/unit) = 0.4 gross, which floors to 0.
    final view = viewFor(
      stateWith(landing: progress(commissioned: true, storedAmount: 0.1)),
    );

    expect(view.activePlanetCargo, 0.1);
    expect(view.activePlanetProjectedSale, 0);
    expect(view.canSell, isTrue);
    expect(view.sale.projectedValue, 0);
    expect(view.sale.label, 'Sell all cargo for 0 cash.');
  });

  test('enables the sale when only an inactive unlocked planet has cargo', () {
    final view = viewFor(
      stateWith(
        frozen: progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 20,
        ),
      ).copyWith(
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
    );

    expect(view.activePlanetCargo, 0);
    expect(view.activePlanetProjectedSale, 0);
    expect(view.canSell, isTrue);
    expect(view.sale.projectedValue, 120);
    expect(view.sale.label, 'Sell all cargo for 120 cash.');
  });

  test('projects the keep-adjusted plan value and label', () {
    final state = stateWith(
      landing: progress(commissioned: true, storedAmount: 10),
      keep: {ResourceType.gold: 6},
    );
    final plan = MiningSalePlan.of(content, state);
    final view = viewFor(state);

    expect(plan.revenue, 16);
    expect(view.canSell, isTrue);
    expect(view.sale.projectedValue, plan.revenue);
    expect(view.sale.kept, plan.kept);
    expect(view.sale.label, 'Sell for 16 cash, keep 6 Gold.');
  });

  test('does not expose sale while the shell is busy', () {
    final view = viewFor(
      stateWith(landing: progress(commissioned: true, storedAmount: 10)),
      isBusy: true,
    );

    expect(view.canSell, isFalse);
  });

  test('busy tap is blocked with the pending-action copy', () {
    final view = viewFor(
      stateWith(landing: progress()),
      selectedBayId: DockBayId.b1,
      isBusy: true,
    );

    expect(view.deployableCells, isEmpty);
    expect(
      view.gridTapOutcome(_landingRigCell).message,
      'Finishing previous action…',
    );
  });

  test('locked site blocks every tap with the unlock copy', () {
    final view = viewFor(
      stateWith(landing: progress(stage: MiningSiteStage.prospect)),
      selectedBayId: DockBayId.b1,
    );

    expect(view.isBuilt, isFalse);
    expect(
      view.gridTapOutcome(_landingRigCell).message,
      'Unlock this site first.',
    );
  });

  test('inactive planet blocks free cells with the travel copy', () {
    final viewSurveyed = viewFor(
      stateWith(
        frozen: progress(stage: MiningSiteStage.built, commissioned: true),
      ).copyWith(
        technology: const TechnologyLevels(surveying: 3),
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
      siteId: MiningSiteId.frozenBasin,
      selectedBayId: DockBayId.b1,
    );

    expect(viewSurveyed.isActivePlanet, isFalse);
    expect(
      viewSurveyed.gridTapOutcome(_frozenRigCell).message,
      'Travel to this planet first.',
    );
  });

  test('locked deposit tap reports the band requirement first', () {
    final view = viewFor(
      stateWith(
        frozen: progress(stage: MiningSiteStage.built, commissioned: true),
      ).copyWith(
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
      ),
      siteId: MiningSiteId.frozenBasin,
      selectedBayId: DockBayId.b1,
    );

    // A deeper band is locked; a cell inside it surfaces the band requirement
    // before any other outcome.
    final lockedDeposit = _depositInBand(_frozenSite, 2);
    expect(
      view
          .gridTapOutcome(MiningGridCell(lockedDeposit.x, lockedDeposit.y))
          .message,
      'Exhaust 2 pockets to dig deeper · 0/2',
    );
  });

  test(
    'recalls an occupied cell and blocks on cargo above post-recall capacity',
    () {
      final cells = deployableMiningCells(
        content.site(MiningSiteId.landingBasin),
      );
      final rigs = [
        MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
        MiningRigPlacement(tier: RigTier.t1, cell: cells[1]),
      ];
      final view = viewFor(
        stateWith(
          landing: progress(commissioned: true, storedAmount: 6000, rigs: rigs),
        ),
      );

      final rig = view.rigAt(cells[0])!;
      expect(rig.canRecall, isFalse);
      expect(rig.disabledReason, 'Sell cargo before recalling this rig.');
      expect(
        view.gridTapOutcome(cells[0]).message,
        'Sell cargo before recalling this rig.',
      );

      final soldView = viewFor(
        stateWith(
          landing: progress(commissioned: true, storedAmount: 0, rigs: rigs),
        ),
      );

      expect(
        soldView.gridTapOutcome(cells[0]).action,
        MineSiteGridTapAction.recall,
      );
    },
  );

  test('mixed-band recall affordance uses the exact weighted capacity', () {
    final site = content.site(MiningSiteId.landingBasin);
    final seam = site.deposits.firstWhere((deposit) => deposit.size == 2);
    final seamCell = site.perimeterCellsByDeposit[seam]!.first;
    final pocketCell = site.perimeterCellsByDeposit[site.deposits.first]!
        .firstWhere((cell) => cell != _landingRigCell);
    final mines = [
      for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
        MineProgress(everExhausted: index < 2),
    ];

    MineSiteView blockedView(double cargo) => viewFor(
      stateWith(
        landing: progress(
          storedAmount: cargo,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: seamCell),
            MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
          ],
          mines: mines,
        ),
      ),
    );

    // Seam T1 capacity 1,800 + pocket T1 capacity 900; recalling the seam
    // leaves the exact 900 pocket capacity.
    final blocked = blockedView(901);
    expect(blocked.openBands, 2);
    expect(blocked.capacity, 2700);
    expect(blocked.rigAt(seamCell)!.canRecall, isFalse);
    expect(
      blocked.rigAt(seamCell)!.disabledReason,
      'Sell cargo before recalling this rig.',
    );
    expect(
      blocked.gridTapOutcome(seamCell).action,
      MineSiteGridTapAction.blocked,
    );

    // Selling clears cargo only; the same rig is then recallable and the
    // freed capacity is the weighted one.
    final sold = blockedView(0);
    expect(sold.rigAt(seamCell)!.canRecall, isTrue);
    expect(sold.gridTapOutcome(seamCell).action, MineSiteGridTapAction.recall);
  });

  test('blocks recall while the dock has no empty bay', () {
    final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
    final state = initial.copyWith(
      docks: {
        ...initial.docks,
        MiningPlanetId.homeworld: const {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t2,
          DockBayId.b3: RigTier.t3,
          DockBayId.b4: RigTier.t4,
        },
      },
      sites: {
        ...initial.sites,
        MiningSiteId.landingBasin: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      },
    );
    final view = viewFor(state);

    expect(view.gridTapOutcome(_landingRigCell).message, 'Dock is full.');
  });

  test('two rigs on one seam share its target and authored slot cap', () {
    final site = content.site(MiningSiteId.landingBasin);
    final target = site.deposits.firstWhere((deposit) => deposit.size == 2);
    final cells = site.perimeterCellsByDeposit[target]!.toList();
    expect(cells.length, greaterThanOrEqualTo(2));

    final state = stateWith(
      landing: progress(
        mines: [
          for (
            var index = 0;
            index < MiningContentRegistry.minesPerSite;
            index++
          )
            index < 2
                ? const MineProgress(everExhausted: true)
                : const MineProgress(),
        ],
        rigs: [
          MiningRigPlacement(tier: RigTier.t2, cell: cells[0]),
          MiningRigPlacement(tier: RigTier.t1, cell: cells[1]),
        ],
      ),
    );
    final view = viewFor(state);

    expect(view.openBands, 2);
    expect(view.rigs[0].target, target);
    expect(view.rigs[1].target, target);
    final depositView = view.deposits.singleWhere(
      (deposit) => deposit.definition == target,
    );
    expect(depositView.isOpen, isTrue);
    expect(depositView.minerCount, 2);
    expect(depositView.slotCount, target.capacity);
    expect(depositView.slotCount, 2);
    expect(depositView.slotCount, lessThan(cells.length));
    for (final deposit in view.deposits) {
      expect(
        deposit.slotCount,
        deposit.definition.capacity,
        reason: '${deposit.definition.x},${deposit.definition.y}',
      );
    }
    final locked = view.deposits.singleWhere(
      (deposit) => deposit.definition == _depositInBand(site, 3),
    );
    expect(locked.minerCount, 0);
    expect(locked.slotCount, locked.definition.capacity);
    expect(locked.isOpen, isFalse);
  });

  test('occupied and deposit cells block deployment with grid copy', () {
    final view = viewFor(
      stateWith(
        landing: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      ),
      selectedBayId: DockBayId.b1,
    );

    expect(
      view.gridTapOutcome(_landingClearCell).message,
      'Place the rig next to a resource.',
    );
    final depositOrigin = MiningGridCell(
      _landingRigTarget.x,
      _landingRigTarget.y,
    );
    expect(
      view.gridTapOutcome(depositOrigin).message,
      'Resources occupy this cell.',
    );
  });

  test('a matching selected dock rig upgrades the occupied cell', () {
    final view = viewFor(
      stateWith(
        landing: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      ),
      selectedBayId: DockBayId.b1,
    );

    final rig = view.rigAt(_landingRigCell)!;
    expect(rig.canUpgradeWithSelection, isTrue);
    expect(rig.upgradeFailure, isNull);
    expect(view.upgradeableCells, {_landingRigCell});
    expect(
      view.gridTapOutcome(_landingRigCell).action,
      MineSiteGridTapAction.upgrade,
    );
    final freeCell = view.deployableCells.first;
    expect(view.gridTapOutcome(freeCell).action, MineSiteGridTapAction.deploy);
  });

  test('a mismatched selected dock rig reports the merge rule', () {
    final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
    final state = initial.copyWith(
      docks: {
        ...initial.docks,
        MiningPlanetId.homeworld: {
          ...initial.docks[MiningPlanetId.homeworld]!,
          DockBayId.b1: RigTier.t2,
        },
      },
      sites: {
        ...initial.sites,
        MiningSiteId.landingBasin: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      },
    );
    final view = viewFor(state, selectedBayId: DockBayId.b1);

    final rig = view.rigAt(_landingRigCell)!;
    expect(rig.canUpgradeWithSelection, isFalse);
    expect(rig.upgradeFailure, 'Rigs must be the same tier.');
    expect(view.upgradeableCells, isEmpty);
    expect(
      view.gridTapOutcome(_landingRigCell).message,
      'Rigs must be the same tier.',
    );
  });

  test('a selected T5 cannot merge into a placed T5', () {
    final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
    final state = initial.copyWith(
      docks: {
        ...initial.docks,
        MiningPlanetId.homeworld: {
          ...initial.docks[MiningPlanetId.homeworld]!,
          DockBayId.b1: RigTier.t5,
        },
      },
      sites: {
        ...initial.sites,
        MiningSiteId.landingBasin: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t5, cell: _landingRigCell)],
        ),
      },
    );
    final view = viewFor(state, selectedBayId: DockBayId.b1);

    final rig = view.rigAt(_landingRigCell)!;
    expect(rig.canUpgradeWithSelection, isFalse);
    expect(rig.upgradeFailure, 'T5 rigs cannot merge.');
    expect(
      view.gridTapOutcome(_landingRigCell).message,
      'T5 rigs cannot merge.',
    );
  });

  test('the upgrade path stays busy-blocked like every grid tap', () {
    final view = viewFor(
      stateWith(
        landing: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      ),
      selectedBayId: DockBayId.b1,
      isBusy: true,
    );

    final rig = view.rigAt(_landingRigCell)!;
    expect(rig.canUpgradeWithSelection, isFalse);
    expect(rig.upgradeFailure, 'Finishing previous action…');
    expect(view.upgradeableCells, isEmpty);
    expect(
      view.gridTapOutcome(_landingRigCell).message,
      'Finishing previous action…',
    );
  });

  test('upgrade ignores the recall-only cargo and dock-space rules', () {
    final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
    final state = initial.copyWith(
      docks: {
        ...initial.docks,
        MiningPlanetId.homeworld: const {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t1,
          DockBayId.b3: RigTier.t1,
          DockBayId.b4: RigTier.t1,
        },
      },
      sites: {
        ...initial.sites,
        MiningSiteId.landingBasin: progress(
          commissioned: true,
          storedAmount: 6000,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      },
    );
    final view = viewFor(state, selectedBayId: DockBayId.b1);

    final rig = view.rigAt(_landingRigCell)!;
    expect(rig.canRecall, isFalse);
    expect(rig.canUpgradeWithSelection, isTrue);
    expect(view.upgradeableCells, {_landingRigCell});
    expect(
      view.gridTapOutcome(_landingRigCell).action,
      MineSiteGridTapAction.upgrade,
    );
  });

  group('mine HP and activity', () {
    final anchor = DateTime.utc(2026, 8, 26);
    final rig = [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)];

    test('projects a working finite mine HP and true drain', () {
      final view = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            storedAmount: 10,
            rigs: rig,
            mines: minesWith(
              rigDepositIndex,
              const MineProgress(remainingHp: 12, everExhausted: true),
            ),
          ),
        ),
        registry: finiteContent,
      );

      final deposit = view.deposits.singleWhere(
        (deposit) => deposit.definition == _landingRigTarget,
      );
      expect(deposit.maxHp, 20);
      expect(deposit.remainingHp, 12);
      expect(deposit.isExhausted, isFalse);
      expect(deposit.refillAtUtc, isNull);
      expect(deposit.refillsIn, isNull);
      expect(deposit.minerCount, 1);
      expect(deposit.slotCount, _landingRigTarget.capacity);

      final rigView = view.rigAt(_landingRigCell)!;
      expect(rigView.isIdle, isFalse);
      expect(rigView.drainPerSecond, 10);
      expect(view.rate, 0.125);
      expect(view.capacity, 900);
    });

    test('projects a dry mine deadline, idle rig and zero drain', () {
      final view = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            storedAmount: 10,
            rigs: rig,
            mines: minesWith(
              rigDepositIndex,
              MineProgress(
                remainingHp: 0,
                refillAtUtc: anchor.add(const Duration(minutes: 30)),
                everExhausted: true,
              ),
            ),
          ),
        ),
        registry: finiteContent,
      );

      final deposit = view.deposits.singleWhere(
        (deposit) => deposit.definition == _landingRigTarget,
      );
      expect(deposit.maxHp, 20);
      expect(deposit.remainingHp, 0);
      expect(deposit.isExhausted, isTrue);
      expect(deposit.refillsIn, const Duration(minutes: 30));

      final rigView = view.rigAt(_landingRigCell)!;
      expect(rigView.isIdle, isTrue);
      expect(rigView.drainPerSecond, 0);
      expect(view.rate, 0);
      expect(view.capacity, 900);
      expect(view.canSell, isTrue);
    });

    test('an overdue extreme deadline is never a positive wrapped wait', () {
      final view = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            rigs: rig,
            mines: minesWith(
              rigDepositIndex,
              MineProgress(
                remainingHp: 0,
                refillAtUtc: DateTime.utc(-271821, 4, 20),
                everExhausted: true,
              ),
            ),
          ),
        ),
        registry: finiteContent,
      );

      final deposit = view.deposits.singleWhere(
        (deposit) => deposit.definition == _landingRigTarget,
      );
      expect(deposit.refillsIn, Duration.zero);
      expect(deposit.refillWaitExceedsDuration, isFalse);
    });

    test('a future span outside Duration range is explicit and saturated', () {
      final state = stateWith(
        landing: progress(
          commissioned: true,
          rigs: rig,
          mines: minesWith(
            rigDepositIndex,
            MineProgress(
              remainingHp: 0,
              refillAtUtc: DateTime.utc(275760, 9, 13),
              everExhausted: true,
            ),
          ),
        ),
      ).copyWith(lastAccruedAtUtc: DateTime.utc(-271821, 4, 20));
      final view = viewFor(state, registry: finiteContent);

      final deposit = view.deposits.singleWhere(
        (deposit) => deposit.definition == _landingRigTarget,
      );
      expect(
        deposit.refillsIn,
        Duration(
          microseconds: kIsWeb
              ? 0x1fffffffffffff
              : int.parse('9223372036854775807'),
        ),
      );
      expect(deposit.refillWaitExceedsDuration, isTrue);
      expect(deposit.refillAtUtc, DateTime.utc(275760, 9, 13));
    });

    test('clamps a due refill countdown at zero', () {
      final view = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            rigs: rig,
            mines: minesWith(
              rigDepositIndex,
              MineProgress(
                remainingHp: 0,
                refillAtUtc: anchor.subtract(const Duration(minutes: 5)),
                everExhausted: true,
              ),
            ),
          ),
        ),
        registry: finiteContent,
      );

      final deposit = view.deposits.singleWhere(
        (deposit) => deposit.definition == _landingRigTarget,
      );
      expect(deposit.refillsIn, Duration.zero);
      expect(deposit.isExhausted, isTrue);
    });

    test('projects unlimited mines without fake HP or drain', () {
      final view = viewFor(
        stateWith(landing: progress(rigs: rig)),
        registry: MiningContentRegistry.stellarMining(maxMineHp: const {}),
      );

      final deposit = view.deposits.singleWhere(
        (deposit) => deposit.definition == _landingRigTarget,
      );
      expect(deposit.maxHp, isNull);
      expect(deposit.remainingHp, isNull);
      expect(deposit.isExhausted, isFalse);
      expect(deposit.refillsIn, isNull);
      expect(view.rigAt(_landingRigCell)!.isIdle, isFalse);
      expect(view.rigAt(_landingRigCell)!.drainPerSecond, isNull);
      expect(view.rate, 0.125);
    });
  });

  test('an occupied cell without a dock selection still recalls', () {
    final view = viewFor(
      stateWith(
        landing: progress(
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell)],
        ),
      ),
    );

    final rig = view.rigAt(_landingRigCell)!;
    expect(rig.canUpgradeWithSelection, isFalse);
    expect(rig.upgradeFailure, isNull);
    expect(view.upgradeableCells, isEmpty);
    expect(
      view.gridTapOutcome(_landingRigCell).action,
      MineSiteGridTapAction.recall,
    );
  });

  group('rig move projection', () {
    final seam = _landingSite.deposits[6];
    final otherSeam = _landingSite.deposits[7];
    final seamCells = _landingSite.perimeterCellsByDeposit[seam]!.toList();
    final otherSeamCells = _landingSite.perimeterCellsByDeposit[otherSeam]!
        .toList();
    final pocketCells = _landingSite
        .perimeterCellsByDeposit[_landingSite.deposits.first]!
        .toList();
    final seamOpenMines = [
      for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
        MineProgress(everExhausted: index < 2),
    ];

    test('projects legal, capped and dry destinations from the evaluator', () {
      final rigs = [
        MiningRigPlacement(tier: RigTier.t1, cell: seamCells[0]),
        MiningRigPlacement(tier: RigTier.t1, cell: seamCells[1]),
        MiningRigPlacement(tier: RigTier.t1, cell: otherSeamCells[0]),
        MiningRigPlacement(tier: RigTier.t2, cell: otherSeamCells[1]),
      ];
      final view = viewFor(
        stateWith(
          landing: progress(rigs: rigs, mines: seamOpenMines),
        ),
      );

      expect(view.openBands, 2);
      // Full site and a mine already at its authored cap still allow its own
      // rig to move, because only the source leaves the occupancy check.
      final move = view.moveOutcome(seamCells[0], seamCells[2]);
      expect(move.isLegal, isTrue);
      expect(move.target, seam);
      // A same-tier occupied cell is now a legal merge.
      final merge = view.moveOutcome(seamCells[0], otherSeamCells[0]);
      expect(merge.isMerge, isTrue);
      expect(merge.target, otherSeam);
      // A different-tier occupied cell stays blocked by the merge rule.
      expect(
        view.moveOutcome(seamCells[0], otherSeamCells[1]).message,
        'Rigs must be the same tier.',
      );
      expect(
        view.moveOutcome(seamCells[0], otherSeamCells[2]).message,
        'This resource already has its maximum rigs.',
      );
      expect(
        view.moveOutcome(seamCells[0], const MiningGridCell(12, 0)).message,
        'Choose a valid grid cell.',
      );
      expect(
        view.moveOutcome(seamCells[0], seamCells[0]).message,
        'Choose a different grid cell.',
      );
      expect(
        view.moveOutcome(pocketCells.last, seamCells[0]).message,
        'Grid cell is empty.',
      );
      expect(
        view.moveOutcome(pocketCells.last, pocketCells.last).message,
        'Grid cell is empty.',
      );
      expect(
        view
            .moveOutcome(
              seamCells[0],
              _landingSite
                  .perimeterCellsByDeposit[_landingSite.deposits.last]!
                  .first,
            )
            .message,
        'Exhaust 2 seams to dig deeper · 0/2',
      );
    });

    test('a dry destination stays legal and legal-only cells project', () {
      final seamIndex = _landingSite.deposits.indexOf(seam);
      final mines = [
        for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
          index == seamIndex
              ? MineProgress(
                  remainingHp: 0,
                  refillAtUtc: DateTime.utc(2026, 8, 26, 1),
                  everExhausted: true,
                )
              : MineProgress(everExhausted: index < 2),
      ];
      final view = viewFor(
        stateWith(
          landing: progress(
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: pocketCells.first),
            ],
            mines: mines,
          ),
        ),
      );

      // The selected seam is dry but remains a legal, idle move target.
      expect(view.moveOutcome(pocketCells.first, seamCells[0]).isLegal, isTrue);
      final destinations = view.movableCellsByRig[pocketCells.first]!;
      expect(destinations, contains(seamCells[0]));
      expect(
        destinations,
        everyElement(
          predicate<MiningGridCell>(
            (cell) => view.moveOutcome(pocketCells.first, cell).isLegal,
          ),
        ),
      );
      expect(
        destinations.contains(
          _landingSite
              .perimeterCellsByDeposit[_landingSite.deposits.last]!
              .first,
        ),
        isFalse,
        reason: 'locked Motherlode cells never highlight',
      );

      final firstByDeposit = view.firstMoveCellByDeposit[pocketCells.first]!;
      expect(firstByDeposit.keys, isNot(contains(_landingSite.deposits[0])));
      expect(firstByDeposit.keys, contains(seam));
      for (final cell in firstByDeposit.values) {
        expect(view.moveOutcome(pocketCells.first, cell).isLegal, isTrue);
        expect(destinations, contains(cell));
      }
    });

    test('cargo shrink blocks only the cargo-only move', () {
      final lode = _landingSite.deposits[10];
      final lodeCell = _landingSite.perimeterCellsByDeposit[lode]!.first;
      final rigs = [MiningRigPlacement(tier: RigTier.t1, cell: lodeCell)];
      final openMines = openMotherlodeHistory(_landingSite);
      final blocked = viewFor(
        stateWith(
          landing: progress(storedAmount: 2000, rigs: rigs, mines: openMines),
        ),
      );

      expect(
        blocked.moveOutcome(lodeCell, seamCells.first).message,
        'Sell cargo before moving this rig.',
      );
      expect(
        blocked.moveOutcome(lodeCell, otherSeamCells.first).isLegal,
        isFalse,
      );
      expect(
        blocked.movableCellsByRig[lodeCell],
        isNot(contains(seamCells.first)),
      );

      final sold = viewFor(
        stateWith(
          landing: progress(storedAmount: 0, rigs: rigs, mines: openMines),
        ),
      );
      expect(sold.moveOutcome(lodeCell, seamCells.first).isLegal, isTrue);
      expect(sold.movableCellsByRig[lodeCell], contains(seamCells.first));
    });

    test('busy, locked and inactive guards block every move', () {
      final rigs = [
        MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
      ];
      final busy = viewFor(
        stateWith(landing: progress(rigs: rigs)),
        isBusy: true,
      );
      expect(
        busy.moveOutcome(_landingRigCell, _landingClearCell).message,
        'Finishing previous action…',
      );
      expect(busy.movableCellsByRig, isEmpty);

      final locked = viewFor(
        stateWith(
          landing: progress(stage: MiningSiteStage.prospect, rigs: rigs),
        ),
      );
      expect(
        locked.moveOutcome(_landingRigCell, _landingClearCell).message,
        'Unlock this site first.',
      );

      final inactive = viewFor(
        stateWith(
          frozen: progress(stage: MiningSiteStage.built, rigs: rigs),
        ).copyWith(
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        siteId: MiningSiteId.frozenBasin,
      );
      expect(inactive.isActivePlanet, isFalse);
      expect(
        inactive.moveOutcome(_frozenRigCell, _landingClearCell).message,
        'Travel to this planet first.',
      );
      expect(inactive.movableCellsByRig, isEmpty);
    });

    test('computes per-rig move targets lazily and memos cargo per target '
        'deposit', () {
      final rigs = [
        MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCell),
      ];
      final fullProgress = progress(
        storedAmount: 450,
        rigs: rigs,
        mines: [
          for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
            i < 2
                ? const MineProgress(everExhausted: true)
                : const MineProgress(),
        ],
      );
      final view = viewFor(stateWith(landing: fullProgress));
      // Per-rig helpers return the same sets/maps as the full maps without
      // forcing eager computation for other rigs.
      expect(view.movableCellsFor(_landingRigCell), isNotEmpty);
      expect(
        view.firstMoveCellsFor(_landingRigCell),
        equals(view.firstMoveCellByDeposit[_landingRigCell]),
      );

      // Same-deposit destination shares one cargo memo entry in evaluateRigMove.
      final site = content.site(MiningSiteId.landingBasin);
      final pocket = site.deposits.first;
      final pocketCells = site.perimeterCellsByDeposit[pocket]!.toList();
      final lodeCell = site.perimeterCellsByDeposit[site.deposits[10]]!.first;
      final cargoMemo = <MiningDepositDefinition, bool>{};
      final blockedState = stateWith(
        landing: progress(
          storedAmount: 1350,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: lodeCell)],
          mines: [
            for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
              const MineProgress(everExhausted: true),
          ],
        ),
      );
      final firstEval = evaluateRigMove(
        content: content,
        site: site,
        progress: blockedState.sites[MiningSiteId.landingBasin]!,
        technology: blockedState.technology,
        from: lodeCell,
        to: pocketCells.first,
        cargoBlockedByTarget: cargoMemo,
      );
      expect(firstEval.cargoBlocked, isTrue);
      expect(cargoMemo[pocket], isTrue);
      final secondEval = evaluateRigMove(
        content: content,
        site: site,
        progress: blockedState.sites[MiningSiteId.landingBasin]!,
        technology: blockedState.technology,
        from: lodeCell,
        to: pocketCells.last,
        cargoBlockedByTarget: cargoMemo,
      );
      expect(secondEval.cargoBlocked, isTrue);
    });
  });

  group('placed merge projection', () {
    final pocket = _landingSite.deposits[0];
    final secondPocket = _landingSite.deposits[1];
    final thirdPocket = _landingSite.deposits[2];
    final fourthPocket = _landingSite.deposits[3];
    MiningGridCell cellFor(
      MiningSiteDefinition site,
      MiningDepositDefinition deposit,
    ) => site.perimeterCellsByDeposit[deposit]!.first;
    final pocketCell = cellFor(_landingSite, pocket);
    final secondPocketCell = cellFor(_landingSite, secondPocket);
    final thirdPocketCell = cellFor(_landingSite, thirdPocket);
    final fourthPocketCell = cellFor(_landingSite, fourthPocket);

    test(
      'move outcome on another same-tier rig is a merge onto its deposit',
      () {
        final view = viewFor(
          stateWith(
            landing: progress(
              commissioned: true,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
                MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
              ],
            ),
          ),
        );

        final outcome = view.moveOutcome(pocketCell, secondPocketCell);
        expect(outcome.action, MineSiteMoveAction.merge);
        expect(outcome.isMerge, isTrue);
        expect(outcome.isLegal, isFalse);
        expect(outcome.target, secondPocket);
        expect(outcome.message, isNull);
      },
    );

    test('move outcome reports merge rule failures on occupied targets', () {
      final mismatch = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
              MiningRigPlacement(tier: RigTier.t2, cell: secondPocketCell),
            ],
          ),
        ),
      );
      final mismatchOutcome = mismatch.moveOutcome(
        pocketCell,
        secondPocketCell,
      );
      expect(mismatchOutcome.action, MineSiteMoveAction.blocked);
      expect(mismatchOutcome.isMerge, isFalse);
      expect(mismatchOutcome.isLegal, isFalse);
      expect(mismatchOutcome.message, 'Rigs must be the same tier.');

      final t5 = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            rigs: [
              MiningRigPlacement(tier: RigTier.t5, cell: pocketCell),
              MiningRigPlacement(tier: RigTier.t5, cell: secondPocketCell),
            ],
          ),
        ),
      );
      final t5Outcome = t5.moveOutcome(pocketCell, secondPocketCell);
      expect(t5Outcome.action, MineSiteMoveAction.blocked);
      expect(t5Outcome.isMerge, isFalse);
      expect(t5Outcome.message, 'T5 rigs cannot merge.');

      // Merging the two T1 pockets leaves one T2 pocket at capacity 1,350; the
      // 1,400 stored cargo fits the pair's pre-merge 1,800 capacity.
      final cargo = viewFor(
        stateWith(
          landing: progress(
            commissioned: true,
            storedAmount: 1400,
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
              MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
            ],
          ),
        ),
      );
      final cargoOutcome = cargo.moveOutcome(pocketCell, secondPocketCell);
      expect(cargoOutcome.action, MineSiteMoveAction.blocked);
      expect(cargoOutcome.isMerge, isFalse);
      expect(cargoOutcome.message, 'Sell cargo before merging these rigs.');
      expect(cargo.mergeCellsFor(pocketCell), isEmpty);
    });

    test('merge checks stay behind busy, locked and inactive guards', () {
      final rigs = [
        MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
        MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
      ];
      final busy = viewFor(
        stateWith(landing: progress(commissioned: true, rigs: rigs)),
        isBusy: true,
      );
      final busyOutcome = busy.moveOutcome(pocketCell, secondPocketCell);
      expect(busyOutcome.action, MineSiteMoveAction.blocked);
      expect(busyOutcome.isMerge, isFalse);
      expect(busyOutcome.message, 'Finishing previous action…');

      final locked = viewFor(
        stateWith(
          landing: progress(stage: MiningSiteStage.prospect, rigs: rigs),
        ),
      );
      final lockedOutcome = locked.moveOutcome(pocketCell, secondPocketCell);
      expect(lockedOutcome.action, MineSiteMoveAction.blocked);
      expect(lockedOutcome.isMerge, isFalse);
      expect(lockedOutcome.message, 'Unlock this site first.');

      final frozenPocket = cellFor(_frozenSite, _frozenSite.deposits[0]);
      final frozenSecondPocket = cellFor(_frozenSite, _frozenSite.deposits[1]);
      final inactive = viewFor(
        stateWith(
          frozen: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: frozenPocket),
              MiningRigPlacement(tier: RigTier.t1, cell: frozenSecondPocket),
            ],
          ),
        ).copyWith(
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        siteId: MiningSiteId.frozenBasin,
      );
      final inactiveOutcome = inactive.moveOutcome(
        frozenPocket,
        frozenSecondPocket,
      );
      expect(inactiveOutcome.action, MineSiteMoveAction.blocked);
      expect(inactiveOutcome.isMerge, isFalse);
      expect(inactiveOutcome.message, 'Travel to this planet first.');
    });

    test(
      'merge cells list only legal same-tier targets in placement order',
      () {
        final view = viewFor(
          stateWith(
            landing: progress(
              commissioned: true,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
                MiningRigPlacement(tier: RigTier.t1, cell: thirdPocketCell),
                MiningRigPlacement(tier: RigTier.t2, cell: fourthPocketCell),
                MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
              ],
            ),
          ),
        );

        final cells = view.mergeCellsFor(pocketCell);
        expect(cells, {thirdPocketCell, secondPocketCell});
        expect(cells.toList(), [thirdPocketCell, secondPocketCell]);
        expect(cells, isNot(contains(pocketCell)));
        expect(cells, isNot(contains(fourthPocketCell)));
        expect(view.mergeCellsFor(fourthPocketCell), isEmpty);
      },
    );

    test('drag rings reuse cached merge cells', () {
      final state = stateWith(
        landing: progress(
          commissioned: true,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
            MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
          ],
        ),
      );
      final view = viewFor(state, movingFrom: pocketCell);

      final cells = view.mergeCellsFor(pocketCell);
      expect(view.mergeCellsFor(pocketCell), same(cells));
      expect(view.upgradeableCells, same(cells));
    });

    test('movingFrom projects merge cells as the upgradeable rings', () {
      final state = stateWith(
        landing: progress(
          commissioned: true,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
            MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
          ],
        ),
      );
      final view = viewFor(state, movingFrom: pocketCell);

      expect(view.mergeCellsFor(pocketCell), {secondPocketCell});
      expect(view.upgradeableCells, view.mergeCellsFor(pocketCell));
      expect(view.deployableCells, isEmpty);

      final selected = viewFor(state, selectedBayId: DockBayId.b1);
      expect(selected.movingFrom, isNull);
      expect(selected.upgradeableCells, {pocketCell, secondPocketCell});

      final busy = viewFor(state, movingFrom: pocketCell, isBusy: true);
      expect(busy.mergeCellsFor(pocketCell), isEmpty);
      expect(busy.upgradeableCells, isEmpty);

      final frozenPocket = cellFor(_frozenSite, _frozenSite.deposits[0]);
      final frozenSecondPocket = cellFor(_frozenSite, _frozenSite.deposits[1]);
      final inactive = viewFor(
        stateWith(
          frozen: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: frozenPocket),
              MiningRigPlacement(tier: RigTier.t1, cell: frozenSecondPocket),
            ],
          ),
        ).copyWith(
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        siteId: MiningSiteId.frozenBasin,
        movingFrom: frozenPocket,
      );
      expect(inactive.isActivePlanet, isFalse);
      expect(inactive.mergeCellsFor(frozenPocket), isEmpty);
      expect(inactive.upgradeableCells, isEmpty);
    });
  });
}
