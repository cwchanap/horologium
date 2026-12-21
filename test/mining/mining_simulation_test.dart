import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_mining_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/mining_content_fixtures.dart';
import '../support/mining_grid_fixtures.dart';

List<MiningRigPlacement> placements(List<(MiningGridCell, RigTier)> rigs) => [
  for (final (cell, tier) in rigs) MiningRigPlacement(tier: tier, cell: cell),
];

SiteProgress progress({
  MiningSiteStage stage = MiningSiteStage.built,
  bool commissioned = false,
  double storedAmount = 0,
  List<MiningRigPlacement> rigs = const [],
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: storedAmount,
  rigPlacements: rigs,
);

MiningSave stateWithLandingRigs({
  required DateTime now,
  List<MiningRigPlacement> rigs = const [],
  int extraction = 0,
  int logistics = 0,
  double storedAmount = 0,
}) {
  final base = MiningSave.initial(nowUtc: now);
  return base.copyWith(
    technology: TechnologyLevels(extraction: extraction, logistics: logistics),
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: progress(
        storedAmount: storedAmount,
        rigs: rigs,
      ),
    },
  );
}

/// Unlimited-pocket mechanics fixture: rate/capacity arithmetic without
/// finite HP boundaries. Production HP has its own group.
final _content = MiningContentRegistry.stellarMining(maxMineHp: const {});

/// First row-major legal deploy cell for [id] at its first playable
/// Surveying level.
MiningGridCell _firstCell(MiningSiteId id) =>
    firstPlayableCell(_content.site(id));

MiningSave threePlanetState(
  DateTime now, {
  TechnologyLevels technology = const TechnologyLevels(),
  double homeworldStored = 0,
  double lunarStored = 0,
  double marsStored = 0,
  MiningPlanetId activePlanet = MiningPlanetId.marsFrontier,
}) {
  final base = MiningSave.initial(nowUtc: now);
  return base.copyWith(
    technology: technology,
    unlockedPlanetIds: const {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.marsFrontier,
    },
    activePlanetId: activePlanet,
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: progress(
        storedAmount: homeworldStored,
        rigs: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _firstCell(MiningSiteId.landingBasin),
          ),
        ],
      ),
      MiningSiteId.frozenBasin: progress(
        storedAmount: lunarStored,
        rigs: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _firstCell(MiningSiteId.frozenBasin),
          ),
        ],
      ),
      MiningSiteId.ochreBasin: progress(
        storedAmount: marsStored,
        rigs: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _firstCell(MiningSiteId.ochreBasin),
          ),
        ],
      ),
    },
  );
}

final _eventContent = eventMineContent;
final _eventSite = _eventContent.site(MiningSiteId.landingBasin);

/// Legal perimeter cells of one event-content Landing Basin deposit, sorted
/// row-major so multi-rig tests pick the same two seam cells every run.
List<MiningGridCell> eventDepositCells(int depositIndex) {
  final cells = _eventSite
      .perimeterCellsByDeposit[_eventSite.deposits[depositIndex]]!
      .toList();
  cells.sort((a, b) {
    final row = a.y.compareTo(b.y);
    return row != 0 ? row : a.x.compareTo(b.x);
  });
  return cells;
}

MiningRigPlacement eventRig(int depositIndex, RigTier tier, [int rank = 0]) =>
    MiningRigPlacement(tier: tier, cell: eventDepositCells(depositIndex)[rank]);

/// A fresh save with the finite event content's Landing Basin staffed and
/// optionally seeded with mine progress.
MiningSave eventState({
  required DateTime now,
  List<MiningRigPlacement> rigs = const [],
  double storedAmount = 0,
  Map<int, MineProgress> mines = const {},
  int extraction = 0,
  int logistics = 0,
  bool commissioned = false,
}) {
  final base = MiningSave.initial(nowUtc: now);
  final landing = progress(
    storedAmount: storedAmount,
    rigs: rigs,
    commissioned: commissioned,
  );
  final mineList = [...landing.mines];
  for (final entry in mines.entries) {
    mineList[entry.key] = entry.value;
  }
  return base.copyWith(
    technology: TechnologyLevels(extraction: extraction, logistics: logistics),
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: landing.copyWith(mines: mineList),
    },
  );
}

SiteProgress eventSite(MiningSave state) =>
    state.sites[MiningSiteId.landingBasin]!;

MineProgress eventMine(MiningSave state, int index) =>
    eventSite(state).mines[index];

AccrualResult accrueEvent(
  MiningSave state,
  Duration elapsed, {
  MiningContentRegistry? content,
}) => MiningSimulation(
  content ?? _eventContent,
).accrue(state, state.lastAccruedAtUtc.add(elapsed));

