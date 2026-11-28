import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';

/// A full authored-length mine list with one entry replaced.
List<MineProgress> minesWith(MineProgress mine, {int index = 0}) => [
  for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
    i == index ? mine : const MineProgress(),
];

void main() {
  test('technology levels access and replace one exhaustive track', () {
    const levels = TechnologyLevels(extraction: 1, logistics: 2, surveying: 3);

    expect(levels.levelFor(TechnologyTrack.extraction), 1);
    expect(levels.levelFor(TechnologyTrack.logistics), 2);
    expect(levels.levelFor(TechnologyTrack.surveying), 3);
    expect(
      levels.withLevel(TechnologyTrack.extraction, 4),
      const TechnologyLevels(extraction: 4, logistics: 2, surveying: 3),
    );
  });

  test('rig placement has value equality', () {
    expect(
      const MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(3, 2)),
      const MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(3, 2)),
    );
  });

  test('mine progress has exact JSON, equality and nullable copyWith', () {
    final deadline = DateTime.utc(2026, 11, 26, 20);
    const partial = MineProgress(remainingHp: 42.5, everExhausted: true);
    final dry = MineProgress(
      remainingHp: 0,
      refillAtUtc: deadline,
      everExhausted: true,
    );

    expect(partial.toJson(), {
      'remainingHp': 42.5,
      'refillAtUtc': null,
      'everExhausted': true,
    });
    expect(dry.toJson(), {
      'remainingHp': 0.0,
      'refillAtUtc': '2026-11-26T20:00:00.000Z',
      'everExhausted': true,
    });
    expect(const MineProgress(remainingHp: 42.5, everExhausted: true), partial);
    expect(
      const MineProgress(remainingHp: 42.5, everExhausted: true).hashCode,
      partial.hashCode,
    );
    expect(partial, isNot(dry));
    expect(
      dry.copyWith(remainingHp: null, refillAtUtc: null),
      const MineProgress(everExhausted: true),
    );
    expect(partial.copyWith(everExhausted: false).everExhausted, isFalse);
    expect(partial.copyWith(remainingHp: 3).remainingHp, 3.0);
  });

  test('pristine mines are full-or-unlimited with no history', () {
    expect(const MineProgress().isPristine, isTrue);
    expect(const MineProgress(remainingHp: 1).isPristine, isFalse);
    expect(
      MineProgress(
        refillAtUtc: DateTime.utc(2026),
        everExhausted: true,
      ).isPristine,
      isFalse,
    );
    expect(const MineProgress(everExhausted: true).isPristine, isFalse);
  });

  test('the shared pristine list matches the authored deposit count', () {
    expect(
      MineProgress.pristineList,
      hasLength(MiningContentRegistry.minesPerSite),
    );
    expect(MineProgress.pristineList.every((mine) => mine.isPristine), isTrue);
    expect(
      () => MineProgress.pristineList.add(const MineProgress()),
      throwsUnsupportedError,
    );
  });

  test('site progress serializes and protects rig placements', () {
    const placement = MiningRigPlacement(
      tier: RigTier.t2,
      cell: MiningGridCell(3, 2),
    );
    final progress = SiteProgress(
      unlocked: true,
      commissioned: true,
      storedAmount: 12.5,
      rigPlacements: const [placement],
    );

    expect(progress.toJson()['rigPlacements'], [
      {'tier': 't2', 'x': 3, 'y': 2},
    ]);

    final copy = progress.copyWith();
    expect(copy, progress);
    expect(
      () => copy.rigPlacements.add(
        const MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(16, 2)),
      ),
      throwsUnsupportedError,
    );
  });

  test('site progress defaults to pristine mines and defends the list', () {
    final defaults = SiteProgress(
      unlocked: true,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
    );
    expect(identical(defaults.mines, MineProgress.pristineList), isTrue);
    expect(defaults.toJson()['mines'], [
      for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
        {'remainingHp': null, 'refillAtUtc': null, 'everExhausted': false},
    ]);

    final deadline = DateTime.utc(2026, 11, 26, 20);
    final source = [...MineProgress.pristineList];
    source[0] = const MineProgress(remainingHp: 12.5);
    source[1] = MineProgress(
      remainingHp: 0,
      refillAtUtc: deadline,
      everExhausted: true,
    );
    source[2] = const MineProgress(remainingHp: 0.5, everExhausted: true);
    final progress = SiteProgress(
      unlocked: true,
      commissioned: true,
      storedAmount: 4,
      rigPlacements: const [],
      mines: source,
    );
    source[0] = const MineProgress(remainingHp: 99);

    expect(identical(progress.mines, source), isFalse);
    expect(progress.mines[0], const MineProgress(remainingHp: 12.5));
    expect(progress.mines[1].refillAtUtc, deadline);
    expect(progress.mines[1].everExhausted, isTrue);
    expect(
      progress.mines[2],
      const MineProgress(remainingHp: 0.5, everExhausted: true),
    );
    expect(
      () => progress.mines.add(const MineProgress()),
      throwsUnsupportedError,
    );
    expect(identical(progress.copyWith().mines, progress.mines), isTrue);
    final replacement = minesWith(const MineProgress(everExhausted: true));
    expect(progress.copyWith(mines: replacement).mines, replacement);
    expect(
      identical(progress.copyWith(mines: replacement).mines, replacement),
      isFalse,
    );
    final jsonMines = progress.toJson()['mines']! as List<Object?>;
    expect(jsonMines, hasLength(MiningContentRegistry.minesPerSite));
    expect(jsonMines.take(3), [
      {'remainingHp': 12.5, 'refillAtUtc': null, 'everExhausted': false},
      {
        'remainingHp': 0.0,
        'refillAtUtc': '2026-11-26T20:00:00.000Z',
        'everExhausted': true,
      },
      {'remainingHp': 0.5, 'refillAtUtc': null, 'everExhausted': true},
    ]);
  });

  test('site progress requires the authored mine count', () {
    final other = MiningContentRegistry.minesPerSite;
    for (final length in [0, 1, other - 1, other + 1]) {
      expect(
        () => SiteProgress(
          unlocked: true,
          commissioned: false,
          storedAmount: 0,
          rigPlacements: const [],
          mines: List<MineProgress>.filled(length, const MineProgress()),
        ),
        throwsArgumentError,
        reason: 'length $length',
      );
    }
    final progress = SiteProgress(
      unlocked: true,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
    );
    expect(
      () => progress.copyWith(
        mines: List<MineProgress>.filled(1, const MineProgress()),
      ),
      throwsArgumentError,
    );
  });

  test('pristine and unchanged mine lists stay identical through copies', () {
    final now = DateTime.utc(2026, 8, 26, 12);
    final initial = MiningSave.initial(nowUtc: now);
    for (final progress in initial.sites.values) {
      expect(identical(progress.mines, MineProgress.pristineList), isTrue);
    }

    final landing = initial.sites[MiningSiteId.landingBasin]!;
    expect(
      identical(landing.copyWith().mines, MineProgress.pristineList),
      isTrue,
    );
    expect(
      identical(
        initial.copyWith().sites[MiningSiteId.landingBasin]!.mines,
        MineProgress.pristineList,
      ),
      isTrue,
    );

    final custom = SiteProgress(
      unlocked: true,
      commissioned: true,
      storedAmount: 0,
      rigPlacements: const [],
      mines: minesWith(const MineProgress(remainingHp: 7)),
    );
    final state = initial.copyWith(
      sites: {...initial.sites, MiningSiteId.landingBasin: custom},
    );
    expect(
      identical(state.sites[MiningSiteId.landingBasin]!.mines, custom.mines),
      isTrue,
    );
    expect(
      identical(
        state.copyWith().sites[MiningSiteId.landingBasin]!.mines,
        custom.mines,
      ),
      isTrue,
    );
  });

  test('mine progress participates in site and save equality', () {
    final now = DateTime.utc(2026, 8, 26, 12);
    final base = MiningSave.initial(nowUtc: now);
    final partial = SiteProgress(
      unlocked: true,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
      mines: minesWith(const MineProgress(remainingHp: 7)),
    );
    final state = base.copyWith(
      sites: {...base.sites, MiningSiteId.landingBasin: partial},
    );
    final reloaded = state.copyWith();

    expect(reloaded, state);
    expect(reloaded.hashCode, state.hashCode);
    expect(
      reloaded.sites[MiningSiteId.landingBasin]!.mines.first.remainingHp,
      7,
    );
    expect(
      state,
      isNot(
        base.copyWith(
          sites: {
            ...base.sites,
            MiningSiteId.landingBasin: partial.copyWith(
              mines: minesWith(const MineProgress(remainingHp: 8)),
            ),
          },
        ),
      ),
    );
  });

  test('fresh state seeds only Homeworld and two T1 rigs', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));

    expect(state.cash, 100);
    expect(state.unlockedPlanetIds, {MiningPlanetId.homeworld});
    expect(state.activePlanetId, MiningPlanetId.homeworld);
    expect(state.docks[MiningPlanetId.homeworld], {
      DockBayId.b1: RigTier.t1,
      DockBayId.b2: RigTier.t1,
      DockBayId.b3: null,
      DockBayId.b4: null,
    });
    expect(state.sites[MiningSiteId.landingBasin]!.unlocked, isTrue);
    expect(state.sites[MiningSiteId.landingBasin]!.commissioned, isFalse);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
    for (final planet in [
      MiningPlanetId.ceresFrontier,
      MiningPlanetId.ioFrontier,
    ]) {
      expect(state.docks[planet]!.values, everyElement(isNull));
    }
  });

  test('fresh state has exact bay keys on every planet and empty sites', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));

    expect(state.docks, hasLength(5));
    expect(state.docks.keys.toSet(), MiningPlanetId.values.toSet());
    for (final bays in state.docks.values) {
      expect(bays.keys.toSet(), DockBayId.values.toSet());
    }
    expect(state.sites, hasLength(15));
    expect(state.sites.keys.toSet(), MiningSiteId.values.toSet());
    for (final progress in state.sites.values) {
      expect(progress.rigPlacements, isEmpty);
      expect(progress.mines, MineProgress.pristineList);
    }

    for (final id in [
      MiningSiteId.frozenBasin,
      MiningSiteId.titaniumHighlands,
      MiningSiteId.heliumMare,
      MiningSiteId.ochreBasin,
      MiningSiteId.silicaDunes,
      MiningSiteId.cobaltChasm,
      MiningSiteId.nickelShoals,
      MiningSiteId.platinumRift,
      MiningSiteId.iridiumSpire,
      MiningSiteId.sulfurFlats,
      MiningSiteId.cinnabarVents,
      MiningSiteId.osmiumCaldera,
    ]) {
      final progress = state.sites[id]!;
      expect(progress.unlocked, isFalse);
      expect(progress.commissioned, isFalse);
      expect(progress.storedAmount, 0);
      expect(progress.rigPlacements, isEmpty);
    }
  });

  test('state constructor and copyWith defensively copy nested maps', () {
    final docks = <MiningPlanetId, Map<DockBayId, RigTier?>>{
      for (final planet in MiningPlanetId.values)
        planet: <DockBayId, RigTier?>{
          for (final bay in DockBayId.values) bay: null,
        },
    };
    final placements = <MiningRigPlacement>[];
    final mineValues = minesWith(const MineProgress(remainingHp: 5));
    final sites = <MiningSiteId, SiteProgress>{
      for (final site in MiningSiteId.values)
        site: SiteProgress(
          unlocked: site == MiningSiteId.landingBasin,
          commissioned: false,
          storedAmount: 0,
          rigPlacements: placements,
          mines: site == MiningSiteId.landingBasin ? mineValues : null,
        ),
    };
    final state = MiningSave(
      cash: 100,
      lastAccruedAtUtc: DateTime.utc(2026, 8, 26, 12),
      technology: const TechnologyLevels(),
      unlockedPlanetIds: const {MiningPlanetId.homeworld},
      activePlanetId: MiningPlanetId.homeworld,
      docks: docks,
      sites: sites,
      relaunchCount: 0,
    );

    docks[MiningPlanetId.homeworld]![DockBayId.b1] = RigTier.t5;
    placements.add(
      const MiningRigPlacement(tier: RigTier.t5, cell: MiningGridCell(0, 0)),
    );
    mineValues[0] = const MineProgress(remainingHp: 99);
    sites[MiningSiteId.landingBasin] = SiteProgress(
      unlocked: false,
      commissioned: false,
      storedAmount: 20,
      rigPlacements: const [],
    );

    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(state.sites[MiningSiteId.landingBasin]!.mines.first.remainingHp, 5);

    final copiedDocks = {
      for (final entry in state.docks.entries)
        entry.key: Map<DockBayId, RigTier?>.from(entry.value),
    };
    final copiedSites = Map<MiningSiteId, SiteProgress>.from(state.sites);
    final copy = state.copyWith(docks: copiedDocks, sites: copiedSites);
    copiedDocks[MiningPlanetId.homeworld]![DockBayId.b1] = RigTier.t4;
    copiedSites[MiningSiteId.landingBasin] = SiteProgress(
      unlocked: true,
      commissioned: true,
      storedAmount: 40,
      rigPlacements: const [],
    );

    expect(copy.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(copy.sites[MiningSiteId.landingBasin]!.commissioned, isFalse);
    expect(copy.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
  });

  test('nested state maps are immutable snapshots', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));

    expect(
      () => state.docks[MiningPlanetId.homeworld]![DockBayId.b1] = null,
      throwsUnsupportedError,
    );
    expect(
      () => state.sites[MiningSiteId.landingBasin]!.rigPlacements.add(
        const MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(3, 2)),
      ),
      throwsUnsupportedError,
    );
    expect(
      () => state.sites[MiningSiteId.landingBasin]!.mines.add(
        const MineProgress(),
      ),
      throwsUnsupportedError,
    );
  });

  test('SiteProgress copyWith snapshots its placement list', () {
    final placements = <MiningRigPlacement>[];
    final progress = SiteProgress(
      unlocked: true,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: placements,
    );
    final copy = progress.copyWith();

    placements.add(
      const MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(3, 2)),
    );

    expect(copy.rigPlacements, isEmpty);
  });

  test('fresh state starts at relaunchCount 0', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));

    expect(state.relaunchCount, 0);
  });

  test('relaunchCount participates in copyWith, JSON, and equality', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    final relaunched = state.copyWith(relaunchCount: 2);

    expect(relaunched.relaunchCount, 2);
    expect(relaunched.toJson()['relaunchCount'], 2);
    expect(relaunched, state.copyWith(relaunchCount: 2));
    expect(relaunched, isNot(state));
    expect(
      state,
      isNot(
        MiningSave.initial(
          nowUtc: DateTime.utc(2026, 8, 26, 12),
          relaunchCount: 2,
        ),
      ),
    );
    expect(
      MiningSave.initial(
        nowUtc: DateTime.utc(2026, 8, 26, 12),
        relaunchCount: 2,
      ),
      relaunched,
    );
  });

  test('saleValue sums unrounded site values then floors once', () {
    final content = MiningContentRegistry.stellarMining();
    final now = DateTime.utc(2026, 8, 26, 12);
    final base = MiningSave.initial(nowUtc: now);
    // Landing Basin sells at 4/unit, Carbon Ridge at 3/unit. Fractional
    // cargo keeps both per-site values unrounded: 0.375*4 = 1.5 and
    // 0.25*3 = 0.75, whose sum floors to 2 — not the 1 that flooring each
    // site first would give.
    final state = base.copyWith(
      sites: {
        ...base.sites,
        MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
            .copyWith(unlocked: true, storedAmount: 0.375),
        MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
            .copyWith(unlocked: true, storedAmount: 0.25),
      },
    );

    expect(state.saleValue(content, MiningPlanetId.homeworld), 2);
    expect(
      state
          .copyWith(relaunchCount: 2)
          .saleValue(content, MiningPlanetId.homeworld),
      4,
    );
  });

  test('storedCargo sums one planet\'s authored site amounts', () {
    final content = MiningContentRegistry.stellarMining();
    final now = DateTime.utc(2026, 8, 26, 12);
    final base = MiningSave.initial(nowUtc: now);
    final state = base.copyWith(
      unlockedPlanetIds: const {
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      },
      activePlanetId: MiningPlanetId.lunarFrontier,
      sites: {
        ...base.sites,
        MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
            .copyWith(unlocked: true, storedAmount: 10),
        MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
            .copyWith(unlocked: true, storedAmount: 5.5),
        MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!
            .copyWith(unlocked: true, storedAmount: 7.25),
      },
    );

    expect(state.storedCargo(content, MiningPlanetId.homeworld), 15.5);
    expect(state.storedCargo(content, MiningPlanetId.lunarFrontier), 7.25);
    expect(state.storedCargo(content, MiningPlanetId.marsFrontier), 0);
  });

  test('across-unlocked totals floor each planet separately and multiply', () {
    final content = MiningContentRegistry.stellarMining();
    final now = DateTime.utc(2026, 8, 26, 12);
    final base = MiningSave.initial(nowUtc: now);
    final state = base.copyWith(
      unlockedPlanetIds: const {
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      },
      sites: {
        ...base.sites,
        MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
            .copyWith(unlocked: true, storedAmount: 0.375),
        MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!
            .copyWith(unlocked: true, storedAmount: 0.25),
      },
    );

    expect(state.storedCargoAcrossUnlockedPlanets(content), 0.625);
    expect(state.saleValueAcrossUnlockedPlanets(content), 2);
    expect(
      state.copyWith(relaunchCount: 2).saleValueAcrossUnlockedPlanets(content),
      6,
    );
  });

  test('save JSON uses flat sites and enum-keyed docks', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));

    expect(state.toJson().keys.toSet(), {
      'cash',
      'lastAccruedAtUtc',
      'technology',
      'unlockedPlanetIds',
      'activePlanetId',
      'docks',
      'sites',
      'relaunchCount',
    });
    expect(state.toJson()['relaunchCount'], 0);
    expect(
      (state.toJson()['docks'] as Map<String, Object?>).keys,
      MiningPlanetId.values.map((id) => id.name),
    );
    expect(
      ((state.toJson()['docks'] as Map<String, Object?>)['homeworld']
              as Map<String, Object?>)
          .keys,
      DockBayId.values.map((id) => id.name),
    );
  });
}
