import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_controller.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_mining_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../support/mining_content_fixtures.dart';
import '../support/mining_grid_fixtures.dart';
import '../support/rejecting_shared_preferences_store.dart';

final _content = MiningContentRegistry.stellarMining();
final _landingSite = _content.site(MiningSiteId.landingBasin);

/// Cached perimeter cells of the first Landing Basin pocket. Multi-robot:
/// several rigs may share one resource.
final _firstResourceCells = _landingSite
    .perimeterCellsByDeposit[_landingSite.deposits.first]!
    .toList();

/// A first-seam perimeter cell: legal only after two pockets have been
/// exhausted.
final _lockedCell = _landingSite
    .perimeterCellsByDeposit[_landingSite.deposits.firstWhere(
      (deposit) =>
          deposit.size == 2 &&
          _landingSite.perimeterCellsByDeposit[deposit]!.isNotEmpty,
    )]!
    .first;

class TestClock {
  TestClock(this.now);
  DateTime now;
  DateTime call() => now;
}

class DelayedMiningSaveRepository extends MiningSaveRepository {
  final saveStarted = Completer<void>();
  final allowFirstSave = Completer<void>();
  var saveCount = 0;

  @override
  Future<void> save(MiningSave state) async {
    saveCount++;
    if (saveCount == 1) {
      if (!saveStarted.isCompleted) saveStarted.complete();
      await allowFirstSave.future;
    }
    await super.save(state);
  }
}

class ThrowingFirstSaveRepository extends MiningSaveRepository {
  final secondSaveStarted = Completer<void>();
  final allowSecondSave = Completer<void>();
  var saveCount = 0;

  @override
  Future<void> save(MiningSave state) async {
    saveCount++;
    if (saveCount == 1) throw StateError('disk full');
    if (saveCount == 2) {
      secondSaveStarted.complete();
      await allowSecondSave.future;
    }
    await super.save(state);
  }
}

class AlwaysFailingSaveRepository extends MiningSaveRepository {
  AlwaysFailingSaveRepository({MiningContentRegistry? content})
    : super(content: content ?? MiningContentRegistry.stellarMining());

  var saveCount = 0;

  @override
  Future<void> save(MiningSave state) async {
    saveCount++;
    throw StateError('Mining save was rejected by SharedPreferences.');
  }
}

class CountingMiningSaveRepository extends MiningSaveRepository {
  var saveCount = 0;

  @override
  Future<void> save(MiningSave state) async {
    saveCount++;
    await super.save(state);
  }
}

class FixedLoadMiningSaveRepository extends MiningSaveRepository {
  FixedLoadMiningSaveRepository(this.state);

  final MiningSave state;
  var saveCount = 0;

  @override
  Future<MiningLoadResult> load({required DateTime nowUtc}) async =>
      MiningLoadResult(
        state: state,
        recoveredFromInvalidSave: false,
        wasMissing: false,
      );

  @override
  Future<void> save(MiningSave state) async {
    saveCount++;
  }
}

Map<DockBayId, RigTier?> dock({
  RigTier? b1,
  RigTier? b2,
  RigTier? b3,
  RigTier? b4,
}) => {DockBayId.b1: b1, DockBayId.b2: b2, DockBayId.b3: b3, DockBayId.b4: b4};

// Homeworld first-pocket and second-pocket perimeter cells, derived from the
// cached per-deposit perimeters, not literals — the authored layout owns
// geometry and each one-cell pocket caps at one rig.
final n1Cell = _firstResourceCells[0];
final n2Cell =
    _landingSite.perimeterCellsByDeposit[_landingSite.deposits[1]]!.first;
// Unlimited in finiteMineContent, so it keeps producing beside finite mines.
final n3Cell =
    _landingSite.perimeterCellsByDeposit[_landingSite.deposits[3]]!.first;
// First-deposit deploy cells for sites outside Homeworld, likewise derived
// from each site's cached first-resource perimeter.
MiningGridCell firstPerimeterCell(MiningSiteId id) => _content
    .site(id)
    .perimeterCellsByDeposit[_content.site(id).deposits.first]!
    .first;
final frozenCell = firstPerimeterCell(MiningSiteId.frozenBasin);
final carbonCell = firstPerimeterCell(MiningSiteId.carbonRidge);
final graniteCell = firstPerimeterCell(MiningSiteId.graniteCrater);
final cobaltCell = firstPerimeterCell(MiningSiteId.cobaltChasm);
final iridiumCell = firstPerimeterCell(MiningSiteId.iridiumSpire);
final osmiumCell = firstPerimeterCell(MiningSiteId.osmiumCaldera);

List<MiningRigPlacement> siteRig(MiningGridCell cell, RigTier tier) => [
  MiningRigPlacement(tier: tier, cell: cell),
];

List<MiningRigPlacement> placements({RigTier? n1, RigTier? n2}) => [
  if (n1 != null) MiningRigPlacement(tier: n1, cell: n1Cell),
  if (n2 != null) MiningRigPlacement(tier: n2, cell: n2Cell),
];

/// Refilled history for the two authored mines in each band below the
/// Motherlode: the minimum legal state for a commissioned site.
List<MineProgress> commissionedMines() => openMotherlodeHistory(_landingSite);

/// A full authored-length mine list with [indices] dry: zero HP, a future
/// refill deadline and exhaustion history.
List<MineProgress> dryPockets(Set<int> indices) => [
  for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
    indices.contains(i)
        ? MineProgress(
            remainingHp: 0,
            refillAtUtc: DateTime.utc(2026, 8, 18, 14),
            everExhausted: true,
          )
        : const MineProgress(),
];

/// First perimeter cell of a site's authored Motherlode, legal only once
/// every preceding band has two distinct exhausted mines.
MiningGridCell motherlodeCell(MiningSiteId id) {
  final site = _content.site(id);
  return site.perimeterCellsByDeposit[site.deposits.last]!.first;
}

SiteProgress site({
  MiningSiteStage stage = MiningSiteStage.prospect,
  bool commissioned = false,
  double storedAmount = 0,
  List<MiningRigPlacement> rigs = const [],
  List<MineProgress>? mines,
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: storedAmount,
  rigPlacements: rigs,
  mines: mines ?? (commissioned ? commissionedMines() : null),
);

MiningSave seededSave(
  DateTime now, {
  int cash = 100,
  Map<MiningPlanetId, Map<DockBayId, RigTier?>>? docks,
  Map<MiningSiteId, SiteProgress>? sites,
  TechnologyLevels technology = const TechnologyLevels(),
  Set<MiningPlanetId> unlockedPlanets = const {MiningPlanetId.homeworld},
  Set<MiningPlanetId> surveyedPlanets = const {},
  MiningPlanetId activePlanet = MiningPlanetId.homeworld,
}) {
  final base = MiningSave.initial(nowUtc: now);
  return base.copyWith(
    cash: cash,
    technology: technology,
    unlockedPlanetIds: unlockedPlanets,
    surveyedPlanetIds: surveyedPlanets,
    activePlanetId: activePlanet,
    docks: docks ?? base.docks,
    sites: sites ?? base.sites,
  );
}

Map<MiningPlanetId, Map<DockBayId, RigTier?>> docksFor({
  Map<DockBayId, RigTier?>? homeworld,
  Map<DockBayId, RigTier?>? lunar,
  Map<DockBayId, RigTier?>? mars,
  Map<DockBayId, RigTier?>? ceres,
}) => {
  for (final id in MiningPlanetId.values) id: dock(),
  if (homeworld != null) MiningPlanetId.homeworld: homeworld,
  if (lunar != null) MiningPlanetId.lunarFrontier: lunar,
  if (mars != null) MiningPlanetId.marsFrontier: mars,
  if (ceres != null) MiningPlanetId.ceresFrontier: ceres,
};

Map<MiningSiteId, SiteProgress> sitesFor({
  SiteProgress? landing,
  SiteProgress? carbon,
  SiteProgress? granite,
  SiteProgress? frozen,
  SiteProgress? titanium,
  SiteProgress? helium,
  SiteProgress? ochre,
  SiteProgress? silica,
  SiteProgress? cobalt,
  SiteProgress? nickel,
  SiteProgress? platinum,
  SiteProgress? iridium,
  SiteProgress? sulfur,
  SiteProgress? cinnabar,
  SiteProgress? osmium,
}) {
  final base = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 18, 12)).sites;
  return {
    ...base,
    if (landing != null) MiningSiteId.landingBasin: landing,
    if (carbon != null) MiningSiteId.carbonRidge: carbon,
    if (granite != null) MiningSiteId.graniteCrater: granite,
    if (frozen != null) MiningSiteId.frozenBasin: frozen,
    if (titanium != null) MiningSiteId.titaniumHighlands: titanium,
    if (helium != null) MiningSiteId.heliumMare: helium,
    if (ochre != null) MiningSiteId.ochreBasin: ochre,
    if (silica != null) MiningSiteId.silicaDunes: silica,
    if (cobalt != null) MiningSiteId.cobaltChasm: cobalt,
    if (nickel != null) MiningSiteId.nickelShoals: nickel,
    if (platinum != null) MiningSiteId.platinumRift: platinum,
    if (iridium != null) MiningSiteId.iridiumSpire: iridium,
    if (sulfur != null) MiningSiteId.sulfurFlats: sulfur,
    if (cinnabar != null) MiningSiteId.cinnabarVents: cinnabar,
    if (osmium != null) MiningSiteId.osmiumCaldera: osmium,
  };
}

MiningSave deployedLandingBasinState(
  DateTime now, {
  double storedAmount = 0,
  List<MiningRigPlacement>? rigs,
}) => seededSave(
  now,
  docks: docksFor(homeworld: dock()),
  sites: sitesFor(
    landing: site(
      stage: MiningSiteStage.built,
      commissioned: true,
      storedAmount: storedAmount,
      rigs: rigs ?? placements(n1: RigTier.t1),
    ),
  ),
);

MiningSave landingWithTwoT1RigsAndCargo(
  DateTime now, {
  double storedAmount = 6000,
}) => deployedLandingBasinState(
  now,
  storedAmount: storedAmount,
  rigs: placements(n1: RigTier.t1, n2: RigTier.t1),
);

MiningSave homeworldMasteredState(
  DateTime now, {
  int cash = 202500,
  TechnologyLevels technology = const TechnologyLevels(surveying: 3),
  Set<MiningPlanetId> unlockedPlanets = const {MiningPlanetId.homeworld},
  Set<MiningPlanetId> surveyedPlanets = const {},
  MiningPlanetId activePlanet = MiningPlanetId.homeworld,
}) => seededSave(
  now,
  cash: cash,
  technology: technology,
  unlockedPlanets: unlockedPlanets,
  surveyedPlanets: surveyedPlanets,
  activePlanet: activePlanet,
  docks: docksFor(homeworld: dock()),
  sites: sitesFor(
    landing: site(stage: MiningSiteStage.built, commissioned: true),
    carbon: site(stage: MiningSiteStage.built, commissioned: true),
    granite: site(stage: MiningSiteStage.built, commissioned: true),
  ),
);

MiningSave lunarMasteredState(
  DateTime now, {
  int cash = 16000000,
  TechnologyLevels technology = const TechnologyLevels(surveying: 5),
  Set<MiningPlanetId> unlockedPlanets = const {
    MiningPlanetId.homeworld,
    MiningPlanetId.lunarFrontier,
  },
  MiningPlanetId activePlanet = MiningPlanetId.lunarFrontier,
}) => seededSave(
  now,
  cash: cash,
  technology: technology,
  unlockedPlanets: unlockedPlanets,
  activePlanet: activePlanet,
  docks: docksFor(homeworld: dock(), lunar: dock()),
  sites: sitesFor(
    landing: site(stage: MiningSiteStage.built, commissioned: true),
    carbon: site(stage: MiningSiteStage.built, commissioned: true),
    granite: site(stage: MiningSiteStage.built, commissioned: true),
    frozen: site(stage: MiningSiteStage.built, commissioned: true),
    titanium: site(stage: MiningSiteStage.built, commissioned: true),
    helium: site(stage: MiningSiteStage.built, commissioned: true),
  ),
);

