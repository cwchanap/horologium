import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/site_mining_layout.dart';

import '../support/mining_grid_fixtures.dart';

/// A full authored-length mine list with one entry replaced.
List<MineProgress> minesWith(MineProgress mine, {int index = 0}) => [
  for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
    i == index ? mine : const MineProgress(),
];

/// A full authored-length mine list with [indices] exhausted. A future refill
/// deadline keeps the historical exhaustion without drying the mine in state.
List<MineProgress> minesExhausted(Set<int> indices, {DateTime? deadline}) => [
  for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
    indices.contains(i)
        ? MineProgress(
            remainingHp: 0,
            refillAtUtc: deadline ?? DateTime.utc(2026, 8, 26, 14),
            everExhausted: true,
          )
        : const MineProgress(),
];

/// Four dock bays, mirroring the authored dock shape.
Map<DockBayId, RigTier?> bays({
  RigTier? b1,
  RigTier? b2,
  RigTier? b3,
  RigTier? b4,
}) => {DockBayId.b1: b1, DockBayId.b2: b2, DockBayId.b3: b3, DockBayId.b4: b4};

/// Docks for every planet with [bays] replacing [planet]'s four slots.
Map<MiningPlanetId, Map<DockBayId, RigTier?>> docksOn(
  MiningPlanetId planet,
  Map<DockBayId, RigTier?> bays,
) => {
  for (final id in MiningPlanetId.values)
    id: id == planet ? bays : {for (final bay in DockBayId.values) bay: null},
};

/// First perimeter cell of an authored site's opening deposit.
MiningGridCell firstCell(MiningSiteId id) {
  final content = MiningContentRegistry.stellarMining();
  final site = content.site(id);
  return site.perimeterCellsByDeposit[site.deposits.first]!.first;
}

