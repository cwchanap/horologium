import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/next_goal_view.dart';

import '../support/mining_grid_fixtures.dart';

final _content = MiningContentRegistry.stellarMining();
final _now = DateTime.utc(2026, 10, 15, 12);

/// The content's Landing Basin definition, for the shared history helper.
final _landingSite = _content.site(MiningSiteId.landingBasin);

/// First row-major legal pocket cell of [siteId].
MiningGridCell _pocketCell(MiningSiteId siteId) =>
    firstPlayableCell(_content.site(siteId));

/// First perimeter cell of the authored deposit at [mineIndex].
MiningGridCell _mineCell(
  int mineIndex, {
  MiningSiteId siteId = MiningSiteId.landingBasin,
}) {
  final site = _content.site(siteId);
  return site.perimeterCellsByDeposit[site.deposits[mineIndex]]!.first;
}

MiningRigPlacement _rig(
  int mineIndex, {
  RigTier tier = RigTier.t1,
  MiningSiteId siteId = MiningSiteId.landingBasin,
}) => _rigAt(_mineCell(mineIndex, siteId: siteId), tier: tier);

MiningRigPlacement _rigAt(MiningGridCell cell, {RigTier tier = RigTier.t1}) =>
    MiningRigPlacement(tier: tier, cell: cell);

/// First perimeter cell of a site's authored Motherlode.
MiningGridCell _motherlodeCell(MiningSiteId siteId) {
  final site = _content.site(siteId);
  return site.perimeterCellsByDeposit[site.deposits.last]!.first;
}

/// Every legal perimeter cell of the authored deposit at [mineIndex].
List<MiningGridCell> _mineCells(
  int mineIndex, {
  MiningSiteId siteId = MiningSiteId.landingBasin,
}) {
  final site = _content.site(siteId);
  return site.perimeterCellsByDeposit[site.deposits[mineIndex]]!.toList();
}

List<MineProgress> _exhausted(Iterable<int> indices) => [
  for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
    MineProgress(everExhausted: indices.contains(index)),
];

/// A staffed [siteId] progress: one T1 on the site's first pocket cell.
SiteProgress _staffed(MiningSiteId siteId, {List<MineProgress>? mines}) =>
    _progress(stage: MiningSiteStage.built, mines: mines).copyWith(
      rigPlacements: [
        MiningRigPlacement(tier: RigTier.t1, cell: _pocketCell(siteId)),
      ],
    );