void main() {
  late TestClock clock;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    clock = TestClock(DateTime.utc(2026, 8, 18, 12));
  });

  Future<MiningController> controllerOver(
    MiningSaveRepository repository, {
    MiningSave? seed,
    MiningContentRegistry? content,
  }) async {
    await MiningSaveRepository().save(
      seed ?? MiningSave.initial(nowUtc: clock.now),
    );
    final controller = MiningController(
      content: content ?? MiningContentRegistry.stellarMining(),
      repository: repository,
      nowUtc: clock.call,
    );
    await controller.initialize();
    return controller;
  }

  test('repeated normal sales retain a long exact HP remainder', () async {
    const id = MiningSiteId.landingBasin;
    final content = MiningContentRegistry.stellarMining(
      maxMineHp: const {
        id: {0: 123000, 1: 123000, 6: 1, 7: 1, 10: 1, 11: 1},
      },
    );
    final repository = MiningSaveRepository(content: content);
    final seed = MiningSave.initial(nowUtc: clock.now);
    await repository.save(
      seed.copyWith(
        sites: {
          ...seed.sites,
          id: seed.sites[id]!.copyWith(mines: commissionedMines()),
        },
      ),
    );
    Future<MiningController> loadController() async {
      final controller = MiningController(
        content: content,
        repository: repository,
        nowUtc: clock.call,
      );
      await controller.initialize();
      expect(controller.recoveredFromInvalidSave, isFalse);
      return controller;
    }

    var controller = await loadController();
    expect(
      (await controller.deployRig(DockBayId.b1, id, n1Cell)).isSuccess,
      isTrue,
    );
    clock.now = clock.now.add(const Duration(seconds: 7200));
    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    clock.now = clock.now.add(const Duration(seconds: 2099));
    expect((await controller.sellAllCargo()).isSuccess, isTrue);
    expect(
      (await controller.deployRig(DockBayId.b2, id, n2Cell)).isSuccess,
      isTrue,
    );
    expect((await controller.spawnRig()).isSuccess, isTrue);
    expect(
      (await controller.deployRig(DockBayId.b1, id, n3Cell)).isSuccess,
      isTrue,
    );

    // The first mine runs x seconds; then the surviving finite mine and the
    // unlimited mine fill at t = 10800 - x/2. The first mine refills after
    // storage fills, leaving the other with 12300 - t = 1500 + x/2 seconds.
    // From x = 3001, each sale alternates which mine carries 3000 + 2^-n.
    const cycles = 1200;
    for (var n = 1; n <= cycles; n++) {
      clock.now = clock.now.add(const Duration(seconds: 10300));
      expect((await controller.sellAllCargo()).isSuccess, isTrue);
      if (n == cycles ~/ 2) controller = await loadController();
    }

    final checkpoint = controller.state;
    controller = await loadController();
    expect(controller.state, checkpoint);
    final mine = controller.state.sites[id]!.mines[0];
    expect(mine.remainingHp, 30000);
    expect(mine.hpRemainder.toString(), '5/${BigInt.one << (cycles - 1)}');

    // Losing that tiny remainder changes the mine's state at this anchor.
    clock.now = clock.now.add(const Duration(seconds: 10200));
    controller.refresh();
    final dry = controller.state.sites[id]!.mines[0];
    expect(dry.remainingHp, 0);
    expect(dry.refillAtUtc, clock.now.add(const Duration(microseconds: 1)));
    clock.now = clock.now.add(const Duration(microseconds: 1));
    controller.refresh();
    expect(controller.state.sites[id]!.mines[0].remainingHp, isNull);
  });

  group('initialization and refresh', () {
    test('failed initial persistence does not lose a fresh state', () async {
      final repository = AlwaysFailingSaveRepository();
      final controller = MiningController(
        content: MiningContentRegistry.stellarMining(),
        repository: repository,
        nowUtc: clock.call,
      );

      await controller.initialize();

      expect(controller.state.cash, 100);
      expect(controller.recoveredFromInvalidSave, isFalse);
      expect(repository.saveCount, 1);
    });

    test(
      'failed initial persistence does not lose a recovered state',
      () async {
        SharedPreferences.setMockInitialValues({
          MiningSaveRepository.saveKey: '{invalid',
        });
        final repository = AlwaysFailingSaveRepository();
        final controller = MiningController(
          content: MiningContentRegistry.stellarMining(),
          repository: repository,
          nowUtc: clock.call,
        );

        await controller.initialize();

        expect(controller.state.cash, 100);
        expect(controller.recoveredFromInvalidSave, isTrue);
        expect(repository.saveCount, 1);
      },
    );

    test(
      'a cold start after time away keeps a zero-production summary',
      () async {
        await MiningSaveRepository().save(
          MiningSave.initial(nowUtc: clock.now),
        );
        clock.now = clock.now.add(const Duration(minutes: 10));
        final controller = MiningController(
          content: MiningContentRegistry.stellarMining(),
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );

        await controller.initialize();

        final summary = controller.takePendingReturnSummary();
        expect(summary, isNotNull);
        expect(summary!.elapsedAway, const Duration(minutes: 10));
        expect(summary.totalProduced, 0);
        expect(controller.takePendingReturnSummary(), isNull);
      },
    );

    test('a missing or recovered save has no return summary', () async {
      final fresh = MiningController(
        content: MiningContentRegistry.stellarMining(),
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await fresh.initialize();
      expect(fresh.takePendingReturnSummary(), isNull);

      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: '{invalid',
      });
      final recovered = MiningController(
        content: MiningContentRegistry.stellarMining(),
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await recovered.initialize();
      expect(recovered.recoveredFromInvalidSave, isTrue);
      expect(recovered.takePendingReturnSummary(), isNull);
    });

    test('refresh accrues in memory without persisting', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: deployedLandingBasinState(clock.now),
      );
      final savesBefore = repository.saveCount;
      clock.now = clock.now.add(const Duration(seconds: 10));

      controller.refresh();

      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        1.25,
      );
      expect(repository.saveCount, savesBefore);
    });

    test('refresh does not publish while a save is in flight', () async {
      final repository = DelayedMiningSaveRepository();
      final controller = await controllerOver(repository);
      final spawn = controller.spawnRig();
      await repository.saveStarted.future;
      clock.now = clock.now.add(const Duration(seconds: 10));

      final accrual = controller.refresh();

      expect(controller.isBusy, isTrue);
      expect(accrual.summary.totalProduced, 0);
      expect(controller.state.cash, 100);
      repository.allowFirstSave.complete();
      expect((await spawn).isSuccess, isTrue);
    });
  });

  group('spawn and merge', () {
    test(
      'spawn uses the first empty active-planet bay and charges its planet cost',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 30,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
          ),
        );

        final result = await controller.spawnRig();

        expect(result.isSuccess, isTrue);
        expect(result.dockBayId, DockBayId.b3);
        expect(result.message, 'T1 rig spawned.');
        expect(controller.state.cash, 5);
        expect(controller.state.docks[MiningPlanetId.homeworld], {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t1,
          DockBayId.b3: RigTier.t1,
          DockBayId.b4: null,
        });
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![result.dockBayId!],
          RigTier.t1,
        );
      },
    );

    test('spawn uses Lunar cost and respects insufficient cash', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 499,
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanet: MiningPlanetId.lunarFrontier,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            lunar: dock(b1: RigTier.t1, b2: RigTier.t1),
          ),
          sites: sitesFor(frozen: site(stage: MiningSiteStage.built)),
        ),
      );
      final before = controller.state.toJson();

      final result = await controller.spawnRig();

      expect(result.isSuccess, isFalse);
      expect(result.message, 'Not enough cash.');
      expect(result.dockBayId, isNull);
      expect(controller.state.toJson(), before);
    });

    test('spawn rejects a full dock', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          // Below the adaptive T2 price so a full dock still wins over
          // insufficient cash.
          cash: 49,
          docks: docksFor(
            homeworld: dock(
              b1: RigTier.t1,
              b2: RigTier.t1,
              b3: RigTier.t2,
              b4: RigTier.t5,
            ),
          ),
        ),
      );

      final result = await controller.spawnRig();

      expect(result.isSuccess, isFalse);
      expect(result.message, 'Dock is full.');
      expect(result.dockBayId, isNull);
    });

    group('explicit-tier spawn', () {
      test(
        'prices every tier at 2^index times the Homeworld spawn cost',
        () async {
          const prices = {
            RigTier.t1: 25,
            RigTier.t2: 50,
            RigTier.t3: 100,
            RigTier.t4: 200,
            RigTier.t5: 400,
          };
          for (final tier in RigTier.values) {
            final controller = await controllerOver(
              MiningSaveRepository(),
              seed: seededSave(clock.now, cash: prices[tier]!),
            );

            final result = await controller.spawnRig(tier: tier);

            expect(result.isSuccess, isTrue, reason: tier.name);
            expect(
              result.message,
              '${tier.name.toUpperCase()} rig spawned.',
              reason: tier.name,
            );
            expect(result.dockBayId, DockBayId.b3, reason: tier.name);
            expect(controller.state.cash, 0, reason: tier.name);
            expect(controller.state.docks[MiningPlanetId.homeworld], {
              DockBayId.b1: RigTier.t1,
              DockBayId.b2: RigTier.t1,
              DockBayId.b3: tier,
              DockBayId.b4: null,
            });
          }
        },
      );

      test(
        'places the requested tier in the first free bay with one save',
        () async {
          final repository = CountingMiningSaveRepository();
          final controller = await controllerOver(
            repository,
            seed: seededSave(
              clock.now,
              cash: 500,
              docks: docksFor(
                homeworld: dock(b1: RigTier.t1, b3: RigTier.t2),
              ),
            ),
          );
          final savesBefore = repository.saveCount;

          final result = await controller.spawnRig(tier: RigTier.t5);

          expect(result.isSuccess, isTrue);
          expect(result.dockBayId, DockBayId.b2);
          expect(result.message, 'T5 rig spawned.');
          expect(controller.state.cash, 100);
          expect(controller.state.docks[MiningPlanetId.homeworld], {
            DockBayId.b1: RigTier.t1,
            DockBayId.b2: RigTier.t5,
            DockBayId.b3: RigTier.t2,
            DockBayId.b4: null,
          });
          expect(repository.saveCount, savesBefore + 1);

          final reloaded = MiningController(
            content: _content,
            repository: MiningSaveRepository(),
            nowUtc: clock.call,
          );
          await reloaded.initialize();
          expect(reloaded.state.cash, 100);
          expect(
            reloaded.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
            RigTier.t5,
          );
        },
      );

      test(
        'charges the active planet spawn cost for the requested tier',
        () async {
          for (final planet in MiningPlanetId.values) {
            final cost = _content.rigCost(planet, RigTier.t5);
            final controller = await controllerOver(
              MiningSaveRepository(),
              seed: seededSave(
                clock.now,
                cash: cost,
                unlockedPlanets: MiningPlanetId.values.toSet(),
                activePlanet: planet,
                sites: sitesFor(
                  landing: site(stage: MiningSiteStage.built),
                  frozen: site(stage: MiningSiteStage.built),
                  ochre: site(stage: MiningSiteStage.built),
                  nickel: site(stage: MiningSiteStage.built),
                  sulfur: site(stage: MiningSiteStage.built),
                ),
              ),
            );

            final result = await controller.spawnRig(tier: RigTier.t5);

            expect(result.isSuccess, isTrue, reason: planet.name);
            expect(result.message, 'T5 rig spawned.', reason: planet.name);
            expect(controller.state.cash, 0, reason: planet.name);
            expect(
              controller.state.docks[planet]![result.dockBayId!],
              RigTier.t5,
              reason: planet.name,
            );
          }
        },
      );

      test('rejects a full dock and insufficient cash without substituting a '
          'cheaper tier', () async {
        final full = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 1000,
            docks: docksFor(
              homeworld: dock(
                b1: RigTier.t1,
                b2: RigTier.t2,
                b3: RigTier.t3,
                b4: RigTier.t4,
              ),
            ),
          ),
        );

        final fullDock = await full.spawnRig(tier: RigTier.t2);
        expect(fullDock.isSuccess, isFalse);
        expect(fullDock.message, 'Dock is full.');
        expect(fullDock.dockBayId, isNull);

        final poor = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(clock.now, cash: 399),
        );
        final before = poor.state.toJson();

        final denied = await poor.spawnRig(tier: RigTier.t5);
        expect(denied.isSuccess, isFalse);
        expect(denied.message, 'Not enough cash.');
        expect(denied.dockBayId, isNull);
        expect(poor.state.toJson(), before);
      });

      test('a queued explicit tier never floats with income', () async {
        final repository = DelayedMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 100,
            docks: docksFor(homeworld: dock()),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 50,
                rigs: placements(n1: RigTier.t1),
              ),
            ),
          ),
        );

        final sale = controller.sellAllCargo();
        await repository.saveStarted.future;
        final spawn = controller.spawnRig(tier: RigTier.t3);
        repository.allowFirstSave.complete();

        expect((await sale).isSuccess, isTrue);
        final result = await spawn;
        expect(result.isSuccess, isTrue);
        expect(result.dockBayId, DockBayId.b1);
        expect(result.message, 'T3 rig spawned.');
        expect(controller.state.cash, 200);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t3,
        );
      });
    });

    group('adaptive default tier', () {
      test(
        'a docked T5 makes the default spawn a T2 at 50 with one save',
        () async {
          final repository = CountingMiningSaveRepository();
          final controller = await controllerOver(
            repository,
            seed: seededSave(
              clock.now,
              cash: 50,
              docks: docksFor(homeworld: dock(b1: RigTier.t5)),
            ),
          );
          final savesBefore = repository.saveCount;

          final result = await controller.spawnRig();

          expect(result.isSuccess, isTrue);
          expect(result.dockBayId, DockBayId.b2);
          expect(result.message, 'T2 rig spawned.');
          expect(controller.state.cash, 0);
          expect(controller.state.docks[MiningPlanetId.homeworld], {
            DockBayId.b1: RigTier.t5,
            DockBayId.b2: RigTier.t2,
            DockBayId.b3: null,
            DockBayId.b4: null,
          });
          expect(repository.saveCount, savesBefore + 1);
        },
      );

      test('a placed T5 on a noncurrent site makes the default spawn a T2 '
          'at 50, dry mine included', () async {
        final cases = {
          MiningSiteId.carbonRidge: sitesFor(
            carbon: site(
              stage: MiningSiteStage.built,
              rigs: siteRig(carbonCell, RigTier.t5),
            ),
          ),
          MiningSiteId.graniteCrater: sitesFor(
            carbon: site(stage: MiningSiteStage.built),
            granite: site(
              stage: MiningSiteStage.built,
              rigs: siteRig(graniteCell, RigTier.t5),
              mines: dryPockets(const {0}),
            ),
          ),
        };
        for (final MapEntry(key: siteId, value: sites) in cases.entries) {
          final controller = await controllerOver(
            MiningSaveRepository(),
            seed: seededSave(clock.now, cash: 50, sites: sites),
          );

          final result = await controller.spawnRig();

          expect(result.isSuccess, isTrue, reason: siteId.name);
          expect(result.dockBayId, DockBayId.b3, reason: siteId.name);
          expect(result.message, 'T2 rig spawned.', reason: siteId.name);
          expect(controller.state.cash, 0, reason: siteId.name);
          expect(
            controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b3],
            RigTier.t2,
            reason: siteId.name,
          );
        }
      });

      test(
        'insufficient cash for the adaptive T2 does not fall back to T1',
        () async {
          final repository = CountingMiningSaveRepository();
          final controller = await controllerOver(
            repository,
            seed: seededSave(
              clock.now,
              cash: 49,
              docks: docksFor(homeworld: dock(b1: RigTier.t5)),
            ),
          );
          final before = controller.state.toJson();
          final savesBefore = repository.saveCount;

          final result = await controller.spawnRig();

          expect(result.isSuccess, isFalse);
          expect(result.message, 'Not enough cash.');
          expect(result.dockBayId, isNull);
          expect(controller.state.toJson(), before);
          expect(repository.saveCount, savesBefore);
        },
      );

      test('an explicit T1 stays exact when a T5 raises the default', () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 25,
            docks: docksFor(homeworld: dock(b1: RigTier.t5)),
          ),
        );

        final result = await controller.spawnRig(tier: RigTier.t1);

        expect(result.isSuccess, isTrue);
        expect(result.dockBayId, DockBayId.b2);
        expect(result.message, 'T1 rig spawned.');
        expect(controller.state.cash, 0);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
          RigTier.t1,
        );
      });

      test(
        'a spawn queued behind a merge reads the fresh T5 and buys T2',
        () async {
          final repository = DelayedMiningSaveRepository();
          final controller = await controllerOver(
            repository,
            seed: seededSave(
              clock.now,
              cash: 50,
              docks: docksFor(
                homeworld: dock(b1: RigTier.t4, b2: RigTier.t4),
              ),
            ),
          );

          final merge = controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);
          await repository.saveStarted.future;
          final spawn = controller.spawnRig();
          repository.allowFirstSave.complete();

          expect((await merge).isSuccess, isTrue);
          final result = await spawn;
          expect(result.isSuccess, isTrue);
          expect(result.dockBayId, DockBayId.b1);
          expect(result.message, 'T2 rig spawned.');
          expect(controller.state.cash, 0);
          expect(
            controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
            RigTier.t2,
          );
        },
      );

      test('after switching to Lunar, a Homeworld T5 still defaults to T1 '
          'at 40,000', () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 40000,
            unlockedPlanets: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            docks: docksFor(
              homeworld: dock(b1: RigTier.t5),
              lunar: dock(),
            ),
            sites: sitesFor(frozen: site(stage: MiningSiteStage.built)),
          ),
        );

        expect(
          (await controller.switchPlanet(
            MiningPlanetId.lunarFrontier,
          )).isSuccess,
          isTrue,
        );
        final result = await controller.spawnRig();

        expect(result.isSuccess, isTrue);
        expect(result.dockBayId, DockBayId.b1);
        expect(result.message, 'T1 rig spawned.');
        expect(controller.state.cash, 0);
        expect(
          controller.state.docks[MiningPlanetId.lunarFrontier]![DockBayId.b1],
          RigTier.t1,
        );
      });
    });

    test(
      'merge moves the next tier to the target and empties the source',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
          ),
        );

        final result = await controller.mergeDockRigs(
          DockBayId.b1,
          DockBayId.b2,
        );

        expect(result.isSuccess, isTrue);
        expect(controller.state.docks[MiningPlanetId.homeworld], {
          DockBayId.b1: null,
          DockBayId.b2: RigTier.t2,
          DockBayId.b3: null,
          DockBayId.b4: null,
        });
      },
    );

    test('merge rejects same bay, empty, and mismatched rigs', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t1, b2: RigTier.t2, b3: RigTier.t5),
          ),
        ),
      );

      expect(
        (await controller.mergeDockRigs(DockBayId.b1, DockBayId.b1)).message,
        'Choose two different dock bays.',
      );
      expect(
        (await controller.mergeDockRigs(DockBayId.b4, DockBayId.b1)).message,
        'Source dock bay is empty.',
      );
      expect(
        (await controller.mergeDockRigs(DockBayId.b1, DockBayId.b2)).message,
        'Rigs must be the same tier.',
      );
    });

    test('merge rejects T5 rigs', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t5, b2: RigTier.t5),
          ),
        ),
      );

      final result = await controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);

      expect(result.isSuccess, isFalse);
      expect(result.message, 'T5 rigs cannot merge.');
    });

    test(
      'queued duplicate merges settle against the committed state',
      () async {
        final repository = DelayedMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1, b3: RigTier.t1),
            ),
          ),
        );
        final first = controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);
        await repository.saveStarted.future;
        final second = controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);
        repository.allowFirstSave.complete();

        expect((await first).isSuccess, isTrue);
        expect((await second).isSuccess, isFalse);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
          RigTier.t2,
        );
      },
    );
  });

  group('site unlock, deployment, and recall', () {
    test(
      'surveySite enforces active planet, previous site, Surveying and cash, '
      'then leaves the site surveyed and not deployable',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 300,
            technology: const TechnologyLevels(surveying: 3),
            unlockedPlanets: {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            activePlanet: MiningPlanetId.homeworld,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
              lunar: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(frozen: site(stage: MiningSiteStage.built)),
          ),
        );

        final otherPlanet = await controller.surveySite(
          MiningSiteId.titaniumHighlands,
        );
        expect(otherPlanet.message, 'Site is not on the active planet.');

        final prerequisite = await controller.surveySite(
          MiningSiteId.graniteCrater,
        );
        expect(prerequisite.message, 'Build the previous site first.');

        // Surveying: Titanium Highlands needs level 4 on the active planet.
        final lunar = await controller.switchPlanet(
          MiningPlanetId.lunarFrontier,
        );
        expect(lunar.isSuccess, isTrue);
        final surveying = await controller.surveySite(
          MiningSiteId.titaniumHighlands,
        );
        expect(surveying.message, 'Requires Surveying 4.');
        expect(
          (await controller.switchPlanet(MiningPlanetId.homeworld)).isSuccess,
          isTrue,
        );

        final poor = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(clock.now, cash: 39),
        );
        final unaffordable = await poor.surveySite(MiningSiteId.carbonRidge);
        expect(unaffordable.message, 'Not enough cash.');
        expect(
          poor.state.sites[MiningSiteId.carbonRidge]!.stage,
          MiningSiteStage.prospect,
        );
        expect(poor.state.cash, 39);

        final carbon = await controller.surveySite(MiningSiteId.carbonRidge);
        expect(carbon.isSuccess, isTrue);
        expect(controller.state.cash, 260);
        expect(
          controller.state.sites[MiningSiteId.carbonRidge]!.stage,
          MiningSiteStage.surveyed,
        );
        final deploy = await controller.deployRig(
          DockBayId.b1,
          MiningSiteId.carbonRidge,
          carbonCell,
        );
        expect(deploy.isSuccess, isFalse);
        expect(deploy.message, 'Build this site first.');
      },
    );

    test('buildSite rejects a prospect, charges 210, makes the site built and '
        'deployable, and rejects a second build', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(clock.now, cash: 300),
      );

      final prospect = await controller.buildSite(MiningSiteId.carbonRidge);
      expect(prospect.isSuccess, isFalse);
      expect(prospect.message, 'Survey the site first.');
      expect(
        controller.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.prospect,
      );

      expect(
        (await controller.surveySite(MiningSiteId.carbonRidge)).isSuccess,
        isTrue,
      );
      final built = await controller.buildSite(MiningSiteId.carbonRidge);
      expect(built.isSuccess, isTrue);
      expect(controller.state.cash, 50);
      expect(
        controller.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.built,
      );

      final deployed = await controller.deployRig(
        DockBayId.b1,
        MiningSiteId.carbonRidge,
        carbonCell,
      );
      expect(deployed.isSuccess, isTrue);

      final second = await controller.buildSite(MiningSiteId.carbonRidge);
      expect(second.isSuccess, isFalse);
      expect(second.message, 'Site already built.');
    });

    test('a queued repeat survey is rejected inside the queue', () async {
      final repository = DelayedMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(clock.now, cash: 300),
      );

      final first = controller.surveySite(MiningSiteId.carbonRidge);
      await repository.saveStarted.future;
      final second = controller.surveySite(MiningSiteId.carbonRidge);
      repository.allowFirstSave.complete();

      expect((await first).isSuccess, isTrue);
      final secondResult = await second;
      expect(secondResult.isSuccess, isFalse);
      expect(secondResult.message, 'Site already surveyed.');
      expect(repository.saveCount, 1);
      expect(controller.state.cash, 260);
      expect(
        controller.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.surveyed,
      );
    });

    test('an unaffordable build writes nothing', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(clock.now, cash: 249),
      );

      expect(
        (await controller.surveySite(MiningSiteId.carbonRidge)).isSuccess,
        isTrue,
      );
      expect(controller.state.cash, 209);
      final savesBefore = repository.saveCount;

      final result = await controller.buildSite(MiningSiteId.carbonRidge);

      expect(result.isSuccess, isFalse);
      expect(result.message, 'Not enough cash.');
      expect(repository.saveCount, savesBefore);
      expect(
        controller.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.surveyed,
      );
      expect(controller.state.cash, 209);
    });

    test('survey and build stages and cash survive reloads', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(clock.now, cash: 300),
      );

      expect(
        (await controller.surveySite(MiningSiteId.carbonRidge)).isSuccess,
        isTrue,
      );
      final afterSurvey = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await afterSurvey.initialize();
      expect(
        afterSurvey.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.surveyed,
      );
      expect(
        afterSurvey.state.sites[MiningSiteId.carbonRidge]!.isBuilt,
        isFalse,
      );
      expect(afterSurvey.state.cash, 260);

      expect(
        (await afterSurvey.buildSite(MiningSiteId.carbonRidge)).isSuccess,
        isTrue,
      );
      final afterBuild = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await afterBuild.initialize();
      expect(
        afterBuild.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.built,
      );
      expect(afterBuild.state.sites[MiningSiteId.carbonRidge]!.isBuilt, isTrue);
      expect(afterBuild.state.cash, 50);
    });

    test('survey on another planet\'s site fails without writing', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          cash: 300,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanet: MiningPlanetId.homeworld,
          sites: sitesFor(frozen: site(stage: MiningSiteStage.built)),
        ),
      );
      final before = controller.state.toJson();

      final result = await controller.surveySite(
        MiningSiteId.titaniumHighlands,
      );

      expect(result.isSuccess, isFalse);
      expect(result.message, 'Site is not on the active planet.');
      expect(repository.saveCount, 0);
      expect(controller.state.toJson(), before);
    });

    test(
      'a technology purchase gated on Carbon Ridge needs it built',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 1000,
            technology: const TechnologyLevels(extraction: 1),
          ),
        );

        expect(
          (await controller.surveySite(MiningSiteId.carbonRidge)).isSuccess,
          isTrue,
        );
        final blocked = await controller.purchaseTechnology(
          TechnologyTrack.extraction,
        );
        expect(blocked.isSuccess, isFalse);
        expect(blocked.message, 'Build the Carbon Ridge site first.');
        expect(controller.state.technology.extraction, 1);

        expect(
          (await controller.buildSite(MiningSiteId.carbonRidge)).isSuccess,
          isTrue,
        );
        final purchased = await controller.purchaseTechnology(
          TechnologyTrack.extraction,
        );
        expect(purchased.isSuccess, isTrue);
        expect(controller.state.technology.extraction, 2);
      },
    );

    test('deploy moves a docked rig without commissioning a pocket', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
          ),
          sites: sitesFor(landing: site(stage: MiningSiteStage.built)),
        ),
      );

      final result = await controller.deployRig(
        DockBayId.b1,
        MiningSiteId.landingBasin,
        n1Cell,
      );

      expect(result.isSuccess, isTrue);
      expect(
        controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
        isNull,
      );
      final landing = controller.state.sites[MiningSiteId.landingBasin]!;
      expect(landing.commissioned, isFalse);
      expect(landing.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: n1Cell),
      ]);
      expect(result.masteredPlanetId, isNull);
    });

    test('arrival on the Motherlode commissions the site and keeps it '
        'commissioned after recall', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
          ),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              mines: commissionedMines(),
            ),
          ),
        ),
      );

      expect(
        (await controller.deployRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          n1Cell,
        )).isSuccess,
        isTrue,
      );
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
      );

      expect(
        (await controller.recallRig(
          MiningSiteId.landingBasin,
          n1Cell,
        )).isSuccess,
        isTrue,
      );
      final arrival = await controller.deployRig(
        DockBayId.b1,
        MiningSiteId.landingBasin,
        motherlodeCell(MiningSiteId.landingBasin),
      );
      expect(arrival.isSuccess, isTrue);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isTrue,
      );

      final motherlode = motherlodeCell(MiningSiteId.landingBasin);
      expect(
        (await controller.recallRig(
          MiningSiteId.landingBasin,
          motherlode,
        )).isSuccess,
        isTrue,
      );
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isTrue,
      );
    });

    test(
      'deploy rejects shared-adjacency cells without mutating the save',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 100,
            docks: docksFor(homeworld: dock(b1: RigTier.t1)),
            sites: sitesFor(landing: site(stage: MiningSiteStage.built)),
          ),
        );
        final savesBefore = repository.saveCount;

        for (final cell in const [
          MiningGridCell(1, 20),
          MiningGridCell(2, 15),
        ]) {
          final result = await controller.deployRig(
            DockBayId.b1,
            MiningSiteId.landingBasin,
            cell,
          );

          expect(result.isSuccess, isFalse, reason: '$cell');
          expect(
            result.message,
            'Place the rig next to a single resource.',
            reason: '$cell',
          );
        }
        expect(repository.saveCount, savesBefore);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t1,
        );
        expect(controller.state.cash, 100);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          isEmpty,
        );
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
          isFalse,
        );
      },
    );

    test(
      'a capped pocket rejects while another pocket deploys and persists',
      () async {
        final landingDefinition = _content.site(MiningSiteId.landingBasin);
        final target = landingDefinition.deposits.first;
        final cells = landingDefinition.perimeterCellsByDeposit[target]!
            .toList();
        final secondPocketCell = landingDefinition
            .perimeterCellsByDeposit[landingDefinition.deposits[1]]!
            .first;
        expect(cells.length, greaterThanOrEqualTo(2));

        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(
              landing: site(stage: MiningSiteStage.built, commissioned: true),
            ),
          ),
        );

        final first = await controller.deployRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          cells[0],
        );
        final capped = await controller.deployRig(
          DockBayId.b2,
          MiningSiteId.landingBasin,
          cells[1],
        );
        final second = await controller.deployRig(
          DockBayId.b2,
          MiningSiteId.landingBasin,
          secondPocketCell,
        );

        expect(first.isSuccess, isTrue);
        expect(capped.isSuccess, isFalse);
        expect(capped.message, 'This resource already has its maximum rigs.');
        expect(second.isSuccess, isTrue);
        final expectedPlacements = [
          MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
          MiningRigPlacement(tier: RigTier.t1, cell: secondPocketCell),
        ];
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          expectedPlacements,
        );

        final reloaded = MiningController(
          content: _content,
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );
        await reloaded.initialize();
        expect(
          reloaded.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          expectedPlacements,
        );
      },
    );

    test(
      'deploy rejects inactive sites, occupied nodes, and unavailable nodes',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            technology: const TechnologyLevels(),
            unlockedPlanets: {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            activePlanet: MiningPlanetId.homeworld,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
              lunar: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(
              frozen: site(stage: MiningSiteStage.built),
              landing: site(
                stage: MiningSiteStage.built,
                rigs: placements(n1: RigTier.t1),
              ),
            ),
          ),
        );

        expect(
          (await controller.deployRig(
            DockBayId.b1,
            MiningSiteId.frozenBasin,
            n1Cell,
          )).message,
          'Site is not on the active planet.',
        );
        expect(
          (await controller.deployRig(
            DockBayId.b1,
            MiningSiteId.landingBasin,
            n1Cell,
          )).message,
          'Grid cell is already occupied.',
        );
        expect(
          (await controller.deployRig(
            DockBayId.b2,
            MiningSiteId.landingBasin,
            _lockedCell,
          )).message,
          'Exhaust 2 pockets to dig deeper · 0/2',
        );
      },
    );

    test('deploy rejects an empty bay and an unavailable site', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(clock.now),
      );

      expect(
        (await controller.deployRig(
          DockBayId.b4,
          MiningSiteId.landingBasin,
          n1Cell,
        )).message,
        'Dock bay is empty.',
      );
      expect(
        (await controller.deployRig(
          DockBayId.b1,
          MiningSiteId.carbonRidge,
          n1Cell,
        )).message,
        'Build this site first.',
      );
    });

    test(
      'recall rejects cargo above post-recall capacity, then succeeds after sale',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: landingWithTwoT1RigsAndCargo(clock.now),
        );

        final blocked = await controller.recallRig(
          MiningSiteId.landingBasin,
          n2Cell,
        );

        expect(blocked.isSuccess, isFalse);
        expect(blocked.message, 'Sell cargo before recalling this rig.');
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements
              .firstWhere((placement) => placement.cell == n2Cell)
              .tier,
          RigTier.t1,
        );

        final sale = await controller.sellAllCargo();
        expect(sale.isSuccess, isTrue);
        final recalled = await controller.recallRig(
          MiningSiteId.landingBasin,
          n2Cell,
        );
        expect(recalled.isSuccess, isTrue);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t1,
        );
      },
    );

    test(
      'recall compares exact cargo and reprojects it at the new capacity',
      () async {
        const id = MiningSiteId.landingBasin;
        for (final above in [true, false]) {
          final raw = landingWithTwoT1RigsAndCargo(
            clock.now,
            storedAmount: 900,
          ).toJson();
          final sites = raw['sites']! as Map<String, Object?>;
          final landing = sites[id.name]! as Map<String, Object?>;
          landing['accrualRemainders'] = {
            'cargo': '${above ? '' : '-'}1/1000000000000000000',
            'hp': <String, String>{},
          };
          SharedPreferences.setMockInitialValues({
            MiningSaveRepository.saveKey: jsonEncode(raw),
          });
          final repo = MiningSaveRepository();
          final controller = MiningController(
            content: _content,
            repository: repo,
            nowUtc: clock.call,
          );
          await controller.initialize();
          expect(controller.state.sites[id]!.storedAmount, 900);
          final recalled = await controller.recallRig(id, n2Cell);
          expect(recalled.isSuccess, !above);
          if (!above) {
            expect(controller.state.sites[id]!.storedAmount, lessThan(900));
            final loaded = await repo.load(nowUtc: clock.now);
            expect(loaded.recoveredFromInvalidSave, isFalse);
            expect(loaded.state, controller.state);
            expect(
              (await controller.deployRig(DockBayId.b1, id, n2Cell)).isSuccess,
              isTrue,
            );
            expect(controller.state.sites[id]!.storedAmount, 900);
            expect(
              (await repo.load(nowUtc: clock.now)).state,
              controller.state,
            );
          }
          expect((await controller.sellAllCargo()).isSuccess, isTrue);
          expect(
            controller.state.sites[id]!.toJson()['accrualRemainders'],
            isNull,
          );
        }
      },
    );

    test('recall uses an empty bay and rejects a full dock', () async {
      final full = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(
              b1: null,
              b2: RigTier.t1,
              b3: RigTier.t2,
              b4: RigTier.t3,
            ),
          ),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: placements(n1: RigTier.t1),
            ),
          ),
        ),
      );
      final result = await full.recallRig(MiningSiteId.landingBasin, n1Cell);
      expect(result.isSuccess, isTrue);
      expect(
        full.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
        RigTier.t1,
      );

      final noBay = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(
              b1: RigTier.t1,
              b2: RigTier.t2,
              b3: RigTier.t3,
              b4: RigTier.t4,
            ),
          ),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: placements(n1: RigTier.t1),
            ),
          ),
        ),
      );
      final blocked = await noBay.recallRig(MiningSiteId.landingBasin, n1Cell);
      expect(blocked.isSuccess, isFalse);
      expect(blocked.message, 'Dock is full.');
    });

    test(
      'research and two staffed sites persist without commissioning either',
      () async {
        final repository = MiningSaveRepository(content: _content);
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 1000,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(
              landing: site(stage: MiningSiteStage.built),
              carbon: site(stage: MiningSiteStage.built),
            ),
          ),
        );
        const landing = MiningSiteId.landingBasin;
        const carbon = MiningSiteId.carbonRidge;

        expect(
          (await controller.deployRig(DockBayId.b1, landing, n1Cell)).isSuccess,
          isTrue,
        );
        expect(
          (await controller.deployRig(
            DockBayId.b2,
            carbon,
            carbonCell,
          )).isSuccess,
          isTrue,
        );
        expect(controller.state.sites[landing]!.commissioned, isFalse);
        expect(controller.state.sites[carbon]!.commissioned, isFalse);

        final research = await controller.purchaseTechnology(
          TechnologyTrack.extraction,
        );
        expect(research.isSuccess, isTrue);
        expect(controller.state.technology.extraction, 1);
        expect(controller.state.sites[landing]!.commissioned, isFalse);

        await controller.checkpoint();
        final reloaded = MiningController(
          content: _content,
          repository: repository,
          nowUtc: clock.call,
        );
        await reloaded.initialize();

        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state, controller.state);
        expect(reloaded.state.technology.extraction, 1);
        expect(reloaded.state.sites[landing]!.rigPlacements, isNotEmpty);
        expect(reloaded.state.sites[carbon]!.rigPlacements, isNotEmpty);
        expect(reloaded.state.sites[landing]!.commissioned, isFalse);
        expect(reloaded.state.sites[carbon]!.commissioned, isFalse);
      },
    );

    test(
      'mixed-band recall tests exact cargo against weighted capacity',
      () async {
        final landing = MiningSiteId.landingBasin;
        final site = _content.site(landing);
        final seam = site.deposits.firstWhere((deposit) => deposit.size == 2);
        final seamCell = site.perimeterCellsByDeposit[seam]!.first;
        final pocketCell = site.perimeterCellsByDeposit[site.deposits.first]!
            .firstWhere((cell) => cell != n1Cell);
        final mines = [
          for (
            var index = 0;
            index < MiningContentRegistry.minesPerSite;
            index++
          )
            MineProgress(everExhausted: index < 2),
        ];
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(
              landing: SiteProgress(
                stage: MiningSiteStage.built,
                commissioned: false,
                storedAmount: 901,
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t1, cell: seamCell),
                  MiningRigPlacement(tier: RigTier.t1, cell: pocketCell),
                ],
                mines: mines,
              ),
            ),
          ),
        );
        expect(
          SiteMiningLayout.openBandsOf(
            site: site,
            progress: controller.state.sites[landing]!,
          ),
          2,
        );

        final blocked = await controller.recallRig(landing, seamCell);
        expect(blocked.isSuccess, isFalse);
        expect(blocked.message, 'Sell cargo before recalling this rig.');
        expect(controller.state.sites[landing]!.storedAmount, 901);

        expect((await controller.sellAllCargo()).isSuccess, isTrue);
        final recalled = await controller.recallRig(landing, seamCell);
        expect(recalled.isSuccess, isTrue);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t1,
        );
        expect(
          (await controller.deployRig(
            DockBayId.b1,
            landing,
            site.perimeterCellsByDeposit[seam]!.firstWhere(
              (cell) => cell != seamCell,
            ),
          )).isSuccess,
          isTrue,
        );
      },
    );

    test(
      'a rejected deploy leaves the state, anchor, and store unchanged',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            docks: docksFor(homeworld: dock(b1: RigTier.t1)),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                rigs: placements(n1: RigTier.t1),
              ),
            ),
          ),
        );
        clock.now = clock.now.add(const Duration(seconds: 10));
        final before = controller.state.toJson();
        final prefs = await SharedPreferences.getInstance();
        final storedBefore = prefs.getString(MiningSaveRepository.saveKey);
        final savesBefore = repository.saveCount;

        final rejected = await controller.deployRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          _lockedCell,
        );

        expect(rejected.isSuccess, isFalse);
        expect(rejected.message, 'Exhaust 2 pockets to dig deeper · 0/2');
        expect(controller.state.toJson(), before);
        expect(
          (await SharedPreferences.getInstance()).getString(
            MiningSaveRepository.saveKey,
          ),
          storedBefore,
        );
        expect(repository.saveCount, savesBefore);

        // The next successful action accrues the whole un-persisted window, so
        // the rejection rolled back nothing but the rejected mutation.
        final accepted = await controller.deployRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          n2Cell,
        );
        expect(accepted.isSuccess, isTrue);
        // The rejected action preserved the whole window: the pre-existing
        // pocket rig produced 10 × 0.125 before the second rig deployed.
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          1.25,
        );
        clock.now = clock.now.add(const Duration(seconds: 10));
        controller.refresh();
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          3.75,
        );
      },
    );

    test(
      'controller and Mine Site agree before, after and across refill',
      () async {
        const landing = MiningSiteId.landingBasin;
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(landing: site(stage: MiningSiteStage.built)),
          ),
        );
        MineSiteView view() => MineSiteView.from(
          state: controller.state,
          content: _content,
          siteId: landing,
          selectedBayId: DockBayId.b1,
          isBusy: false,
        );

        expect(view().openBands, 1);
        expect(
          view().placementAt(_lockedCell).rejection,
          MiningPlacementRejection.bandLocked,
        );
        final blocked = await controller.deployRig(
          DockBayId.b1,
          landing,
          _lockedCell,
        );
        expect(blocked.isSuccess, isFalse);
        expect(blocked.message, view().bandLockMessage(MiningBand.seams));

        expect(
          (await controller.deployRig(DockBayId.b1, landing, n1Cell)).isSuccess,
          isTrue,
        );
        expect(
          (await controller.deployRig(DockBayId.b2, landing, n2Cell)).isSuccess,
          isTrue,
        );
        clock.now = clock.now.add(const Duration(seconds: 90));
        controller.refresh();
        expect(view().openBands, 2);
        expect(view().placementAt(_lockedCell).isAllowed, isTrue);

        final refillAt = controller.state.sites[landing]!.mines[0].refillAtUtc!;
        clock.now = refillAt;
        await controller.resume();
        expect(
          controller.state.sites[landing]!.mines[0].remainingHp,
          isNull,
          reason: 'the refill boundary reopened the pocket',
        );
        expect(view().openBands, 2);
        expect(view().placementAt(_lockedCell).isAllowed, isTrue);

        expect((await controller.recallRig(landing, n2Cell)).isSuccess, isTrue);
        expect(
          view().deployableCells.contains(_lockedCell),
          isTrue,
          reason: 'the view offers exactly the target the controller accepts',
        );
        expect(
          (await controller.deployRig(
            DockBayId.b1,
            landing,
            _lockedCell,
          )).isSuccess,
          isTrue,
        );
        expect(view().rigAt(_lockedCell), isNotNull);
      },
    );
  });

  group('placed rig upgrade', () {
    test('rigMergeFailure reports mismatched tiers and the T5 ceiling', () {
      for (final source in RigTier.values) {
        for (final target in RigTier.values) {
          final failure = rigMergeFailure(source, target);
          if (source != target) {
            expect(
              failure,
              'Rigs must be the same tier.',
              reason: '${source.name} + ${target.name}',
            );
          } else if (source == RigTier.t5) {
            expect(failure, 'T5 rigs cannot merge.');
          } else {
            expect(failure, isNull, reason: source.name);
          }
        }
      }
    });

    test('merge checks empty bays before the tier rule', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: dock(b3: RigTier.t5)),
        ),
      );

      expect(
        (await controller.mergeDockRigs(DockBayId.b4, DockBayId.b3)).message,
        'Source dock bay is empty.',
      );
      expect(
        (await controller.mergeDockRigs(DockBayId.b3, DockBayId.b4)).message,
        'Target dock bay is empty.',
      );
    });

    test('upgrade replaces the placed tier in its cell, spends the bay, and '
        'persists', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          cash: 500,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t4, b2: RigTier.t2),
          ),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 1000,
              rigs: placements(n1: RigTier.t2),
            ),
          ),
        ),
      );
      final savesBefore = repository.saveCount;
      clock.now = clock.now.add(const Duration(seconds: 10));

      final result = await controller.upgradePlacedRig(
        DockBayId.b2,
        MiningSiteId.landingBasin,
        n1Cell,
      );

      expect(result.isSuccess, isTrue);
      expect(controller.state.cash, 500);
      final landing = controller.state.sites[MiningSiteId.landingBasin]!;
      expect(landing.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t3, cell: n1Cell),
      ]);
      expect(landing.storedAmount, 1001.875);
      expect(controller.state.docks[MiningPlanetId.homeworld], {
        DockBayId.b1: RigTier.t4,
        DockBayId.b2: null,
        DockBayId.b3: null,
        DockBayId.b4: null,
      });
      expect(repository.saveCount, savesBefore + 1);

      final reloaded = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      final reloadedLanding = reloaded.state.sites[MiningSiteId.landingBasin]!;
      expect(reloadedLanding.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t3, cell: n1Cell),
      ]);
      expect(reloadedLanding.storedAmount, 1001.875);
    });

    test('upgrade ignores recall capacity and dock-full rules', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: landingWithTwoT1RigsAndCargo(clock.now).copyWith(
          docks: docksFor(
            homeworld: dock(
              b1: RigTier.t1,
              b2: RigTier.t2,
              b3: RigTier.t3,
              b4: RigTier.t4,
            ),
          ),
        ),
      );

      final result = await controller.upgradePlacedRig(
        DockBayId.b1,
        MiningSiteId.landingBasin,
        n1Cell,
      );

      expect(result.isSuccess, isTrue);
      final landing = controller.state.sites[MiningSiteId.landingBasin]!;
      expect(landing.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t2, cell: n1Cell),
        MiningRigPlacement(tier: RigTier.t1, cell: n2Cell),
      ]);
      expect(landing.storedAmount, 1800);
      expect(controller.state.docks[MiningPlanetId.homeworld], {
        DockBayId.b1: null,
        DockBayId.b2: RigTier.t2,
        DockBayId.b3: RigTier.t3,
        DockBayId.b4: RigTier.t4,
      });

      final recall = await controller.recallRig(
        MiningSiteId.landingBasin,
        n2Cell,
      );
      expect(recall.isSuccess, isFalse);
      expect(recall.message, 'Sell cargo before recalling this rig.');
    });

    test('upgrade reports merge failures and leaves state unchanged', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          docks: docksFor(
            homeworld: dock(b1: RigTier.t3, b2: RigTier.t5),
          ),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: placements(n1: RigTier.t1, n2: RigTier.t5),
            ),
          ),
        ),
      );
      final before = controller.state.toJson();
      final savesBefore = repository.saveCount;

      expect(
        (await controller.upgradePlacedRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          n1Cell,
        )).message,
        'Rigs must be the same tier.',
      );
      expect(
        (await controller.upgradePlacedRig(
          DockBayId.b2,
          MiningSiteId.landingBasin,
          n2Cell,
        )).message,
        'T5 rigs cannot merge.',
      );
      expect(controller.state.toJson(), before);
      expect(repository.saveCount, savesBefore);
    });

    test(
      'upgrade requires the active planet, a source rig, and an occupied cell',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            technology: const TechnologyLevels(surveying: 3),
            unlockedPlanets: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            docks: docksFor(homeworld: dock(b1: RigTier.t1)),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: placements(n1: RigTier.t1),
              ),
              frozen: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: siteRig(frozenCell, RigTier.t1),
              ),
            ),
          ),
        );
        final before = controller.state.toJson();

        expect(
          (await controller.upgradePlacedRig(
            DockBayId.b1,
            MiningSiteId.frozenBasin,
            frozenCell,
          )).message,
          'Site is not on the active planet.',
        );
        expect(
          (await controller.upgradePlacedRig(
            DockBayId.b4,
            MiningSiteId.landingBasin,
            n1Cell,
          )).message,
          'Dock bay is empty.',
        );
        expect(
          (await controller.upgradePlacedRig(
            DockBayId.b1,
            MiningSiteId.landingBasin,
            n2Cell,
          )).message,
          'Grid cell is empty.',
        );
        expect(controller.state.toJson(), before);
      },
    );

    test(
      'failed save keeps the placed tier and a queued upgrade still succeeds',
      () async {
        final repository = ThrowingFirstSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: deployedLandingBasinState(clock.now).copyWith(
            docks: docksFor(homeworld: dock(b1: RigTier.t1)),
          ),
        );
        final before = controller.state.toJson();
        final first = controller.upgradePlacedRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          n1Cell,
        );
        final second = controller.upgradePlacedRig(
          DockBayId.b1,
          MiningSiteId.landingBasin,
          n1Cell,
        );

        await expectLater(first, throwsStateError);
        await repository.secondSaveStarted.future;
        expect(controller.state.toJson(), before);
        repository.allowSecondSave.complete();
        expect((await second).isSuccess, isTrue);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          [MiningRigPlacement(tier: RigTier.t2, cell: n1Cell)],
        );
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          isNull,
        );
      },
    );
  });

  group('technology, travel, and sale', () {
    test('technology gates use unlocked sites, not commissioning', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(clock.now, cash: 500),
      );

      // A fresh save starts with Landing Basin unlocked and uncommissioned.
      final purchased = await controller.purchaseTechnology(
        TechnologyTrack.extraction,
      );
      expect(purchased.isSuccess, isTrue);
      expect(controller.state.technology.extraction, 1);
      expect(controller.state.cash, 200);

      final locked = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 500,
          technology: const TechnologyLevels(extraction: 1),
        ),
      );
      final blocked = await locked.purchaseTechnology(
        TechnologyTrack.extraction,
      );
      expect(blocked.message, 'Build the Carbon Ridge site first.');
      expect(locked.state.cash, 500);
      expect(locked.state.technology.extraction, 1);
    });

    test('a planet-locked starter-site gate names the planet', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 500,
          technology: const TechnologyLevels(extraction: 3),
        ),
      );

      final blocked = await controller.purchaseTechnology(
        TechnologyTrack.extraction,
      );

      expect(blocked.message, 'Unlock Lunar Frontier first.');
    });

    test(
      'planet unlock seeds two rigs, first site, and active planet',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: homeworldMasteredState(
            clock.now,
            surveyedPlanets: const {MiningPlanetId.lunarFrontier},
          ),
        );

        final result = await controller.unlockPlanet(
          MiningPlanetId.lunarFrontier,
        );

        expect(result.isSuccess, isTrue);
        expect(controller.state.cash, 12500);
        expect(controller.state.surveyedPlanetIds, isEmpty);
        expect(controller.state.activePlanetId, MiningPlanetId.lunarFrontier);
        expect(controller.state.docks[MiningPlanetId.lunarFrontier], {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t1,
          DockBayId.b3: null,
          DockBayId.b4: null,
        });
        expect(
          controller.state.sites[MiningSiteId.frozenBasin]!.isBuilt,
          isTrue,
        );
      },
    );

    test('Ceres unlock checks Mars mastery, Surveying 5, then cash', () async {
      MiningSave marsState({
        required bool mastered,
        int surveying = 5,
        int cash = 28500000,
      }) => seededSave(
        clock.now,
        cash: cash,
        technology: TechnologyLevels(surveying: surveying),
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
          MiningPlanetId.marsFrontier,
        },
        surveyedPlanets: const {MiningPlanetId.ceresFrontier},
        activePlanet: MiningPlanetId.marsFrontier,
        sites: sitesFor(
          landing: site(stage: MiningSiteStage.built),
          frozen: site(stage: MiningSiteStage.built),
          ochre: site(stage: MiningSiteStage.built, commissioned: true),
          silica: site(stage: MiningSiteStage.built, commissioned: true),
          cobalt: site(stage: MiningSiteStage.built, commissioned: mastered),
        ),
      );

      final unmasteredRepo = CountingMiningSaveRepository();
      final unmastered = await controllerOver(
        unmasteredRepo,
        seed: marsState(mastered: false),
      );
      expect(
        (await unmastered.unlockPlanet(MiningPlanetId.ceresFrontier)).message,
        'Commission every Mars Frontier site first.',
      );
      expect(unmasteredRepo.saveCount, 0);

      final lowSurveyingRepo = CountingMiningSaveRepository();
      final lowSurveying = await controllerOver(
        lowSurveyingRepo,
        seed: marsState(mastered: true, surveying: 4),
      );
      expect(
        (await lowSurveying.unlockPlanet(MiningPlanetId.ceresFrontier)).message,
        'Requires Surveying 5.',
      );
      expect(lowSurveyingRepo.saveCount, 0);

      final poorRepo = CountingMiningSaveRepository();
      final poor = await controllerOver(
        poorRepo,
        seed: marsState(mastered: true, cash: 28499999),
      );
      expect(
        (await poor.unlockPlanet(MiningPlanetId.ceresFrontier)).message,
        'Not enough cash.',
      );
      expect(poorRepo.saveCount, 0);

      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: marsState(mastered: true, cash: 28500100),
      );
      final savesBefore = repository.saveCount;
      final result = await controller.unlockPlanet(
        MiningPlanetId.ceresFrontier,
      );

      expect(result.isSuccess, isTrue);
      expect(repository.saveCount, savesBefore + 1);
      expect(controller.state.cash, 100);
      expect(controller.state.surveyedPlanetIds, isEmpty);
      expect(controller.state.activePlanetId, MiningPlanetId.ceresFrontier);
      expect(controller.state.docks[MiningPlanetId.ceresFrontier], {
        DockBayId.b1: RigTier.t1,
        DockBayId.b2: RigTier.t1,
        DockBayId.b3: null,
        DockBayId.b4: null,
      });
      expect(
        controller.state.sites[MiningSiteId.nickelShoals]!.isBuilt,
        isTrue,
      );
      expect(
        controller.state.sites[MiningSiteId.platinumRift]!.isBuilt,
        isFalse,
      );
    });

    Future<(MiningController, CountingMiningSaveRepository)> surveyController(
      MiningSave seed,
    ) async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(repository, seed: seed);
      return (controller, repository);
    }

    test('surveyPlanet reports each guard in order without writing', () async {
      final (unlocked, unlockedRepo) = await surveyController(
        seededSave(clock.now, cash: 50000),
      );
      expect(
        (await unlocked.surveyPlanet(MiningPlanetId.homeworld)).message,
        'Planet already unlocked.',
      );
      expect(unlockedRepo.saveCount, 0);
      expect(unlocked.state.cash, 50000);

      final (surveyed, surveyedRepo) = await surveyController(
        seededSave(
          clock.now,
          cash: 0,
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
        ),
      );
      expect(
        (await surveyed.surveyPlanet(MiningPlanetId.lunarFrontier)).message,
        'Planet already surveyed.',
      );
      expect(surveyedRepo.saveCount, 0);

      final (noRoute, noRouteRepo) = await surveyController(
        seededSave(clock.now, cash: 0),
      );
      expect(
        (await noRoute.surveyPlanet(MiningPlanetId.ioFrontier)).message,
        'No route to this planet yet.',
      );
      expect(noRouteRepo.saveCount, 0);

      final (poor, poorRepo) = await surveyController(
        seededSave(clock.now, cash: 9999),
      );
      final result = await poor.surveyPlanet(MiningPlanetId.lunarFrontier);
      expect(result.isSuccess, isFalse);
      expect(result.message, 'Not enough cash.');
      expect(poorRepo.saveCount, 0);
      expect(poor.state.cash, 9999);
      expect(poor.state.surveyedPlanetIds, isEmpty);
    });

    test('unlockPlanet reports each guard in order without writing', () async {
      final unlockedRepository = CountingMiningSaveRepository();
      final unlocked = await controllerOver(
        unlockedRepository,
        seed: seededSave(
          clock.now,
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: sitesFor(frozen: site(stage: MiningSiteStage.built)),
        ),
      );
      expect(
        (await unlocked.unlockPlanet(MiningPlanetId.lunarFrontier)).message,
        'Planet already unlocked.',
      );
      expect(unlockedRepository.saveCount, 0);

      final cannotState = MiningSave.initial(
        nowUtc: clock.now,
      ).copyWith(unlockedPlanetIds: const {});
      final cannotRepository = FixedLoadMiningSaveRepository(cannotState);
      final cannot = MiningController(
        content: _content,
        repository: cannotRepository,
        nowUtc: clock.call,
      );
      await cannot.initialize();
      expect(
        (await cannot.unlockPlanet(MiningPlanetId.homeworld)).message,
        'Planet cannot be unlocked.',
      );
      expect(cannotRepository.saveCount, 0);

      final (unsurveyed, unsurveyedRepo) = await surveyController(
        seededSave(clock.now, cash: 0),
      );
      expect(
        (await unsurveyed.unlockPlanet(MiningPlanetId.lunarFrontier)).message,
        'Survey the planet first.',
      );
      expect(unsurveyedRepo.saveCount, 0);
    });

    test(
      'surveying charges 10,000, reload keeps it, and unlock clears it',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: homeworldMasteredState(clock.now, cash: 200100),
        );

        final surveyed = await controller.surveyPlanet(
          MiningPlanetId.lunarFrontier,
        );
        expect(surveyed.isSuccess, isTrue);
        expect(controller.state.cash, 190100);
        expect(controller.state.surveyedPlanetIds, {
          MiningPlanetId.lunarFrontier,
        });
        expect(repository.saveCount, 1);

        final reloadRepo = MiningSaveRepository();
        final reloaded = MiningController(
          content: _content,
          repository: reloadRepo,
          nowUtc: clock.call,
        );
        await reloaded.initialize();
        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state.surveyedPlanetIds, {
          MiningPlanetId.lunarFrontier,
        });
        expect(reloaded.state.cash, 190100);

        final unlocked = await reloaded.unlockPlanet(
          MiningPlanetId.lunarFrontier,
        );
        expect(unlocked.isSuccess, isTrue);
        expect(reloaded.state.cash, 100);
        expect(reloaded.state.surveyedPlanetIds, isEmpty);
        expect(reloaded.state.unlockedPlanetIds, {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        });
      },
    );

    test(
      'a queued repeat survey charges once and rejects the repeat',
      () async {
        final repository = DelayedMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(clock.now, cash: 25000),
        );

        final first = controller.surveyPlanet(MiningPlanetId.lunarFrontier);
        final second = controller.surveyPlanet(MiningPlanetId.lunarFrontier);
        await repository.saveStarted.future;
        repository.allowFirstSave.complete();

        expect((await first).isSuccess, isTrue);
        final repeat = await second;
        expect(repeat.isSuccess, isFalse);
        expect(repeat.message, 'Planet already surveyed.');
        expect(repository.saveCount, 1);
        expect(controller.state.cash, 15000);
        expect(controller.state.surveyedPlanetIds, {
          MiningPlanetId.lunarFrontier,
        });
      },
    );

    test(
      'a mastered affordable unsurveyed planet cannot be unlocked',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: homeworldMasteredState(clock.now, cash: 200000),
        );

        final result = await controller.unlockPlanet(
          MiningPlanetId.lunarFrontier,
        );

        expect(result.isSuccess, isFalse);
        expect(result.message, 'Survey the planet first.');
        expect(repository.saveCount, 0);
        expect(controller.state.cash, 200000);
        expect(controller.state.unlockedPlanetIds, {MiningPlanetId.homeworld});
        expect(controller.state.surveyedPlanetIds, isEmpty);
      },
    );

    test('a refused relaunch keeps a surveyed body across a reload', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: homeworldMasteredState(
          clock.now,
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
        ),
      );

      final result = await controller.relaunch();

      expect(result.isSuccess, isFalse);
      expect(
        result.message,
        'Master ${_content.planet(_content.finalPlanetId).name} first.',
      );
      expect(controller.state.surveyedPlanetIds, {
        MiningPlanetId.lunarFrontier,
      });

      final reloaded = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(reloaded.recoveredFromInvalidSave, isFalse);
      expect(reloaded.state.surveyedPlanetIds, {MiningPlanetId.lunarFrontier});
    });

    test(
      'travel accrues all unlocked planets before changing active planet',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 1000,
            technology: const TechnologyLevels(surveying: 3),
            unlockedPlanets: {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            activePlanet: MiningPlanetId.lunarFrontier,
            docks: docksFor(
              homeworld: dock(),
              lunar: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: placements(n1: RigTier.t1),
              ),
              frozen: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: siteRig(frozenCell, RigTier.t1),
              ),
            ),
          ),
        );
        clock.now = clock.now.add(const Duration(seconds: 10));

        final result = await controller.switchPlanet(MiningPlanetId.homeworld);

        expect(result.isSuccess, isTrue);
        expect(controller.state.activePlanetId, MiningPlanetId.homeworld);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          1.25,
        );
        expect(
          controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount,
          2.5,
        );
        expect(controller.state.lastAccruedAtUtc, clock.now);
      },
    );

    test('sale prices exact platinum cargo without binary rounding', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 1000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: MiningPlanetId.values.take(4).toSet(),
          activePlanet: MiningPlanetId.ceresFrontier,
          sites: sitesFor(
            landing: site(stage: MiningSiteStage.built),
            frozen: site(stage: MiningSiteStage.built),
            ochre: site(stage: MiningSiteStage.built),
            nickel: site(stage: MiningSiteStage.built),
            platinum: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: siteRig(
                firstPerimeterCell(MiningSiteId.platinumRift),
                RigTier.t1,
              ),
            ),
          ),
        ),
      );
      // 84 s at the weighted 0.1125/s produces exactly 9.45 platinum. The
      // binary double product 9.45 * 180 floors to 1,700; exact cargo math
      // must credit 1,701.
      clock.now = clock.now.add(const Duration(seconds: 84));

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.sold, {ResourceType.platinum: 9.45});
      expect(result.revenue, 1701);
      expect(controller.state.cash, 2701);
    });

    test('sale includes exact cargo remainders', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 1000,
          sites: sitesFor(
            landing: site(stage: MiningSiteStage.built),
            carbon:
                site(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                  storedAmount: 0.3333333333333333,
                  rigs: siteRig(carbonCell, RigTier.t1),
                ).copyWith(
                  cargoRemainder: MiningAmount.readRemainder(
                    '1/25000000000000000',
                  ),
                ),
          ),
        ),
      );

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 1);
      expect(controller.state.cash, 1001);
    });

    test(
      'sale clears every unlocked planet and floors each planet separately',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 1000,
            technology: const TechnologyLevels(surveying: 5),
            unlockedPlanets: MiningPlanetId.values.toSet(),
            activePlanet: MiningPlanetId.homeworld,
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 0.9,
                rigs: placements(n1: RigTier.t1),
              ),
              carbon: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 0.9,
                rigs: siteRig(carbonCell, RigTier.t1),
              ),
              granite: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 0.9,
                rigs: siteRig(graniteCell, RigTier.t1),
              ),
              frozen: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 10,
                rigs: siteRig(frozenCell, RigTier.t1),
              ),
              ochre: site(stage: MiningSiteStage.built),
              nickel: site(stage: MiningSiteStage.built),
              sulfur: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 42,
                rigs: siteRig(
                  firstPerimeterCell(MiningSiteId.sulfurFlats),
                  RigTier.t1,
                ),
              ),
            ),
          ),
        );
        final savesBefore = repository.saveCount;

        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isTrue);
        expect(result.revenue, 12670);
        expect(result.sold, {
          ResourceType.gold: 0.9,
          ResourceType.coal: 0.9,
          ResourceType.stone: 0.9,
          ResourceType.waterIce: 10,
          ResourceType.sulfur: 42,
        });
        expect(controller.state.cash, 13670);
        expect(controller.state.activePlanetId, MiningPlanetId.homeworld);
        expect(repository.saveCount, savesBefore + 1);
        for (final id in MiningSiteId.values) {
          expect(
            controller.state.sites[id]!.storedAmount,
            0,
            reason: '${id.name} cargo',
          );
        }

        final reloaded = MiningController(
          content: _content,
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );
        await reloaded.initialize();
        expect(reloaded.state.cash, 13670);
        for (final id in MiningSiteId.values) {
          expect(reloaded.state.sites[id]!.storedAmount, 0);
        }
      },
    );

    test('sale succeeds on inactive-only cargo', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 1000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: MiningPlanetId.values.toSet(),
          activePlanet: MiningPlanetId.marsFrontier,
          sites: sitesFor(
            landing: site(stage: MiningSiteStage.built, commissioned: true),
            frozen: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 10,
              rigs: siteRig(frozenCell, RigTier.t1),
            ),
            ochre: site(stage: MiningSiteStage.built, commissioned: true),
            nickel: site(stage: MiningSiteStage.built),
            sulfur: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 42,
              rigs: siteRig(
                firstPerimeterCell(MiningSiteId.sulfurFlats),
                RigTier.t1,
              ),
            ),
          ),
        ),
      );

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 12660);
      expect(result.sold, {ResourceType.waterIce: 10, ResourceType.sulfur: 42});
      expect(controller.state.cash, 13660);
      expect(controller.state.activePlanetId, MiningPlanetId.marsFrontier);
      expect(controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount, 0);
      expect(controller.state.sites[MiningSiteId.sulfurFlats]!.storedAmount, 0);
    });

    test('sale clears tiny cargo that floors to zero cash', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          cash: 1000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.1,
              rigs: placements(n1: RigTier.t1),
            ),
            frozen: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.1,
              rigs: siteRig(frozenCell, RigTier.t1),
            ),
          ),
        ),
      );
      final savesBefore = repository.saveCount;

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 0);
      expect(result.sold, {ResourceType.gold: 0.1, ResourceType.waterIce: 0.1});
      expect(controller.state.cash, 1000);
      expect(repository.saveCount, savesBefore + 1);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0,
      );
      expect(controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount, 0);
    });

    test('sale with no cargo fails without writing', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: deployedLandingBasinState(clock.now),
      );
      final before = controller.state.toJson();
      final savesBefore = repository.saveCount;

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isFalse);
      expect(result.message, 'No cargo to sell.');
      expect(result.sold, isNull);
      expect(controller.state.toJson(), before);
      expect(repository.saveCount, savesBefore);
    });

    test(
      'failed sale save keeps cargo and a queued sale still succeeds',
      () async {
        final repository = ThrowingFirstSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: landingWithTwoT1RigsAndCargo(clock.now),
        );
        final before = controller.state.toJson();
        final first = controller.sellAllCargo();
        final second = controller.sellAllCargo();

        await expectLater(first, throwsStateError);
        await repository.secondSaveStarted.future;
        expect(controller.state.toJson(), before);
        repository.allowSecondSave.complete();
        final result = await second;

        expect(result.isSuccess, isTrue);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          0,
        );
      },
    );

    test(
      'sale revenue applies the relaunch multiplier from pre-sale state',
      () async {
        final seed = seededSave(
          clock.now,
          cash: 1000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.375,
              rigs: placements(n1: RigTier.t1),
            ),
            carbon: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.25,
              rigs: siteRig(carbonCell, RigTier.t1),
            ),
            frozen: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.25,
              rigs: siteRig(frozenCell, RigTier.t1),
            ),
          ),
        ).copyWith(relaunchCount: 1);
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seed,
        );
        // Homeworld 0.375*4 + 0.25*3 = 2.25 unrounded, ×1.5 -> 3.375,
        // floored to 3; Lunar 0.25*6*1.5 = 2.25 floored to 2.
        final expectedRevenue =
            controller.state.saleValue(_content, MiningPlanetId.homeworld) +
            controller.state.saleValue(_content, MiningPlanetId.lunarFrontier);

        final result = await controller.sellAllCargo();

        expect(expectedRevenue, 5);
        expect(result.revenue, expectedRevenue);
        expect(controller.state.cash, 1000 + expectedRevenue);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          0,
        );
        expect(
          controller.state.sites[MiningSiteId.carbonRidge]!.storedAmount,
          0,
        );
        expect(
          controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount,
          0,
        );
      },
    );
  });

  group('stockpile sales and keep thresholds', () {
    Map<ResourceType, int> stockMap(Map<ResourceType, int> values) => {
      for (final resource in ResourceType.values)
        resource: values[resource] ?? 0,
    };

    Map<ResourceType, int?> keepMap(Map<ResourceType, int?> values) => {
      for (final resource in ResourceType.values)
        resource: values.containsKey(resource) ? values[resource] : 0,
    };

    Future<MiningController> reloadController() async {
      final reloaded = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(reloaded.recoveredFromInvalidSave, isFalse);
      return reloaded;
    }

    test('keep 0 credits exactly the sum of per-planet saleValue', () async {
      final repository = CountingMiningSaveRepository();
      final seed = seededSave(
        clock.now,
        cash: 1000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        sites: sitesFor(
          landing: site(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 2.7,
            rigs: placements(n1: RigTier.t1),
          ),
          frozen: site(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 1.4,
            rigs: siteRig(frozenCell, RigTier.t1),
          ),
        ),
      ).copyWith(relaunchCount: 1);
      final controller = await controllerOver(repository, seed: seed);
      final before = controller.state;
      final expectedRevenue =
          before.saleValue(_content, MiningPlanetId.homeworld) +
          before.saleValue(_content, MiningPlanetId.lunarFrontier);
      expect(expectedRevenue, 28);
      final savesBefore = repository.saveCount;

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, expectedRevenue);
      expect(result.kept, isEmpty);
      expect(result.sold, {ResourceType.gold: 2.7, ResourceType.waterIce: 1.4});
      expect(controller.state.cash, 1000 + expectedRevenue);
      expect(controller.state.stock, stockMap(const {}));
      expect(repository.saveCount, savesBefore + 1);
      final reloaded = await reloadController();
      expect(reloaded.state.cash, 1028);
      expect(reloaded.state.stock, stockMap(const {}));
      expect(reloaded.state.keep, keepMap(const {}));
      expect(reloaded.state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
      expect(reloaded.state.sites[MiningSiteId.frozenBasin]!.storedAmount, 0);
    });

    test('the stock floor pools excess resources into one total', () async {
      final repository = CountingMiningSaveRepository();
      final seed =
          seededSave(
            clock.now,
            cash: 1000,
            sites: sitesFor(
              landing: site(stage: MiningSiteStage.built),
              carbon: site(stage: MiningSiteStage.built),
              granite: site(stage: MiningSiteStage.built),
            ),
          ).copyWith(
            relaunchCount: 1,
            stock: stockMap(const {
              ResourceType.coal: 2,
              ResourceType.stone: 2,
            }),
            keep: keepMap(const {ResourceType.coal: 1, ResourceType.stone: 1}),
          );
      final controller = await controllerOver(repository, seed: seed);
      final plan = MiningSalePlan.of(_content, controller.state);
      expect(plan.revenue, 12);
      expect(plan.soldFromStock, {ResourceType.coal: 1, ResourceType.stone: 1});
      expect(plan.kept, isEmpty);
      final savesBefore = repository.saveCount;

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, plan.revenue);
      expect(result.sold, {ResourceType.coal: 1, ResourceType.stone: 1});
      expect(result.kept, isEmpty);
      expect(controller.state.cash, 1000 + plan.revenue);
      expect(controller.state.stock[ResourceType.coal], 1);
      expect(controller.state.stock[ResourceType.stone], 1);
      expect(repository.saveCount, savesBefore + 1);
      final reloaded = await reloadController();
      expect(reloaded.state.cash, 1012);
      expect(reloaded.state.stock[ResourceType.coal], 1);
      expect(reloaded.state.stock[ResourceType.stone], 1);
      expect(reloaded.state.keep[ResourceType.coal], 1);
      expect(reloaded.state.keep[ResourceType.stone], 1);
    });

    test('the stock floor is separate from the cargo floors', () async {
      final repository = CountingMiningSaveRepository();
      final seed =
          seededSave(
            clock.now,
            cash: 1000,
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 0.125,
                rigs: placements(n1: RigTier.t1),
              ),
              carbon: site(stage: MiningSiteStage.built),
            ),
          ).copyWith(
            relaunchCount: 1,
            stock: stockMap(const {ResourceType.coal: 2}),
            keep: keepMap(const {ResourceType.coal: 1}),
          );
      final controller = await controllerOver(repository, seed: seed);
      final plan = MiningSalePlan.of(_content, controller.state);
      expect(plan.revenue, 4);
      expect(plan.soldFromStock, {ResourceType.coal: 1});
      expect(plan.kept, isEmpty);
      final savesBefore = repository.saveCount;

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, plan.revenue);
      expect(controller.state.cash, 1000 + plan.revenue);
      expect(controller.state.stock[ResourceType.coal], 1);
      expect(repository.saveCount, savesBefore + 1);
      final reloaded = await reloadController();
      expect(reloaded.state.cash, 1004);
      expect(reloaded.state.stock[ResourceType.coal], 1);
      expect(reloaded.state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    });

    test(
      'the preview plan equals the sale result at the same instant',
      () async {
        final seed = deployedLandingBasinState(
          clock.now,
        ).copyWith(cash: 1000, keep: keepMap(const {ResourceType.gold: 5}));
        final controller = await controllerOver(
          CountingMiningSaveRepository(),
          seed: seed,
        );
        clock.now = clock.now.add(const Duration(seconds: 50));
        controller.refresh();
        final preview = MiningSalePlan.of(_content, controller.state);
        expect(preview.kept, {ResourceType.gold: 5});
        expect(preview.stockAfter[ResourceType.gold], 5);
        expect(preview.revenue, 5);

        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isTrue);
        expect(result.revenue, preview.revenue);
        expect(result.kept, preview.kept);
        expect(result.sold, preview.sold);
        expect(controller.state.cash, 1000 + preview.revenue);
        expect(controller.state.stock[ResourceType.gold], 5);
        final reloaded = await reloadController();
        expect(reloaded.state.cash, 1005);
        expect(reloaded.state.stock[ResourceType.gold], 5);
      },
    );

    test(
      'the tap-time plan wins when accrual crosses a keep boundary',
      () async {
        final repository = CountingMiningSaveRepository();
        final seed = seededSave(
          clock.now,
          cash: 1000,
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.95,
              rigs: placements(n1: RigTier.t1),
            ),
          ),
        ).copyWith(keep: keepMap(const {ResourceType.gold: 500}));
        final controller = await controllerOver(repository, seed: seed);
        controller.refresh();
        final published = controller.state;
        expect(published.sites[MiningSiteId.landingBasin]!.storedAmount, 0.95);
        expect(published.stock[ResourceType.gold], 0);
        final preview = MiningSalePlan.of(_content, published);
        expect(preview.kept, isEmpty);
        expect(preview.revenue, 3);

        clock.now = clock.now.add(const Duration(seconds: 1));
        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isTrue);
        expect(result.kept, {ResourceType.gold: 1});
        expect(result.sold, {ResourceType.gold: 0.075});
        expect(result.revenue, lessThan(preview.revenue));
        expect(controller.state.cash, 1000 + result.revenue!);
        expect(controller.state.stock[ResourceType.gold], 1);
        final reloaded = await reloadController();
        expect(reloaded.state.cash, controller.state.cash);
        expect(reloaded.state.stock[ResourceType.gold], 1);
        expect(reloaded.state.keep[ResourceType.gold], 500);
      },
    );

    test(
      'setting keep N moves units into stock and survives a reload',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 1000,
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 12.5,
                rigs: placements(n1: RigTier.t1),
              ),
            ),
          ),
        );
        final savesBefore = repository.saveCount;

        final edited = await controller.setKeepThreshold(ResourceType.gold, 5);

        expect(edited.isSuccess, isTrue);
        expect(controller.state.keep[ResourceType.gold], 5);
        expect(repository.saveCount, savesBefore + 1);
        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isTrue);
        expect(result.revenue, 30);
        expect(result.kept, {ResourceType.gold: 5});
        expect(result.sold, {ResourceType.gold: 7.5});
        expect(controller.state.cash, 1030);
        expect(controller.state.stock[ResourceType.gold], 5);
        expect(repository.saveCount, savesBefore + 2);
        final reloaded = await reloadController();
        expect(reloaded.state.cash, 1030);
        expect(reloaded.state.stock[ResourceType.gold], 5);
        expect(reloaded.state.keep[ResourceType.gold], 5);
        expect(
          reloaded.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          0,
        );
      },
    );

    test('lowering keep then selling sells the excess stock', () async {
      final repository = CountingMiningSaveRepository();
      final seed = seededSave(clock.now, cash: 1000).copyWith(
        stock: stockMap(const {ResourceType.gold: 8}),
        keep: keepMap(const {ResourceType.gold: 10}),
      );
      final controller = await controllerOver(repository, seed: seed);
      final savesBefore = repository.saveCount;

      final edited = await controller.setKeepThreshold(ResourceType.gold, 3);

      expect(edited.isSuccess, isTrue);
      expect(controller.state.keep[ResourceType.gold], 3);
      expect(controller.state.stock[ResourceType.gold], 8);
      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 20);
      expect(result.kept, isEmpty);
      expect(result.sold, {ResourceType.gold: 5});
      expect(controller.state.cash, 1020);
      expect(controller.state.stock[ResourceType.gold], 3);
      expect(repository.saveCount, savesBefore + 2);
      final reloaded = await reloadController();
      expect(reloaded.state.cash, 1020);
      expect(reloaded.state.stock[ResourceType.gold], 3);
      expect(reloaded.state.keep[ResourceType.gold], 3);
    });

    test('sale exactly filling cash succeeds and survives a reload', () async {
      final maxCash = kIsWeb
          ? 0x1fffffffffffff
          : int.parse('9223372036854775807');
      final seed = seededSave(clock.now, cash: maxCash - 4).copyWith(
        stock: stockMap(const {ResourceType.gold: 1}),
        keep: keepMap(const {ResourceType.gold: 0}),
      );
      final controller = await controllerOver(
        CountingMiningSaveRepository(),
        seed: seed,
      );

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 4);
      expect(controller.state.cash, maxCash);
      expect(controller.state.stock[ResourceType.gold], 0);
      final reloaded = await reloadController();
      expect(reloaded.state.cash, maxCash);
      expect(reloaded.state.stock[ResourceType.gold], 0);
    });

    test(
      'sale fails without writing when revenue would overflow cash',
      () async {
        final repository = CountingMiningSaveRepository();
        final maxCash = kIsWeb
            ? 0x1fffffffffffff
            : int.parse('9223372036854775807');
        final seed = seededSave(clock.now, cash: maxCash).copyWith(
          stock: stockMap(const {ResourceType.gold: 1}),
          keep: keepMap(const {ResourceType.gold: 0}),
        );
        final controller = await controllerOver(repository, seed: seed);
        final before = controller.state.toJson();
        final savesBefore = repository.saveCount;

        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isFalse);
        expect(result.message, 'Cash balance cannot hold this sale.');
        expect(result.revenue, isNull);
        expect(result.sold, isNull);
        expect(controller.state.toJson(), before);
        expect(repository.saveCount, savesBefore);
      },
    );

    test(
      'sale fails without writing when exact revenue exceeds cash range',
      () async {
        final repository = CountingMiningSaveRepository();
        final seed = seededSave(clock.now, cash: 0).copyWith(
          stock: stockMap({
            ResourceType.gold: int.parse('2305843009213693952'),
          }),
          keep: keepMap(const {ResourceType.gold: 0}),
        );
        final controller = await controllerOver(repository, seed: seed);
        final before = controller.state.toJson();
        final savesBefore = repository.saveCount;

        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isFalse);
        expect(result.message, 'Cash balance cannot hold this sale.');
        expect(result.revenue, isNull);
        expect(result.sold, isNull);
        expect(controller.state.toJson(), before);
        expect(repository.saveCount, savesBefore);
      },
    );

    test('sale exactly filling stock under ALL survives a reload', () async {
      final maxStock = kIsWeb
          ? 0x1fffffffffffff
          : int.parse('9223372036854775807');
      final seed =
          seededSave(
            clock.now,
            cash: 0,
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 1,
                rigs: placements(n1: RigTier.t1),
              ),
            ),
          ).copyWith(
            stock: stockMap({ResourceType.gold: maxStock - 1}),
            keep: keepMap(const {ResourceType.gold: null}),
          );
      final controller = await controllerOver(
        CountingMiningSaveRepository(),
        seed: seed,
      );

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 0);
      expect(result.kept, {ResourceType.gold: 1});
      expect(controller.state.stock[ResourceType.gold], maxStock);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0,
      );
      final reloaded = await reloadController();
      expect(reloaded.state.stock[ResourceType.gold], maxStock);
      expect(reloaded.state.keep[ResourceType.gold], isNull);
    });

    test(
      'sale fails without writing when ALL cannot hold the kept balance',
      () async {
        final repository = CountingMiningSaveRepository();
        final maxStock = kIsWeb
            ? 0x1fffffffffffff
            : int.parse('9223372036854775807');
        final seed =
            seededSave(
              clock.now,
              cash: 0,
              sites: sitesFor(
                landing: site(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                  storedAmount: 1,
                  rigs: placements(n1: RigTier.t1),
                ),
              ),
            ).copyWith(
              stock: stockMap({ResourceType.gold: maxStock}),
              keep: keepMap(const {ResourceType.gold: null}),
            );
        final controller = await controllerOver(repository, seed: seed);
        final before = controller.state.toJson();
        final savesBefore = repository.saveCount;

        final result = await controller.sellAllCargo();

        expect(result.isSuccess, isFalse);
        expect(result.message, 'Stock balance cannot hold this sale.');
        expect(result.revenue, isNull);
        expect(result.sold, isNull);
        expect(controller.state.toJson(), before);
        expect(repository.saveCount, savesBefore);
      },
    );

    test('ALL keeps every whole unit and sells only the fraction', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          cash: 1000,
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 12.5,
              rigs: placements(n1: RigTier.t1),
            ),
          ),
        ),
      );

      final edited = await controller.setKeepThreshold(ResourceType.gold, null);

      expect(edited.isSuccess, isTrue);
      expect(controller.state.keep[ResourceType.gold], isNull);
      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 2);
      expect(result.kept, {ResourceType.gold: 12});
      expect(result.sold, {ResourceType.gold: 0.5});
      expect(controller.state.cash, 1002);
      expect(controller.state.stock[ResourceType.gold], 12);
      final reloaded = await reloadController();
      expect(reloaded.state.cash, 1002);
      expect(reloaded.state.stock[ResourceType.gold], 12);
      expect(reloaded.state.keep[ResourceType.gold], isNull);
    });

    test(
      'undiscovered resources and negative keep are rejected without saving',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(clock.now),
        );
        final before = controller.state.toJson();
        final savesBefore = repository.saveCount;

        final undiscovered = await controller.setKeepThreshold(
          ResourceType.coal,
          5,
        );
        expect(undiscovered.isSuccess, isFalse);
        expect(undiscovered.message, 'Resource not discovered.');
        final negative = await controller.setKeepThreshold(
          ResourceType.gold,
          -1,
        );
        expect(negative.isSuccess, isFalse);
        expect(negative.message, 'Keep must be zero or more.');

        expect(controller.state.toJson(), before);
        expect(repository.saveCount, savesBefore);
      },
    );

    test('a sale that keeps everything succeeds with revenue 0', () async {
      final repository = CountingMiningSaveRepository();
      final seed = seededSave(
        clock.now,
        cash: 1000,
        sites: sitesFor(
          landing: site(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 5,
            rigs: placements(n1: RigTier.t1),
          ),
        ),
      ).copyWith(keep: keepMap(const {ResourceType.gold: 10}));
      final controller = await controllerOver(repository, seed: seed);
      final savesBefore = repository.saveCount;

      final result = await controller.sellAllCargo();

      expect(result.isSuccess, isTrue);
      expect(result.revenue, 0);
      expect(result.kept, {ResourceType.gold: 5});
      expect(result.sold, isEmpty);
      expect(controller.state.cash, 1000);
      expect(controller.state.stock[ResourceType.gold], 5);
      expect(repository.saveCount, savesBefore + 1);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0,
      );
      final reloaded = await reloadController();
      expect(reloaded.state.cash, 1000);
      expect(reloaded.state.stock[ResourceType.gold], 5);
      expect(reloaded.state.keep[ResourceType.gold], 10);
      expect(reloaded.state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    });
  });

  group('mastery and save ordering', () {
    test(
      'final Mars and Ceres commissions master the planet without a reward',
      () async {
        for (final (planet, lastSite) in [
          (MiningPlanetId.marsFrontier, MiningSiteId.cobaltChasm),
          (MiningPlanetId.ceresFrontier, MiningSiteId.iridiumSpire),
        ]) {
          final planetDefinition = _content.planet(planet);
          final priorPlanets = <MiningPlanetId>[];
          for (
            MiningPlanetId? current = planet;
            current != null;
            current = _content.planet(current).unlockRequiredMasteryPlanetId
          ) {
            priorPlanets.insert(0, current);
          }
          final controller = await controllerOver(
            MiningSaveRepository(),
            seed: seededSave(
              clock.now,
              cash: 50000,
              technology: const TechnologyLevels(surveying: 5),
              unlockedPlanets: priorPlanets.toSet(),
              activePlanet: planet,
              docks: {
                ...docksFor(),
                planet: dock(b1: RigTier.t1, b2: RigTier.t1),
              },
              sites: {
                ...sitesFor(),
                for (final id in priorPlanets.map(
                  (id) => _content.planet(id).sites.first.id,
                ))
                  id: site(stage: MiningSiteStage.built),
                for (final definition in planetDefinition.sites.take(
                  planetDefinition.sites.length - 1,
                ))
                  definition.id: site(
                    stage: MiningSiteStage.built,
                    commissioned: true,
                  ),
                lastSite: site(
                  stage: MiningSiteStage.built,
                  mines: commissionedMines(),
                ),
              },
            ),
          );

          final result = await controller.deployRig(
            DockBayId.b1,
            lastSite,
            motherlodeCell(lastSite),
          );

          expect(result.isSuccess, isTrue, reason: planet.name);
          expect(result.message, isNull, reason: planet.name);
          expect(result.masteredPlanetId, planet, reason: planet.name);
          expect(controller.state.cash, 50000, reason: planet.name);
          expect(
            _content.isPlanetMastered(
              planet,
              controller.state.sites.entries
                  .where((entry) => entry.value.commissioned)
                  .map((entry) => entry.key),
            ),
            isTrue,
            reason: planet.name,
          );
        }
      },
    );

    test(
      'final first Io commission pays once on Motherlode arrival and survives '
      'recall and reload',
      () async {
        final reward = _content
            .planet(MiningPlanetId.ioFrontier)
            .masteryRewardCash;
        final repository = MiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 50000,
            technology: const TechnologyLevels(surveying: 5),
            unlockedPlanets: MiningPlanetId.values.toSet(),
            activePlanet: MiningPlanetId.ioFrontier,
            docks: {
              ...docksFor(),
              MiningPlanetId.ioFrontier: dock(b1: RigTier.t1, b2: RigTier.t1),
            },
            sites: sitesFor(
              landing: site(stage: MiningSiteStage.built),
              frozen: site(stage: MiningSiteStage.built),
              ochre: site(stage: MiningSiteStage.built),
              nickel: site(stage: MiningSiteStage.built),
              sulfur: site(stage: MiningSiteStage.built, commissioned: true),
              cinnabar: site(stage: MiningSiteStage.built, commissioned: true),
              osmium: site(
                stage: MiningSiteStage.built,
                mines: commissionedMines(),
              ),
            ),
          ),
        );
        final osmium = MiningSiteId.osmiumCaldera;
        final motherlode = motherlodeCell(osmium);

        // A staffed pocket is production, not commissioning.
        final pocket = await controller.deployRig(
          DockBayId.b1,
          osmium,
          osmiumCell,
        );
        expect(pocket.isSuccess, isTrue);
        expect(pocket.masteredPlanetId, isNull);
        expect(pocket.message, isNull);
        expect(controller.state.sites[osmium]!.commissioned, isFalse);
        expect(controller.state.cash, 50000);

        expect(
          (await controller.recallRig(osmium, osmiumCell)).isSuccess,
          isTrue,
        );
        final first = await controller.deployRig(
          DockBayId.b1,
          osmium,
          motherlode,
        );
        expect(
          first.message,
          'Io mastered — +${formatMiningCash(reward)} cash.',
        );
        expect(first.masteredPlanetId, MiningPlanetId.ioFrontier);
        expect(controller.state.sites[osmium]!.commissioned, isTrue);
        expect(controller.state.cash, 50000 + reward);

        // Recall keeps commissioning and history; redeploy never repays.
        expect(
          (await controller.recallRig(osmium, motherlode)).isSuccess,
          isTrue,
        );
        expect(controller.state.sites[osmium]!.commissioned, isTrue);
        final redeploy = await controller.deployRig(
          DockBayId.b1,
          osmium,
          motherlode,
        );
        expect(redeploy.isSuccess, isTrue);
        expect(redeploy.message, isNull);
        expect(redeploy.masteredPlanetId, isNull);
        expect(controller.state.cash, 50000 + reward);

        await controller.checkpoint();
        final reloaded = MiningController(
          content: _content,
          repository: repository,
          nowUtc: clock.call,
        );
        await reloaded.initialize();
        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state.sites[osmium]!.commissioned, isTrue);
        expect(reloaded.state.cash, 50000 + reward);
        expect(reloaded.state.relaunchCount, 0);
      },
    );

    test('failure results never carry mastery metadata', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(clock.now, docks: docksFor(homeworld: dock())),
      );

      final result = await controller.deployRig(
        DockBayId.b1,
        MiningSiteId.landingBasin,
        n1Cell,
      );

      expect(result.isSuccess, isFalse);
      expect(result.message, 'Dock bay is empty.');
      expect(result.masteredPlanetId, isNull);
    });

    test(
      'failed save leaves rig movement unpublished and later action can proceed',
      () async {
        final repository = ThrowingFirstSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(clock.now),
        );
        final before = controller.state.toJson();
        final first = controller.spawnRig();
        final second = controller.spawnRig();

        await expectLater(first, throwsStateError);
        await repository.secondSaveStarted.future;
        expect(controller.state.toJson(), before);
        repository.allowSecondSave.complete();
        expect((await second).isSuccess, isTrue);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b3],
          RigTier.t1,
        );
      },
    );

    test('checkpoint persists flat docks and sites after accrual', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: deployedLandingBasinState(clock.now),
      );
      clock.now = clock.now.add(const Duration(seconds: 10));

      await controller.checkpoint();

      final prefs = await SharedPreferences.getInstance();
      final raw =
          jsonDecode(prefs.getString(MiningSaveRepository.saveKey)!)
              as Map<String, Object?>;
      expect(raw['cash'], 100);
      expect(raw['lastAccruedAtUtc'], clock.now.toIso8601String());
      final landing = (raw['sites']! as Map<String, Object?>)['landingBasin'];
      expect((landing! as Map<String, Object?>)['storedAmount'], 1.25);
    });

    test('resume returns the pending summary only once', () async {
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: deployedLandingBasinState(clock.now),
      );
      clock.now = clock.now.add(const Duration(seconds: 10));

      final summary = await controller.resume();

      expect(summary!.produced[ResourceType.gold], 1.25);
      expect(await controller.resume(), isNull);
    });

    test('resume keeps elapsed time for a zero-production segment', () async {
      final controller = await controllerOver(MiningSaveRepository());
      final boundary = clock.now.add(const Duration(minutes: 4));
      clock.now = boundary;

      final summary = await controller.resume(atUtc: boundary);

      expect(summary, isNotNull);
      expect(summary!.elapsedAway, const Duration(minutes: 4));
      expect(summary.totalProduced, 0);
      expect(summary.produced, isEmpty);
    });
  });

  group('relaunch', () {
    MiningSave finalPlanetMasteredState() => seededSave(
      clock.now,
      technology: const TechnologyLevels(surveying: 5),
      unlockedPlanets: MiningPlanetId.values.toSet(),
      activePlanet: MiningPlanetId.values.last,
      sites: {
        for (final planetId in MiningPlanetId.values)
          for (final definition in _content.planet(planetId).sites)
            definition.id: site(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
      },
    );

    test('fails before the final planet is mastered without saving', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(clock.now),
      );

      final result = await controller.relaunch();

      expect(result.isSuccess, isFalse);
      expect(
        result.message,
        'Master ${_content.planet(_content.finalPlanetId).name} first.',
      );
      expect(controller.state.relaunchCount, 0);
      expect(repository.saveCount, 0);
    });

    test('after final mastery it restarts the run at count 1', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: finalPlanetMasteredState(),
      );

      final result = await controller.relaunch();

      expect(result.isSuccess, isTrue);
      expect(result.message, 'Relaunch 1 — sales ×1.5.');
      expect(
        controller.state,
        MiningSave.initial(nowUtc: clock(), relaunchCount: 1),
      );
      expect(repository.saveCount, 1);
    });

    test('relaunch empties the stock and keep', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: finalPlanetMasteredState().copyWith(
          stock: {
            for (final resource in ResourceType.values)
              resource: switch (resource) {
                ResourceType.gold => 5,
                ResourceType.osmium => 2,
                _ => 0,
              },
          },
          keep: {
            for (final resource in ResourceType.values)
              resource: switch (resource) {
                ResourceType.gold => 3,
                ResourceType.coal => 10,
                ResourceType.osmium => null,
                _ => 0,
              },
          },
        ),
      );

      final result = await controller.relaunch();

      expect(result.isSuccess, isTrue);
      expect(controller.state.stock.values, everyElement(0));
      expect(controller.state.keep.values, everyElement(0));
      expect(
        controller.state,
        MiningSave.initial(nowUtc: clock.now, relaunchCount: 1),
      );
      final reloaded = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(reloaded.recoveredFromInvalidSave, isFalse);
      expect(
        reloaded.state,
        MiningSave.initial(nowUtc: clock.now, relaunchCount: 1),
      );
    });

    test(
      'two unawaited relaunches yield one success and one gate failure',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: finalPlanetMasteredState(),
        );

        final first = controller.relaunch();
        final second = controller.relaunch();
        final firstResult = await first;
        final secondResult = await second;

        expect(firstResult.isSuccess, isTrue);
        expect(firstResult.message, 'Relaunch 1 — sales ×1.5.');
        expect(secondResult.isSuccess, isFalse);
        expect(
          secondResult.message,
          'Master ${_content.planet(_content.finalPlanetId).name} first.',
        );
        expect(controller.state.relaunchCount, 1);
        expect(repository.saveCount, 1);
      },
    );

    test(
      're-mastering the final planet in run 2 pays again, then relaunches to 2',
      () async {
        final firstRun = await controllerOver(
          CountingMiningSaveRepository(),
          seed: finalPlanetMasteredState(),
        );
        expect((await firstRun.relaunch()).isSuccess, isTrue);

        // Run 2 replays the near-mastery fixture carrying the persisted count.
        final rewardCash = _content
            .planet(MiningPlanetId.ioFrontier)
            .masteryRewardCash;
        final runTwo = await controllerOver(
          CountingMiningSaveRepository(),
          seed: seededSave(
            clock.now,
            cash: 50000,
            technology: const TechnologyLevels(surveying: 5),
            unlockedPlanets: MiningPlanetId.values.toSet(),
            activePlanet: MiningPlanetId.ioFrontier,
            docks: {
              ...docksFor(),
              MiningPlanetId.ioFrontier: dock(b1: RigTier.t1, b2: RigTier.t1),
            },
            sites: sitesFor(
              landing: site(stage: MiningSiteStage.built, commissioned: true),
              frozen: site(stage: MiningSiteStage.built, commissioned: true),
              ochre: site(stage: MiningSiteStage.built, commissioned: true),
              nickel: site(stage: MiningSiteStage.built, commissioned: true),
              sulfur: site(stage: MiningSiteStage.built, commissioned: true),
              cinnabar: site(stage: MiningSiteStage.built, commissioned: true),
              osmium: site(
                stage: MiningSiteStage.built,
                mines: commissionedMines(),
              ),
            ),
          ).copyWith(relaunchCount: 1),
        );

        final reward = await runTwo.deployRig(
          DockBayId.b1,
          MiningSiteId.osmiumCaldera,
          motherlodeCell(MiningSiteId.osmiumCaldera),
        );
        expect(
          reward.message,
          'Io mastered — +${formatMiningCash(rewardCash)} cash.',
        );
        expect(runTwo.state.cash, 50000 + rewardCash);

        final result = await runTwo.relaunch();
        expect(result.isSuccess, isTrue);
        expect(result.message, 'Relaunch 2 — sales ×2.');
        expect(
          runTwo.state,
          MiningSave.initial(nowUtc: clock(), relaunchCount: 2),
        );
      },
    );
  });

  group('starter-rig reachability', () {
    test('two unmerged starter rigs reach the Landing Basin Motherlode with no '
        'purchases', () async {
      final controller = await controllerOver(MiningSaveRepository());
      const landing = MiningSiteId.landingBasin;
      final site = _content.site(landing);
      Iterable<MiningDepositDefinition> band(int size) =>
          site.deposits.where((deposit) => deposit.size == size);
      MiningGridCell cellOf(MiningDepositDefinition deposit) =>
          site.perimeterCellsByDeposit[deposit]!.first;
      final pocketCells = [for (final deposit in band(1)) cellOf(deposit)];

      expect(controller.state.docks[MiningPlanetId.homeworld], {
        DockBayId.b1: RigTier.t1,
        DockBayId.b2: RigTier.t1,
        DockBayId.b3: null,
        DockBayId.b4: null,
      });

      for (final (bay, cell) in [
        (DockBayId.b1, pocketCells[0]),
        (DockBayId.b2, pocketCells[1]),
      ]) {
        expect(
          (await controller.deployRig(bay, landing, cell)).isSuccess,
          isTrue,
        );
      }
      expect(controller.state.sites[landing]!.commissioned, isFalse);
      clock.now = clock.now.add(const Duration(seconds: 90));
      controller.refresh();
      expect(
        controller.state.sites[landing]!.mines
            .where((mine) => mine.everExhausted)
            .length,
        2,
      );

      // Sell, recall each dry-band rig, and redeploy it one band deeper;
      // both starter rigs are reused, so no purchase is ever needed.
      Future<void> digBand(
        Iterable<MiningDepositDefinition> deposits,
        Duration wait,
      ) async {
        expect((await controller.sellAllCargo()).isSuccess, isTrue);
        final cells = [for (final deposit in deposits.take(2)) cellOf(deposit)];
        final previous = [
          for (final placement
              in controller.state.sites[landing]!.rigPlacements)
            placement.cell,
        ];
        for (final cell in cells) {
          expect(
            (await controller.recallRig(
              landing,
              previous.removeAt(0),
            )).isSuccess,
            isTrue,
          );
          expect(
            (await controller.deployRig(DockBayId.b1, landing, cell)).isSuccess,
            isTrue,
          );
        }
        clock.now = clock.now.add(wait);
        controller.refresh();
      }

      await digBand(band(2), const Duration(seconds: 360));
      expect(
        controller.state.sites[landing]!.mines
            .where((mine) => mine.everExhausted)
            .length,
        4,
      );
      await digBand(band(3), const Duration(seconds: 1440));
      expect(
        controller.state.sites[landing]!.mines
            .where((mine) => mine.everExhausted)
            .length,
        6,
      );

      expect((await controller.sellAllCargo()).isSuccess, isTrue);
      final motherlode = motherlodeCell(landing);
      expect(
        (await controller.recallRig(
          landing,
          controller.state.sites[landing]!.rigPlacements.first.cell,
        )).isSuccess,
        isTrue,
      );
      expect(
        (await controller.deployRig(
          DockBayId.b1,
          landing,
          motherlode,
        )).isSuccess,
        isTrue,
      );

      final state = controller.state;
      expect(state.sites[landing]!.commissioned, isTrue);
      expect(state.sites[landing]!.rigPlacements, hasLength(2));
      expect(
        uniqueAdjacentDeposit(deposits: site.deposits, cell: motherlode)!.size,
        4,
      );
      expect(state.technology, const TechnologyLevels());
      // Only sale income was added: each band stops producing when its HP
      // runs out inside the wait — 2 × 60 s of pockets, 2 × 270 s of seams
      // and 2 × 960 s of lodes at 4 cash per unit.
      expect(state.cash, 100 + ((15 + 135 + 720) * 4).floor());
      expect(
        state.docks[MiningPlanetId.homeworld]!.values.whereType<RigTier>(),
        isEmpty,
      );
      expect(state.unlockedPlanetIds, {MiningPlanetId.homeworld});
      expect(state.sites[MiningSiteId.carbonRidge]!.isBuilt, isFalse);
      expect(state.sites[MiningSiteId.graniteCrater]!.isBuilt, isFalse);
    });
  });

  group('mine progress preservation', () {
    test(
      'sale, recall, upgrade and reload keep mine list order and values',
      () async {
        final deadline = clock.now.add(const Duration(hours: 1));
        final mines = commissionedMines();
        mines[0] = const MineProgress(remainingHp: 60, everExhausted: true);
        mines[1] = MineProgress(
          remainingHp: 0,
          refillAtUtc: deadline,
          everExhausted: true,
        );
        final repository = MiningSaveRepository(content: finiteMineContent);
        final controller = await controllerOver(
          repository,
          content: finiteMineContent,
          seed: seededSave(
            clock.now,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t1, b2: RigTier.t1),
            ),
            sites: sitesFor(
              landing: SiteProgress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 50,
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t1, cell: n1Cell),
                ],
                mines: mines,
              ),
            ),
          ),
        );

        expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);

        final deploy = await controller.deployRig(
          DockBayId.b2,
          MiningSiteId.landingBasin,
          n2Cell,
        );
        expect(deploy.isSuccess, isTrue);
        expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);

        final sale = await controller.sellAllCargo();
        expect(sale.isSuccess, isTrue);
        expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);

        final recall = await controller.recallRig(
          MiningSiteId.landingBasin,
          n2Cell,
        );
        expect(recall.isSuccess, isTrue);
        expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);

        final upgrade = await controller.upgradePlacedRig(
          DockBayId.b2,
          MiningSiteId.landingBasin,
          n1Cell,
        );
        expect(upgrade.isSuccess, isTrue);
        expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);

        await controller.checkpoint();
        final reloaded = MiningController(
          content: finiteMineContent,
          repository: repository,
          nowUtc: clock.call,
        );
        await reloaded.initialize();

        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state.sites[MiningSiteId.landingBasin]!.mines, mines);
      },
    );

    test('relaunch resets every mine to the pristine list', () async {
      final mines = commissionedMines();
      mines[0] = const MineProgress(remainingHp: 60, everExhausted: true);
      final mastery = seededSave(
        clock.now,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: MiningPlanetId.values.toSet(),
        activePlanet: MiningPlanetId.values.last,
        sites: {
          for (final planetId in MiningPlanetId.values)
            for (final definition in _content.planet(planetId).sites)
              definition.id: site(
                stage: MiningSiteStage.built,
                commissioned: true,
              ),
        },
      );
      final seed = mastery.copyWith(
        sites: {
          ...mastery.sites,
          MiningSiteId.landingBasin: mastery.sites[MiningSiteId.landingBasin]!
              .copyWith(mines: mines),
        },
      );
      final controller = await controllerOver(
        MiningSaveRepository(),
        content: _content,
        seed: seed,
      );
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.mines[0],
        const MineProgress(remainingHp: 60, everExhausted: true),
      );

      final relaunch = await controller.relaunch();

      expect(relaunch.isSuccess, isTrue);
      for (final progress in controller.state.sites.values) {
        expect(progress.mines, MineProgress.pristineList);
        expect(identical(progress.mines, MineProgress.pristineList), isTrue);
      }
    });
  });

  group('finite mine exhaustion and refill', () {
    test('accrues to dry, survives sale/recall/redeploy/upgrade and refills '
        'across a reload', () async {
      final repository = MiningSaveRepository(content: finiteMineContent);
      final controller = await controllerOver(
        repository,
        content: finiteMineContent,
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: dock()),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              mines: commissionedMines(),
            ),
          ),
        ),
      );
      final landing = MiningSiteId.landingBasin;

      expect((await controller.spawnRig()).dockBayId, DockBayId.b1);
      expect((await controller.spawnRig()).dockBayId, DockBayId.b2);
      expect(
        (await controller.deployRig(DockBayId.b1, landing, n1Cell)).isSuccess,
        isTrue,
      );
      expect(
        (await controller.deployRig(DockBayId.b2, landing, n3Cell)).isSuccess,
        isTrue,
      );

      // Pocket 0 has 100 HP and drains 10/s at T1, so it is dry exactly at
      // the ten-second window end while the unlimited pocket keeps working.
      clock.now = clock.now.add(const Duration(seconds: 10));
      controller.refresh();
      var progress = controller.state.sites[landing]!;
      expect(progress.storedAmount, 2.5);
      expect(progress.mines[0].remainingHp, 0);
      expect(progress.mines[0].everExhausted, isTrue);
      final refillAt = progress.mines[0].refillAtUtc;
      expect(refillAt, clock.now.add(const Duration(hours: 2)));
      expect(progress.mines[3], const MineProgress());

      final sale = await controller.sellAllCargo();
      expect(sale.isSuccess, isTrue);
      expect(sale.revenue, 10);
      expect(controller.state.sites[landing]!.storedAmount, 0);
      expect(controller.state.sites[landing]!.mines[0].remainingHp, 0);
      expect(controller.state.sites[landing]!.mines[0].refillAtUtc, refillAt);

      final recall = await controller.recallRig(landing, n1Cell);
      expect(recall.isSuccess, isTrue);
      expect(
        controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
        RigTier.t1,
      );
      expect(controller.state.sites[landing]!.mines[0].remainingHp, 0);

      final redeploy = await controller.deployRig(
        DockBayId.b1,
        landing,
        n1Cell,
      );
      expect(redeploy.isSuccess, isTrue);
      expect(controller.state.sites[landing]!.mines[0].remainingHp, 0);
      expect(controller.state.sites[landing]!.mines[0].refillAtUtc, refillAt);

      // The upgrade action accrues the preceding second at the old T1 rate,
      // then the following window uses the new T2 rate.
      expect((await controller.spawnRig()).dockBayId, DockBayId.b1);
      clock.now = clock.now.add(const Duration(seconds: 1));
      final upgrade = await controller.upgradePlacedRig(
        DockBayId.b1,
        landing,
        n3Cell,
      );
      expect(upgrade.isSuccess, isTrue);
      progress = controller.state.sites[landing]!;
      expect(progress.storedAmount, 0.125);
      expect(
        progress.rigPlacements
            .singleWhere((placement) => placement.cell == n3Cell)
            .tier,
        RigTier.t2,
      );
      expect(progress.mines[0].remainingHp, 0);

      clock.now = clock.now.add(const Duration(seconds: 1));
      controller.refresh();
      expect(controller.state.sites[landing]!.storedAmount, 0.3125);

      clock.now = clock.now.add(const Duration(seconds: 2));
      await controller.checkpoint();
      expect(controller.state.sites[landing]!.storedAmount, 0.6875);
      expect(
        finiteMineContent.effectiveSiteCapacity(
          landing,
          miningRigContributions(
            site: finiteMineContent.site(landing),
            placements: controller.state.sites[landing]!.rigPlacements,
          ),
          0,
        ),
        2250,
      );

      final reloaded = MiningController(
        content: finiteMineContent,
        repository: repository,
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(reloaded.recoveredFromInvalidSave, isFalse);
      expect(reloaded.state, controller.state);
      progress = reloaded.state.sites[landing]!;
      expect(progress.storedAmount, 0.6875);
      expect(progress.mines[0].remainingHp, 0);
      expect(progress.mines[0].refillAtUtc, refillAt);
      expect(progress.mines[0].everExhausted, isTrue);

      // Two hours after depletion the idle mine refills at the exact
      // boundary while the other mine kept producing throughout the reload.
      final reloadedAt = clock.now;
      final idleSeconds =
          refillAt!.difference(reloadedAt).inMicroseconds /
          Duration.microsecondsPerSecond;
      clock.now = refillAt;
      final summary = await reloaded.resume();
      expect(summary, isNotNull);
      progress = reloaded.state.sites[landing]!;
      expect(
        progress.storedAmount,
        closeTo(0.6875 + 0.1875 * idleSeconds, 1e-9),
      );
      expect(progress.mines[0].remainingHp, isNull);
      expect(progress.mines[0].refillAtUtc, isNull);
      expect(progress.mines[0].everExhausted, isTrue);
      expect(progress.mines[3], const MineProgress());

      clock.now = clock.now.add(const Duration(seconds: 1));
      reloaded.refresh();
      progress = reloaded.state.sites[landing]!;
      expect(
        progress.storedAmount,
        closeTo(0.6875 + 0.1875 * idleSeconds + 0.3125, 1e-9),
      );
      expect(progress.mines[0].remainingHp, 90);
      expect(progress.mines[0].everExhausted, isTrue);
    });

    test(
      'Extraction research changes rate only after its action boundary',
      () async {
        final controller = await controllerOver(
          MiningSaveRepository(content: finiteMineContent),
          content: finiteMineContent,
          seed: seededSave(
            clock.now,
            cash: 300,
            docks: docksFor(homeworld: dock()),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: [MiningRigPlacement(tier: RigTier.t1, cell: n3Cell)],
              ),
            ),
          ),
        );

        clock.now = clock.now.add(const Duration(seconds: 1));
        final research = await controller.purchaseTechnology(
          TechnologyTrack.extraction,
        );
        expect(research.isSuccess, isTrue);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          0.125,
        );
        expect(controller.state.technology.extraction, 1);

        clock.now = clock.now.add(const Duration(seconds: 1));
        controller.refresh();
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          closeTo(0.2625, 1e-9),
        );
      },
    );

    test('failed placement on a dry mine does not publish accrual', () async {
      final deadline = clock.now.add(const Duration(hours: 1));
      final secondCell = _landingSite
          .perimeterCellsByDeposit[_landingSite.deposits[0]]!
          .firstWhere((cell) => cell != n1Cell);
      final controller = await controllerOver(
        MiningSaveRepository(content: finiteMineContent),
        content: finiteMineContent,
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: dock(b1: RigTier.t1)),
          sites: sitesFor(
            landing: SiteProgress(
              stage: MiningSiteStage.built,
              commissioned: false,
              storedAmount: 0,
              rigPlacements: [
                MiningRigPlacement(tier: RigTier.t1, cell: n1Cell),
              ],
              mines: [
                MineProgress(
                  remainingHp: 0,
                  refillAtUtc: deadline,
                  everExhausted: true,
                ),
                ...MineProgress.pristineList.skip(1),
              ],
            ),
          ),
        ),
      );
      final before = controller.state.toJson();
      clock.now = clock.now.add(const Duration(seconds: 5));

      final rejected = await controller.deployRig(
        DockBayId.b1,
        MiningSiteId.landingBasin,
        secondCell,
      );

      expect(rejected.isSuccess, isFalse);
      expect(rejected.message, 'This resource already has its maximum rigs.');
      expect(controller.state.toJson(), before);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.mines[0].remainingHp,
        0,
      );
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.mines[0].refillAtUtc,
        deadline,
      );
    });

    test('failed persistence after accrual keeps the previous state', () async {
      final seed = seededSave(
        clock.now,
        docks: docksFor(homeworld: dock(b1: RigTier.t5)),
        sites: sitesFor(landing: site(stage: MiningSiteStage.built)),
      );
      await MiningSaveRepository(content: finiteMineContent).save(seed);
      final repository = AlwaysFailingSaveRepository(
        content: finiteMineContent,
      );
      final controller = MiningController(
        content: finiteMineContent,
        repository: repository,
        nowUtc: clock.call,
      );
      await controller.initialize();
      final before = controller.state.toJson();
      clock.now = clock.now.add(const Duration(seconds: 10));

      await expectLater(controller.spawnRig(), throwsStateError);

      expect(controller.state.toJson(), before);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.mines,
        MineProgress.pristineList,
      );
    });
  });

  group('rig moves', () {
    final landing = _content.site(MiningSiteId.landingBasin);
    List<MiningGridCell> cellsOn(int mineIndex) =>
        landing.perimeterCellsByDeposit[landing.deposits[mineIndex]]!.toList();

    test(
      'public deploy, merge, upgrade, move and recall survive reload',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 100,
            docks: docksFor(homeworld: dock(b1: RigTier.t1)),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                mines: commissionedMines(),
              ),
            ),
          ),
        );
        final pocket = cellsOn(0).first;
        final otherPocket = cellsOn(1).first;
        final thirdPocket = cellsOn(2).first;
        expect(
          (await controller.deployRig(
            DockBayId.b1,
            MiningSiteId.landingBasin,
            pocket,
          )).isSuccess,
          isTrue,
        );
        expect(repository.saveCount, 1);

        clock.now = clock.now.add(const Duration(seconds: 10));
        controller.refresh();
        final before = controller.state.sites[MiningSiteId.landingBasin]!;
        expect(before.storedAmount, 1.25);
        final result = await controller.moveRig(
          MiningSiteId.landingBasin,
          pocket,
          otherPocket,
        );

        expect(result.isSuccess, isTrue);
        expect(result.message, isNull);
        expect(result.masteredPlanetId, isNull);
        expect(repository.saveCount, 2, reason: 'the move saves exactly once');
        expect(controller.state.cash, 100);
        expect(
          controller.state.docks[MiningPlanetId.homeworld],
          dock(),
          reason: 'a move uses no dock bay and charges no cash',
        );
        final moved = controller.state.sites[MiningSiteId.landingBasin]!;
        expect(moved.rigPlacements, [
          MiningRigPlacement(tier: RigTier.t1, cell: otherPocket),
        ]);
        expect(moved.commissioned, isFalse);
        expect(moved.mines, before.mines);
        expect(moved.storedAmount, 1.25);
        expect(controller.state.lastAccruedAtUtc, clock.now);

        // The move itself must be on disk: reload before any other mutation, so
        // a later sale/recall cannot mask a save that kept the old placement.
        final reloadedAfterMove = MiningController(
          content: _content,
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );
        await reloadedAfterMove.initialize();
        expect(reloadedAfterMove.recoveredFromInvalidSave, isFalse);
        expect(reloadedAfterMove.state, controller.state);
        expect(
          reloadedAfterMove
              .state
              .sites[MiningSiteId.landingBasin]!
              .rigPlacements,
          [MiningRigPlacement(tier: RigTier.t1, cell: otherPocket)],
          reason: 'the moved tier and cell persist',
        );
        expect(
          reloadedAfterMove
              .state
              .sites[MiningSiteId.landingBasin]!
              .storedAmount,
          1.25,
          reason: 'exact cargo persists with the move',
        );

        // Buy, merge, then upgrade: two T1 dock rigs merge into T2, and one
        // bought T1 fuses into the placed T1 to raise it to T2.
        expect((await controller.spawnRig()).isSuccess, isTrue);
        expect((await controller.spawnRig()).isSuccess, isTrue);
        expect(controller.state.cash, 50);
        expect(
          (await controller.mergeDockRigs(
            DockBayId.b1,
            DockBayId.b2,
          )).isSuccess,
          isTrue,
        );
        expect(controller.state.docks[MiningPlanetId.homeworld], {
          DockBayId.b1: null,
          DockBayId.b2: RigTier.t2,
          DockBayId.b3: null,
          DockBayId.b4: null,
        });
        expect((await controller.spawnRig()).isSuccess, isTrue);
        expect(controller.state.cash, 25);
        expect(
          (await controller.upgradePlacedRig(
            DockBayId.b1,
            MiningSiteId.landingBasin,
            otherPocket,
          )).isSuccess,
          isTrue,
        );
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          [MiningRigPlacement(tier: RigTier.t2, cell: otherPocket)],
        );

        // The upgraded tier travels with the rig, not the cell.
        expect(
          (await controller.moveRig(
            MiningSiteId.landingBasin,
            otherPocket,
            thirdPocket,
          )).isSuccess,
          isTrue,
        );
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          [MiningRigPlacement(tier: RigTier.t2, cell: thirdPocket)],
        );
        final savesBeforeRecall = repository.saveCount;

        // Cargo cannot fit the zero-rig post-recall capacity, so sell first.
        final sale = await controller.sellAllCargo();
        expect(sale.isSuccess, isTrue);
        expect(
          (await controller.recallRig(
            MiningSiteId.landingBasin,
            thirdPocket,
          )).isSuccess,
          isTrue,
        );
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          isEmpty,
        );
        expect(controller.state.docks[MiningPlanetId.homeworld], {
          DockBayId.b1: RigTier.t2,
          DockBayId.b2: RigTier.t2,
          DockBayId.b3: null,
          DockBayId.b4: null,
        });
        expect(controller.state.cash, 25 + sale.revenue!);
        expect(repository.saveCount, savesBeforeRecall + 2);

        final reloaded = MiningController(
          content: _content,
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );
        await reloaded.initialize();
        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state, controller.state);
        expect(
          reloaded.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t2,
          reason: 'the recalled upgraded rig survives reload',
        );
      },
    );

    test('a full site and a capped mine move their own rig', () async {
      final seam = cellsOn(6);
      final otherSeam = cellsOn(7);
      final rigs = [
        MiningRigPlacement(tier: RigTier.t1, cell: seam[0]),
        MiningRigPlacement(tier: RigTier.t2, cell: seam[1]),
        MiningRigPlacement(tier: RigTier.t1, cell: otherSeam[0]),
        MiningRigPlacement(tier: RigTier.t3, cell: cellsOn(0).first),
      ];
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: rigs,
            ),
          ),
        ),
      );

      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        hasLength(4),
      );
      final view = MineSiteView.from(
        state: controller.state,
        content: _content,
        siteId: MiningSiteId.landingBasin,
        selectedBayId: null,
        isBusy: false,
      );
      expect(
        view.moveOutcome(seam[0], seam[2]).isLegal,
        isTrue,
        reason: 'highlights match the controller at the site and mine cap',
      );
      final result = await controller.moveRig(
        MiningSiteId.landingBasin,
        seam[0],
        seam[2],
      );

      expect(result.isSuccess, isTrue);
      expect(controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: seam[2]),
        MiningRigPlacement(tier: RigTier.t2, cell: seam[1]),
        MiningRigPlacement(tier: RigTier.t1, cell: otherSeam[0]),
        MiningRigPlacement(tier: RigTier.t3, cell: cellsOn(0).first),
      ]);
    });

    test('invalid moves fail without saving or publishing', () async {
      final repository = CountingMiningSaveRepository();
      final seam = cellsOn(6);
      final otherSeam = cellsOn(7);
      final carbon = _content.site(MiningSiteId.carbonRidge);
      final carbonPocket =
          carbon.perimeterCellsByDeposit[carbon.deposits.first]!.first;
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: dock(b1: RigTier.t1)),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: seam[0]),
                MiningRigPlacement(tier: RigTier.t1, cell: otherSeam[0]),
                MiningRigPlacement(tier: RigTier.t1, cell: otherSeam[1]),
                MiningRigPlacement(tier: RigTier.t1, cell: cellsOn(0).first),
              ],
            ),
            carbon: site(
              stage: MiningSiteStage.built,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: carbonPocket)],
            ),
            frozen: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: frozenCell)],
            ),
          ),
        ),
      );
      final before = controller.state;
      final beforeJson = before.toJson();

      // A rejected move still accrues a candidate to this later instant, so
      // publishing it would change both the cargo and the saved anchor.
      clock.now = clock.now.add(const Duration(seconds: 10));
      final candidate = controller.simulation.accrue(before, clock.now).state;
      expect(candidate.lastAccruedAtUtc, clock.now);
      expect(
        candidate.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(before.sites[MiningSiteId.landingBasin]!.storedAmount),
      );

      Future<void> expectRejected(
        MiningSiteId siteId,
        MiningGridCell from,
        MiningGridCell to,
        String message,
      ) async {
        final result = await controller.moveRig(siteId, from, to);
        expect(result.isSuccess, isFalse, reason: message);
        expect(result.message, message);
        expect(result.masteredPlanetId, isNull);
        expect(repository.saveCount, 0, reason: message);
        expect(controller.state.toJson(), beforeJson, reason: message);
      }

      await expectRejected(
        MiningSiteId.landingBasin,
        seam[0],
        otherSeam[2],
        'This resource already has its maximum rigs.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        seam[0],
        otherSeam[0],
        'Grid cell is already occupied.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        seam[0],
        const MiningGridCell(1, 20),
        'Place the rig next to a single resource.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        seam[0],
        const MiningGridCell(12, 0),
        'Choose a valid grid cell.',
      );
      await expectRejected(
        MiningSiteId.carbonRidge,
        carbonPocket,
        motherlodeCell(MiningSiteId.carbonRidge),
        'Exhaust 2 pockets to dig deeper · 0/2',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        cellsOn(3).first,
        seam[0],
        'Grid cell is empty.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        seam[0],
        seam[0],
        'Choose a different grid cell.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        cellsOn(3).first,
        cellsOn(3).first,
        'Grid cell is empty.',
      );
      await expectRejected(
        MiningSiteId.frozenBasin,
        frozenCell,
        firstPerimeterCell(MiningSiteId.frozenBasin),
        'Site is not on the active planet.',
      );
      await expectRejected(
        MiningSiteId.graniteCrater,
        n1Cell,
        n2Cell,
        'Build this site first.',
      );

      expect(controller.state.lastAccruedAtUtc, before.lastAccruedAtUtc);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        before.sites[MiningSiteId.landingBasin]!.storedAmount,
      );
    });

    test('a full dock does not block a move and keeps every bay', () async {
      final fullDock = {for (final bay in DockBayId.values) bay: RigTier.t2};
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: fullDock),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: n1Cell)],
            ),
          ),
        ),
      );

      final result = await controller.moveRig(
        MiningSiteId.landingBasin,
        n1Cell,
        n2Cell,
      );

      expect(result.isSuccess, isTrue);
      expect(controller.state.docks[MiningPlanetId.homeworld], fullDock);
    });

    test(
      'a smaller mine needs exact cargo to fit, including remainders',
      () async {
        final lode = cellsOn(10);
        final seam = cellsOn(6);
        final lodeRig = [MiningRigPlacement(tier: RigTier.t1, cell: lode[0])];

        // Seeded at the lode rig's 2,700 capacity; the move target holds 1,800.
        SiteProgress withExact(MiningAmount exact) => site(
          stage: MiningSiteStage.built,
          commissioned: true,
          rigs: lodeRig,
        ).withAccruedCargo(exact, 2700);

        Future<MiningController> controllerWith(SiteProgress landingProgress) =>
            controllerOver(
              MiningSaveRepository(),
              seed: seededSave(
                clock.now,
                docks: docksFor(),
                sites: sitesFor(landing: landingProgress),
              ),
            );

        final exactController = await controllerWith(
          withExact(MiningAmount.decimal(1800)),
        );
        final fit = await exactController.moveRig(
          MiningSiteId.landingBasin,
          lode[0],
          seam[0],
        );
        expect(fit.isSuccess, isTrue, reason: fit.message);
        expect(
          exactController.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          1800,
        );

        // A fractional remainder below the 1,800 seam capacity still fits.
        final fractionalExact =
            MiningAmount.decimal(1799) + MiningAmount.readRemainder('23/27');
        final fractionalFit = withExact(fractionalExact);
        expect(fractionalFit.cargoRemainder, isNotNull);
        final fitController = await controllerWith(fractionalFit);
        final fractionalFitResult = await fitController.moveRig(
          MiningSiteId.landingBasin,
          lode[0],
          seam[0],
        );
        expect(
          fractionalFitResult.isSuccess,
          isTrue,
          reason: fractionalFitResult.message,
        );
        expect(
          fitController
              .state
              .sites[MiningSiteId.landingBasin]!
              .exactStoredAmount,
          fractionalExact,
        );

        // Above the same capacity the exact amount must sell first. The
        // remainder is below double precision, so the display double reads
        // exactly 1,800: only exact arithmetic can reject this move.
        final repository = CountingMiningSaveRepository();
        final overExact =
            MiningAmount.decimal(1800) +
            MiningAmount.readRemainder('1/10000000000000');
        final overCargo = withExact(overExact);
        expect(overCargo.storedAmount, 1800);
        expect(overCargo.storedAmount > 1800, isFalse);
        expect(overCargo.cargoRemainder, isNotNull);
        final overController = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            docks: docksFor(),
            sites: sitesFor(landing: overCargo),
          ),
        );
        final rejected = await overController.moveRig(
          MiningSiteId.landingBasin,
          lode[0],
          seam[0],
        );
        expect(rejected.isSuccess, isFalse);
        expect(rejected.message, 'Sell cargo before moving this rig.');
        expect(repository.saveCount, 0);
        expect(
          overController
              .state
              .sites[MiningSiteId.landingBasin]!
              .exactStoredAmount,
          overExact,
        );

        expect((await overController.sellAllCargo()).isSuccess, isTrue);
        final afterSale = await overController.moveRig(
          MiningSiteId.landingBasin,
          lode[0],
          seam[0],
        );
        expect(afterSale.isSuccess, isTrue);
        expect(
          overController.state.sites[MiningSiteId.landingBasin]!.storedAmount,
          0,
        );
      },
    );

    test('a larger mine preserves exact stored cargo', () async {
      final seam = cellsOn(6);
      final lode = cellsOn(10);
      final exact =
          MiningAmount.decimal(1799) + MiningAmount.readRemainder('23/27');
      final progress = site(
        stage: MiningSiteStage.built,
        commissioned: true,
        rigs: [MiningRigPlacement(tier: RigTier.t1, cell: seam[0])],
      ).withAccruedCargo(exact, 1800);
      expect(progress.cargoRemainder, isNotNull);
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(),
          sites: sitesFor(landing: progress),
        ),
      );

      final result = await controller.moveRig(
        MiningSiteId.landingBasin,
        seam[0],
        lode[0],
      );

      expect(result.isSuccess, isTrue, reason: result.message);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.exactStoredAmount,
        exact,
      );
    });

    test('dry and live moves keep mine history and working rates', () async {
      final deadline = clock.now.add(const Duration(hours: 1));
      final mines = commissionedMines();
      mines[0] = MineProgress(
        remainingHp: 0,
        refillAtUtc: deadline,
        everExhausted: true,
      );
      mines[1] = const MineProgress(remainingHp: 400, everExhausted: true);
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          docks: docksFor(),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: cellsOn(1).first),
              ],
              mines: mines,
            ),
          ),
        ),
      );
      MineSiteView view() => MineSiteView.from(
        state: controller.state,
        content: _content,
        siteId: MiningSiteId.landingBasin,
        selectedBayId: null,
        isBusy: false,
      );

      expect(view().rate, 0.125);
      expect(view().rigs.single.isIdle, isFalse);
      expect(
        view().moveOutcome(cellsOn(1).first, cellsOn(0).first).isLegal,
        isTrue,
        reason: 'a dry destination is a legal move target',
      );

      final toDry = await controller.moveRig(
        MiningSiteId.landingBasin,
        cellsOn(1).first,
        cellsOn(0).first,
      );
      expect(toDry.isSuccess, isTrue);
      expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);
      expect(view().rate, 0);
      expect(view().rigs.single.isIdle, isTrue);
      expect(view().deposits.first.remainingHp, 0);

      final toLive = await controller.moveRig(
        MiningSiteId.landingBasin,
        cellsOn(0).first,
        cellsOn(1).first,
      );
      expect(toLive.isSuccess, isTrue);
      expect(view().rate, 0.125);
      expect(view().rigs.single.isIdle, isFalse);
      expect(controller.state.sites[MiningSiteId.landingBasin]!.mines, mines);
    });

    test('elapsed accrual then a rejected save retries as one move', () async {
      final repository = ThrowingFirstSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: deployedLandingBasinState(clock.now),
      );
      clock.now = clock.now.add(const Duration(seconds: 10));
      final before = controller.state.toJson();

      final first = controller.moveRig(
        MiningSiteId.landingBasin,
        n1Cell,
        n2Cell,
      );
      await expectLater(first, throwsStateError);
      expect(controller.state.toJson(), before);

      final retry = controller.moveRig(
        MiningSiteId.landingBasin,
        n1Cell,
        n2Cell,
      );
      await repository.secondSaveStarted.future;
      repository.allowSecondSave.complete();
      final result = await retry;

      expect(result.isSuccess, isTrue);
      expect(controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: n2Cell),
      ]);
      expect(controller.state.lastAccruedAtUtc, clock.now);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        1.25,
        reason: 'the one successful move accrues the elapsed window once',
      );
      expect(controller.state.cash, 100);
    });

    test('a first Motherlode arrival by move masters and pays once', () async {
      final reward = _content
          .planet(MiningPlanetId.ioFrontier)
          .masteryRewardCash;
      final osmium = MiningSiteId.osmiumCaldera;
      final osmiumSite = _content.site(osmium);
      final secondPocket =
          osmiumSite.perimeterCellsByDeposit[osmiumSite.deposits[1]]!.first;
      final controller = await controllerOver(
        MiningSaveRepository(),
        seed: seededSave(
          clock.now,
          cash: 50000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: MiningPlanetId.values.toSet(),
          activePlanet: MiningPlanetId.ioFrontier,
          docks: docksFor(),
          sites: sitesFor(
            landing: site(stage: MiningSiteStage.built),
            frozen: site(stage: MiningSiteStage.built),
            ochre: site(stage: MiningSiteStage.built),
            nickel: site(stage: MiningSiteStage.built),
            sulfur: site(stage: MiningSiteStage.built, commissioned: true),
            cinnabar: site(stage: MiningSiteStage.built, commissioned: true),
            osmium: site(
              stage: MiningSiteStage.built,
              mines: commissionedMines(),
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: osmiumCell)],
            ),
          ),
        ),
      );
      final motherlode = motherlodeCell(osmium);

      // Moving between pockets changes position only: no commission, no reward.
      final withinPockets = await controller.moveRig(
        osmium,
        osmiumCell,
        secondPocket,
      );
      expect(withinPockets.isSuccess, isTrue);
      expect(withinPockets.message, isNull);
      expect(withinPockets.masteredPlanetId, isNull);
      expect(controller.state.sites[osmium]!.commissioned, isFalse);
      expect(controller.state.cash, 50000);

      final first = await controller.moveRig(osmium, secondPocket, motherlode);
      expect(first.isSuccess, isTrue);
      expect(first.message, 'Io mastered — +${formatMiningCash(reward)} cash.');
      expect(first.masteredPlanetId, MiningPlanetId.ioFrontier);
      expect(controller.state.sites[osmium]!.commissioned, isTrue);
      expect(controller.state.cash, 50000 + reward);

      // Leaving and returning to the Motherlode never pays twice.
      expect(
        (await controller.moveRig(osmium, motherlode, secondPocket)).isSuccess,
        isTrue,
      );
      final again = await controller.moveRig(osmium, secondPocket, motherlode);
      expect(again.isSuccess, isTrue);
      expect(again.message, isNull);
      expect(again.masteredPlanetId, isNull);
      expect(controller.state.cash, 50000 + reward);
    });

    test(
      'view move outcomes agree with controller success and rejection',
      () async {
        final lode = cellsOn(10);
        final seam = cellsOn(6);
        final controller = await controllerOver(
          MiningSaveRepository(),
          seed: seededSave(
            clock.now,
            docks: docksFor(),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 2000,
                rigs: [MiningRigPlacement(tier: RigTier.t1, cell: lode[0])],
              ),
            ),
          ),
        );
        final view = MineSiteView.from(
          state: controller.state,
          content: _content,
          siteId: MiningSiteId.landingBasin,
          selectedBayId: null,
          isBusy: false,
        );

        expect(view.moveOutcome(lode[0], seam[0]).isLegal, isFalse);
        expect(
          view.moveOutcome(lode[0], seam[0]).message,
          'Sell cargo before moving this rig.',
        );
        final rejected = await controller.moveRig(
          MiningSiteId.landingBasin,
          lode[0],
          seam[0],
        );
        expect(rejected.isSuccess, isFalse);
        expect(rejected.message, 'Sell cargo before moving this rig.');

        expect((await controller.sellAllCargo()).isSuccess, isTrue);
        final soldView = MineSiteView.from(
          state: controller.state,
          content: _content,
          siteId: MiningSiteId.landingBasin,
          selectedBayId: null,
          isBusy: false,
        );
        expect(soldView.moveOutcome(lode[0], seam[0]).isLegal, isTrue);
        final moved = await controller.moveRig(
          MiningSiteId.landingBasin,
          lode[0],
          seam[0],
        );
        expect(moved.isSuccess, isTrue);
      },
    );
  });

  group('placed rig merges', () {
    final landing = _content.site(MiningSiteId.landingBasin);
    List<MiningGridCell> cellsOn(int mineIndex) =>
        landing.perimeterCellsByDeposit[landing.deposits[mineIndex]]!.toList();
    final pocket = cellsOn(0).first;
    final secondPocket = cellsOn(1).first;
    final thirdPocket = cellsOn(2).first;
    final fourthPocket = cellsOn(3).first;
    final emptyPocket = cellsOn(4).first;
    final motherlode = motherlodeCell(MiningSiteId.landingBasin);

    Future<MiningController> controllerForDirection(
      MiningSaveRepository repository,
      SiteProgress progress,
    ) => controllerOver(
      repository,
      seed: seededSave(
        clock.now,
        docks: docksFor(),
        sites: sitesFor(landing: progress),
      ),
    );

    SiteProgress directionFixture() => site(
      stage: MiningSiteStage.built,
      commissioned: true,
      rigs: [
        MiningRigPlacement(tier: RigTier.t2, cell: pocket),
        MiningRigPlacement(tier: RigTier.t2, cell: motherlode),
      ],
    );

    test('a source before the target merges into the target position without '
        'commissioning', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: dock(b1: RigTier.t2)),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: false,
              rigs: [
                MiningRigPlacement(tier: RigTier.t2, cell: pocket),
                MiningRigPlacement(tier: RigTier.t1, cell: secondPocket),
                MiningRigPlacement(tier: RigTier.t2, cell: thirdPocket),
                MiningRigPlacement(tier: RigTier.t1, cell: fourthPocket),
              ],
            ),
          ),
        ),
      );

      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
      );

      final result = await controller.mergePlacedRigs(
        MiningSiteId.landingBasin,
        pocket,
        thirdPocket,
      );

      expect(result.isSuccess, isTrue, reason: result.message);
      expect(result.message, isNull);
      expect(result.dockBayId, isNull);
      expect(result.masteredPlanetId, isNull);
      expect(repository.saveCount, 1, reason: 'a merge saves exactly once');
      expect(controller.state.cash, 100);
      expect(
        controller.state.docks[MiningPlanetId.homeworld],
        dock(b1: RigTier.t2),
      );
      expect(controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: secondPocket),
        MiningRigPlacement(tier: RigTier.t3, cell: thirdPocket),
        MiningRigPlacement(tier: RigTier.t1, cell: fourthPocket),
      ]);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
      );

      final reloaded = MiningController(
        content: _content,
        repository: MiningSaveRepository(),
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(reloaded.recoveredFromInvalidSave, isFalse);
      expect(reloaded.state, controller.state);
      expect(
        reloaded.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
      );
    });

    test(
      'a source after the target keeps order, cash, docks, commission and mines',
      () async {
        final repository = CountingMiningSaveRepository();
        final mines = commissionedMines();
        mines[0] = MineProgress(
          remainingHp: 0,
          refillAtUtc: clock.now.add(const Duration(hours: 1)),
          everExhausted: true,
        );
        mines[1] = const MineProgress(remainingHp: 40, everExhausted: true);
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 250,
            docks: docksFor(
              homeworld: dock(b1: RigTier.t2, b3: RigTier.t4),
            ),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: [
                  MiningRigPlacement(tier: RigTier.t1, cell: pocket),
                  MiningRigPlacement(tier: RigTier.t2, cell: secondPocket),
                  MiningRigPlacement(tier: RigTier.t1, cell: motherlode),
                ],
                mines: mines,
              ),
            ),
          ),
        );
        final before = controller.state;
        final beforeMines = before.sites[MiningSiteId.landingBasin]!.mines;
        final beforeCommissioned = {
          for (final entry in before.sites.entries)
            entry.key: entry.value.commissioned,
        };

        final result = await controller.mergePlacedRigs(
          MiningSiteId.landingBasin,
          motherlode,
          pocket,
        );

        expect(result.isSuccess, isTrue, reason: result.message);
        expect(result.message, isNull);
        expect(result.dockBayId, isNull);
        expect(result.masteredPlanetId, isNull);
        expect(repository.saveCount, 1);
        final after = controller.state.sites[MiningSiteId.landingBasin]!;
        expect(after.rigPlacements, [
          MiningRigPlacement(tier: RigTier.t2, cell: pocket),
          MiningRigPlacement(tier: RigTier.t2, cell: secondPocket),
        ]);
        expect(after.commissioned, isTrue);
        expect(controller.state.cash, before.cash);
        expect(controller.state.docks, before.docks);
        expect(
          controller.state.docks[MiningPlanetId.homeworld],
          dock(b1: RigTier.t2, b3: RigTier.t4),
        );
        expect({
          for (final entry in controller.state.sites.entries)
            entry.key: entry.value.commissioned,
        }, beforeCommissioned);
        expect(after.mines, beforeMines);
        expect(after.mines, hasLength(14));
        for (var i = 0; i < after.mines.length; i++) {
          expect(after.mines[i].remainingHp, beforeMines[i].remainingHp);
          expect(after.mines[i].refillAtUtc, beforeMines[i].refillAtUtc);
          expect(after.mines[i].everExhausted, beforeMines[i].everExhausted);
        }

        final reloaded = MiningController(
          content: _content,
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );
        await reloaded.initialize();
        expect(reloaded.recoveredFromInvalidSave, isFalse);
        expect(reloaded.state, controller.state);
      },
    );

    test(
      'preserves exact stored cargo through projection when a remainder exists',
      () async {
        final exact =
            MiningAmount.decimal(1799) + MiningAmount.readRemainder('23/27');
        final progress = directionFixture().withAccruedCargo(exact, 6750);
        expect(progress.cargoRemainder, isNotNull);
        final repository = CountingMiningSaveRepository();
        final controller = await controllerForDirection(repository, progress);
        expect(controller.recoveredFromInvalidSave, isFalse);
        final before = controller.state.sites[MiningSiteId.landingBasin]!;
        expect(before.cargoRemainder, isNotNull);
        final beforeRemainders =
            before.toJson()['accrualRemainders']! as Map<String, Object?>;
        expect(beforeRemainders['cargo'], isNotNull);

        // Merging onto the pocket lowers capacity to 1,800; the exact amount
        // still fits and keeps its persisted remainder.
        final result = await controller.mergePlacedRigs(
          MiningSiteId.landingBasin,
          motherlode,
          pocket,
        );

        expect(result.isSuccess, isTrue, reason: result.message);
        expect(repository.saveCount, 1);
        final after = controller.state.sites[MiningSiteId.landingBasin]!;
        expect(after.rigPlacements, [
          MiningRigPlacement(tier: RigTier.t3, cell: pocket),
        ]);
        expect(after.exactStoredAmount, exact);
        expect(after.cargoRemainder, isNotNull);
        final afterRemainders =
            after.toJson()['accrualRemainders']! as Map<String, Object?>;
        expect(afterRemainders['cargo'], isNotNull);
        expect(
          _content.effectiveSiteCapacity(
            MiningSiteId.landingBasin,
            miningRigContributions(
              site: landing,
              placements: after.rigPlacements,
            ),
            0,
          ),
          1800,
        );
      },
    );

    test('accrual runs before the merge', () async {
      final repository = CountingMiningSaveRepository();
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          docks: docksFor(),
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: pocket),
                MiningRigPlacement(tier: RigTier.t1, cell: secondPocket),
              ],
            ),
          ),
        ),
      );
      clock.now = clock.now.add(const Duration(seconds: 10));
      final accrued = controller.simulation
          .accrue(controller.state, clock.now)
          .state;
      expect(accrued.lastAccruedAtUtc, clock.now);
      expect(
        accrued.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(0),
      );

      final result = await controller.mergePlacedRigs(
        MiningSiteId.landingBasin,
        pocket,
        secondPocket,
      );

      expect(result.isSuccess, isTrue, reason: result.message);
      expect(repository.saveCount, 1);
      expect(controller.state.lastAccruedAtUtc, clock.now);
      expect(
        controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        accrued.sites[MiningSiteId.landingBasin]!.storedAmount,
      );
      expect(controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t2, cell: secondPocket),
      ]);
    });

    test(
      'merging two placed T4 rigs makes the next default spawn a T2',
      () async {
        final repository = CountingMiningSaveRepository();
        final controller = await controllerOver(
          repository,
          seed: seededSave(
            clock.now,
            cash: 100,
            docks: docksFor(homeworld: dock()),
            sites: sitesFor(
              landing: site(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: [
                  MiningRigPlacement(tier: RigTier.t4, cell: pocket),
                  MiningRigPlacement(tier: RigTier.t4, cell: secondPocket),
                ],
              ),
            ),
          ),
        );

        final result = await controller.mergePlacedRigs(
          MiningSiteId.landingBasin,
          pocket,
          secondPocket,
        );

        expect(result.isSuccess, isTrue, reason: result.message);
        expect(
          controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          [MiningRigPlacement(tier: RigTier.t5, cell: secondPocket)],
        );
        final spawn = await controller.spawnRig();

        expect(spawn.isSuccess, isTrue);
        expect(spawn.message, 'T2 rig spawned.');
        expect(controller.state.cash, 50);
        expect(
          controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t2,
        );
      },
    );

    test('invalid merges fail without saving or publishing', () async {
      final repository = CountingMiningSaveRepository();
      final frozenSite = _content.site(MiningSiteId.frozenBasin);
      final frozenPocket =
          frozenSite.perimeterCellsByDeposit[frozenSite.deposits.first]!.first;
      final frozenSecondPocket =
          frozenSite.perimeterCellsByDeposit[frozenSite.deposits[1]]!.first;
      final controller = await controllerOver(
        repository,
        seed: seededSave(
          clock.now,
          docks: docksFor(homeworld: dock(b1: RigTier.t2)),
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: sitesFor(
            landing: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              // Pre-merge capacity is 9,000; merging the T1 pocket pair leaves
              // 8,550, so 8,700 fits the seed but not the post-merge layout.
              storedAmount: 8700,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: pocket),
                MiningRigPlacement(tier: RigTier.t1, cell: secondPocket),
                MiningRigPlacement(tier: RigTier.t5, cell: thirdPocket),
                MiningRigPlacement(tier: RigTier.t5, cell: fourthPocket),
              ],
            ),
            frozen: site(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigs: [
                MiningRigPlacement(tier: RigTier.t1, cell: frozenPocket),
                MiningRigPlacement(tier: RigTier.t1, cell: frozenSecondPocket),
              ],
            ),
          ),
        ),
      );
      final before = controller.state;
      final beforeJson = before.toJson();

      Future<void> expectRejected(
        MiningSiteId siteId,
        MiningGridCell from,
        MiningGridCell to,
        String message,
      ) async {
        final result = await controller.mergePlacedRigs(siteId, from, to);
        expect(result.isSuccess, isFalse, reason: message);
        expect(result.message, message);
        expect(result.dockBayId, isNull);
        expect(result.masteredPlanetId, isNull);
        expect(repository.saveCount, 0, reason: message);
        expect(controller.state.toJson(), beforeJson, reason: message);
      }

      await expectRejected(
        MiningSiteId.graniteCrater,
        pocket,
        secondPocket,
        'Build this site first.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        pocket,
        thirdPocket,
        'Rigs must be the same tier.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        thirdPocket,
        fourthPocket,
        'T5 rigs cannot merge.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        pocket,
        pocket,
        'Choose a different grid cell.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        emptyPocket,
        pocket,
        'Grid cell is empty.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        pocket,
        emptyPocket,
        'Grid cell is empty.',
      );
      await expectRejected(
        MiningSiteId.frozenBasin,
        frozenPocket,
        frozenSecondPocket,
        'Site is not on the active planet.',
      );
      await expectRejected(
        MiningSiteId.landingBasin,
        pocket,
        secondPocket,
        'Sell cargo before merging these rigs.',
      );
    });

    test('merge direction decides whether cargo fits', () async {
      // Exactly 1,800 cargo fits both directions at base tech.
      final pocketTargetRepository = CountingMiningSaveRepository();
      final pocketTarget = await controllerForDirection(
        pocketTargetRepository,
        site(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 1800,
          rigs: [
            MiningRigPlacement(tier: RigTier.t2, cell: pocket),
            MiningRigPlacement(tier: RigTier.t2, cell: motherlode),
          ],
        ),
      );
      final ontoMotherlode = await pocketTarget.mergePlacedRigs(
        MiningSiteId.landingBasin,
        pocket,
        motherlode,
      );
      expect(ontoMotherlode.isSuccess, isTrue, reason: ontoMotherlode.message);
      expect(pocketTargetRepository.saveCount, 1);
      final motherlodeSite =
          pocketTarget.state.sites[MiningSiteId.landingBasin]!;
      expect(motherlodeSite.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t3, cell: motherlode),
      ]);
      expect(motherlodeSite.storedAmount, 1800);
      expect(
        _content.effectiveSiteCapacity(
          MiningSiteId.landingBasin,
          miningRigContributions(
            site: landing,
            placements: motherlodeSite.rigPlacements,
          ),
          0,
        ),
        7200,
      );

      final motherlodeSourceRepository = CountingMiningSaveRepository();
      final motherlodeSource = await controllerForDirection(
        motherlodeSourceRepository,
        site(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 1800,
          rigs: [
            MiningRigPlacement(tier: RigTier.t2, cell: pocket),
            MiningRigPlacement(tier: RigTier.t2, cell: motherlode),
          ],
        ),
      );
      final ontoPocket = await motherlodeSource.mergePlacedRigs(
        MiningSiteId.landingBasin,
        motherlode,
        pocket,
      );
      expect(ontoPocket.isSuccess, isTrue, reason: ontoPocket.message);
      expect(motherlodeSourceRepository.saveCount, 1);
      final pocketSite =
          motherlodeSource.state.sites[MiningSiteId.landingBasin]!;
      expect(pocketSite.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t3, cell: pocket),
      ]);
      expect(pocketSite.storedAmount, 1800);
      expect(
        _content.effectiveSiteCapacity(
          MiningSiteId.landingBasin,
          miningRigContributions(
            site: landing,
            placements: pocketSite.rigPlacements,
          ),
          0,
        ),
        1800,
      );

      // Exact cargo 1,800 plus a sub-display remainder only fits the larger
      // post-merge capacity; the displayed amount is 1,800 in both cases.
      final exact =
          MiningAmount.decimal(1800) +
          MiningAmount.readRemainder('1/10000000000000');
      SiteProgress exactFixture() =>
          directionFixture().withAccruedCargo(exact, 6750);

      final rejectedRepository = CountingMiningSaveRepository();
      final rejectedController = await controllerForDirection(
        rejectedRepository,
        exactFixture(),
      );
      final rejectedSite =
          rejectedController.state.sites[MiningSiteId.landingBasin]!;
      expect(rejectedSite.storedAmount, 1800);
      expect(rejectedSite.cargoRemainder, isNotNull);
      final rejectedBefore = rejectedController.state.toJson();
      final refused = await rejectedController.mergePlacedRigs(
        MiningSiteId.landingBasin,
        motherlode,
        pocket,
      );
      expect(refused.isSuccess, isFalse);
      expect(refused.message, 'Sell cargo before merging these rigs.');
      expect(rejectedRepository.saveCount, 0);
      expect(rejectedController.state.toJson(), rejectedBefore);

      final acceptedRepository = CountingMiningSaveRepository();
      final acceptedController = await controllerForDirection(
        acceptedRepository,
        exactFixture(),
      );
      expect(
        acceptedController.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        1800,
      );
      final accepted = await acceptedController.mergePlacedRigs(
        MiningSiteId.landingBasin,
        pocket,
        motherlode,
      );
      expect(accepted.isSuccess, isTrue, reason: accepted.message);
      expect(acceptedRepository.saveCount, 1);
      final acceptedSite =
          acceptedController.state.sites[MiningSiteId.landingBasin]!;
      expect(acceptedSite.storedAmount, 1800);
      expect(acceptedSite.exactStoredAmount, exact);
      expect(acceptedSite.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t3, cell: motherlode),
      ]);
    });
  });

  group('rejected platform writes', () {
    late RejectingSharedPreferencesStore store;

    setUp(() {
      store = RejectingSharedPreferencesStore();
      SharedPreferencesStorePlatform.instance = store;
    });

    test(
      'a rejected spawn never leaks its candidate to a later load',
      () async {
        final start = clock.now;
        final repository = MiningSaveRepository(content: finiteMineContent);
        final seed = deployedLandingBasinState(start);
        await repository.save(seed);
        final controller = MiningController(
          content: finiteMineContent,
          repository: repository,
          nowUtc: clock.call,
        );
        await controller.initialize();

        clock.now = start.add(const Duration(seconds: 20));
        store.rejectWrites = true;

        await expectLater(controller.spawnRig(), throwsStateError);

        expect(controller.state.cash, 100);
        final loaded = await MiningSaveRepository(
          content: finiteMineContent,
        ).load(nowUtc: clock.now);
        expect(loaded.recoveredFromInvalidSave, isFalse);
        expect(loaded.state, seed);
        expect(
          loaded.state.sites[MiningSiteId.landingBasin]!.mines[0].remainingHp,
          isNull,
        );
      },
    );
    test(
      'a first mutation persists after a scoped load of a corrupt store',
      () async {
        final start = clock.now;
        final seed = deployedLandingBasinState(start);
        // A fresh process finds the committed save plus a corrupt encoded
        // string list another plugin wrote. The legacy whole-map read cannot
        // decode that list, so only the scoped mining read can start.
        await store.writeExternally(
          'flutter.${MiningSaveRepository.saveKey}',
          jsonEncode(seed.toJson()),
        );
        await store.writeExternally(
          'flutter.someOtherPlugin.encodedList',
          '${RejectingSharedPreferencesStore.jsonListPrefix}{not a list',
        );
        await expectLater(store.getAll(), throwsFormatException);

        final controller = MiningController(
          content: MiningContentRegistry.stellarMining(),
          repository: MiningSaveRepository(),
          nowUtc: clock.call,
        );
        await controller.initialize();
        expect(controller.recoveredFromInvalidSave, isFalse);

        clock.now = start.add(const Duration(seconds: 20));
        final spawned = await controller.spawnRig();
        expect(spawned.isSuccess, isTrue);

        final persisted = await MiningSaveRepository().load(nowUtc: clock.now);
        expect(persisted.wasMissing, isFalse);
        expect(persisted.recoveredFromInvalidSave, isFalse);
        expect(persisted.state.cash, controller.state.cash);
        expect(
          persisted.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t1,
        );
      },
    );
  });
}