/// Serializes through the real repository with the same fixture content and
/// asserts exact canonical equality without recovery. This is the only
/// round-trip helper used by these cases.
Future<MiningSave> expectRepositoryRoundTrip(
  MiningSave state, {
  MiningContentRegistry? content,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repository = MiningSaveRepository(content: content ?? _eventContent);
  await repository.save(state);
  final loaded = await repository.load(nowUtc: state.lastAccruedAtUtc);
  expect(loaded.wasMissing, isFalse);
  expect(loaded.recoveredFromInvalidSave, isFalse);
  expect(loaded.state, state);
  expect(loaded.state.toJson(), state.toJson());
  return loaded.state;
}

/// Canonical mine invariants: finite full is null with no deadline, zero HP
/// always carries a deadline and history, and working HP never has one.
void expectCanonicalMines(MiningSave state, MiningContentRegistry content) {
  for (final entry in state.sites.entries) {
    for (var index = 0; index < entry.value.mines.length; index++) {
      final mine = entry.value.mines[index];
      final label = '${entry.key.name} mine $index';
      if (content.maxMineHp(entry.key, index) == null) {
        expect(mine.isPristine, isTrue, reason: label);
        continue;
      }
      final hp = mine.remainingHp;
      if (hp == null) {
        expect(mine.refillAtUtc, isNull, reason: '$label full deadline');
      } else if (hp == 0) {
        expect(mine.refillAtUtc, isNotNull, reason: '$label zero HP deadline');
        expect(mine.everExhausted, isTrue, reason: '$label zero HP history');
      } else {
        expect(hp, greaterThan(0), reason: label);
        expect(mine.refillAtUtc, isNull, reason: '$label working deadline');
      }
    }
  }
}

/// Cross-partition comparison: exhaustion history exactly, HP/cargo within the
/// documented 1e-6 tolerance and deadlines within ±1 ms. Serialization
/// equality is asserted separately and exactly by [expectRepositoryRoundTrip].
void expectEquivalentAdvance(MiningSave actual, MiningSave expected) {
  final actualSite = eventSite(actual);
  final expectedSite = eventSite(expected);
  expect(actualSite.storedAmount, closeTo(expectedSite.storedAmount, 1e-6));
  expect(actualSite.mines, hasLength(expectedSite.mines.length));
  for (var index = 0; index < expectedSite.mines.length; index++) {
    final a = actualSite.mines[index];
    final e = expectedSite.mines[index];
    expect(a.everExhausted, e.everExhausted, reason: 'mine $index history');
    if (e.remainingHp == null) {
      expect(a.remainingHp, isNull, reason: 'mine $index full/unlimited');
    } else {
      expect(a.remainingHp, isNotNull, reason: 'mine $index working');
      expect(a.remainingHp!, closeTo(e.remainingHp!, 1e-6));
    }
    if (e.refillAtUtc == null) {
      expect(a.refillAtUtc, isNull, reason: 'mine $index no deadline');
    } else {
      expect(a.refillAtUtc, isNotNull, reason: 'mine $index deadline');
      expect(
        a.refillAtUtc!.difference(e.refillAtUtc!).inMicroseconds.abs(),
        lessThanOrEqualTo(1000),
        reason: 'mine $index deadline tolerance',
      );
    }
  }
}

void main() {
  final content = MiningContentRegistry.stellarMining(maxMineHp: const {});
  final simulation = MiningSimulation(content);
  final start = DateTime.utc(2026, 8, 26, 12);
  final landingCells = deployableMiningCells(
    content.site(MiningSiteId.landingBasin),
  );
  final carbonRidgeCell = _firstCell(MiningSiteId.carbonRidge);

  test('one T1 fills Landing Basin in exactly two hours and stops', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([(landingCells[0], RigTier.t1)]),
    );
    final almost = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(hours: 2, seconds: -1)),
    );
    expect(almost.summary.fullSites, isEmpty);
    expect(
      almost.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      closeTo(899.875, 1e-9),
    );

    final result = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(hours: 3)),
    );
    expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 900);
    expect(result.summary.produced[ResourceType.gold], 900);
    expect(result.summary.fullSites, contains(MiningSiteId.landingBasin));
  });

  test('Logistics 5 stretches one T1 Landing Basin to four hours', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([(landingCells[0], RigTier.t1)]),
      logistics: 5,
    );
    final almost = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(hours: 4, seconds: -1)),
    );
    expect(almost.summary.fullSites, isEmpty);

    final result = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(hours: 4)),
    );
    expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 1800);
    expect(result.summary.fullSites, contains(MiningSiteId.landingBasin));
  });

  test('four max rigs preserve the old max-tier fill curve', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([
        for (final cell in landingCells.take(4)) (cell, RigTier.t5),
      ]),
      extraction: 5,
      logistics: 5,
    );
    final result = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(hours: 4)),
    );

    // 4.5/s fills the weighted 28,800 in 6,400 s.
    expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 28800);
    expect(result.summary.produced[ResourceType.gold], 28800);
    final early = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(seconds: 160)),
    );
    expect(early.summary.produced[ResourceType.gold], closeTo(720, 1e-9));
  });

  test('mixed rig tiers sum rate and capacity shares', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([
        (landingCells[0], RigTier.t1),
        (landingCells[1], RigTier.t2),
      ]),
    );
    final result = simulation.accrue(
      state,
      state.lastAccruedAtUtc.add(const Duration(seconds: 180)),
    );

    expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 56.25);
    expect(result.summary.produced[ResourceType.gold], 56.25);
  });

  test('docked rigs produce nothing and add no site capacity', () {
    final result = simulation.accrue(
      MiningSave.initial(nowUtc: start),
      start.add(const Duration(hours: 1)),
    );

    expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(result.summary.produced, isEmpty);
    expect(result.summary.productionByPlanet, isEmpty);
    expect(result.summary.fullSites, isEmpty);
  });

  test(
    'all unlocked planets accrue while inactive planets remain included',
    () {
      final state = threePlanetState(
        start,
        technology: const TechnologyLevels(extraction: 1),
        activePlanet: MiningPlanetId.homeworld,
      );
      final result = simulation.accrue(
        state,
        start.add(const Duration(seconds: 10)),
      );

      expect(
        result.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        closeTo(1.375, 0.0001),
      );
      expect(
        result.state.sites[MiningSiteId.frozenBasin]!.storedAmount,
        closeTo(2.75, 0.0001),
      );
      expect(
        result.state.sites[MiningSiteId.ochreBasin]!.storedAmount,
        closeTo(2.0625, 0.0001),
      );
      expect(
        result.summary.productionByPlanet[MiningPlanetId
            .lunarFrontier]![ResourceType.waterIce],
        closeTo(2.75, 0.0001),
      );
      expect(
        result.summary.productionByPlanet[MiningPlanetId
            .marsFrontier]![ResourceType.ironOre],
        closeTo(2.0625, 0.0001),
      );
    },
  );

  test(
    'one window accrues all five unlocked planets and fills Ceres storage',
    () {
      final base = threePlanetState(start);
      MiningRigPlacement t1(MiningSiteId id) =>
          MiningRigPlacement(tier: RigTier.t1, cell: _firstCell(id));
      final state = base.copyWith(
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ceresFrontier,
        sites: {
          ...base.sites,
          MiningSiteId.nickelShoals: progress(
            rigs: [t1(MiningSiteId.nickelShoals)],
          ),
          MiningSiteId.platinumRift: progress(
            storedAmount: 808.875,
            rigs: [t1(MiningSiteId.platinumRift)],
          ),
          MiningSiteId.sulfurFlats: progress(
            rigs: [t1(MiningSiteId.sulfurFlats)],
          ),
        },
      );
      final result = simulation.accrue(
        state,
        start.add(const Duration(seconds: 10)),
      );

      expect(
        result.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        closeTo(1.25, 0.0001),
      );
      expect(
        result.state.sites[MiningSiteId.ochreBasin]!.storedAmount,
        closeTo(1.875, 0.0001),
      );
      expect(
        result.state.sites[MiningSiteId.nickelShoals]!.storedAmount,
        closeTo(1.5, 0.0001),
      );
      expect(result.state.sites[MiningSiteId.platinumRift]!.storedAmount, 810);
      expect(
        result.state.sites[MiningSiteId.sulfurFlats]!.storedAmount,
        closeTo(1.5, 0.0001),
      );
      expect(result.summary.fullSites, {MiningSiteId.platinumRift});
      expect(
        result.summary.productionByPlanet.keys.toSet(),
        MiningPlanetId.values.toSet(),
      );
      expect(result.summary.productionByPlanet[MiningPlanetId.ceresFrontier], {
        ResourceType.nickelOre: closeTo(1.5, 0.0001),
        ResourceType.platinum: closeTo(1.125, 0.0001),
      });
      expect(result.summary.productionByPlanet[MiningPlanetId.ioFrontier], {
        ResourceType.sulfur: closeTo(1.5, 0.0001),
      });
    },
  );

  test('a locked Ceres produces nothing', () {
    final base = threePlanetState(start);
    final state = base.copyWith(
      sites: {
        ...base.sites,
        MiningSiteId.nickelShoals: progress(
          rigs: [
            MiningRigPlacement(
              tier: RigTier.t1,
              cell: _firstCell(MiningSiteId.nickelShoals),
            ),
          ],
        ),
      },
    );
    final result = simulation.accrue(
      state,
      start.add(const Duration(seconds: 10)),
    );

    expect(result.state.sites[MiningSiteId.nickelShoals]!.storedAmount, 0);
    expect(
      result.summary.productionByPlanet[MiningPlanetId.ceresFrontier] ?? {},
      isEmpty,
    );
  });

  test('locked and empty sites do not accrue', () {
    final base = stateWithLandingRigs(
      now: start,
      rigs: placements([(landingCells[0], RigTier.t1)]),
    );
    final state = base.copyWith(
      sites: {
        ...base.sites,
        MiningSiteId.carbonRidge: progress(
          stage: MiningSiteStage.prospect,
          storedAmount: 4,
          rigs: placements([(carbonRidgeCell, RigTier.t5)]),
        ),
        MiningSiteId.graniteCrater: progress(storedAmount: 8),
      },
    );
    final result = simulation.accrue(
      state,
      start.add(const Duration(seconds: 10)),
    );

    expect(result.state.sites[MiningSiteId.carbonRidge]!.storedAmount, 4);
    expect(result.state.sites[MiningSiteId.graniteCrater]!.storedAmount, 8);
    expect(result.summary.productionByPlanet[MiningPlanetId.homeworld], {
      ResourceType.gold: 1.25,
    });
  });

  test('a surveyed site does not accrue', () {
    final base = stateWithLandingRigs(
      now: start,
      rigs: placements([(landingCells[0], RigTier.t1)]),
    );
    final state = base.copyWith(
      sites: {
        ...base.sites,
        MiningSiteId.carbonRidge: progress(
          stage: MiningSiteStage.surveyed,
          storedAmount: 4,
          rigs: placements([(carbonRidgeCell, RigTier.t5)]),
        ),
      },
    );
    final result = simulation.accrue(
      state,
      start.add(const Duration(seconds: 10)),
    );

    expect(result.state.sites[MiningSiteId.carbonRidge]!.storedAmount, 4);
    expect(result.summary.productionByPlanet[MiningPlanetId.homeworld], {
      ResourceType.gold: 1.25,
    });
  });

  test('zero elapsed returns the same state and empty summary', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([(landingCells[0], RigTier.t1)]),
      storedAmount: 10,
    );
    final result = simulation.accrue(state, start);

    expect(result.state.toJson(), state.toJson());
    expect(result.summary.elapsedUsed, Duration.zero);
    expect(result.summary.produced, isEmpty);
    expect(result.summary.productionByPlanet, isEmpty);
    expect(result.summary.fullSites, isEmpty);
    expect(result.summary.wasOfflineCapped, isFalse);
  });

  test('negative elapsed does not move time backward or accrue', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([(landingCells[0], RigTier.t1)]),
      storedAmount: 10,
    );
    final result = simulation.accrue(
      state,
      start.subtract(const Duration(minutes: 1)),
    );

    expect(result.state.toJson(), state.toJson());
    expect(result.summary.totalProduced, 0);
    expect(result.summary.elapsedUsed, Duration.zero);
  });

  test('full-site reporting includes a site that starts full', () {
    final result = simulation.accrue(
      stateWithLandingRigs(
        now: start,
        rigs: placements([(landingCells[0], RigTier.t1)]),
        storedAmount: 900,
      ),
      start.add(const Duration(seconds: 10)),
    );

    expect(result.summary.fullSites, contains(MiningSiteId.landingBasin));
    expect(result.summary.produced[ResourceType.gold], 0);
    expect(result.state.sites[MiningSiteId.landingBasin]!.storedAmount, 900);
  });

  test('offline accrual caps at 24 hours whatever the Logistics level', () {
    for (final logistics in [0, 5]) {
      final result = simulation.accrue(
        stateWithLandingRigs(
          now: start,
          rigs: placements([(landingCells[0], RigTier.t1)]),
          logistics: logistics,
        ),
        start.add(const Duration(hours: 24)),
      );
      expect(result.summary.elapsedUsed, const Duration(hours: 24));
      expect(result.summary.wasOfflineCapped, isFalse);
    }
  });

  test('a 30-hour gap accrues 24 hours to rig capacity', () {
    final result = simulation.accrue(
      stateWithLandingRigs(
        now: start,
        rigs: placements([(landingCells[0], RigTier.t1)]),
        logistics: 2,
      ),
      start.add(const Duration(hours: 30)),
    );

    expect(result.summary.elapsedAway, const Duration(hours: 30));
    expect(result.summary.elapsedUsed, const Duration(hours: 24));
    expect(result.state.lastAccruedAtUtc, start.add(const Duration(hours: 30)));
    expect(result.summary.wasOfflineCapped, isTrue);
    expect(result.summary.fullSites, contains(MiningSiteId.landingBasin));
    expect(
      result.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      closeTo(
        content.effectiveSiteCapacity(MiningSiteId.landingBasin, const [
          (tier: RigTier.t1, depositSize: 1),
        ], 2),
        0.0001,
      ),
    );
  });

  test('identical inputs and clock produce identical immutable results', () {
    final state = stateWithLandingRigs(
      now: start,
      rigs: placements([
        (landingCells[0], RigTier.t1),
        (landingCells[1], RigTier.t3),
      ]),
      storedAmount: 10,
    );
    final now = start.add(const Duration(hours: 1));
    final first = simulation.accrue(state, now);
    final second = simulation.accrue(state, now);

    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 10);
    expect(first.state.toJson(), second.state.toJson());
    expect(first.summary.elapsedUsed, second.summary.elapsedUsed);
    expect(first.summary.totalProduced, second.summary.totalProduced);
    expect(first.summary.fullSites, second.summary.fullSites);
    expect(first.summary.wasOfflineCapped, second.summary.wasOfflineCapped);
    expect(first.summary.produced, second.summary.produced);
    expect(first.summary.productionByPlanet, second.summary.productionByPlanet);
  });

  group('finite mine event kernel', () {
    test('parallel mines sum rate and drop it when one exhausts', () async {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1), eventRig(1, RigTier.t1)],
      );

      final half = accrueEvent(state, const Duration(milliseconds: 500));
      expect(eventSite(half.state).storedAmount, 0.125);
      expect(eventMine(half.state, 0).remainingHp, 15);
      expect(eventMine(half.state, 0).refillAtUtc, isNull);
      expect(eventMine(half.state, 0).everExhausted, isFalse);
      expect(eventMine(half.state, 1).remainingHp, 0);
      expect(
        eventMine(half.state, 1).refillAtUtc,
        start.add(const Duration(milliseconds: 500, hours: 2)),
      );
      expect(eventMine(half.state, 1).everExhausted, isTrue);

      final oneSecond = accrueEvent(state, const Duration(seconds: 1));
      expect(eventSite(oneSecond.state).storedAmount, 0.1875);
      expect(eventMine(oneSecond.state, 0).remainingHp, 10);
      expect(eventMine(oneSecond.state, 1).remainingHp, 0);
      expect(oneSecond.summary.produced[ResourceType.gold], 0.1875);
      await expectRepositoryRoundTrip(oneSecond.state);
    });

    test('rigs sharing one seam sum their drain', () async {
      final cells = eventDepositCells(6);
      expect(cells.length, greaterThanOrEqualTo(2));
      final state = eventState(
        now: start,
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
          MiningRigPlacement(tier: RigTier.t1, cell: cells[1]),
        ],
        mines: const {
          0: MineProgress(everExhausted: true),
          1: MineProgress(everExhausted: true),
        },
      );

      final dry = accrueEvent(state, const Duration(seconds: 10));
      expect(eventSite(dry.state).storedAmount, 5);
      expect(eventMine(dry.state, 6).remainingHp, 0);
      expect(
        eventMine(dry.state, 6).refillAtUtc,
        start.add(const Duration(seconds: 10, hours: 2)),
      );
      expect(eventMine(dry.state, 6).everExhausted, isTrue);
      await expectRepositoryRoundTrip(dry.state);
    });

    test('fractional HP exhausts at a subsecond event boundary', () async {
      final state = eventState(now: start, rigs: [eventRig(2, RigTier.t1)]);

      final before = accrueEvent(state, const Duration(milliseconds: 249));
      expect(eventMine(before.state, 2).remainingHp, closeTo(0.01, 1e-9));
      expect(eventMine(before.state, 2).refillAtUtc, isNull);
      expect(eventMine(before.state, 2).everExhausted, isFalse);

      final dry = accrueEvent(state, const Duration(milliseconds: 250));
      expect(eventMine(dry.state, 2).remainingHp, 0);
      expect(
        eventMine(dry.state, 2).refillAtUtc,
        start.add(const Duration(milliseconds: 250, hours: 2)),
      );
      expect(eventMine(dry.state, 2).everExhausted, isTrue);
      expect(eventSite(dry.state).storedAmount, 0.03125);
      await expectRepositoryRoundTrip(before.state);
      await expectRepositoryRoundTrip(dry.state);
    });

    test(
      'a dry mine keeps capacity and stays a legal placement target',
      () async {
        final deadline = start.add(const Duration(hours: 1));
        final cells = eventDepositCells(6);
        final state = eventState(
          now: start,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: cells[0])],
          mines: {
            0: const MineProgress(everExhausted: true),
            1: const MineProgress(everExhausted: true),
            6: MineProgress(
              remainingHp: 0,
              refillAtUtc: deadline,
              everExhausted: true,
            ),
          },
        );
        final capacity = _eventContent.effectiveSiteCapacity(
          MiningSiteId.landingBasin,
          const [(tier: RigTier.t1, depositSize: 2)],
          0,
        );

        final result = accrueEvent(state, const Duration(minutes: 30));

        expect(eventMine(result.state, 6).remainingHp, 0);
        expect(eventMine(result.state, 6).refillAtUtc, deadline);
        expect(eventSite(result.state).storedAmount, 0);
        expect(result.summary.totalProduced, 0);
        expect(result.summary.produced[ResourceType.gold], 0);
        expect(
          result.summary.productionByPlanet[MiningPlanetId
              .homeworld]![ResourceType.gold],
          0,
        );
        expect(
          _eventContent.effectiveSiteCapacity(
            MiningSiteId.landingBasin,
            miningRigContributions(
              site: _eventSite,
              placements:
                  result.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
            ),
            0,
          ),
          capacity,
        );

        final placement = evaluateMiningPlacement(
          gridWidth: _eventSite.gridWidth,
          gridHeight: _eventSite.gridHeight,
          deposits: _eventSite.deposits,
          occupiedRigCells: [cells[0]],
          candidate: cells[1],
          openBands: SiteMiningLayout.openBandsOf(
            site: _eventSite,
            progress: eventSite(result.state),
          ),
          maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
        );
        expect(placement.isAllowed, isTrue);
        expect(placement.target, _eventSite.deposits[6]);
      },
    );

    test(
      'refill resolves exactly at the deadline and resumes mining',
      () async {
        final deadline = start.add(const Duration(hours: 2));
        MiningSave dryState() => eventState(
          now: start,
          rigs: [eventRig(0, RigTier.t1)],
          mines: {
            0: MineProgress(
              remainingHp: 0,
              refillAtUtc: deadline,
              everExhausted: true,
            ),
          },
        );

        final before = accrueEvent(
          dryState(),
          const Duration(hours: 2, milliseconds: -1),
        );
        expect(eventMine(before.state, 0).remainingHp, 0);
        expect(eventMine(before.state, 0).refillAtUtc, deadline);
        expect(eventSite(before.state).storedAmount, 0);
        expect(before.summary.totalProduced, 0);

        final at = accrueEvent(dryState(), const Duration(hours: 2));
        expect(eventMine(at.state, 0).remainingHp, isNull);
        expect(eventMine(at.state, 0).refillAtUtc, isNull);
        expect(eventMine(at.state, 0).everExhausted, isTrue);
        expect(eventSite(at.state).storedAmount, 0);
        expect(at.summary.totalProduced, 0);
        expect(eventMine(at.state, 0).toJson()['remainingHp'], isNull);
        expect(eventMine(at.state, 0).toJson()['everExhausted'], isTrue);
        await expectRepositoryRoundTrip(at.state);

        final after = accrueEvent(
          dryState(),
          const Duration(hours: 2, seconds: 1),
        );
        expect(eventMine(after.state, 0).remainingHp, 10);
        expect(eventMine(after.state, 0).everExhausted, isTrue);
        expect(eventSite(after.state).storedAmount, 0.125);
        expect(after.summary.produced[ResourceType.gold], 0.125);
        await expectRepositoryRoundTrip(after.state);
        await expectRepositoryRoundTrip(before.state);
      },
    );

    test('a lost refill deadline is exactly two hours after depletion', () {
      final state = eventState(now: start, rigs: [eventRig(0, RigTier.t1)]);

      final dry = accrueEvent(state, const Duration(seconds: 2));

      expect(eventMine(dry.state, 0).remainingHp, 0);
      expect(
        eventMine(dry.state, 0).refillAtUtc,
        start.add(const Duration(seconds: 2, hours: 2)),
      );
    });

    test('refills while storage is full without producing', () async {
      final capacity = _eventContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      final state = eventState(
        now: start,
        storedAmount: capacity,
        rigs: [eventRig(0, RigTier.t1)],
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );

      final result = accrueEvent(state, const Duration(hours: 2));

      expect(eventMine(result.state, 0).remainingHp, isNull);
      expect(eventMine(result.state, 0).refillAtUtc, isNull);
      expect(eventMine(result.state, 0).everExhausted, isTrue);
      expect(eventSite(result.state).storedAmount, capacity);
      expect(result.summary.totalProduced, 0);
      expect(result.summary.fullSites, contains(MiningSiteId.landingBasin));
      await expectRepositoryRoundTrip(result.state);
    });

    test(
      'a zero-rig site resolves a due refill without summary entries',
      () async {
        final state = eventState(
          now: start,
          mines: {
            0: MineProgress(
              remainingHp: 0,
              refillAtUtc: start.add(const Duration(hours: 1)),
              everExhausted: true,
            ),
          },
        );

        final result = accrueEvent(state, const Duration(hours: 1));

        expect(eventMine(result.state, 0).remainingHp, isNull);
        expect(eventMine(result.state, 0).refillAtUtc, isNull);
        expect(eventMine(result.state, 0).everExhausted, isTrue);
        expect(result.summary.produced, isEmpty);
        expect(result.summary.productionByPlanet, isEmpty);
        expect(result.summary.fullSites, isEmpty);
        await expectRepositoryRoundTrip(result.state);
      },
    );

    test('runs multiple depletion and refill cycles inside the cap', () async {
      final state = eventState(now: start, rigs: [eventRig(0, RigTier.t1)]);

      final result = accrueEvent(state, const Duration(hours: 24));

      expect(eventSite(result.state).storedAmount, 3);
      expect(eventMine(result.state, 0).remainingHp, 0);
      expect(
        eventMine(result.state, 0).refillAtUtc,
        start.add(const Duration(hours: 24, seconds: 24)),
      );
      expect(eventMine(result.state, 0).everExhausted, isTrue);
      expect(result.summary.elapsedAway, const Duration(hours: 24));
      expect(result.summary.elapsedUsed, const Duration(hours: 24));
      expect(result.summary.wasOfflineCapped, isFalse);
      expect(result.summary.produced[ResourceType.gold], 3);
      await expectRepositoryRoundTrip(result.state);
    });

    test('an unlimited mine keeps working beside a dry finite one', () async {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1), eventRig(3, RigTier.t1)],
      );

      final result = accrueEvent(state, const Duration(seconds: 3));

      expect(eventSite(result.state).storedAmount, 0.625);
      expect(eventMine(result.state, 0).remainingHp, 0);
      expect(
        eventMine(result.state, 0).refillAtUtc,
        start.add(const Duration(seconds: 2, hours: 2)),
      );
      expect(eventMine(result.state, 0).everExhausted, isTrue);
      expect(eventMine(result.state, 3), const MineProgress());
      expect(result.summary.produced[ResourceType.gold], 0.625);
      await expectRepositoryRoundTrip(result.state);
    });

    test('depletion and cargo full land on the same instant', () async {
      final capacity = _eventContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 2)],
        0,
      );
      final state = eventState(
        now: start,
        storedAmount: capacity - 5,
        rigs: [eventRig(6, RigTier.t1)],
        mines: const {
          0: MineProgress(everExhausted: true),
          1: MineProgress(everExhausted: true),
        },
      );

      final nearly = accrueEvent(state, const Duration(seconds: 19));
      expect(eventSite(nearly.state).storedAmount, capacity - 0.25);
      expect(eventMine(nearly.state, 6).remainingHp, 10);
      expect(eventMine(nearly.state, 6).everExhausted, isFalse);

      final both = accrueEvent(state, const Duration(seconds: 20));
      expect(eventSite(both.state).storedAmount, capacity);
      expect(eventMine(both.state, 6).remainingHp, 0);
      expect(
        eventMine(both.state, 6).refillAtUtc,
        start.add(const Duration(seconds: 20, hours: 2)),
      );
      expect(eventMine(both.state, 6).everExhausted, isTrue);
      expect(both.summary.produced[ResourceType.gold], 5);
      expect(both.summary.fullSites, contains(MiningSiteId.landingBasin));
      await expectRepositoryRoundTrip(both.state);
    });

    test(
      'logistics capacity uses authored decimals on a fill-depletion tie',
      () async {
        final tieContent = MiningContentRegistry.stellarMining(
          maxMineHp: const {
            MiningSiteId.carbonRidge: {0: 82800},
          },
        );
        final tieSite = tieContent.site(MiningSiteId.carbonRidge);
        final tieCapacity = tieContent.effectiveSiteCapacity(
          MiningSiteId.carbonRidge,
          const [(tier: RigTier.t1, depositSize: 1)],
          1,
        );
        expect(tieCapacity, 1552.5);
        final tieCell = firstPlayableCell(tieSite);
        final tieBase = MiningSave.initial(nowUtc: start);
        final tieState = tieBase.copyWith(
          technology: const TechnologyLevels(extraction: 0, logistics: 1),
          sites: {
            ...tieBase.sites,
            MiningSiteId.carbonRidge: progress(
              rigs: placements([(tieCell, RigTier.t1)]),
            ),
          },
        );
        MineProgress tieMine(MiningSave state) =>
            state.sites[MiningSiteId.carbonRidge]!.mines[0];

        final tieSimulation = MiningSimulation(tieContent);
        expect(
          tieSimulation.projectTimeToFull(
            site: tieSite,
            progress: tieState.sites[MiningSiteId.carbonRidge]!,
            technology: tieState.technology,
            anchorUtc: start,
          ),
          const Duration(seconds: 8280),
          reason: 'weighted projection agrees with the fill/depletion tie',
        );
        final almost = tieSimulation.accrue(
          tieState,
          start.add(const Duration(seconds: 8279)),
        );
        expect(
          almost.state.sites[MiningSiteId.carbonRidge]!.storedAmount,
          closeTo(1552.3125, 1e-9),
        );
        expect(tieMine(almost.state).remainingHp, 10);
        expect(tieMine(almost.state).everExhausted, isFalse);
        expect(almost.summary.fullSites, isEmpty);

        final both = tieSimulation.accrue(
          tieState,
          start.add(const Duration(seconds: 8280)),
        );
        expect(
          both.state.sites[MiningSiteId.carbonRidge]!.storedAmount,
          1552.5,
        );
        expect(tieMine(both.state).remainingHp, 0);
        expect(
          tieMine(both.state).refillAtUtc,
          start.add(const Duration(seconds: 8280, hours: 2)),
        );
        expect(tieMine(both.state).everExhausted, isTrue);
        expect(both.summary.produced[ResourceType.coal], 1552.5);
        expect(both.summary.fullSites, contains(MiningSiteId.carbonRidge));
        SharedPreferences.setMockInitialValues({});
        final tieRepository = MiningSaveRepository(content: tieContent);
        await tieRepository.save(both.state);
        final tieLoaded = await tieRepository.load(
          nowUtc: both.state.lastAccruedAtUtc,
        );
        expect(tieLoaded.wasMissing, isFalse);
        expect(tieLoaded.recoveredFromInvalidSave, isFalse);
        expect(tieLoaded.state, both.state);
      },
    );

    test('simultaneous depletions and refills process together', () async {
      final simultaneousContent = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 20, 1: 20},
        },
      );
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1), eventRig(1, RigTier.t1)],
      );

      final dry = accrueEvent(
        state,
        const Duration(seconds: 2),
        content: simultaneousContent,
      );
      expect(eventSite(dry.state).storedAmount, 0.5);
      for (final index in [0, 1]) {
        expect(eventMine(dry.state, index).remainingHp, 0);
        expect(
          eventMine(dry.state, index).refillAtUtc,
          start.add(const Duration(seconds: 2, hours: 2)),
        );
        expect(eventMine(dry.state, index).everExhausted, isTrue);
      }
      await expectRepositoryRoundTrip(dry.state, content: simultaneousContent);

      final restored = accrueEvent(
        dry.state,
        const Duration(hours: 2),
        content: simultaneousContent,
      );
      expect(eventSite(restored.state).storedAmount, 0.5);
      for (final index in [0, 1]) {
        expect(eventMine(restored.state, index).remainingHp, isNull);
        expect(eventMine(restored.state, index).refillAtUtc, isNull);
        expect(eventMine(restored.state, index).everExhausted, isTrue);
      }
      expect(restored.summary.totalProduced, 0);
      await expectRepositoryRoundTrip(
        restored.state,
        content: simultaneousContent,
      );
    });

    test('subsecond fill snaps cargo and stops post-end production', () async {
      final capacity = _eventContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      final state = eventState(
        now: start,
        storedAmount: capacity - 0.0625,
        rigs: [eventRig(3, RigTier.t1)],
      );

      final before = accrueEvent(state, const Duration(milliseconds: 499));
      expect(eventSite(before.state).storedAmount, lessThan(capacity));
      expect(before.summary.fullSites, isEmpty);

      final full = accrueEvent(state, const Duration(milliseconds: 500));
      expect(eventSite(full.state).storedAmount, capacity);
      expect(full.summary.produced[ResourceType.gold], 0.0625);
      expect(full.summary.fullSites, contains(MiningSiteId.landingBasin));

      final later = accrueEvent(state, const Duration(seconds: 1));
      expect(eventSite(later.state).storedAmount, capacity);
      expect(later.summary.produced[ResourceType.gold], 0.0625);
      expect(later.summary.fullSites, contains(MiningSiteId.landingBasin));
      await expectRepositoryRoundTrip(later.state);
    });

    test('advanceSite reports its first fill boundary for reuse', () {
      final state = eventState(now: start, rigs: [eventRig(3, RigTier.t1)]);
      final landing = state.sites[MiningSiteId.landingBasin]!;
      final definition = _eventContent.site(MiningSiteId.landingBasin);
      final kernel = MiningSimulation(_eventContent);

      final before = kernel.advanceSite(
        site: definition,
        progress: landing,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(const Duration(hours: 2, milliseconds: -1)),
      );
      expect(before.firstFullAtUtc, isNull);
      expect(before.site.storedAmount, lessThan(900));

      final full = kernel.advanceSite(
        site: definition,
        progress: landing,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(const Duration(hours: 24)),
      );
      expect(full.firstFullAtUtc, start.add(const Duration(hours: 2)));
      expect(full.site.storedAmount, 900);
      expect(full.produced, 900);
    });

    test('an initially full site reports full without producing', () async {
      final capacity = _eventContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      final state = eventState(
        now: start,
        storedAmount: capacity,
        rigs: [eventRig(3, RigTier.t1)],
      );

      final result = accrueEvent(state, const Duration(hours: 1));

      expect(eventSite(result.state).toJson(), eventSite(state).toJson());
      expect(result.summary.produced[ResourceType.gold], 0);
      expect(result.summary.fullSites, contains(MiningSiteId.landingBasin));
    });

    test('a site with no rigs and no events is untouched', () {
      final state = eventState(now: start);

      final result = accrueEvent(state, const Duration(seconds: 10));

      expect(eventSite(result.state).toJson(), eventSite(state).toJson());
      expect(
        result.state.sites[MiningSiteId.carbonRidge]!.toJson(),
        state.sites[MiningSiteId.carbonRidge]!.toJson(),
      );
      expect(result.summary.produced, isEmpty);
      expect(result.summary.productionByPlanet, isEmpty);
      expect(result.summary.fullSites, isEmpty);
    });

    test('stale deadlines load and resolve on the next advance', () async {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.subtract(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );

      SharedPreferences.setMockInitialValues({});
      final repository = MiningSaveRepository(content: _eventContent);
      await repository.save(state);
      final loaded = await repository.load(nowUtc: start);

      expect(loaded.recoveredFromInvalidSave, isFalse);
      expect(loaded.state, state);

      final result = accrueEvent(loaded.state, const Duration(seconds: 1));
      expect(eventMine(result.state, 0).remainingHp, 10);
      expect(eventMine(result.state, 0).refillAtUtc, isNull);
      expect(eventMine(result.state, 0).everExhausted, isTrue);
      expect(eventSite(result.state).storedAmount, 0.125);
    });
  });

  group('kernel boundary regressions', () {
    test(
      'checkpoint continuation retains both exact HP trajectories',
      () async {
        const x = 18014398509481984.0; // 2^54; adjacent spacing below x is 2.
        final content = MiningContentRegistry.stellarMining(
          maxMineHp: const {
            MiningSiteId.landingBasin: {0: 36028797018963968.0},
          },
        );
        final kernel = MiningSimulation(content);
        const tail = Duration(milliseconds: 350);
        final end = start.add(tail);
        final checkpoints = <MiningSave>[];
        final directHp = <double?>[];
        for (final (elapsed, cargo) in [
          (const Duration(milliseconds: 250), 250.1),
          (const Duration(milliseconds: 450), 250.075),
        ]) {
          final initial = eventState(
            now: start.subtract(elapsed),
            storedAmount: cargo,
            rigs: [eventRig(0, RigTier.t1)],
            mines: const {0: MineProgress(remainingHp: x + 4)},
          );
          await expectRepositoryRoundTrip(initial, content: content);
          final direct = kernel.accrue(initial, end).state;
          await expectRepositoryRoundTrip(direct, content: content);
          directHp.add(eventMine(direct, 0).remainingHp);

          final checkpoint = kernel.accrue(initial, start).state;
          expect(eventMine(checkpoint, 0).remainingHp, x);
          expect(eventSite(checkpoint).storedAmount, 250.13125);
          checkpoints.add(
            await expectRepositoryRoundTrip(checkpoint, content: content),
          );
        }
        expect(
          eventMine(checkpoints[0], 0).toJson(),
          eventMine(checkpoints[1], 0).toJson(),
        );
        expect(
          eventSite(checkpoints[0]).storedAmount,
          eventSite(checkpoints[1]).storedAmount,
        );
        expect(checkpoints[0], isNot(checkpoints[1]));
        expect(directHp, [x - 2, x - 4]);

        final resumedHp = [
          for (final checkpoint in checkpoints)
            eventMine(kernel.accrue(checkpoint, end).state, 0).remainingHp,
        ];
        // Both direct results are exactly representable, two units apart.
        expect(resumedHp[0], closeTo(directHp[0]!, 1e-6));
        expect(resumedHp[1], closeTo(directHp[1]!, 1e-6));
      },
    );
    test('a staggered refill restores only the mine that is due', () async {
      final firstDeadline = start.add(const Duration(hours: 1));
      final secondDeadline = start.add(const Duration(hours: 2));
      final partial = const MineProgress(
        remainingHp: 1.25,
        everExhausted: true,
      );
      final state = eventState(
        now: start,
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: firstDeadline,
            everExhausted: true,
          ),
          1: MineProgress(
            remainingHp: 0,
            refillAtUtc: secondDeadline,
            everExhausted: true,
          ),
          2: partial,
        },
      );

      final first = accrueEvent(state, const Duration(hours: 1));

      expect(
        eventMine(first.state, 0),
        const MineProgress(everExhausted: true),
      );
      expect(
        eventMine(first.state, 1),
        MineProgress(
          remainingHp: 0,
          refillAtUtc: secondDeadline,
          everExhausted: true,
        ),
      );
      expect(eventMine(first.state, 2), partial);
      expect(first.summary.produced, isEmpty);
      expect(first.summary.productionByPlanet, isEmpty);
      expect(first.summary.fullSites, isEmpty);
      expectCanonicalMines(first.state, _eventContent);
      await expectRepositoryRoundTrip(first.state);

      final second = accrueEvent(first.state, const Duration(hours: 1));

      expect(
        eventMine(second.state, 1),
        const MineProgress(everExhausted: true),
      );
      expect(eventMine(second.state, 2), partial);
      expectCanonicalMines(second.state, _eventContent);
      await expectRepositoryRoundTrip(second.state);
    });

    test(
      'a fill slice that empties the mine writes a valid dry state',
      () async {
        const mineHp = 0.00015000000000000001;
        final content = MiningContentRegistry.stellarMining(
          maxMineHp: const {
            MiningSiteId.landingBasin: {0: mineHp},
          },
        );
        final capacity = content.effectiveSiteCapacity(
          MiningSiteId.landingBasin,
          const [(tier: RigTier.t1, depositSize: 1)],
          0,
        );
        const fillMicros = 15.0;
        final free = 0.125 * fillMicros / 1000000;
        final state = eventState(
          now: start,
          storedAmount: capacity - free,
          rigs: [eventRig(0, RigTier.t1)],
        );

        // A one-second window keeps the fill and depletion ceilings distinct
        // in the old aggregate rounding (15 us vs 16 us).
        final result = MiningSimulation(
          content,
        ).accrue(state, start.add(const Duration(seconds: 1)));

        final mine = eventMine(result.state, 0);
        expect(eventSite(result.state).storedAmount, capacity);
        expect(mine.remainingHp, 0);
        expect(
          mine.refillAtUtc,
          start.add(const Duration(microseconds: 15, hours: 2)),
        );
        expect(mine.everExhausted, isTrue);
        expectCanonicalMines(result.state, content);
        await expectRepositoryRoundTrip(result.state, content: content);
      },
    );

    test('a fill 0.5 us before depletion keeps the mine working', () async {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 2.499989},
        },
      );
      final capacity = content.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      const fillSeconds = 249998.4 / 1000000;
      final state = eventState(
        now: start,
        storedAmount: capacity - 0.125 * fillSeconds,
        rigs: [eventRig(0, RigTier.t1)],
      );
      final oneSecond = start.add(const Duration(seconds: 1));

      final direct = MiningSimulation(content).accrue(state, oneSecond);
      final directMine = eventMine(direct.state, 0);
      expect(eventSite(direct.state).storedAmount, capacity);
      expect(directMine.remainingHp, closeTo(0.000005, 1e-9));
      expect(directMine.refillAtUtc, isNull);
      expect(directMine.everExhausted, isFalse);
      expectCanonicalMines(direct.state, content);

      final splitFirst = MiningSimulation(
        content,
      ).accrue(state, start.add(const Duration(microseconds: 249999)));
      final split = MiningSimulation(
        content,
      ).accrue(splitFirst.state, oneSecond);
      final splitMine = eventMine(split.state, 0);
      expect(splitMine.remainingHp, closeTo(directMine.remainingHp!, 1e-9));
      expect(splitMine.refillAtUtc, isNull);
      expect(splitMine.everExhausted, isFalse);
      expect(eventSite(split.state).storedAmount, capacity);
      expectCanonicalMines(split.state, content);
      await expectRepositoryRoundTrip(split.state, content: content);
    });

    test('first fill appears only at its microsecond ceiling', () async {
      final capacity = _eventContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      const fillSeconds = 14.6 / 1000000;
      final state = eventState(
        now: start,
        storedAmount: capacity - 0.125 * fillSeconds,
        rigs: [eventRig(3, RigTier.t1)],
      );
      final definition = _eventContent.site(MiningSiteId.landingBasin);
      final progress = state.sites[MiningSiteId.landingBasin]!;
      final kernel = MiningSimulation(_eventContent);

      final justBefore = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(const Duration(microseconds: 14)),
      );
      expect(justBefore.firstFullAtUtc, isNull);
      expect(justBefore.site.storedAmount, lessThan(capacity));

      final at = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(const Duration(microseconds: 15)),
      );
      expect(at.firstFullAtUtc, start.add(const Duration(microseconds: 15)));
      expect(at.site.storedAmount, capacity);

      final ten = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(const Duration(microseconds: 10)),
      );
      expect(ten.firstFullAtUtc, isNull);
      final splitAt = kernel.advanceSite(
        site: definition,
        progress: ten.site,
        technology: state.technology,
        fromUtc: start.add(const Duration(microseconds: 10)),
        toUtc: start.add(const Duration(microseconds: 15)),
      );
      expect(
        splitAt.firstFullAtUtc,
        start.add(const Duration(microseconds: 15)),
      );
      expect(splitAt.site.storedAmount, capacity);

      final beforeAccrual = accrueEvent(
        state,
        const Duration(microseconds: 14),
      );
      expect(beforeAccrual.summary.fullSites, isEmpty);
      final atAccrual = accrueEvent(state, const Duration(microseconds: 15));
      expect(atAccrual.summary.fullSites, contains(MiningSiteId.landingBasin));
      expectCanonicalMines(atAccrual.state, _eventContent);
      await expectRepositoryRoundTrip(atAccrual.state);
    });

    test(
      'exact persisted work keeps a 10h tie and a 0.5 us event order stable',
      () async {
        // T2 at Extraction 1 drains 594,000 HP in 10 h; the weighted
        // Logistics 3 capacity, including the dry T5, fills in the same 10 h.
        SiteProgress landing(List<MiningRigPlacement> rigs) => SiteProgress(
          stage: MiningSiteStage.built,
          commissioned: false,
          storedAmount: 0,
          rigPlacements: rigs,
          mines: [
            const MineProgress(),
            MineProgress(
              remainingHp: 0,
              refillAtUtc: start.add(const Duration(hours: 100)),
              everExhausted: true,
            ),
            ...MineProgress.pristineList.skip(2),
          ],
        );

        SiteProgress run(
          MiningSimulation kernel,
          MiningSiteDefinition definition,
          MiningSave base,
          SiteProgress initial,
          Duration total,
          Duration step, {
          required DateTime startAt,
        }) {
          var progress = initial;
          var cursor = startAt;
          final count = total.inMicroseconds ~/ step.inMicroseconds;
          for (var index = 0; index < count; index++) {
            progress = kernel
                .advanceSite(
                  site: definition,
                  progress: progress,
                  technology: base.technology,
                  fromUtc: cursor,
                  toUtc: cursor.add(step),
                )
                .site;
            cursor = cursor.add(step);
          }
          return progress;
        }

        MiningSave saveWith(MiningSave base, SiteProgress site, DateTime at) =>
            base.copyWith(
              lastAccruedAtUtc: at,
              sites: {...base.sites, MiningSiteId.landingBasin: site},
            );

        for (final extraHp in [0.0, 0.00000825]) {
          final content = MiningContentRegistry.stellarMining(
            maxMineHp: {
              MiningSiteId.landingBasin: {0: 594000.0 + extraHp, 1: 100},
            },
          );
          final kernel = MiningSimulation(content);
          final definition = content.site(MiningSiteId.landingBasin);
          final base = MiningSave.initial(nowUtc: start).copyWith(
            technology: const TechnologyLevels(extraction: 1, logistics: 3),
          );
          final initial = landing([
            eventRig(0, RigTier.t2),
            eventRig(1, RigTier.t5),
          ]);
          final capacity = content.effectiveSiteCapacity(
            MiningSiteId.landingBasin,
            const [
              (tier: RigTier.t2, depositSize: 1),
              (tier: RigTier.t5, depositSize: 1),
            ],
            3,
          );
          final end = start.add(const Duration(hours: 10));

          final direct = kernel
              .advanceSite(
                site: definition,
                progress: initial,
                technology: base.technology,
                fromUtc: start,
                toUtc: end,
              )
              .site;
          final oneSecond = run(
            kernel,
            definition,
            base,
            initial,
            const Duration(hours: 10),
            const Duration(seconds: 1),
            startAt: start,
          );
          final warm = kernel
              .advanceSite(
                site: definition,
                progress: initial,
                technology: base.technology,
                fromUtc: start,
                toUtc: start.add(const Duration(seconds: 35990)),
              )
              .site;
          final fiftyMillis = run(
            kernel,
            definition,
            base,
            warm,
            const Duration(seconds: 10),
            const Duration(milliseconds: 50),
            startAt: start.add(const Duration(seconds: 35990)),
          );
          var irregular = saveWith(base, initial, start);
          var i = 0;
          while (irregular.lastAccruedAtUtc.isBefore(end)) {
            final next = irregular.lastAccruedAtUtc.add(
              Duration(microseconds: 100001 + (i * 8011) % 4576937),
            );
            irregular = kernel
                .accrue(irregular, next.isAfter(end) ? end : next)
                .state;
            if (++i % 5000 == 0) {
              irregular = await expectRepositoryRoundTrip(
                irregular,
                content: content,
              );
            }
          }

          final outcomes = [
            direct,
            oneSecond,
            fiftyMillis,
            eventSite(irregular),
          ];
          final deadlines = [
            for (final outcome in outcomes) outcome.mines[0].refillAtUtc,
          ];
          if (extraHp == 0) {
            final first = deadlines.first;
            expect(first, isNotNull);
            for (final deadline in deadlines) {
              expect(deadline, isNotNull);
              expect(
                deadline!.difference(first!).inMicroseconds.abs(),
                lessThanOrEqualTo(1000),
                reason: 'partitioned tie deadlines $deadline and $first',
              );
            }
          }
          for (final outcome in outcomes) {
            expect(outcome.storedAmount, capacity);
            final mine = outcome.mines[0];
            expect(mine.everExhausted, extraHp == 0);
            expect(mine.refillAtUtc != null, extraHp == 0);
            if (extraHp == 0) {
              expect(mine.remainingHp, 0);
            } else {
              expect(mine.refillAtUtc, isNull);
              expect(mine.remainingHp, closeTo(extraHp, 1e-9));
            }
            expectCanonicalMines(saveWith(base, outcome, end), content);
            await expectRepositoryRoundTrip(
              saveWith(base, outcome, end),
              content: content,
            );
          }
        }
      },
    );

    test('a fill/depletion tie survives one-second partitions', () async {
      // 900 cargo / 0.1375 rate and 72,000 HP / 11 drain are the same instant.
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 72000},
        },
      );
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        extraction: 1,
      );
      final capacity = content.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      final end = start.add(const Duration(seconds: 6546));

      final direct = MiningSimulation(content).accrue(state, end);
      var partitioned = state;
      for (var second = 0; second < 6546; second++) {
        partitioned = MiningSimulation(content)
            .accrue(
              partitioned,
              partitioned.lastAccruedAtUtc.add(const Duration(seconds: 1)),
            )
            .state;
      }

      expect(eventSite(partitioned).storedAmount, capacity);
      expect(eventSite(direct.state).storedAmount, capacity);
      for (final outcome in [direct.state, partitioned]) {
        final mine = eventMine(outcome, 0);
        expect(mine.remainingHp, 0);
        expect(mine.refillAtUtc, isNotNull);
        expect(mine.everExhausted, isTrue);
        expectCanonicalMines(outcome, content);
        await expectRepositoryRoundTrip(outcome, content: content);
      }
      expect(
        eventMine(partitioned, 0).refillAtUtc,
        eventMine(direct.state, 0).refillAtUtc,
      );
      expect(
        eventSite(partitioned).storedAmount,
        eventSite(direct.state).storedAmount,
      );
    });

    test('refill anchors keep a late first fill timestamp exact', () async {
      // 9000 HP at 10/s drains in exactly 900 s, then refills for 2 h; the
      // fifth working segment reaches 1984 free cargo after 368 s.
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 9000},
        },
      );
      final capacity = content.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      final refillAt = start.add(const Duration(microseconds: 6));
      final lastRefill = start.add(const Duration(hours: 9, microseconds: 6));
      final fillAt = start.add(
        const Duration(hours: 9, minutes: 6, seconds: 8, microseconds: 6),
      );
      final state = eventState(
        now: start,
        storedAmount: 404,
        rigs: [eventRig(0, RigTier.t1)],
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: refillAt,
            everExhausted: true,
          ),
        },
      );
      final definition = content.site(MiningSiteId.landingBasin);
      final progress = state.sites[MiningSiteId.landingBasin]!;
      final kernel = MiningSimulation(content);

      final direct = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: fillAt,
      );
      expect(direct.site.storedAmount, capacity);
      expect(direct.firstFullAtUtc, fillAt);
      expect(direct.firstFullAtUtc!.isAfter(fillAt), isFalse);

      final beforeLastRefill = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: lastRefill,
      );
      expect(beforeLastRefill.firstFullAtUtc, isNull);
      final split = kernel.advanceSite(
        site: definition,
        progress: beforeLastRefill.site,
        technology: state.technology,
        fromUtc: lastRefill,
        toUtc: fillAt,
      );
      expect(split.firstFullAtUtc, fillAt);
      expect(split.site.storedAmount, capacity);

      final justBefore = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: fillAt.subtract(const Duration(microseconds: 1)),
      );
      expect(justBefore.site.storedAmount, lessThan(capacity));
      expect(justBefore.firstFullAtUtc, isNull);
      final justAfter = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: fillAt.add(const Duration(microseconds: 1)),
      );
      expect(justAfter.firstFullAtUtc, fillAt);
      expect(justAfter.site.storedAmount, capacity);
      final projection = kernel.advanceSite(
        site: definition,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: fillAt.add(const Duration(hours: 24)),
      );
      expect(projection.firstFullAtUtc, fillAt);
      expect(
        projection.firstFullAtUtc!.isAfter(
          fillAt.add(const Duration(hours: 24)),
        ),
        isFalse,
      );

      final accrued = MiningSimulation(content).accrue(state, fillAt);
      expect(eventSite(accrued.state).toJson(), direct.site.toJson());
      expect(eventMine(accrued.state, 0).remainingHp, greaterThan(0));
      expect(eventMine(accrued.state, 0).refillAtUtc, isNull);
      expect(eventMine(accrued.state, 0).everExhausted, isTrue);
      await expectRepositoryRoundTrip(accrued.state, content: content);
    });

    test('subnormal HP produces exact cargo before depletion', () async {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 20},
        },
      );
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        mines: const {0: MineProgress(remainingHp: double.minPositive)},
      );

      final direct = MiningSimulation(
        content,
      ).accrue(state, start.add(const Duration(seconds: 1)));
      final exactCargo = MiningAmount.readRemainder(
        '1/${BigInt.from(16) * BigInt.from(10).pow(324)}',
      );
      expect(eventSite(direct.state).exactStoredAmount, exactCargo);
      expect(eventSite(direct.state).storedAmount, double.minPositive);
      expect(direct.summary.produced[ResourceType.gold], 0);
      final directMine = eventMine(direct.state, 0);
      expect(directMine.remainingHp, 0);
      expect(
        directMine.refillAtUtc,
        start.add(const Duration(hours: 2, microseconds: 1)),
      );
      expect(directMine.everExhausted, isTrue);

      final firstSplit = MiningSimulation(
        content,
      ).accrue(state, start.add(const Duration(milliseconds: 100)));
      final split = MiningSimulation(
        content,
      ).accrue(firstSplit.state, start.add(const Duration(seconds: 1)));
      expect(eventSite(firstSplit.state).exactStoredAmount, exactCargo);
      expect(eventSite(split.state).exactStoredAmount, exactCargo);
      expect(eventMine(split.state, 0), directMine);
      expectCanonicalMines(split.state, content);
      await expectRepositoryRoundTrip(split.state, content: content);
    });

    test('subnormal depletion does not fill nearly full storage', () async {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 20},
        },
      );
      final state = eventState(
        now: start,
        storedAmount: 899.999999999,
        rigs: [eventRig(0, RigTier.t1)],
        mines: const {0: MineProgress(remainingHp: double.minPositive)},
      );

      final direct = accrueEvent(
        state,
        const Duration(seconds: 1),
        content: content,
      );
      expect(eventSite(direct.state).storedAmount, 899.999999999);
      expect(
        eventSite(direct.state).cargoRemainder,
        MiningAmount.readRemainder(
          '1/${BigInt.from(16) * BigInt.from(10).pow(324)}',
        ),
      );
      expect(direct.summary.produced[ResourceType.gold], 0);
      expect(direct.summary.fullSites, isEmpty);
      final directMine = eventMine(direct.state, 0);
      expect(directMine.remainingHp, 0);
      expect(
        directMine.refillAtUtc,
        start.add(const Duration(hours: 2, microseconds: 1)),
      );
      expect(directMine.everExhausted, isTrue);

      final firstSplit = accrueEvent(
        state,
        const Duration(milliseconds: 100),
        content: content,
      );
      final split = accrueEvent(
        firstSplit.state,
        const Duration(seconds: 1),
        content: content,
      );
      expect(eventSite(split.state).storedAmount, 899.999999999);
      expect(eventMine(split.state, 0), directMine);
      expectCanonicalMines(split.state, content);
      await expectRepositoryRoundTrip(split.state, content: content);
    });

    test(
      'a reloaded subnormal tail preserves both exhaustion histories',
      () async {
        final content = MiningContentRegistry.stellarMining(
          maxMineHp: const {
            MiningSiteId.landingBasin: {0: 120, 1: 100000},
          },
        );
        final initial = await expectRepositoryRoundTrip(
          eventState(
            now: start,
            rigs: [eventRig(0, RigTier.t1), eventRig(1, RigTier.t1)],
            storedAmount: 899.9999993125,
            mines: {
              0: MineProgress(
                remainingHp: 0.00001,
                hpRemainder: MiningAmount.readRemainder(
                  '1/${BigInt.from(10).pow(330) + BigInt.one}',
                ),
              ),
              1: const MineProgress(remainingHp: 72000.00003),
            },
          ),
          content: content,
        );
        final simulation = MiningSimulation(content);
        final end = start.add(const Duration(hours: 2, microseconds: 4));
        final direct = simulation.accrue(initial, end).state;
        final prefix = await expectRepositoryRoundTrip(
          simulation
              .accrue(initial, start.add(const Duration(microseconds: 1)))
              .state,
          content: content,
        );
        final split = simulation.accrue(prefix, end).state;
        expect(eventSite(direct).storedAmount, 1800);
        expect(eventMine(direct, 1).remainingHp, 0);
        expect(eventMine(direct, 1).everExhausted, isTrue);
        expect(
          eventMine(direct, 1).refillAtUtc,
          start.add(const Duration(hours: 4, microseconds: 3)),
        );
        expect(eventMine(split, 1).everExhausted, isTrue);
        expect(
          await expectRepositoryRoundTrip(split, content: content),
          await expectRepositoryRoundTrip(direct, content: content),
        );
      },
    );

    test('a 24h refill does not pull a later fill into the horizon', () async {
      // Three dry T5s retain capacity (46,800) while one T1 works an unlimited
      // pocket. The fill is 5 ns after the 24 h refill deadline.
      final capacity = _eventContent
          .effectiveSiteCapacity(MiningSiteId.landingBasin, const [
            (tier: RigTier.t1, depositSize: 1),
            (tier: RigTier.t5, depositSize: 1),
            (tier: RigTier.t5, depositSize: 1),
            (tier: RigTier.t5, depositSize: 1),
          ], 0);
      final free = 0.125 * (86400 + 0.000000005);
      final state = eventState(
        now: start,
        storedAmount: capacity - free,
        rigs: [
          eventRig(3, RigTier.t1),
          eventRig(0, RigTier.t5),
          eventRig(1, RigTier.t5),
          eventRig(2, RigTier.t5),
        ],
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 24)),
            everExhausted: true,
          ),
          1: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 100)),
            everExhausted: true,
          ),
          2: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 100)),
            everExhausted: true,
          ),
        },
      );
      final definition = _eventContent.site(MiningSiteId.landingBasin);
      final kernel = MiningSimulation(_eventContent);
      final horizon = start.add(const Duration(hours: 24));

      final atHorizon = kernel.advanceSite(
        site: definition,
        progress: state.sites[MiningSiteId.landingBasin]!,
        technology: state.technology,
        fromUtc: start,
        toUtc: horizon,
      );
      expect(atHorizon.site.storedAmount, lessThan(capacity));
      expect(atHorizon.firstFullAtUtc, isNull);

      final justAfter = kernel.advanceSite(
        site: definition,
        progress: state.sites[MiningSiteId.landingBasin]!,
        technology: state.technology,
        fromUtc: start,
        toUtc: horizon.add(const Duration(microseconds: 1)),
      );
      expect(justAfter.site.storedAmount, capacity);
      expect(
        justAfter.firstFullAtUtc,
        horizon.add(const Duration(microseconds: 1)),
      );

      final cappedDay = MiningSimulation(_eventContent).accrue(state, horizon);
      expect(eventSite(cappedDay.state).storedAmount, lessThan(capacity));
      expect(cappedDay.summary.fullSites, isEmpty);

      final filled = state.copyWith(
        lastAccruedAtUtc: horizon.add(const Duration(microseconds: 1)),
        sites: {...state.sites, MiningSiteId.landingBasin: justAfter.site},
      );
      expect(eventSite(filled).storedAmount, capacity);
      expectCanonicalMines(filled, _eventContent);
      await expectRepositoryRoundTrip(filled);
    });
  });

  group('round four arithmetic', () {
    test('fill at 1 us does not pull depletion at 1.005 us forward', () async {
      final state = eventState(
        now: start,
        storedAmount: 900 - 0.125 / 1000000,
        rigs: [eventRig(0, RigTier.t1)],
        mines: const {0: MineProgress(remainingHp: 0.00001005)},
      );
      final direct = accrueEvent(state, const Duration(microseconds: 2));
      final split = accrueEvent(state, const Duration(microseconds: 1));
      final reloaded = await expectRepositoryRoundTrip(split.state);
      final resumed = accrueEvent(reloaded, const Duration(microseconds: 1));
      expect(resumed.state, direct.state);
      expect(eventSite(direct.state).storedAmount, 900);
      expect(eventMine(direct.state, 0).everExhausted, isFalse);
      expect(eventMine(direct.state, 0).remainingHp, closeTo(5e-8, 1e-15));
      await expectRepositoryRoundTrip(direct.state);
    });

    test(
      'tiny positive HP only depletes while staffed with free storage',
      () async {
        for (final (staffed, cargo) in [
          (false, 0.0),
          (true, 900.0),
          (true, 0.0),
        ]) {
          const hp = MineProgress(remainingHp: 9e-10);
          final state = eventState(
            now: start,
            storedAmount: cargo,
            rigs: staffed ? [eventRig(0, RigTier.t1)] : [],
            mines: const {0: hp},
          );
          final result = accrueEvent(state, const Duration(seconds: 1));
          final mine = eventMine(result.state, 0);
          if (staffed && cargo == 0) {
            expect(mine.remainingHp, 0);
            expect(
              mine.refillAtUtc,
              start.add(const Duration(hours: 2, microseconds: 1)),
            );
            expect(result.summary.totalProduced, closeTo(1.125e-11, 1e-24));
          } else {
            expect(mine, hp);
          }
          await expectRepositoryRoundTrip(result.state);
        }
      },
    );

    test(
      'subnanosecond fill after the 24h refill stays outside the window',
      () async {
        final day = start.add(const Duration(hours: 24));
        final state = eventState(
          now: start,
          storedAmount: 899.999999999975,
          rigs: [eventRig(0, RigTier.t1)],
          mines: {
            0: MineProgress(
              remainingHp: 0,
              everExhausted: true,
              refillAtUtc: day,
            ),
          },
        );
        final kernel = MiningSimulation(_eventContent);
        final capped = kernel.accrue(
          state,
          day.add(const Duration(seconds: 1)),
        );
        expect(capped.summary.fullSites, isEmpty);
        expect(eventSite(capped.state).storedAmount, 899.999999999975);
        expect(eventMine(capped.state, 0).remainingHp, isNull);
        await expectRepositoryRoundTrip(capped.state);

        final refill = await expectRepositoryRoundTrip(
          kernel.accrue(state, day).state,
        );
        final after = kernel.advanceSite(
          site: _eventSite,
          progress: eventSite(refill),
          technology: refill.technology,
          fromUtc: day,
          toUtc: day.add(const Duration(microseconds: 1)),
        );
        expect(after.site.storedAmount, 900);
        expect(after.firstFullAtUtc, day.add(const Duration(microseconds: 1)));
        final full = kernel.accrue(refill, after.firstFullAtUtc!).state;
        expect(eventSite(full), after.site);
        await expectRepositoryRoundTrip(full);
      },
    );

    test('idle full cargo keeps the exact authored capacity', () async {
      final state = stateWithLandingRigs(
        now: start,
        logistics: 1,
        rigs: [eventRig(0, RigTier.t2)],
        storedAmount: content.effectiveSiteCapacity(
          MiningSiteId.landingBasin,
          const [(tier: RigTier.t2, depositSize: 1)],
          1,
        ),
      );
      final idle = simulation.accrue(
        state,
        start.add(const Duration(seconds: 1)),
      );
      expect(eventSite(idle.state), eventSite(state));
      expect(idle.summary.totalProduced, 0);
      await expectRepositoryRoundTrip(idle.state, content: content);
    });

    test(
      'irregular partitions and on-disk checkpoints preserve exact work',
      () async {
        final finite = MiningContentRegistry.stellarMining(
          maxMineHp: const {
            MiningSiteId.landingBasin: {0: 1e8},
          },
        );
        for (final (registry, extraction, tier) in [
          (content, 2, RigTier.t3),
          (finite, 0, RigTier.t1),
        ]) {
          final state = eventState(
            now: start,
            extraction: extraction,
            rigs: [eventRig(0, tier)],
          );
          final kernel = MiningSimulation(registry);
          final end = start.add(const Duration(minutes: 30));
          final direct = kernel.accrue(state, end).state;
          var split = state;
          var i = 0;
          while (split.lastAccruedAtUtc.isBefore(end)) {
            final step = Duration(microseconds: i.isEven ? 100001 : 100009);
            final next = split.lastAccruedAtUtc.add(step);
            split = kernel.accrue(split, next.isAfter(end) ? end : next).state;
            if (++i % 6000 == 0) {
              split = await expectRepositoryRoundTrip(split, content: registry);
            }
          }
          expect(
            eventSite(direct).storedAmount,
            extraction == 2 ? 632.8125 : 225,
          );
          if (extraction == 0) {
            expect(eventMine(direct, 0).remainingHp, 99982000);
          }
          expectEquivalentAdvance(split, direct);
          expect(split, direct);
          await expectRepositoryRoundTrip(direct, content: registry);
          await expectRepositoryRoundTrip(split, content: registry);
        }
      },
    );
  });

  group('projectTimeToFull', () {
    final start = DateTime.utc(2026, 8, 26, 12);

    Duration? project(
      MiningSave state, {
      MiningContentRegistry? content,
      DateTime? anchor,
    }) {
      final projectionContent = content ?? _eventContent;
      return MiningSimulation(projectionContent).projectTimeToFull(
        site: projectionContent.site(MiningSiteId.landingBasin),
        progress: eventSite(state),
        technology: state.technology,
        anchorUtc: anchor ?? state.lastAccruedAtUtc,
      );
    }

    double capacityOf(MiningSave state, {MiningContentRegistry? content}) {
      final projectionContent = content ?? _eventContent;
      return projectionContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        miningRigContributions(
          site: projectionContent.site(MiningSiteId.landingBasin),
          placements: eventSite(state).rigPlacements,
        ),
        state.technology.logistics,
      );
    }

    /// Accrues the same snapshot to [projected] and one microsecond earlier:
    /// the first instant is full, the second has not filled yet.
    void expectProjectedFill(
      MiningSave state,
      Duration projected, {
      MiningContentRegistry? content,
    }) {
      final projectionContent = content ?? _eventContent;
      final capacity = capacityOf(state, content: content);
      final filled = MiningSimulation(
        projectionContent,
      ).accrue(state, state.lastAccruedAtUtc.add(projected)).state;
      expect(eventSite(filled).storedAmount, capacity);
      final justBefore = MiningSimulation(projectionContent)
          .accrue(
            state,
            state.lastAccruedAtUtc.add(
              projected - const Duration(microseconds: 1),
            ),
          )
          .state;
      expect(eventSite(justBefore).storedAmount, lessThan(capacity));
    }

    test('keeps unlimited legacy straight-line timing', () {
      final state = eventState(now: start, rigs: [eventRig(3, RigTier.t1)]);

      final projected = project(state);

      expect(projected, const Duration(seconds: 7200));
      expectProjectedFill(state, projected!);
    });

    test('waits for a depletion before the would-be fill', () {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        storedAmount: 899.5,
      );

      final projected = project(state);

      expect(projected, const Duration(hours: 2, seconds: 4));
      expectProjectedFill(state, projected!);
    });

    test('adds a stored refill deadline to the projected wait', () {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 900},
        },
      );
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        storedAmount: 899,
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );

      final projected = project(state, content: content);

      expect(projected, const Duration(hours: 1, seconds: 8));
      expectProjectedFill(state, projected!, content: content);
    });

    test('projects a currently dry site from its next refill', () {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 900},
        },
      );
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        storedAmount: 899,
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(minutes: 30)),
            everExhausted: true,
          ),
        },
      );

      final projected = project(state, content: content);

      expect(projected, const Duration(minutes: 30, seconds: 8));
      expectProjectedFill(state, projected!, content: content);
    });

    test('returns null without an actual fill inside the 24h horizon', () {
      final state = eventState(now: start, rigs: [eventRig(0, RigTier.t1)]);

      expect(project(state), isNull);
      final held = MiningSimulation(_eventContent)
          .advanceSite(
            site: _eventSite,
            progress: eventSite(state),
            technology: state.technology,
            fromUtc: start,
            toUtc: start.add(MiningContentRegistry.offlineAccrualCap),
          )
          .site;
      expect(held.storedAmount, lessThan(capacityOf(state)));
      expect(held.storedAmount, greaterThan(0));
    });

    test('returns null for full storage, locked sites and no rigs', () {
      final staffed = eventState(now: start, rigs: [eventRig(3, RigTier.t1)]);
      expect(
        project(
          eventState(
            now: start,
            rigs: [eventRig(3, RigTier.t1)],
            storedAmount: 900,
          ),
        ),
        isNull,
      );
      expect(
        project(
          staffed.copyWith(
            sites: {
              ...staffed.sites,
              MiningSiteId.landingBasin: eventSite(
                staffed,
              ).copyWith(stage: MiningSiteStage.prospect),
            },
          ),
        ),
        isNull,
      );
      expect(
        project(
          staffed.copyWith(
            sites: {
              ...staffed.sites,
              MiningSiteId.landingBasin: eventSite(
                staffed,
              ).copyWith(stage: MiningSiteStage.surveyed),
            },
          ),
        ),
        isNull,
      );
      expect(project(eventState(now: start)), isNull);
    });

    test('projects from the supplied anchor without mutating the snapshot', () {
      final state = eventState(now: start, rigs: [eventRig(3, RigTier.t1)]);
      final before = state.toJson();
      final laterAnchor = start.add(const Duration(minutes: 10));

      expect(
        project(state, anchor: laterAnchor),
        const Duration(seconds: 7200),
      );
      expect(state.toJson(), before);
    });

    test('an all-dry staffed site still has a future fill', () {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 900, 1: 900},
        },
      );
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1), eventRig(1, RigTier.t1)],
        storedAmount: 1799,
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(minutes: 5)),
            everExhausted: true,
          ),
          1: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );

      final projected = project(state, content: content);

      expect(projected, const Duration(minutes: 5, seconds: 8));
      expectProjectedFill(state, projected!, content: content);
    });

    test('stops at the first fill without building a result', () {
      final state = eventState(
        now: start,
        rigs: [eventRig(3, RigTier.t1)],
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 3)),
            everExhausted: true,
          ),
        },
      );
      final progress = eventSite(state);
      final eventSimulation = MiningSimulation(_eventContent);
      final result = eventSimulation.advanceSite(
        site: _eventSite,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(MiningContentRegistry.offlineAccrualCap),
        projectionOnly: true,
      );

      expect(result.firstFullAtUtc, start.add(const Duration(seconds: 7200)));
      expect(result.site, same(progress));
      expect(result.produced, 0);

      // Ordinary accrual keeps the end-of-window refill that the projection
      // stops before: mine 0 is due at +3h, after the +2h fill.
      final accrued = MiningSimulation(
        _eventContent,
      ).accrue(state, start.add(MiningContentRegistry.offlineAccrualCap)).state;
      expect(eventMine(accrued, 0).remainingHp, isNull);
      expect(eventMine(accrued, 0).refillAtUtc, isNull);
    });

    test('skips the discarded snapshot when the horizon has no fill', () {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        mines: {
          1: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );
      final progress = eventSite(state);
      final eventSimulation = MiningSimulation(_eventContent);
      final result = eventSimulation.advanceSite(
        site: _eventSite,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(MiningContentRegistry.offlineAccrualCap),
        projectionOnly: true,
      );

      expect(result.firstFullAtUtc, isNull);
      expect(result.site, same(progress));
      expect(result.produced, 0);

      // The ordinary kernel still restores the due refill and integrates ore.
      final ordinary = eventSimulation.advanceSite(
        site: _eventSite,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(MiningContentRegistry.offlineAccrualCap),
      );
      expect(ordinary.site.mines[1].remainingHp, isNull);
      expect(ordinary.site.mines[1].refillAtUtc, isNull);
      expect(ordinary.site.storedAmount, greaterThan(progress.storedAmount));
    });

    test('projection-only mode leaves full storage unchanged', () {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        storedAmount: 900,
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.add(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );
      final progress = eventSite(state);

      final result = MiningSimulation(_eventContent).advanceSite(
        site: _eventSite,
        progress: progress,
        technology: state.technology,
        fromUtc: start,
        toUtc: start.add(MiningContentRegistry.offlineAccrualCap),
        projectionOnly: true,
      );

      expect(result.firstFullAtUtc, isNull);
      expect(result.site, same(progress));
      expect(result.produced, 0);
    });
  });

  group('opened bands in the away summary', () {
    // Pocket 1 already holds exhaustion history, so exhausting pocket 2 (the
    // quickest) is the second distinct pocket that opens the seams.
    final history = {1: const MineProgress(everExhausted: true)};

    test('reports the band a window opens and nothing else', () {
      final state = eventState(
        now: start,
        rigs: [eventRig(2, RigTier.t1)],
        mines: history,
      );

      final opened = accrueEvent(state, const Duration(seconds: 1));
      expect(opened.summary.openedBands, {
        MiningSiteId.landingBasin: MiningBand.seams,
      });
      expect(
        SiteMiningLayout.openBandsOf(
          site: _eventSite,
          progress: eventSite(opened.state),
        ),
        2,
      );

      // Depth never relocks and an already-open band is not opened again.
      expect(
        accrueEvent(opened.state, const Duration(hours: 3)).summary.openedBands,
        isEmpty,
      );
      // A window that exhausts nothing reports nothing.
      expect(
        accrueEvent(
          eventState(now: start, rigs: [eventRig(0, RigTier.t1)]),
          const Duration(seconds: 1),
        ).summary.openedBands,
        isEmpty,
      );
    });

    test('merging two windows keeps each site\'s deeper band', () {
      const shallow = OfflineProductionSummary(
        elapsedAway: Duration(hours: 1),
        elapsedUsed: Duration(hours: 1),
        produced: {},
        productionByPlanet: {},
        fullSites: {},
        wasOfflineCapped: false,
        openedBands: {
          MiningSiteId.landingBasin: MiningBand.seams,
          MiningSiteId.carbonRidge: MiningBand.seams,
        },
      );
      const deeper = OfflineProductionSummary(
        elapsedAway: Duration(hours: 1),
        elapsedUsed: Duration(hours: 1),
        produced: {},
        productionByPlanet: {},
        fullSites: {},
        wasOfflineCapped: false,
        openedBands: {MiningSiteId.landingBasin: MiningBand.lodes},
      );

      expect(mergeOfflineProductionSummaries(shallow, deeper)!.openedBands, {
        MiningSiteId.landingBasin: MiningBand.lodes,
        MiningSiteId.carbonRidge: MiningBand.seams,
      });
    });
  });

  group('accrual equivalence and caps', () {
    test('long accrual matches short and irregular partitions', () async {
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1), eventRig(1, RigTier.t1)],
      );
      const tenHours = Duration(hours: 10);
      final direct = accrueEvent(state, tenHours);

      var repeated = state;
      for (var second = 0; second < 36000; second++) {
        repeated = accrueEvent(repeated, const Duration(seconds: 1)).state;
      }

      var irregular = state;
      var remaining = tenHours.inMicroseconds;
      var chunkIndex = 0;
      while (remaining > 0) {
        final proposed =
            ((chunkIndex * 7919) % 500 + 1) * 1000000 +
            (chunkIndex * 31) % 1000;
        final chunk = proposed < remaining ? proposed : remaining;
        irregular = MiningSimulation(_eventContent)
            .accrue(
              irregular,
              irregular.lastAccruedAtUtc.add(Duration(microseconds: chunk)),
            )
            .state;
        remaining -= chunk;
        chunkIndex++;
      }

      final expectedEnd = start.add(tenHours);
      expect(direct.state.lastAccruedAtUtc, expectedEnd);
      expect(repeated.lastAccruedAtUtc, expectedEnd);
      expect(irregular.lastAccruedAtUtc, expectedEnd);
      expectEquivalentAdvance(direct.state, repeated);
      expectEquivalentAdvance(direct.state, irregular);
      await expectRepositoryRoundTrip(direct.state);
      await expectRepositoryRoundTrip(repeated);
      await expectRepositoryRoundTrip(irregular);
    });

    test('zero and backward elapsed leave a due refill untouched', () {
      final state = eventState(
        now: start,
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: start.subtract(const Duration(hours: 1)),
            everExhausted: true,
          ),
        },
      );

      final same = simulation.accrue(state, start);
      final backward = simulation.accrue(
        state,
        start.subtract(const Duration(minutes: 1)),
      );

      expect(same.state.toJson(), state.toJson());
      expect(backward.state.toJson(), state.toJson());
      expect(same.summary.totalProduced, 0);
      expect(backward.summary.totalProduced, 0);
      expect(eventMine(same.state, 0).remainingHp, 0);
      expect(eventMine(same.state, 0).refillAtUtc, isNotNull);
    });

    test(
      'beyond 24h only the first day mines but due refills use now',
      () async {
        final base = eventState(now: start, rigs: [eventRig(0, RigTier.t1)]);
        final frozen = base.sites[MiningSiteId.frozenBasin]!.copyWith(
          stage: MiningSiteStage.built,
          mines: [
            MineProgress(
              remainingHp: 0,
              refillAtUtc: start.add(const Duration(hours: 25)),
              everExhausted: true,
            ),
            ...MineProgress.pristineList.skip(1),
          ],
        );
        final state = base.copyWith(
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: {...base.sites, MiningSiteId.frozenBasin: frozen},
        );
        final now = start.add(const Duration(hours: 30));

        final result = MiningSimulation(finiteMineContent).accrue(state, now);

        expect(result.summary.elapsedAway, const Duration(hours: 30));
        expect(result.summary.elapsedUsed, const Duration(hours: 24));
        expect(result.summary.wasOfflineCapped, isTrue);
        expect(result.state.lastAccruedAtUtc, now);
        expect(eventSite(result.state).storedAmount, 15);
        expect(eventMine(result.state, 0).remainingHp, isNull);
        expect(eventMine(result.state, 0).everExhausted, isTrue);
        expect(
          result.state.sites[MiningSiteId.frozenBasin]!.mines[0].remainingHp,
          isNull,
        );
        expect(
          result.state.sites[MiningSiteId.frozenBasin]!.mines[0].everExhausted,
          isTrue,
        );
        expect(result.summary.produced, {ResourceType.gold: 15.0});
        expect(
          result.summary.productionByPlanet.containsKey(
            MiningPlanetId.lunarFrontier,
          ),
          isFalse,
        );
        expect(result.summary.fullSites, isEmpty);
        await expectRepositoryRoundTrip(
          result.state,
          content: finiteMineContent,
        );
      },
    );

    test('unlimited content keeps the pre-change amount and pacing', () {
      final landing = MiningSiteId.landingBasin;
      final cases =
          <
            ({
              List<RigTier> tiers,
              int extraction,
              int logistics,
              Duration elapsed,
            })
          >[
            (
              tiers: [for (final _ in landingCells.take(4)) RigTier.t5],
              extraction: 5,
              logistics: 5,
              elapsed: const Duration(hours: 10),
            ),
            (
              tiers: [RigTier.t1, RigTier.t3],
              extraction: 1,
              logistics: 2,
              elapsed: const Duration(minutes: 30),
            ),
            (
              tiers: [RigTier.t1],
              extraction: 0,
              logistics: 0,
              elapsed: const Duration(hours: 1),
            ),
          ];

      for (final testCase in cases) {
        final state = stateWithLandingRigs(
          now: start,
          rigs: placements([
            for (var index = 0; index < testCase.tiers.length; index++)
              (landingCells[index], testCase.tiers[index]),
          ]),
          extraction: testCase.extraction,
          logistics: testCase.logistics,
        );
        final result = simulation.accrue(state, start.add(testCase.elapsed));
        final contributions = [
          for (final tier in testCase.tiers) (tier: tier, depositSize: 1),
        ];
        final rate = content.effectiveSiteRate(
          landing,
          contributions,
          testCase.extraction,
        );
        final capacity = content.effectiveSiteCapacity(
          landing,
          contributions,
          testCase.logistics,
        );
        final expected =
            (rate *
                    testCase.elapsed.inMicroseconds /
                    Duration.microsecondsPerSecond)
                .clamp(0.0, capacity)
                .toDouble();

        expect(
          result.state.sites[landing]!.storedAmount,
          closeTo(expected, 1e-9),
        );
        expect(
          result.summary.produced[ResourceType.gold],
          closeTo(expected, 1e-9),
        );
        expect(
          result.summary.fullSites.contains(landing),
          expected >= capacity,
        );
      }
    });

    test('round-trips each canonical kernel boundary exactly', () async {
      final micro = accrueEvent(
        eventState(now: start, rigs: [eventRig(0, RigTier.t1)]),
        const Duration(microseconds: 1),
      ).state;
      final dry = accrueEvent(
        eventState(now: start, rigs: [eventRig(0, RigTier.t1)]),
        const Duration(seconds: 2),
      ).state;
      final refilled = accrueEvent(
        eventState(
          now: start,
          rigs: [eventRig(0, RigTier.t1)],
          mines: {
            0: MineProgress(
              remainingHp: 0,
              refillAtUtc: start.add(const Duration(hours: 2)),
              everExhausted: true,
            ),
          },
        ),
        const Duration(hours: 2, seconds: 1),
      ).state;
      final capacity = _eventContent.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        const [(tier: RigTier.t1, depositSize: 1)],
        0,
      );
      final full = accrueEvent(
        eventState(
          now: start,
          storedAmount: capacity - 0.25,
          rigs: [eventRig(3, RigTier.t1)],
        ),
        const Duration(seconds: 2),
      ).state;
      expect(eventSite(full).storedAmount, capacity);

      for (final state in [micro, dry, refilled, full]) {
        await expectRepositoryRoundTrip(state);
      }
      expect(eventMine(micro, 0).remainingHp, closeTo(19.99999, 1e-12));
      expect(eventMine(refilled, 0).remainingHp, 10);
      expect(eventMine(full, 3), const MineProgress());
    });
  });

  group('maximum UTC boundary', () {
    final maxUtc = DateTime.fromMicrosecondsSinceEpoch(
      8640000000000000000,
      isUtc: true,
    );

    test('clips the projection horizon to the maximum instant', () {
      final anchor = maxUtc.subtract(const Duration(hours: 4));
      final state = stateWithLandingRigs(
        now: anchor,
        rigs: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _firstCell(MiningSiteId.landingBasin),
          ),
        ],
      );

      final projected = MiningSimulation(_content).projectTimeToFull(
        site: _content.site(MiningSiteId.landingBasin),
        progress: state.sites[MiningSiteId.landingBasin]!,
        technology: state.technology,
        anchorUtc: anchor,
      );

      expect(projected, const Duration(hours: 2));
      expect(anchor.add(projected!), maxUtc.subtract(const Duration(hours: 2)));
    });

    test('saturates a refill deadline that would pass the maximum', () {
      final anchor = maxUtc.subtract(const Duration(hours: 4));
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 108000},
        },
      );
      final state = eventState(
        now: anchor,
        rigs: [eventRig(0, RigTier.t1)],
        logistics: 5,
      );

      final result = MiningSimulation(content).advanceSite(
        site: content.site(MiningSiteId.landingBasin),
        progress: eventSite(state),
        technology: state.technology,
        fromUtc: anchor,
        toUtc: maxUtc,
      );

      expect(result.site.mines[0].remainingHp, isNull);
      expect(result.site.mines[0].refillAtUtc, isNull);
      expect(result.site.mines[0].everExhausted, isTrue);
      expect(result.produced, closeTo(1350, 1e-9));
    });

    test('a depletion at the maximum instant has no zero-time loop', () {
      final anchor = maxUtc.subtract(const Duration(hours: 2));
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 72000},
        },
      );
      final state = eventState(
        now: anchor,
        rigs: [eventRig(0, RigTier.t1)],
        logistics: 5,
      );

      final result = MiningSimulation(content).advanceSite(
        site: content.site(MiningSiteId.landingBasin),
        progress: eventSite(state),
        technology: state.technology,
        fromUtc: anchor,
        toUtc: maxUtc,
      );

      expect(result.site.mines[0].remainingHp, isNull);
      expect(result.site.mines[0].refillAtUtc, isNull);
      expect(result.site.mines[0].everExhausted, isTrue);
    });

    test('a projection horizon just inside the maximum saturates', () {
      final anchor = maxUtc
          .subtract(const Duration(hours: 24))
          .add(const Duration(microseconds: 1));
      final state = stateWithLandingRigs(
        now: anchor,
        rigs: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _firstCell(MiningSiteId.landingBasin),
          ),
        ],
      );

      final projected = MiningSimulation(_content).projectTimeToFull(
        site: _content.site(MiningSiteId.landingBasin),
        progress: state.sites[MiningSiteId.landingBasin]!,
        technology: state.technology,
        anchorUtc: anchor,
      );

      expect(projected, const Duration(hours: 2));
      expect(
        anchor.add(projected!),
        maxUtc
            .subtract(const Duration(hours: 22))
            .add(const Duration(microseconds: 1)),
      );
    });

    test('a depletion just inside the maximum saturates its deadline', () {
      final anchor = maxUtc.subtract(const Duration(hours: 2, microseconds: 1));
      final dryAt = maxUtc.subtract(const Duration(microseconds: 1));
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 72000},
        },
      );
      final state = eventState(
        now: anchor,
        rigs: [eventRig(0, RigTier.t1)],
        logistics: 5,
      );
      final kernel = MiningSimulation(content);
      final definition = content.site(MiningSiteId.landingBasin);

      final depleted = kernel.advanceSite(
        site: definition,
        progress: eventSite(state),
        technology: state.technology,
        fromUtc: anchor,
        toUtc: dryAt,
      );
      expect(depleted.site.mines[0].remainingHp, 0);
      expect(depleted.site.mines[0].refillAtUtc, maxUtc);
      expect(depleted.site.mines[0].everExhausted, isTrue);

      final result = kernel.advanceSite(
        site: definition,
        progress: depleted.site,
        technology: state.technology,
        fromUtc: dryAt,
        toUtc: maxUtc,
      );
      expect(result.site.mines[0].remainingHp, isNull);
      expect(result.site.mines[0].refillAtUtc, isNull);
      expect(result.site.mines[0].everExhausted, isTrue);
    });

    test('a far-future deadline is not refilled early by a wrapped offset', () {
      final minUtc = DateTime.fromMicrosecondsSinceEpoch(
        -8640000000000000000,
        isUtc: true,
      );
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 100},
        },
      );
      final mines = [
        MineProgress(remainingHp: 0, refillAtUtc: maxUtc, everExhausted: true),
        ...MineProgress.pristineList.skip(1),
      ];
      final siteProgress = SiteProgress(
        stage: MiningSiteStage.built,
        commissioned: true,
        storedAmount: 0,
        rigPlacements: [
          MiningRigPlacement(tier: RigTier.t1, cell: eventDepositCells(0)[0]),
        ],
        mines: mines,
      );

      final result = MiningSimulation(content).advanceSite(
        site: content.site(MiningSiteId.landingBasin),
        progress: siteProgress,
        technology: const TechnologyLevels(),
        fromUtc: minUtc,
        toUtc: minUtc.add(const Duration(hours: 1)),
      );

      expect(result.site.mines[0].remainingHp, 0);
      expect(result.site.mines[0].refillAtUtc, maxUtc);
      expect(result.produced, 0);
    });

    test('a save stamped at an extreme instant neither wraps nor skips', () {
      final minUtc = DateTime.fromMicrosecondsSinceEpoch(
        -8640000000000000000,
        isUtc: true,
      );
      final rig = MiningRigPlacement(
        tier: RigTier.t1,
        cell: _firstCell(MiningSiteId.landingBasin),
      );

      // A clock earlier than the stamp is no elapsed time, not a wrapped span.
      final futureState = stateWithLandingRigs(now: maxUtc, rigs: [rig]);
      final backwards = MiningSimulation(_content).accrue(futureState, minUtc);
      expect(backwards.state, futureState);
      expect(backwards.summary.elapsedAway, Duration.zero);
      expect(backwards.summary.totalProduced, 0);

      // A forward jump across the whole range is one capped window, not a
      // negative span that skips accrual. The VM wraps that difference into a
      // negative Duration and reports the cap as away time; the web runtime
      // represents the full span, so away time is the whole span there.
      final pastState = stateWithLandingRigs(now: minUtc, rigs: [rig]);
      final forward = MiningSimulation(_content).accrue(pastState, maxUtc);
      expect(
        forward.summary.elapsedUsed,
        MiningContentRegistry.offlineAccrualCap,
      );
      expect(
        forward.summary.elapsedAway,
        kIsWeb
            ? maxUtc.difference(minUtc)
            : MiningContentRegistry.offlineAccrualCap,
      );
      expect(forward.summary.wasOfflineCapped, isTrue);
      expect(forward.state.lastAccruedAtUtc, maxUtc);
      expect(forward.state.sites[MiningSiteId.landingBasin]!.storedAmount, 900);
      expect(forward.summary.produced[ResourceType.gold], 900);
      expect(forward.summary.totalProduced, 900);
    });
  });

  group('production finite HP and sampled depth', () {
    final production = MiningContentRegistry.stellarMining();
    final productionSimulation = MiningSimulation(production);
    final landing = production.site(MiningSiteId.landingBasin);
    SiteProgress productionSite(MiningSave state) =>
        state.sites[MiningSiteId.landingBasin]!;
    MineProgress productionMine(MiningSave state, int index) =>
        productionSite(state).mines[index];
    DateTime instant(Duration elapsed) => start.add(elapsed);
    const history = MineProgress(everExhausted: true);

    test('a pocket T1 dries after exactly 60 s at Extraction 0', () {
      final state = eventState(now: start, rigs: [eventRig(0, RigTier.t1)]);

      final almost = productionSimulation.accrue(
        state,
        instant(const Duration(seconds: 59)),
      );
      expect(productionSite(almost.state).storedAmount, closeTo(7.375, 1e-9));
      expect(productionMine(almost.state, 0).remainingHp, 10);
      expect(productionMine(almost.state, 0).everExhausted, isFalse);

      final dry = productionSimulation.accrue(
        state,
        instant(const Duration(seconds: 60)),
      );
      expect(productionSite(dry.state).storedAmount, closeTo(7.5, 1e-9));
      expect(productionMine(dry.state, 0).remainingHp, 0);
      expect(productionMine(dry.state, 0).everExhausted, isTrue);
      expect(
        productionMine(dry.state, 0).refillAtUtc,
        instant(const Duration(seconds: 60, hours: 2)),
      );

      final later = productionSimulation.accrue(
        state,
        instant(const Duration(seconds: 61)),
      );
      expect(productionSite(later.state).storedAmount, closeTo(7.5, 1e-9));
    });

    test('authored seams and lodes drain x4.5 and x16 clear times', () {
      expect(production.maxMineHp(MiningSiteId.landingBasin, 0), 600);
      expect(production.maxMineHp(MiningSiteId.landingBasin, 6), 2700);
      expect(production.maxMineHp(MiningSiteId.landingBasin, 10), 9600);
      expect(production.maxMineHp(MiningSiteId.landingBasin, 13), isNull);

      final seamState = eventState(
        now: start,
        rigs: [eventRig(6, RigTier.t1)],
        mines: {0: history, 1: history},
      );
      final seamAlmost = productionSimulation.accrue(
        seamState,
        instant(const Duration(seconds: 269)),
      );
      expect(
        productionSite(seamAlmost.state).storedAmount,
        closeTo(67.25, 1e-9),
      );
      expect(productionMine(seamAlmost.state, 6).remainingHp, 10);
      final seamDry = productionSimulation.accrue(
        seamState,
        instant(const Duration(seconds: 270)),
      );
      expect(productionSite(seamDry.state).storedAmount, closeTo(67.5, 1e-9));
      expect(productionMine(seamDry.state, 6).remainingHp, 0);
      expect(
        productionMine(seamDry.state, 6).refillAtUtc,
        instant(const Duration(seconds: 270, hours: 2)),
      );

      final lodeState = eventState(
        now: start,
        rigs: [eventRig(10, RigTier.t1)],
        mines: {0: history, 1: history, 6: history, 7: history},
      );
      final lodeAlmost = productionSimulation.accrue(
        lodeState,
        instant(const Duration(seconds: 959)),
      );
      expect(
        productionSite(lodeAlmost.state).storedAmount,
        closeTo(359.625, 1e-9),
      );
      expect(productionMine(lodeAlmost.state, 10).remainingHp, 10);
      final lodeDry = productionSimulation.accrue(
        lodeState,
        instant(const Duration(seconds: 960)),
      );
      expect(productionSite(lodeDry.state).storedAmount, closeTo(360, 1e-9));
      expect(productionMine(lodeDry.state, 10).remainingHp, 0);
      expect(
        productionMine(lodeDry.state, 10).refillAtUtc,
        instant(const Duration(seconds: 960, hours: 2)),
      );
    });

    test('parallel pocket mines stop independently at their own HP', () {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {0: 900, 1: 450},
        },
      );
      final kernel = MiningSimulation(content);
      final state = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1), eventRig(1, RigTier.t1)],
      );

      final first = kernel.accrue(state, instant(const Duration(seconds: 45)));
      expect(productionSite(first.state).storedAmount, closeTo(11.25, 1e-9));
      expect(productionMine(first.state, 0).remainingHp, 450);
      expect(productionMine(first.state, 1).remainingHp, 0);
      expect(productionMine(first.state, 1).everExhausted, isTrue);

      final second = kernel.accrue(state, instant(const Duration(seconds: 90)));
      expect(productionSite(second.state).storedAmount, closeTo(16.875, 1e-9));
      expect(productionMine(second.state, 0).remainingHp, 0);
      expect(productionMine(second.state, 1).remainingHp, 0);
    });

    test('full storage stops both yield and HP drain', () {
      final state = eventState(
        now: start,
        storedAmount: 899,
        rigs: [eventRig(0, RigTier.t1)],
      );

      final full = productionSimulation.accrue(
        state,
        instant(const Duration(seconds: 10)),
      );

      expect(productionSite(full.state).storedAmount, 900);
      expect(full.summary.produced[ResourceType.gold], 1);
      expect(productionMine(full.state, 0).remainingHp, 520);
      expect(productionMine(full.state, 0).everExhausted, isFalse);

      final held = productionSimulation.accrue(
        state,
        instant(const Duration(seconds: 100)),
      );
      expect(productionSite(held.state).storedAmount, 900);
      expect(productionMine(held.state, 0).remainingHp, 520);
    });

    test('a dry pocket refills exactly two hours later and works again', () {
      final deadline = instant(const Duration(hours: 2));
      final dryState = eventState(
        now: start,
        rigs: [eventRig(0, RigTier.t1)],
        mines: {
          0: MineProgress(
            remainingHp: 0,
            refillAtUtc: deadline,
            everExhausted: true,
          ),
        },
      );

      final before = productionSimulation.accrue(
        dryState,
        deadline.subtract(const Duration(microseconds: 1)),
      );
      expect(productionMine(before.state, 0).remainingHp, 0);
      expect(productionSite(before.state).storedAmount, 0);

      final at = productionSimulation.accrue(dryState, deadline);
      expect(productionMine(at.state, 0).remainingHp, isNull);
      expect(productionMine(at.state, 0).refillAtUtc, isNull);
      expect(productionMine(at.state, 0).everExhausted, isTrue);
      expect(productionSite(at.state).storedAmount, 0);

      final working = productionSimulation.accrue(
        dryState,
        deadline.add(const Duration(seconds: 1)),
      );
      expect(productionMine(working.state, 0).remainingHp, 590);
      expect(productionSite(working.state).storedAmount, closeTo(0.125, 1e-9));
    });

    test('mixed-depth production is exact across irregular partitions', () {
      final state = eventState(
        now: start,
        rigs: [
          eventRig(0, RigTier.t1),
          eventRig(6, RigTier.t1),
          eventRig(10, RigTier.t1),
        ],
        mines: {0: history, 1: history, 6: history, 7: history},
      );
      final end = const Duration(seconds: 600);
      final direct = productionSimulation.accrue(state, instant(end));
      final items = productionSite(direct.state);

      expect(items.storedAmount, closeTo(300, 1e-9));
      expect(productionMine(direct.state, 0).remainingHp, 0);
      expect(productionMine(direct.state, 6).remainingHp, 0);
      expect(productionMine(direct.state, 10).remainingHp, 3600);
      expect(productionMine(direct.state, 10).everExhausted, isFalse);
      expect(direct.summary.produced[ResourceType.gold], closeTo(300, 1e-9));

      var split = state;
      for (final step in const [
        Duration(seconds: 45),
        Duration(seconds: 45),
        Duration(seconds: 10),
        Duration(seconds: 300),
        Duration(seconds: 200),
      ]) {
        split = productionSimulation
            .accrue(split, split.lastAccruedAtUtc.add(step))
            .state;
      }
      expect(productionSite(split), items);
      expect(split.toJson(), direct.state.toJson());
    });

    test('a fill and depletion land on the same production instant', () {
      final state = eventState(
        now: start,
        storedAmount: 892.5,
        rigs: [eventRig(0, RigTier.t1)],
      );

      final both = productionSimulation.accrue(
        state,
        instant(const Duration(seconds: 60)),
      );

      expect(productionSite(both.state).storedAmount, 900);
      expect(productionMine(both.state, 0).remainingHp, 0);
      expect(productionMine(both.state, 0).everExhausted, isTrue);
      expect(
        productionMine(both.state, 0).refillAtUtc,
        instant(const Duration(seconds: 60, hours: 2)),
      );
      expect(both.summary.fullSites, contains(MiningSiteId.landingBasin));
      expect(both.summary.produced[ResourceType.gold], closeTo(7.5, 1e-9));
    });

    test('projection matches the first real fill and never extrapolates', () {
      final fresh = eventState(now: start, rigs: [eventRig(0, RigTier.t1)]);
      expect(
        productionSimulation.projectTimeToFull(
          site: landing,
          progress: productionSite(fresh),
          technology: fresh.technology,
          anchorUtc: start,
        ),
        isNull,
        reason: 'a pocket dries long before straight-line fill',
      );

      final nearFull = eventState(
        now: start,
        storedAmount: 895,
        rigs: [eventRig(0, RigTier.t1)],
      );
      final projected = productionSimulation.projectTimeToFull(
        site: landing,
        progress: productionSite(nearFull),
        technology: nearFull.technology,
        anchorUtc: start,
      );
      expect(projected, const Duration(seconds: 40));
      final filled = productionSimulation.accrue(nearFull, instant(projected!));
      expect(productionSite(filled.state).storedAmount, 900);
      final justBefore = productionSimulation.accrue(
        nearFull,
        instant(projected - const Duration(microseconds: 1)),
      );
      expect(productionSite(justBefore.state).storedAmount, lessThan(900));

      final motherlode = eventState(
        now: start,
        rigs: [eventRig(13, RigTier.t1)],
        mines: openMotherlodeHistory(landing).asMap(),
        commissioned: true,
      );
      expect(
        productionSimulation.projectTimeToFull(
          site: landing,
          progress: productionSite(motherlode),
          technology: motherlode.technology,
          anchorUtc: start,
        ),
        const Duration(seconds: 7200),
      );
      final full = productionSimulation.accrue(
        motherlode,
        instant(const Duration(seconds: 7200)),
      );
      expect(productionSite(full.state).storedAmount, 3600);
      // Unlimited Motherlode production leaves mine 13 pristine.
      expect(productionMine(full.state, 13), const MineProgress());
    });
  });
}