SiteProgress _progress({
  MiningSiteStage stage = MiningSiteStage.prospect,
  bool commissioned = false,
  double storedAmount = 0,
  List<MineProgress>? mines,
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: storedAmount,
  rigPlacements: const [],
  mines: mines,
);

SiteProgress _commissioned() => _progress(
  stage: MiningSiteStage.built,
  commissioned: true,
  mines: openMotherlodeHistory(_landingSite),
);

Map<MiningSiteId, SiteProgress> _commissionedSites(
  Iterable<MiningSiteId> ids,
) => {for (final id in ids) id: _commissioned()};

final _homeworldSites = _content
    .planet(MiningPlanetId.homeworld)
    .sites
    .map((site) => site.id);
final _lunarSites = _content
    .planet(MiningPlanetId.lunarFrontier)
    .sites
    .map((site) => site.id);
final _marsSites = _content
    .planet(MiningPlanetId.marsFrontier)
    .sites
    .map((site) => site.id);
final _ceresSites = _content
    .planet(MiningPlanetId.ceresFrontier)
    .sites
    .map((site) => site.id);

MiningSave _stateWith({
  int? cash,
  TechnologyLevels? technology,
  Set<MiningPlanetId>? unlockedPlanetIds,
  Set<MiningPlanetId>? surveyedPlanetIds,
  MiningPlanetId? activePlanetId,
  Map<MiningPlanetId, Map<DockBayId, RigTier?>>? docks,
  Map<MiningSiteId, SiteProgress>? sites,
  int? relaunchCount,
}) {
  final initial = MiningSave.initial(nowUtc: _now);
  return initial.copyWith(
    cash: cash,
    technology: technology,
    unlockedPlanetIds: unlockedPlanetIds,
    surveyedPlanetIds: surveyedPlanetIds,
    activePlanetId: activePlanetId,
    docks: docks == null ? null : {...initial.docks, ...docks},
    sites: sites == null ? null : {...initial.sites, ...sites},
    relaunchCount: relaunchCount,
  );
}

Map<DockBayId, RigTier?> _dock([RigTier? b1, RigTier? b2]) => {
  DockBayId.b1: b1,
  DockBayId.b2: b2,
  DockBayId.b3: null,
  DockBayId.b4: null,
};

Map<DockBayId, RigTier?> _fullDock(RigTier tier) => {
  for (final bay in DockBayId.values) bay: tier,
};

MiningNextGoalView _goal(MiningSave state, {int sellableValue = 0}) =>
    MiningNextGoalView.from(
      state: state,
      content: _content,
      sellableValue: sellableValue,
    );

/// Homeworld mastered on a single-planet save, as after the third Homeworld
/// commission.
MiningSave _homeworldMastered({
  int cash = 0,
  int surveying = 0,
  Set<MiningPlanetId> surveyedPlanetIds = const {},
}) => _stateWith(
  cash: cash,
  technology: TechnologyLevels(surveying: surveying),
  surveyedPlanetIds: surveyedPlanetIds,
  sites: _commissionedSites(_homeworldSites),
);

void main() {
  group('MiningNextGoalView ladder', () {
    test('fresh save guides the first Motherlode with a dock rig', () {
      final goal = _goal(MiningSave.initial(nowUtc: _now));

      expect(goal.kind, MiningGoalKind.commissionSite);
      expect(goal.title, 'Reach the Landing Basin Motherlode');
      expect(
        goal.detail,
        'Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.',
      );
      expect(
        goal.target,
        const MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
      );
      expect(goal.isCashGated, isFalse);
      expect(goal.cashCost, isNull);
      expect(goal.progress, isNull);
      expect(goal.cashLabel, isNull);
    });

    test('a rig digging the prerequisite band keeps the exhaustion goal', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: _exhausted({0, 1}),
            ).copyWith(rigPlacements: [_rig(6)]),
          },
        ),
      );

      expect(goal.title, 'Reach the Landing Basin Motherlode');
      expect(goal.detail, 'Exhaust 2 more seams to open the lodes.');
      expect(goal.isCashGated, isFalse);
      expect(
        goal.target,
        const MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
      );
    });

    test('a rig below the prerequisite band is told to long-press move', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: _exhausted({0, 1}),
            ).copyWith(rigPlacements: [_rig(0)]),
          },
        ),
      );

      expect(goal.title, 'Reach the Landing Basin Motherlode');
      expect(
        goal.detail,
        'Exhaust 2 more seams: long-press to move onto an '
        'unexhausted seam.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('an idle rig on an exhausted needed mine is not digging', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: [
                MineProgress(
                  remainingHp: 0,
                  refillAtUtc: _now.add(const Duration(hours: 1)),
                  everExhausted: true,
                ),
                ..._exhausted({}).skip(1),
              ],
            ).copyWith(rigPlacements: [_rig(0)]),
          },
        ),
      );

      // The docked rig is placed on the next unexhausted pocket instead of
      // waiting for the already-counted mine to refill.
      expect(
        goal.detail,
        'Exhaust 1 more pocket: deploy a rig on an unexhausted pocket.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a full site with a docked rig moves before it can deploy', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: _exhausted({0, 1}),
            ).copyWith(rigPlacements: [_rig(0), _rig(1), _rig(2), _rig(3)]),
          },
        ),
      );

      expect(
        goal.detail,
        'Exhaust 2 more seams: long-press to move onto an '
        'unexhausted seam.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a full site already digging keeps the exhaustion goal', () {
      // Four distinct perimeter cells, two per seam: the authored deposit
      // caps, not a duplicated cell, make this a reachable full size.
      final seamCells = [..._mineCells(6).take(2), ..._mineCells(7).take(2)];
      expect(seamCells.toSet(), hasLength(4));
      expect(seamCells.length, MiningContentRegistry.maxDeployedRigsPerSite);
      final site = _content.site(MiningSiteId.landingBasin);
      final targets = [
        for (final cell in seamCells)
          uniqueAdjacentDeposit(deposits: site.deposits, cell: cell),
      ];
      expect(targets, everyElement(isNotNull));
      expect(
        targets.where((target) => target == site.deposits[6]),
        hasLength(2),
      );
      expect(
        targets.where((target) => target == site.deposits[7]),
        hasLength(2),
      );
      expect(site.deposits[6].capacity, 2);
      expect(site.deposits[7].capacity, 2);
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin:
                _progress(
                  stage: MiningSiteStage.built,
                  mines: _exhausted({0, 1}),
                ).copyWith(
                  rigPlacements: [for (final cell in seamCells) _rigAt(cell)],
                ),
          },
        ),
      );

      expect(goal.detail, 'Exhaust 2 more seams to open the lodes.');
      expect(goal.isCashGated, isFalse);
    });

    test('a lone live rig prefers a direct move over a dry wait', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: _exhausted({0, 1}),
            ).copyWith(storedAmount: 0, rigPlacements: [_rig(0)]),
          },
        ),
      );

      // Recall needs the lone rig's mine to run dry, but the rig can long-press
      // move onto a better deposit immediately.
      expect(
        goal.detail,
        'Exhaust 2 more seams: long-press to move onto an '
        'unexhausted seam.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a full lone live rig moves instead of selling before dry', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: _exhausted({0, 1}),
            ).copyWith(storedAmount: 900, rigPlacements: [_rig(0)]),
          },
        ),
      );

      // The seam move raises weighted capacity above the full pocket, so it
      // is legal even while storage is full.
      expect(
        goal.detail,
        'Exhaust 2 more seams: long-press to move onto an '
        'unexhausted seam.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a lone dry rig moves directly instead of selling then recalling', () {
      final mines = _exhausted({1});
      mines[0] = MineProgress(
        remainingHp: 0,
        refillAtUtc: _now.add(const Duration(hours: 1)),
        everExhausted: true,
      );
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: mines,
            ).copyWith(storedAmount: 900, rigPlacements: [_rig(0)]),
          },
        ),
      );

      // A dry rig still long-press moves; dry destinations stay legal.
      expect(
        goal.detail,
        'Exhaust 2 more seams: long-press to move onto an '
        'unexhausted seam.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a lone live rig on another site also waits for dry', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _staffed(
              MiningSiteId.carbonRidge,
            ).copyWith(storedAmount: 5),
          },
        ),
      );

      expect(
        goal.detail,
        'Exhaust 2 more pockets: wait until its mine is dry, sell cargo, '
        'then recall a rig from another site to an unexhausted pocket '
        'before refill.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a full lone live rig on another site sells before waiting', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _staffed(
              MiningSiteId.carbonRidge,
            ).copyWith(storedAmount: 1350),
          },
        ),
      );

      // Carbon Ridge's pocket-weighted T1 capacity is exactly 1,350.
      expect(
        goal.detail,
        'Exhaust 2 more pockets: sell cargo first, keep storage below full '
        'until its mine is dry, then sell again and recall a rig from another '
        'site to an unexhausted pocket before refill.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('a full open Motherlode site moves a rig onto it', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: openMotherlodeHistory(_landingSite),
            ).copyWith(rigPlacements: [_rig(6), _rig(7), _rig(10), _rig(11)]),
          },
        ),
      );

      expect(goal.detail, 'Long-press a rig and drag it onto the Motherlode.');
      expect(goal.isCashGated, isFalse);
    });

    test('the visible Motherlode move copy never names the hidden action', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: openMotherlodeHistory(_landingSite),
            ).copyWith(rigPlacements: [_rig(6), _rig(7), _rig(10), _rig(11)]),
          },
        ),
      );

      expect(goal.detail, isNot(contains('Move to')));
      expect(goal.detail, isNot(contains('use "')));
      expect(goal.accessibleAction, 'Move to Motherlode');
      expect(
        goal.semanticsLabel,
        contains('Or use the "Move to Motherlode" action on a rig.'),
      );
    });

    test('a direct Motherlode move fits cargo that blocks the recall', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin:
                _progress(
                  stage: MiningSiteStage.built,
                  mines: openMotherlodeHistory(_landingSite),
                ).copyWith(
                  storedAmount: 3000,
                  rigPlacements: [_rig(0), _rig(1), _rig(2), _rig(3)],
                ),
          },
        ),
      );

      // The move raises capacity from 3,600 to 6,300, so the recall's cargo
      // block never applies to the direct move.
      expect(goal.detail, 'Long-press a rig and drag it onto the Motherlode.');
      expect(goal.isCashGated, isFalse);
    });

    test('one exhausted seam names an unexhausted seam in the deploy goal', () {
      final state = _stateWith(
        docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
        sites: {
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            mines: _exhausted({0, 1, 6}),
          ),
        },
      );
      // The counted seam is refilled (full HP) but cannot open depth again.
      final countedSeam = state.sites[MiningSiteId.landingBasin]!.mines[6];
      expect(countedSeam.everExhausted, isTrue);
      expect(countedSeam.remainingHp, isNull);

      final goal = _goal(state);

      expect(
        goal.detail,
        'Exhaust 1 more seam: deploy a rig on an unexhausted seam.',
      );
      expect(goal.detail, contains('unexhausted'));
      expect(goal.detail, isNot(contains('beside a resource')));
      expect(goal.isCashGated, isFalse);
    });

    test('a full dock still allows a direct move on the goal site', () {
      // Every site is full and all four dock rigs are T5: no merge, upgrade
      // or deploy can free a bay, but the goal site's own rigs can move.
      final landingCells = [
        for (var index = 0; index < 4; index++) _mineCell(index),
      ];
      expect(landingCells.toSet(), hasLength(4));
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _fullDock(RigTier.t5)},
          sites: {
            MiningSiteId.landingBasin:
                _progress(
                  stage: MiningSiteStage.built,
                  mines: _exhausted({0, 1}),
                ).copyWith(
                  rigPlacements: [
                    for (final cell in landingCells) _rigAt(cell),
                  ],
                ),
            MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built)
                .copyWith(
                  rigPlacements: [
                    for (var index = 0; index < 4; index++)
                      _rig(index, siteId: MiningSiteId.carbonRidge),
                  ],
                ),
            MiningSiteId.graniteCrater: _progress(stage: MiningSiteStage.built)
                .copyWith(
                  rigPlacements: [
                    for (var index = 0; index < 4; index++)
                      _rig(index, siteId: MiningSiteId.graniteCrater),
                  ],
                ),
          },
        ),
      );

      expect(
        goal.detail,
        'Exhaust 2 more seams: long-press to move onto an '
        'unexhausted seam.',
      );
      expect(goal.detail, isNot(contains('Free a dock bay')));
      expect(goal.isCashGated, isFalse);
    });

    test('full storage does not wait on a dig that cannot advance', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              mines: _exhausted({0, 1}),
              storedAmount: 1800,
            ).copyWith(rigPlacements: [_rig(6)]),
          },
        ),
      );

      // One seam T1 holds exactly 1,800; full storage stops HP drain, so the
      // player must sell before the exhaustion count can move.
      expect(
        goal.detail,
        'Exhaust 2 more seams to open the lodes: sell cargo first.',
      );
      expect(goal.isCashGated, isFalse);
    });

    test('an unstaffed site guides recall when another site has rigs', () {
      final goal = _goal(
        _stateWith(
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _staffed(MiningSiteId.carbonRidge),
          },
        ),
      );

      expect(goal.title, 'Reach the Landing Basin Motherlode');
      expect(
        goal.detail,
        'Exhaust 2 more pockets: wait until its mine is dry, sell cargo, '
        'then recall a rig from another site to an unexhausted pocket '
        'before refill.',
      );
      expect(
        goal.detail,
        isNot(contains('Long-press')),
        reason: 'no placed rig can make a direct move from this site',
      );
      expect(goal.isCashGated, isFalse);
    });

    test(
      'a lone Motherlode rig elsewhere does not block an affordable spawn',
      () {
        final goal = _goal(
          _stateWith(
            cash: 25,
            docks: {MiningPlanetId.homeworld: _dock()},
            sites: {
              MiningSiteId.landingBasin: _commissioned().copyWith(
                storedAmount: 0,
                rigPlacements: [_rig(13)],
              ),
              MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
            },
          ),
        );

        // The Landing Basin Motherlode never runs dry, so selling cannot make
        // its lone rig reliably recallable to zero capacity. The reachable
        // action is the affordable spawn for Carbon Ridge.
        expect(goal.title, 'Reach the Carbon Ridge Motherlode');
        expect(
          goal.detail,
          'Exhaust 2 more pockets: spawn a rig for 25 cash, then deploy it '
          'on an unexhausted pocket.',
        );
        expect(goal.cashCost, 25);
        expect(goal.isReady, isTrue);
      },
    );

    test('the last Io Motherlode keeps its reward hint with an empty dock', () {
      final goal = _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          docks: {MiningPlanetId.ioFrontier: _dock()},
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
            ..._commissionedSites(_ceresSites),
            MiningSiteId.sulfurFlats: _commissioned(),
            MiningSiteId.cinnabarVents: _commissioned(),
            MiningSiteId.osmiumCaldera: _staffed(
              MiningSiteId.osmiumCaldera,
              mines: openMotherlodeHistory(_landingSite),
            ),
          },
        ),
      );

      expect(goal.title, 'Reach the Osmium Caldera Motherlode');
      expect(goal.detail, 'Long-press a rig and drag it onto the Motherlode.');
      expect(goal.isCashGated, isFalse);
      expect(goal.rewardCash, 90_000_000);
      expect(goal.rewardLabel, '+90.00M');
      expect(
        goal.semanticsLabel,
        'Next goal: Reach the Osmium Caldera Motherlode. '
        'Long-press a rig and drag it onto the Motherlode. '
        'Or use the "Move to Motherlode" action on a rig. '
        'Mastery pays 90.00M cash.',
      );
      expect(
        goal.target,
        const MiningGoalTarget.mineSite(MiningSiteId.osmiumCaldera),
      );
    });

    test(
      'a planet with no rigs makes the Motherlode cash-gated on a spawn',
      () {
        final goal = _goal(
          _stateWith(
            cash: 10,
            docks: {MiningPlanetId.homeworld: _dock()},
            sites: {
              MiningSiteId.landingBasin: _commissioned(),
              MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
            },
          ),
        );

        expect(goal.kind, MiningGoalKind.commissionSite);
        expect(goal.title, 'Reach the Carbon Ridge Motherlode');
        expect(
          goal.detail,
          'Exhaust 2 more pockets: spawn a rig for 25 cash, then deploy it '
          'on an unexhausted pocket.',
        );
        expect(goal.cashCost, 25);
        expect(goal.progress, closeTo(0.4, 1e-9));
        expect(
          goal.target,
          const MiningGoalTarget.mineSite(MiningSiteId.carbonRidge),
        );
      },
    );

    test('a ready spawn keeps the spawn instruction', () {
      final goal = _goal(
        _stateWith(
          cash: 40,
          docks: {MiningPlanetId.homeworld: _dock()},
          sites: {
            MiningSiteId.landingBasin: _commissioned(),
            MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
          },
        ),
      );

      expect(goal.isReady, isTrue);
      expect(
        goal.detail,
        'Exhaust 2 more pockets: spawn a rig for 25 cash, then deploy it '
        'on an unexhausted pocket.',
      );
    });

    test('a gated spawn funded by another planet\'s cargo keeps the depth '
        'instruction', () {
      final mars = _content.planet(MiningPlanetId.marsFrontier);
      final state = _stateWith(
        // Mars T1 is 1,000,000: 400,000 cash plus 700,000 cargo is enough.
        cash: 400_000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
          MiningPlanetId.marsFrontier,
        },
        activePlanetId: MiningPlanetId.marsFrontier,
        docks: {MiningPlanetId.marsFrontier: _dock()},
        sites: {
          ..._commissionedSites(_homeworldSites),
          ..._commissionedSites(_lunarSites),
          // The inactive Homeworld crew is still producing saleable cargo.
          MiningSiteId.landingBasin: _commissioned().copyWith(
            storedAmount: 10,
            rigPlacements: [_rigAt(_mineCell(4))],
          ),
          MiningSiteId.ochreBasin: _progress(stage: MiningSiteStage.built),
        },
      );
      expect(mars.rigSpawnCost, 1_000_000);
      expect(state.sites[MiningSiteId.ochreBasin]!.rigPlacements, isEmpty);
      expect(
        state.docks[MiningPlanetId.marsFrontier]!.values.whereType<RigTier>(),
        isEmpty,
      );

      final goal = _goal(state, sellableValue: 700_000);

      expect(goal.kind, MiningGoalKind.commissionSite);
      expect(goal.title, 'Reach the Ochre Basin Motherlode');
      expect(goal.cashCost, mars.rigSpawnCost);
      expect(goal.sellWouldAfford, isTrue);
      expect(goal.isReady, isFalse);
      expect(
        goal.detail,
        'Exhaust 2 more pockets: sell cargo to spawn a rig, then deploy on '
        'an unexhausted pocket.',
      );
      expect(
        goal.target,
        const MiningGoalTarget.mineSite(MiningSiteId.ochreBasin),
      );
    });

    test('the spawn fallback prices the target planet\'s derived tier', () {
      // Carbon Ridge needs a rig; the lone T5 on Landing Basin's unlimited
      // Motherlode (with cargo, empty dock) is neither recallable nor
      // movable, so the ladder reaches the spawn fallback at the T2 price.
      MiningSave fallbackState(int cash) => _stateWith(
        cash: cash,
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        docks: {MiningPlanetId.homeworld: _dock()},
        sites: {
          MiningSiteId.landingBasin: _commissioned().copyWith(
            storedAmount: 10,
            rigPlacements: [
              _rigAt(
                _motherlodeCell(MiningSiteId.landingBasin),
                tier: RigTier.t5,
              ),
            ],
          ),
          MiningSiteId.carbonRidge: _progress(
            stage: MiningSiteStage.built,
            mines: openMotherlodeHistory(_landingSite),
          ),
          // A higher-planet T5 must not raise the homeworld price.
          MiningSiteId.frozenBasin: _commissioned().copyWith(
            storedAmount: 5,
            rigPlacements: [
              _rigAt(
                _motherlodeCell(MiningSiteId.frozenBasin),
                tier: RigTier.t5,
              ),
            ],
          ),
        },
      );

      final short = _goal(fallbackState(49));
      expect(short.title, 'Reach the Carbon Ridge Motherlode');
      expect(short.cashCost, 50);
      expect(short.isReady, isFalse);
      expect(short.sellWouldAfford, isFalse);
      expect(
        short.detail,
        'Spawn a rig for 50 cash, then deploy it on the Motherlode.',
      );

      expect(_goal(fallbackState(50)).isReady, isTrue);

      final saleShort = _goal(fallbackState(25), sellableValue: 24);
      expect(saleShort.sellWouldAfford, isFalse);
      expect(
        saleShort.detail,
        'Spawn a rig for 50 cash, then deploy it on the Motherlode.',
      );

      final saleFunded = _goal(fallbackState(25), sellableValue: 25);
      expect(saleFunded.sellWouldAfford, isTrue);
      expect(saleFunded.detail, 'Sell cargo to afford it.');

      // Only the other planet owns a T5: a broken planet-wide maximum would
      // price the homeworld fallback at the T2 offer, so these assertions
      // pin the target planet's own T1 price.
      MiningSave otherPlanetT5State(int cash) => _stateWith(
        cash: cash,
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        docks: {MiningPlanetId.homeworld: _dock()},
        sites: {
          // Landing Basin's lone T1 works an unlimited Motherlode: not
          // recallable and not movable, so the ladder still reaches the
          // spawn fallback with no T5 anywhere on Homeworld.
          MiningSiteId.landingBasin: _commissioned().copyWith(
            storedAmount: 10,
            rigPlacements: [_rigAt(_motherlodeCell(MiningSiteId.landingBasin))],
          ),
          MiningSiteId.carbonRidge: _progress(
            stage: MiningSiteStage.built,
            mines: openMotherlodeHistory(_landingSite),
          ),
          MiningSiteId.frozenBasin: _commissioned().copyWith(
            storedAmount: 5,
            rigPlacements: [
              _rigAt(
                _motherlodeCell(MiningSiteId.frozenBasin),
                tier: RigTier.t5,
              ),
            ],
          ),
        },
      );

      final t1Short = _goal(otherPlanetT5State(24));
      expect(t1Short.cashCost, 25);
      expect(t1Short.isReady, isFalse);
      expect(t1Short.sellWouldAfford, isFalse);
      expect(
        t1Short.detail,
        'Spawn a rig for 25 cash, then deploy it on the Motherlode.',
      );
      expect(_goal(otherPlanetT5State(25)).isReady, isTrue);

      final t1SaleShort = _goal(otherPlanetT5State(12), sellableValue: 12);
      expect(t1SaleShort.sellWouldAfford, isFalse);
      final t1SaleFunded = _goal(otherPlanetT5State(12), sellableValue: 13);
      expect(t1SaleFunded.sellWouldAfford, isTrue);
      expect(t1SaleFunded.detail, 'Sell cargo to afford it.');
    });

    test('the finite-band spawn fallback uses the derived price too', () {
      // Carbon Ridge with pristine mines stays in the band branch.
      MiningSave bandState(int cash) => _stateWith(
        cash: cash,
        docks: {MiningPlanetId.homeworld: _dock()},
        sites: {
          MiningSiteId.landingBasin: _commissioned().copyWith(
            storedAmount: 10,
            rigPlacements: [
              _rigAt(
                _motherlodeCell(MiningSiteId.landingBasin),
                tier: RigTier.t5,
              ),
            ],
          ),
          MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
        },
      );

      final goal = _goal(bandState(10));
      expect(goal.cashCost, 50);
      expect(
        goal.detail,
        'Exhaust 2 more pockets: spawn a rig for 50 cash, then deploy it '
        'on an unexhausted pocket.',
      );

      final saleFunded = _goal(bandState(10), sellableValue: 40);
      expect(saleFunded.sellWouldAfford, isTrue);
      expect(
        saleFunded.detail,
        'Exhaust 2 more pockets: sell cargo to spawn a rig, then deploy on '
        'an unexhausted pocket.',
      );
    });

    group('survey and build site', () {
      MiningSave landingOnly(int cash) => _stateWith(
        cash: cash,
        sites: {MiningSiteId.landingBasin: _commissioned()},
      );

      test('short of cash shows progress and the site-step target', () {
        final goal = _goal(landingOnly(20));

        expect(goal.kind, MiningGoalKind.surveySite);
        expect(goal.title, 'Survey Carbon Ridge');
        expect(goal.detail, 'Survey it next.');
        expect(goal.cashCost, 40);
        expect(goal.progress, closeTo(0.5, 1e-9));
        expect(goal.cashLabel, '20 / 40');
        expect(goal.sellWouldAfford, isFalse);
        expect(
          goal.target,
          const MiningGoalTarget.siteStep(MiningSiteId.carbonRidge),
        );
      });

      test('says to sell when active cargo would cover the cost', () {
        final goal = _goal(landingOnly(20), sellableValue: 20);

        expect(goal.detail, 'Sell cargo to afford it.');
        expect(goal.sellWouldAfford, isTrue);
        expect(goal.isReady, isFalse);
      });

      test('cargo short of the cost keeps the default detail', () {
        final goal = _goal(landingOnly(20), sellableValue: 19);

        expect(goal.detail, 'Survey it next.');
        expect(goal.sellWouldAfford, isFalse);
      });

      test('affordable survey is ready', () {
        final goal = _goal(landingOnly(40), sellableValue: 500);

        expect(goal.detail, 'Ready to survey.');
        expect(goal.isReady, isTrue);
        expect(goal.sellWouldAfford, isFalse);
        expect(goal.progress, 1);
      });

      test('a surveyed site asks to build before Surveying', () {
        final goal = _goal(
          _stateWith(
            cash: 0,
            technology: const TechnologyLevels(surveying: 3),
            unlockedPlanetIds: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            activePlanetId: MiningPlanetId.lunarFrontier,
            sites: {
              ..._commissionedSites(_homeworldSites),
              MiningSiteId.frozenBasin: _commissioned(),
              MiningSiteId.titaniumHighlands: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ),
        );

        expect(goal.kind, MiningGoalKind.buildSite);
        expect(goal.title, 'Build Titanium Highlands');
        expect(goal.detail, 'Build it next.');
        expect(goal.cashCost, 210000);
      });

      test('a surveyed Carbon Ridge asks to build at its build price', () {
        final goal = _goal(
          _stateWith(
            cash: 60,
            sites: {
              MiningSiteId.landingBasin: _commissioned(),
              MiningSiteId.carbonRidge: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ),
        );

        expect(goal.kind, MiningGoalKind.buildSite);
        expect(goal.title, 'Build Carbon Ridge');
        expect(goal.detail, 'Build it next.');
        expect(goal.cashCost, 210);
        expect(goal.cashLabel, '60 / 210');
        expect(
          goal.target,
          const MiningGoalTarget.siteStep(MiningSiteId.carbonRidge),
        );
      });

      test('progress clamps above the cost', () {
        expect(_goal(landingOnly(1_000)).progress, 1);
        expect(_goal(landingOnly(1_000)).cashLabel, '1,000 / 40');
      });
    });

    test('a Surveying-gated site asks for research in Technology', () {
      final goal = _goal(
        _stateWith(
          cash: 1_000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.lunarFrontier,
          sites: {
            ..._commissionedSites(_homeworldSites),
            MiningSiteId.frozenBasin: _commissioned(),
          },
        ),
      );

      expect(goal.kind, MiningGoalKind.researchSurveying);
      expect(goal.title, 'Research Surveying 4');
      expect(goal.detail, 'Needed for Titanium Highlands.');
      expect(goal.cashCost, 300000);
      expect(
        goal.target,
        const MiningGoalTarget.technology(TechnologyTrack.surveying),
      );
    });

    test('a Surveying-gated planet asks for research first', () {
      final goal = _goal(
        _homeworldMastered(
          surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        ),
      );

      expect(goal.kind, MiningGoalKind.researchSurveying);
      expect(goal.title, 'Research Surveying 1');
      expect(goal.detail, 'Needed for Lunar Frontier.');
      expect(goal.cashCost, 300);
    });

    test('an unsurveyed mastered planet asks for its survey first', () {
      for (final surveying in const [0, 3]) {
        for (final (cash, ready) in const [(9999, false), (10000, true)]) {
          final goal = _goal(
            _homeworldMastered(cash: cash, surveying: surveying),
          );

          expect(goal.kind, MiningGoalKind.surveyPlanet);
          expect(goal.title, 'Survey Lunar Frontier');
          expect(
            goal.detail,
            ready ? 'Ready on the Star map.' : 'Survey it from the Star map.',
          );
          expect(goal.cashCost, 10000);
          expect(goal.isReady, ready);
          expect(goal.cashLabel, '${formatMiningCash(cash)} / 10,000');
          expect(goal.target, const MiningGoalTarget.starMap());
        }
      }
    });

    test('ready research points at Technology', () {
      final goal = _goal(
        _homeworldMastered(
          cash: 700,
          surveying: 1,
          surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        ),
      );

      expect(goal.title, 'Research Surveying 2');
      expect(goal.detail, 'Ready in Technology.');
    });

    test('next planet unlock points at the Star map', () {
      final goal = _goal(
        _homeworldMastered(
          cash: 1_000,
          surveying: 3,
          surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        ),
      );

      expect(goal.kind, MiningGoalKind.unlockPlanet);
      expect(goal.title, 'Unlock Lunar Frontier');
      expect(goal.detail, 'Unlock it from the Star map.');
      expect(goal.cashCost, 190000);
      expect(goal.cashLabel, '1,000 / 190,000');
      expect(goal.target, const MiningGoalTarget.starMap());
    });

    test('ready planet unlock says so', () {
      final goal = _goal(
        _homeworldMastered(
          cash: 190_000,
          surveying: 3,
          surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        ),
      );

      expect(goal.detail, 'Ready on the Star map.');
    });

    test('a cash pair straddling a million reads in one compact family', () {
      // Cash 150,000 against the 190,000 Lunar unlock stays grouped; against
      // a 28,500,000 Ceres cost the same cash must not sit beside `28.50M`
      // as a bare `150,000`.
      final below = _goal(
        _homeworldMastered(
          cash: 150_000,
          surveying: 3,
          surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        ),
      );
      expect(below.cashLabel, '150,000 / 190,000');

      final straddling = _goal(
        _stateWith(
          cash: 150_000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          surveyedPlanetIds: const {MiningPlanetId.ceresFrontier},
          activePlanetId: MiningPlanetId.marsFrontier,
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
          },
        ),
      );
      expect(straddling.cashLabel, '150.00K / 28.50M');
      expect(straddling.semanticsLabel, contains('150.00K of 28.50M cash.'));
    });

    test('an inactive frontier asks the player to return to it', () {
      final goal = _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.homeworld,
          sites: {
            ..._commissionedSites(_homeworldSites),
            MiningSiteId.frozenBasin: _commissioned(),
          },
        ),
      );

      expect(goal.kind, MiningGoalKind.returnToFrontier);
      expect(goal.title, 'Return to Lunar Frontier');
      expect(goal.detail, '1/3 sites commissioned.');
      expect(goal.target, const MiningGoalTarget.starMap());
    });

    test('the last Mars site no longer names a reward', () {
      final goal = _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          activePlanetId: MiningPlanetId.marsFrontier,
          docks: {MiningPlanetId.marsFrontier: _dock(RigTier.t1)},
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            MiningSiteId.ochreBasin: _commissioned(),
            MiningSiteId.silicaDunes: _commissioned(),
            MiningSiteId.cobaltChasm: _progress(
              stage: MiningSiteStage.built,
              mines: openMotherlodeHistory(_landingSite),
            ),
          },
        ),
      );

      expect(goal.title, 'Reach the Cobalt Chasm Motherlode');
      expect(goal.detail, 'Deploy a rig on the Motherlode.');
      expect(goal.rewardCash, isNull);
      expect(goal.rewardLabel, isNull);
    });

    test('Mars mastery points at the Ceres unlock', () {
      final goal = _goal(
        _stateWith(
          cash: 1_000_000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          surveyedPlanetIds: const {MiningPlanetId.ceresFrontier},
          activePlanetId: MiningPlanetId.marsFrontier,
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
          },
        ),
      );

      expect(goal.kind, MiningGoalKind.unlockPlanet);
      expect(goal.title, 'Unlock Ceres Frontier');
      expect(goal.cashCost, 28500000);
      expect(goal.cashLabel, '1.00M / 28.50M');
      expect(goal.target, const MiningGoalTarget.starMap());
    });

    test('Ceres mastery points at the Io unlock', () {
      final goal = _goal(
        _stateWith(
          cash: 1_000_000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
            MiningPlanetId.ceresFrontier,
          },
          surveyedPlanetIds: const {MiningPlanetId.ioFrontier},
          activePlanetId: MiningPlanetId.ceresFrontier,
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
            ..._commissionedSites(_ceresSites),
          },
        ),
      );

      expect(goal.kind, MiningGoalKind.unlockPlanet);
      expect(goal.title, 'Unlock Io Frontier');
      expect(
        goal.cashCost,
        _content.planet(MiningPlanetId.ioFrontier).unlockCashCost,
      );
      expect(goal.cashLabel, '1.00M / 85.50M');
      expect(goal.target, const MiningGoalTarget.starMap());
    });

    test('the Ceres ladder walks its sites in order', () {
      MiningNextGoalView ceresGoal(Map<MiningSiteId, SiteProgress> ceres) =>
          _goal(
            _stateWith(
              technology: const TechnologyLevels(surveying: 5),
              unlockedPlanetIds: MiningPlanetId.values.toSet(),
              activePlanetId: MiningPlanetId.ceresFrontier,
              docks: {MiningPlanetId.ceresFrontier: _dock(RigTier.t1)},
              sites: {
                ..._commissionedSites(_homeworldSites),
                ..._commissionedSites(_lunarSites),
                ..._commissionedSites(_marsSites),
                ...ceres,
              },
            ),
          );

      expect(
        ceresGoal({
          MiningSiteId.nickelShoals: _progress(stage: MiningSiteStage.built),
        }).title,
        'Reach the Nickel Shoals Motherlode',
      );
      expect(
        ceresGoal({MiningSiteId.nickelShoals: _commissioned()}).title,
        'Survey Platinum Rift',
      );
      expect(
        ceresGoal({
          MiningSiteId.nickelShoals: _commissioned(),
          MiningSiteId.platinumRift: _commissioned(),
        }).title,
        'Survey Iridium Spire',
      );
    });

    test('the Io ladder walks its sites in order', () {
      MiningNextGoalView ioGoal(Map<MiningSiteId, SiteProgress> io) => _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          docks: {MiningPlanetId.ioFrontier: _dock(RigTier.t1)},
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
            ..._commissionedSites(_ceresSites),
            ...io,
          },
        ),
      );

      expect(
        ioGoal({
          MiningSiteId.sulfurFlats: _progress(stage: MiningSiteStage.built),
        }).title,
        'Reach the Sulfur Flats Motherlode',
      );
      expect(
        ioGoal({MiningSiteId.sulfurFlats: _commissioned()}).title,
        'Survey Cinnabar Vents',
      );
      expect(
        ioGoal({
          MiningSiteId.sulfurFlats: _commissioned(),
          MiningSiteId.cinnabarVents: _commissioned(),
        }).title,
        'Survey Osmium Caldera',
      );
    });

    test('the last Ceres site no longer names a reward', () {
      final goal = _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ceresFrontier,
          docks: {MiningPlanetId.ceresFrontier: _dock(RigTier.t1)},
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
            MiningSiteId.nickelShoals: _commissioned(),
            MiningSiteId.platinumRift: _commissioned(),
            MiningSiteId.iridiumSpire: _progress(
              stage: MiningSiteStage.built,
              mines: openMotherlodeHistory(_landingSite),
            ),
          },
        ),
      );

      expect(goal.title, 'Reach the Iridium Spire Motherlode');
      expect(goal.detail, 'Deploy a rig on the Motherlode.');
      expect(goal.rewardCash, isNull);
      expect(goal.rewardLabel, isNull);
    });

    test('the last Io site names the completion reward', () {
      final goal = _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          docks: {MiningPlanetId.ioFrontier: _dock(RigTier.t1)},
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
            ..._commissionedSites(_ceresSites),
            MiningSiteId.sulfurFlats: _commissioned(),
            MiningSiteId.cinnabarVents: _commissioned(),
            MiningSiteId.osmiumCaldera: _progress(
              stage: MiningSiteStage.built,
              mines: openMotherlodeHistory(_landingSite),
            ),
          },
        ),
      );

      expect(goal.title, 'Reach the Osmium Caldera Motherlode');
      expect(goal.detail, 'Deploy a rig on the Motherlode.');
      expect(goal.rewardLabel, '+90.00M');
      expect(goal.semanticsLabel, contains('Mastery pays 90.00M cash.'));
    });

    test('a cash-gated Io reward keeps the reserved reward', () {
      final goal = _goal(
        _stateWith(
          cash: 10,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          docks: {MiningPlanetId.ioFrontier: _dock()},
          sites: {
            ..._commissionedSites(_homeworldSites),
            ..._commissionedSites(_lunarSites),
            ..._commissionedSites(_marsSites),
            ..._commissionedSites(_ceresSites),
            MiningSiteId.sulfurFlats: _commissioned(),
            MiningSiteId.cinnabarVents: _commissioned(),
            MiningSiteId.osmiumCaldera: _progress(
              stage: MiningSiteStage.built,
              mines: openMotherlodeHistory(_landingSite),
            ),
          },
        ),
      );

      expect(goal.isCashGated, isTrue);
      expect(goal.cashCost, 4_000_000);
      expect(goal.rewardCash, 90_000_000);
      expect(goal.rewardLabel, '+90.00M');
      expect(
        goal.semanticsLabel,
        contains(
          'Spawn a rig for 4.00M cash, then deploy it on the '
          'Motherlode.',
        ),
      );
      expect(goal.semanticsLabel, contains('Mastery pays 90.00M cash.'));
    });

    test('mastering every frontier points at a relaunch on the Star map', () {
      final goal = _goal(
        _stateWith(
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          sites: _commissionedSites(MiningSiteId.values),
        ),
      );

      expect(goal.kind, MiningGoalKind.relaunch);
      expect(goal.title, 'Relaunch');
      expect(goal.detail, 'Start again with sales ×1.5.');
      expect(goal.target, const MiningGoalTarget.starMap());
    });

    test('after one relaunch the next run advertises doubled sales', () {
      final goal = _goal(
        _stateWith(
          relaunchCount: 1,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          sites: _commissionedSites(MiningSiteId.values),
        ),
      );

      expect(goal.kind, MiningGoalKind.relaunch);
      expect(goal.title, 'Relaunch');
      expect(goal.detail, 'Start again with sales ×2.');
      expect(goal.target, const MiningGoalTarget.starMap());
    });

    test('a locked Surveying gate falls back to its unlock-site goal', () {
      // Inconsistent on purpose: only Lunar Frontier is unlocked, so the
      // Titanium Highlands Surveying rung meets a locked Landing Basin gate.
      // Authored play cannot reach this state.
      final goal = _goal(
        _stateWith(
          cash: 5_000,
          unlockedPlanetIds: const {MiningPlanetId.lunarFrontier},
          activePlanetId: MiningPlanetId.lunarFrontier,
          docks: {MiningPlanetId.homeworld: _dock(RigTier.t1)},
          sites: {
            MiningSiteId.landingBasin: _progress(),
            MiningSiteId.frozenBasin: _commissioned(),
          },
        ),
      );

      expect(goal.kind, MiningGoalKind.surveySite);
      expect(goal.title, 'Survey Landing Basin');
      expect(goal.detail, 'Ready to survey.');
      expect(
        goal.target,
        const MiningGoalTarget.siteStep(MiningSiteId.landingBasin),
      );
    });

    test('semantics label reads title, detail, and cash progress', () {
      final goal = _goal(
        _stateWith(
          cash: 100,
          sites: {MiningSiteId.landingBasin: _commissioned()},
        ),
      );

      expect(
        goal.semanticsLabel,
        'Next goal: Survey Carbon Ridge. Ready to survey. '
        '100 of 40 cash.',
      );
      expect(
        _goal(MiningSave.initial(nowUtc: _now)).semanticsLabel,
        'Next goal: Reach the Landing Basin Motherlode. '
        'Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.',
      );
    });

    test('goal targets compare by kind and site', () {
      const basin = MiningGoalTarget.mineSite(MiningSiteId.landingBasin);
      final sameBasin = MiningGoalTarget.mineSite(MiningSiteId.values.first);

      expect(sameBasin, basin);
      expect(sameBasin.hashCode, basin.hashCode);
      expect(
        basin,
        isNot(const MiningGoalTarget.mineSite(MiningSiteId.carbonRidge)),
      );
      expect(
        const MiningGoalTarget.technology(TechnologyTrack.surveying),
        isNot(const MiningGoalTarget.starMap()),
      );
      expect(
        basin.toString(),
        'MiningGoalTarget(mineSite, landingBasin, null)',
      );
      expect(
        const MiningGoalTarget.siteStep(MiningSiteId.carbonRidge).toString(),
        'MiningGoalTarget(siteStep, carbonRidge, null)',
      );
    });

    test('technology targets compare by track', () {
      const surveying = MiningGoalTarget.technology(TechnologyTrack.surveying);
      const sameSurveying = MiningGoalTarget.technology(
        TechnologyTrack.surveying,
      );

      expect(sameSurveying, surveying);
      expect(sameSurveying.hashCode, surveying.hashCode);
      expect(surveying.track, TechnologyTrack.surveying);
      expect(
        surveying,
        isNot(const MiningGoalTarget.technology(TechnologyTrack.extraction)),
      );
      expect(
        surveying.toString(),
        'MiningGoalTarget(technology, null, surveying)',
      );
    });
  });

  group('authored content invariants the ladder relies on', () {
    final order = <MiningSiteId>[
      for (final planetId in MiningPlanetId.values)
        for (final site in _content.planet(planetId).sites) site.id,
    ];

    test('Surveying gates precede every site that needs them', () {
      for (final planetId in MiningPlanetId.values) {
        for (final site in _content.planet(planetId).sites) {
          for (final gate in MiningContentRegistry.technologySiteGates.take(
            site.requiredSurveyingLevel,
          )) {
            expect(
              order.indexOf(gate),
              lessThan(order.indexOf(site.id)),
              reason: '${site.name} needs ${gate.name} commissioned first',
            );
          }
        }
      }
    });

    test('Surveying gates for a planet sit on earlier planets', () {
      for (final planetId in MiningPlanetId.values) {
        final planet = _content.planet(planetId);
        for (final gate in MiningContentRegistry.technologySiteGates.take(
          planet.unlockRequiredSurveyingLevel,
        )) {
          expect(
            _content.planetForSite(gate).index,
            lessThan(planetId.index),
            reason: '${planet.name} needs ${gate.name} commissioned first',
          );
        }
      }
    });

    test('every requiredSite precedes its site on the same planet', () {
      for (final planetId in MiningPlanetId.values) {
        final sites = _content.planet(planetId).sites;
        for (var index = 0; index < sites.length; index++) {
          final requiredSite = sites[index].requiredSite;
          if (requiredSite == null) continue;
          final requiredIndex = sites.indexWhere(
            (site) => site.id == requiredSite,
          );
          expect(requiredIndex, isNonNegative);
          expect(requiredIndex, lessThan(index));
        }
      }
    });

    test('each planet requires mastery of the planet before it', () {
      for (final planetId in MiningPlanetId.values) {
        final required = _content
            .planet(planetId)
            .unlockRequiredMasteryPlanetId;
        if (planetId.index == 0) {
          expect(required, isNull);
        } else {
          expect(required, MiningPlanetId.values[planetId.index - 1]);
        }
      }
    });
  });
}