SiteMiningLayout layoutFor(
  Set<int> exhaustedIndices, {
  MiningSiteStage stage = MiningSiteStage.built,
}) {
  final content = MiningContentRegistry.stellarMining();
  final site = content.site(MiningSiteId.landingBasin);
  return SiteMiningLayout.of(
    content: content,
    site: site,
    progress: SiteProgress(
      stage: stage,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
      mines: minesExhausted(exhaustedIndices),
    ),
  );
}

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
      stage: MiningSiteStage.built,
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

  test('site stage serializes and drives isBuilt', () {
    final prospect = SiteProgress(
      stage: MiningSiteStage.prospect,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
    );
    final surveyed = prospect.copyWith(stage: MiningSiteStage.surveyed);
    final built = prospect.copyWith(stage: MiningSiteStage.built);

    expect(prospect.toJson()['stage'], 'prospect');
    expect(prospect.isBuilt, isFalse);
    expect(surveyed.toJson()['stage'], 'surveyed');
    expect(surveyed.isBuilt, isFalse);
    expect(built.toJson()['stage'], 'built');
    expect(built.isBuilt, isTrue);
    expect(prospect == surveyed, isFalse);
    expect(surveyed == built, isFalse);
    expect(prospect.copyWith(), prospect);
    expect(prospect.hashCode, isNot(surveyed.hashCode));
  });

  test('fresh save builds only Landing Basin', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    for (final id in MiningSiteId.values) {
      expect(
        state.sites[id]!.stage,
        id == MiningSiteId.landingBasin
            ? MiningSiteStage.built
            : MiningSiteStage.prospect,
        reason: id.name,
      );
    }
  });

  test('site progress defaults to pristine mines and defends the list', () {
    final defaults = SiteProgress(
      stage: MiningSiteStage.built,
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
      stage: MiningSiteStage.built,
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
          stage: MiningSiteStage.built,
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
      stage: MiningSiteStage.built,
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
      stage: MiningSiteStage.built,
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
      stage: MiningSiteStage.built,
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
    expect(state.sites[MiningSiteId.landingBasin]!.isBuilt, isTrue);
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
      expect(progress.isBuilt, isFalse);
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
          stage: site == MiningSiteId.landingBasin
              ? MiningSiteStage.built
              : MiningSiteStage.prospect,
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
      stage: MiningSiteStage.prospect,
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
      stage: MiningSiteStage.built,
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
      stage: MiningSiteStage.built,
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

  test('stockpile defaults to shared all-zero maps', () {
    final now = DateTime.utc(2026, 8, 26, 12);
    final state = MiningSave.initial(nowUtc: now);
    final another = MiningSave.initial(nowUtc: now);

    expect(state.stock, {
      for (final resource in ResourceType.values) resource: 0,
    });
    expect(state.keep, <ResourceType, int?>{
      for (final resource in ResourceType.values) resource: 0,
    });
    expect(identical(state.stock, another.stock), isTrue);
    expect(identical(state.keep, another.keep), isTrue);
  });

  test('stock and keep participate in copyWith, JSON, equality and hash', () {
    final base = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    final stock = {
      for (final resource in ResourceType.values)
        resource: resource == ResourceType.gold ? 12 : 0,
    };
    final keep = <ResourceType, int?>{
      for (final resource in ResourceType.values)
        resource: switch (resource) {
          ResourceType.gold => 5,
          ResourceType.coal => null,
          _ => 0,
        },
    };
    final updated = base.copyWith(stock: stock, keep: keep);
    final same = base.copyWith(
      stock: Map<ResourceType, int>.from(stock),
      keep: Map<ResourceType, int?>.from(keep),
    );

    expect(updated.stock, stock);
    expect(updated.keep, keep);
    expect(updated.toJson()['stockpile'], {
      for (final resource in ResourceType.values)
        resource.name: {
          'held': resource == ResourceType.gold ? 12 : 0,
          'keep': switch (resource) {
            ResourceType.gold => 5,
            ResourceType.coal => null,
            _ => 0,
          },
        },
    });
    expect(updated, same);
    expect(updated.hashCode, same.hashCode);
    expect(updated, isNot(base));
    expect(updated, isNot(base.copyWith(stock: stock)));
    expect(updated, isNot(base.copyWith(keep: keep)));
    expect(
      updated,
      isNot(updated.copyWith(keep: {...keep, ResourceType.coal: 0})),
    );
  });

  test('stock and keep snapshot complete maps and reject gaps', () {
    final base = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    final stock = <ResourceType, int>{
      for (final resource in ResourceType.values) resource: 0,
    };
    final keep = <ResourceType, int?>{
      for (final resource in ResourceType.values) resource: 0,
    };
    final state = base.copyWith(stock: stock, keep: keep);

    stock[ResourceType.gold] = 9;
    keep[ResourceType.gold] = 7;
    expect(state.stock[ResourceType.gold], 0);
    expect(state.keep[ResourceType.gold], 0);
    expect(() => state.stock[ResourceType.gold] = 1, throwsUnsupportedError);
    expect(() => state.keep[ResourceType.gold] = 1, throwsUnsupportedError);

    final partialStock = Map<ResourceType, int>.from(stock)
      ..remove(ResourceType.gold);
    final partialKeep = Map<ResourceType, int?>.from(keep)
      ..remove(ResourceType.gold);
    expect(() => base.copyWith(stock: partialStock), throwsAssertionError);
    expect(() => base.copyWith(keep: partialKeep), throwsAssertionError);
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
            .copyWith(stage: MiningSiteStage.built, storedAmount: 0.375),
        MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
            .copyWith(stage: MiningSiteStage.built, storedAmount: 0.25),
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
            .copyWith(stage: MiningSiteStage.built, storedAmount: 10),
        MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
            .copyWith(stage: MiningSiteStage.built, storedAmount: 5.5),
        MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!
            .copyWith(stage: MiningSiteStage.built, storedAmount: 7.25),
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
            .copyWith(stage: MiningSiteStage.built, storedAmount: 0.375),
        MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!
            .copyWith(stage: MiningSiteStage.built, storedAmount: 0.25),
      },
    );

    int saleAcrossUnlocked(MiningSave save) => MiningPlanetId.values
        .where(save.unlockedPlanetIds.contains)
        .fold(0, (total, planet) => total + save.saleValue(content, planet));

    expect(state.storedCargoAcrossUnlockedPlanets(content), 0.625);
    expect(saleAcrossUnlocked(state), 2);
    expect(saleAcrossUnlocked(state.copyWith(relaunchCount: 2)), 6);
  });

  test('spawnTier reads T1 on fresh state for every planet', () {
    final content = MiningContentRegistry.stellarMining();
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    for (final planet in MiningPlanetId.values) {
      expect(state.spawnTier(content, planet), RigTier.t1, reason: planet.name);
    }
  });

  test('spawnTier ignores empty bays and every T1-T4 dock rig', () {
    final content = MiningContentRegistry.stellarMining();
    final now = DateTime.utc(2026, 8, 26, 12);
    final base = MiningSave.initial(nowUtc: now);
    final empty = base.copyWith(
      docks: docksOn(MiningPlanetId.homeworld, bays()),
    );
    expect(empty.spawnTier(content, MiningPlanetId.homeworld), RigTier.t1);
    for (final tier in const [RigTier.t1, RigTier.t2, RigTier.t3, RigTier.t4]) {
      final state = base.copyWith(
        docks: docksOn(MiningPlanetId.homeworld, bays(b1: tier)),
      );
      expect(
        state.spawnTier(content, MiningPlanetId.homeworld),
        RigTier.t1,
        reason: tier.name,
      );
    }
  });

  test('a docked T5 raises only that planet\'s default to T2', () {
    final content = MiningContentRegistry.stellarMining();
    final state = MiningSave.initial(
      nowUtc: DateTime.utc(2026, 8, 26, 12),
    ).copyWith(docks: docksOn(MiningPlanetId.homeworld, bays(b3: RigTier.t5)));

    expect(state.spawnTier(content, MiningPlanetId.homeworld), RigTier.t2);
    expect(state.spawnTier(content, MiningPlanetId.lunarFrontier), RigTier.t1);
  });

  test('a placed T5 on any authored site raises the default, even on a dry '
      'mine', () {
    final content = MiningContentRegistry.stellarMining();
    final base = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    const homeworldSites = [
      MiningSiteId.landingBasin,
      MiningSiteId.carbonRidge,
      MiningSiteId.graniteCrater,
    ];
    for (final id in homeworldSites) {
      final state = base.copyWith(
        docks: docksOn(MiningPlanetId.homeworld, bays()),
        sites: {
          ...base.sites,
          // Granite Crater requires Carbon Ridge unlocked; keep every
          // iteration a save the decoder would accept.
          if (id == MiningSiteId.graniteCrater)
            MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
                .copyWith(stage: MiningSiteStage.built),
          id: base.sites[id]!.copyWith(
            stage: MiningSiteStage.built,
            rigPlacements: [
              MiningRigPlacement(tier: RigTier.t5, cell: firstCell(id)),
            ],
          ),
        },
      );
      expect(
        state.spawnTier(content, MiningPlanetId.homeworld),
        RigTier.t2,
        reason: id.name,
      );
    }

    final dry = base.copyWith(
      docks: docksOn(MiningPlanetId.homeworld, bays()),
      sites: {
        ...base.sites,
        MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
            .copyWith(
              stage: MiningSiteStage.built,
              rigPlacements: [
                MiningRigPlacement(
                  tier: RigTier.t5,
                  cell: firstCell(MiningSiteId.landingBasin),
                ),
              ],
              mines: minesExhausted(const {0}),
            ),
      },
    );
    expect(dry.spawnTier(content, MiningPlanetId.homeworld), RigTier.t2);
  });

  test('a T5 confined to another planet leaves this planet at T1', () {
    final content = MiningContentRegistry.stellarMining();
    final base = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    final state = base.copyWith(
      unlockedPlanetIds: const {
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      },
      activePlanetId: MiningPlanetId.lunarFrontier,
      docks: docksOn(MiningPlanetId.lunarFrontier, bays(b1: RigTier.t5)),
      sites: {
        ...base.sites,
        MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!
            .copyWith(
              stage: MiningSiteStage.built,
              rigPlacements: [
                MiningRigPlacement(
                  tier: RigTier.t5,
                  cell: firstCell(MiningSiteId.frozenBasin),
                ),
              ],
            ),
      },
    );

    expect(state.spawnTier(content, MiningPlanetId.lunarFrontier), RigTier.t2);
    expect(state.spawnTier(content, MiningPlanetId.homeworld), RigTier.t1);
    expect(state.spawnTier(content, MiningPlanetId.marsFrontier), RigTier.t1);
  });

  test('layout opens bands only after two distinct exhausted mines', () {
    expect(layoutFor(const {}, stage: MiningSiteStage.prospect).openBands, 0);
    expect(layoutFor(const {}).openBands, 1);
    // Repeated history on one pocket is still one distinct mine.
    expect(layoutFor(const {0}).openBands, 1);
    expect(layoutFor(const {0, 1}).openBands, 2);
    expect(layoutFor(const {0, 1, 2}).openBands, 2);
    // A band cannot open before its preceding band.
    expect(layoutFor(const {6, 7}).openBands, 1);
    expect(layoutFor(const {0, 1, 6}).openBands, 2);
    expect(layoutFor(const {0, 1, 6, 7}).openBands, 3);
    expect(layoutFor(const {0, 1, 6, 7, 10}).openBands, 3);
    expect(layoutFor(const {0, 1, 6, 7, 10, 11}).openBands, 4);
    expect(
      layoutFor(const {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12}).openBands,
      4,
    );
  });

  test('depth-only derivation matches the full layout without placements', () {
    final content = MiningContentRegistry.stellarMining();
    final site = content.site(MiningSiteId.landingBasin);
    for (final exhausted in const [
      <int>{},
      {0, 1},
      {0, 1, 6, 7},
      {0, 1, 6, 7, 10, 11},
    ]) {
      final progress = SiteProgress(
        stage: MiningSiteStage.built,
        commissioned: false,
        storedAmount: 0,
        rigPlacements: const [],
        mines: minesExhausted(exhausted),
      );
      expect(
        SiteMiningLayout.openBandsOf(site: site, progress: progress),
        SiteMiningLayout.of(
          content: content,
          site: site,
          progress: progress,
        ).openBands,
        reason: '$exhausted',
      );
    }
  });

  test('layout counts actual exhaustion per band and never relocks', () {
    final layout = layoutFor(const {0, 1, 2, 6});
    expect(layout.exhaustedCounts, {
      MiningBand.pockets: 3,
      MiningBand.seams: 1,
      MiningBand.lodes: 0,
      MiningBand.motherlode: 0,
    });
    expect(layout.openBands, 2);

    // Refilling clears HP and the deadline but keeps the distinct history.
    final content = MiningContentRegistry.stellarMining();
    final site = content.site(MiningSiteId.landingBasin);
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
      mines: [
        for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
          i < 2
              ? const MineProgress(everExhausted: true)
              : const MineProgress(),
      ],
    );
    final historyOnly = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    expect(historyOnly.openBands, 2);
    expect(historyOnly.remainingHp[0], content.maxMineHp(site.id, 0));
  });

  test('band lock copy names the preceding band and clamps progress', () {
    final locked = layoutFor(const {}, stage: MiningSiteStage.prospect);
    for (final band in MiningBand.values) {
      expect(locked.bandLockMessage(band), 'Build this site first.');
    }

    final onePocket = layoutFor(const {0});
    expect(
      onePocket.bandLockMessage(MiningBand.pockets),
      'Build this site first.',
    );
    expect(
      onePocket.bandLockMessage(MiningBand.seams),
      'Exhaust 2 pockets to dig deeper · 1/2',
    );
    expect(
      layoutFor(const {0, 1, 2}).bandLockMessage(MiningBand.seams),
      'Exhaust 2 pockets to dig deeper · 2/2',
    );
    expect(
      layoutFor(const {0, 1, 6, 7}).bandLockMessage(MiningBand.lodes),
      'Exhaust 2 seams to dig deeper · 2/2',
    );
    expect(
      layoutFor(const {0, 1}).bandLockMessage(MiningBand.lodes),
      'Exhaust 2 seams to dig deeper · 0/2',
    );
    expect(
      layoutFor(const {0}).bandLockMessage(MiningBand.lodes),
      'Exhaust 2 pockets to dig deeper · 1/2',
    );
    expect(
      layoutFor(const {0, 1}).bandLockMessage(MiningBand.motherlode),
      'Exhaust 2 seams to dig deeper · 0/2',
    );
    expect(
      layoutFor(const {0, 1, 6, 7, 10}).bandLockMessage(MiningBand.motherlode),
      'Exhaust 2 lodes to dig deeper · 1/2',
    );
  });

  test('layout resolves rig contributions by unique deposit size', () {
    final content = MiningContentRegistry.stellarMining();
    final site = content.site(MiningSiteId.landingBasin);
    final pocket = site.deposits[0];
    final seam = site.deposits[6];
    final lode = site.deposits[10];
    final motherlode = site.deposits[13];
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: SiteProgress(
        stage: MiningSiteStage.built,
        commissioned: true,
        storedAmount: 0,
        mines: openMotherlodeHistory(site),
        rigPlacements: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: site.perimeterCellsByDeposit[pocket]!.first,
          ),
          MiningRigPlacement(
            tier: RigTier.t2,
            cell: site.perimeterCellsByDeposit[seam]!.first,
          ),
          MiningRigPlacement(
            tier: RigTier.t3,
            cell: site.perimeterCellsByDeposit[lode]!.first,
          ),
          MiningRigPlacement(
            tier: RigTier.t4,
            cell: site.perimeterCellsByDeposit[motherlode]!.first,
          ),
        ],
      ),
    );

    expect(layout.openBands, 4);
    expect(layout.rigContributions, const [
      (tier: RigTier.t1, depositSize: 1),
      (tier: RigTier.t2, depositSize: 2),
      (tier: RigTier.t3, depositSize: 3),
      (tier: RigTier.t4, depositSize: 4),
    ]);
  });

  test('dry pockets still count for capacity but not nominal rate', () {
    final content = MiningContentRegistry.stellarMining();
    final site = content.site(MiningSiteId.landingBasin);
    final dryCell = site.perimeterCellsByDeposit[site.deposits[0]]!.first;
    final liveCell = site.perimeterCellsByDeposit[site.deposits[1]]!.first;
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: true,
      storedAmount: 0,
      rigPlacements: [
        MiningRigPlacement(tier: RigTier.t1, cell: dryCell),
        MiningRigPlacement(tier: RigTier.t1, cell: liveCell),
      ],
      mines: minesExhausted(const {0}),
    );
    final metrics = SiteMetrics.of(
      content: content,
      site: site,
      progress: progress,
      technology: const TechnologyLevels(),
    );

    expect(metrics.capacity, 1800);
    expect(metrics.rate, 0.125);
    expect(metrics.dryMineCount, 1);
    expect(metrics.idleRigCount, 1);

    final full = SiteMetrics.of(
      content: content,
      site: site,
      progress: progress.copyWith(storedAmount: 1800),
      technology: const TechnologyLevels(),
    );
    expect(full.rate, 0.125, reason: 'full storage keeps nominal rate');
  });

  test('dry mines remain legal placement targets in an open band', () {
    final content = MiningContentRegistry.stellarMining();
    final site = content.site(MiningSiteId.landingBasin);
    final progress = SiteProgress(
      stage: MiningSiteStage.built,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
      // Pockets open the seams; seam 6 is itself a dry target.
      mines: minesExhausted(const {0, 1, 6}),
    );
    final layout = SiteMiningLayout.of(
      content: content,
      site: site,
      progress: progress,
    );
    final drySeam = site.deposits[6];
    final seamCell = site.perimeterCellsByDeposit[drySeam]!.first;

    expect(layout.openBands, 2);
    expect(
      layout.isDry(site.deposits.indexOf(drySeam)),
      isTrue,
      reason: 'the placement target itself must be dry',
    );
    expect(
      evaluateMiningPlacement(
        gridWidth: site.gridWidth,
        gridHeight: site.gridHeight,
        deposits: site.deposits,
        occupiedRigCells: const [],
        candidate: seamCell,
        openBands: layout.openBands,
        maxRigCount: MiningContentRegistry.maxDeployedRigsPerSite,
      ).isAllowed,
      isTrue,
    );
  });

  test(
    'surveyed planets default empty and round-trip through state copies',
    () {
      final base = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
      expect(base.surveyedPlanetIds, isEmpty);

      final surveyed = base.copyWith(
        surveyedPlanetIds: {MiningPlanetId.lunarFrontier},
      );
      expect(surveyed.surveyedPlanetIds, {MiningPlanetId.lunarFrontier});
      expect(surveyed.toJson()['surveyedPlanetIds'], ['lunarFrontier']);
      expect(surveyed, isNot(base));
      expect(
        surveyed,
        base.copyWith(surveyedPlanetIds: {MiningPlanetId.lunarFrontier}),
      );
      expect(
        surveyed.hashCode,
        base
            .copyWith(surveyedPlanetIds: {MiningPlanetId.lunarFrontier})
            .hashCode,
      );
      expect(
        surveyed,
        isNot(base.copyWith(surveyedPlanetIds: {MiningPlanetId.marsFrontier})),
      );
      expect(
        () => surveyed.surveyedPlanetIds.add(MiningPlanetId.marsFrontier),
        throwsUnsupportedError,
      );
    },
  );

  test('planetBodyState derives reached, surveyed, detected and unknown', () {
    final content = MiningContentRegistry.stellarMining();
    const homeworld = {MiningPlanetId.homeworld};
    const noSurvey = <MiningPlanetId>{};

    final fresh = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));
    expect(
      [
        for (final id in MiningPlanetId.values)
          planetBodyState(
            content,
            fresh.unlockedPlanetIds,
            fresh.surveyedPlanetIds,
            id,
          ),
      ],
      [
        PlanetBodyState.reached,
        PlanetBodyState.detected,
        PlanetBodyState.unknown,
        PlanetBodyState.unknown,
        PlanetBodyState.unknown,
      ],
    );

    const lunarSurveyed = {MiningPlanetId.lunarFrontier};
    expect(
      planetBodyState(
        content,
        homeworld,
        lunarSurveyed,
        MiningPlanetId.lunarFrontier,
      ),
      PlanetBodyState.surveyed,
    );
    expect(
      planetBodyState(
        content,
        homeworld,
        lunarSurveyed,
        MiningPlanetId.marsFrontier,
      ),
      PlanetBodyState.unknown,
      reason: 'a surveyed body is not held, so it reveals no neighbour',
    );

    const lunarReached = {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    };
    expect(
      [
        for (final id in MiningPlanetId.values)
          planetBodyState(content, lunarReached, noSurvey, id),
      ],
      [
        PlanetBodyState.reached,
        PlanetBodyState.reached,
        PlanetBodyState.detected,
        PlanetBodyState.unknown,
        PlanetBodyState.unknown,
      ],
    );

    final allHeld = MiningPlanetId.values.toSet();
    expect(
      [
        for (final id in MiningPlanetId.values)
          planetBodyState(content, allHeld, noSurvey, id),
      ],
      [for (final _ in MiningPlanetId.values) PlanetBodyState.reached],
    );
    expect(
      planetBodyState(content, homeworld, const {
        MiningPlanetId.homeworld,
      }, MiningPlanetId.homeworld),
      PlanetBodyState.reached,
      reason: 'reached wins over surveyed',
    );
  });

  test('save JSON uses flat sites and enum-keyed docks', () {
    final state = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26, 12));

    expect(state.toJson().keys.toSet(), {
      'cash',
      'lastAccruedAtUtc',
      'technology',
      'unlockedPlanetIds',
      'surveyedPlanetIds',
      'activePlanetId',
      'docks',
      'sites',
      'relaunchCount',
      'stockpile',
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
