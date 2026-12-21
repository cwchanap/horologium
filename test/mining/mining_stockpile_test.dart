import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';

void main() {
  final content = MiningContentRegistry.stellarMining();
  final now = DateTime.utc(2026, 8, 26, 12);

  MiningSave unlockedState(Set<MiningSiteId> unlocked) {
    final base = MiningSave.initial(nowUtc: now);
    return base.copyWith(
      sites: {
        ...base.sites,
        for (final site in MiningSiteId.values)
          site: base.sites[site]!.copyWith(
            stage: unlocked.contains(site)
                ? MiningSiteStage.built
                : MiningSiteStage.prospect,
          ),
      },
    );
  }

  test('initial save discovers only its unlocked starter site', () {
    final state = MiningSave.initial(nowUtc: now);

    expect(discoveredResources(content, state.sites), [ResourceType.gold]);
  });

  test('lists resources of unlocked sites in authored site order', () {
    final state = unlockedState({
      MiningSiteId.landingBasin,
      MiningSiteId.carbonRidge,
      MiningSiteId.graniteCrater,
    });

    expect(discoveredResources(content, state.sites), [
      ResourceType.gold,
      ResourceType.coal,
      ResourceType.stone,
    ]);
  });

  test('a surveyed site is not discovered', () {
    final base = MiningSave.initial(nowUtc: now);
    final state = base.copyWith(
      sites: {
        ...base.sites,
        MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
            .copyWith(stage: MiningSiteStage.surveyed),
      },
    );

    expect(discoveredResources(content, state.sites), [ResourceType.gold]);
  });

  test('includes unlocked sites across planets and skips locked sites', () {
    final state = unlockedState({
      MiningSiteId.heliumMare,
      MiningSiteId.ochreBasin,
      MiningSiteId.landingBasin,
    });

    expect(discoveredResources(content, state.sites), [
      ResourceType.gold,
      ResourceType.helium3,
      ResourceType.ironOre,
    ]);
  });

  Map<ResourceType, int> stockMap(Map<ResourceType, int> values) => {
    for (final resource in ResourceType.values) resource: values[resource] ?? 0,
  };

  Map<ResourceType, int?> keepMap(Map<ResourceType, int?> values) => {
    for (final resource in ResourceType.values)
      resource: values.containsKey(resource) ? values[resource] : 0,
  };

  MiningSave saleState({
    Set<MiningPlanetId> unlockedPlanets = const {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    },
    Map<MiningSiteId, double> cargo = const {},
    Map<ResourceType, int> stock = const {},
    Map<ResourceType, int?> keep = const {},
    int relaunchCount = 1,
  }) {
    final base = MiningSave.initial(nowUtc: now);
    return base.copyWith(
      unlockedPlanetIds: unlockedPlanets,
      relaunchCount: relaunchCount,
      stock: stockMap(stock),
      keep: keepMap(keep),
      sites: {
        ...base.sites,
        for (final entry in cargo.entries)
          entry.key: base.sites[entry.key]!.copyWith(
            stage: MiningSiteStage.built,
            storedAmount: entry.value,
          ),
      },
    );
  }

  test('every keep at 0 credits the sum of per-planet saleValue', () {
    final state = saleState(
      cargo: const {
        MiningSiteId.landingBasin: 2.7,
        MiningSiteId.frozenBasin: 1.4,
      },
    );

    final plan = MiningSalePlan.of(content, state);

    final expectedRevenue =
        state.saleValue(content, MiningPlanetId.homeworld) +
        state.saleValue(content, MiningPlanetId.lunarFrontier);
    expect(expectedRevenue, 28);
    expect(plan.revenue, expectedRevenue);
    expect(plan.stockAfter, stockMap(const {}));
    expect(plan.kept, isEmpty);
    expect(plan.soldFromStock, isEmpty);
    expect(plan.sold, {ResourceType.gold: 2.7, ResourceType.waterIce: 1.4});
    expect(plan.isEmpty, isFalse);
  });

  test('keep above the available amount stores the floor and sells the '
      'fraction', () {
    final state = saleState(
      cargo: const {
        MiningSiteId.landingBasin: 2.7,
        MiningSiteId.frozenBasin: 1.4,
      },
      keep: const {ResourceType.gold: 5},
    );

    final plan = MiningSalePlan.of(content, state);

    expect(plan.stockAfter[ResourceType.gold], 2);
    expect(plan.stockAfter[ResourceType.waterIce], 0);
    expect(plan.kept, {ResourceType.gold: 2});
    expect(plan.soldFromStock, isEmpty);
    expect(plan.sold, {ResourceType.gold: 0.7, ResourceType.waterIce: 1.4});
    // Homeworld: floor(0.7 * 4 * 1.5) = floor(4.2) = 4.
    // Lunar: floor(1.4 * 6 * 1.5) = floor(12.6) = 12.
    expect(plan.revenue, 16);
  });

  test('keep below the available amount stores N and sells the rest', () {
    final state = saleState(
      cargo: const {
        MiningSiteId.landingBasin: 2.7,
        MiningSiteId.frozenBasin: 1.4,
      },
      keep: const {ResourceType.gold: 1},
    );

    final plan = MiningSalePlan.of(content, state);

    expect(plan.stockAfter[ResourceType.gold], 1);
    expect(plan.kept, {ResourceType.gold: 1});
    expect(plan.soldFromStock, isEmpty);
    expect(plan.sold, {ResourceType.gold: 1.7, ResourceType.waterIce: 1.4});
    // Homeworld: floor(1.7 * 4 * 1.5) = floor(10.2) = 10.
    expect(plan.revenue, 22);
  });

  test('ALL keeps every whole unit and sells only the fraction', () {
    final state = saleState(
      cargo: const {
        MiningSiteId.landingBasin: 2.7,
        MiningSiteId.frozenBasin: 1.4,
      },
      keep: const {ResourceType.gold: null},
    );

    final plan = MiningSalePlan.of(content, state);

    expect(plan.stockAfter[ResourceType.gold], 2);
    expect(plan.kept, {ResourceType.gold: 2});
    expect(plan.soldFromStock, isEmpty);
    expect(plan.sold, {ResourceType.gold: 0.7, ResourceType.waterIce: 1.4});
    expect(plan.revenue, 16);
  });

  test('result maps follow authored site order', () {
    final keptState = saleState(
      cargo: const {
        MiningSiteId.landingBasin: 2.2,
        MiningSiteId.carbonRidge: 1.2,
        MiningSiteId.frozenBasin: 1.2,
      },
      keep: const {
        ResourceType.gold: 2,
        ResourceType.coal: 1,
        ResourceType.waterIce: 1,
      },
    );

    final keptPlan = MiningSalePlan.of(content, keptState);

    // Authored site order: Landing Basin (Gold), Carbon Ridge (Coal), then
    // Lunar's Frozen Basin (Water Ice).
    expect(keptPlan.kept.keys.toList(), [
      ResourceType.gold,
      ResourceType.coal,
      ResourceType.waterIce,
    ]);
    expect(keptPlan.kept, {
      ResourceType.gold: 2,
      ResourceType.coal: 1,
      ResourceType.waterIce: 1,
    });
    expect(keptPlan.sold.keys.toList(), [
      ResourceType.gold,
      ResourceType.coal,
      ResourceType.waterIce,
    ]);

    final excessState = saleState(
      unlockedPlanets: const {MiningPlanetId.homeworld},
      stock: const {
        ResourceType.gold: 2,
        ResourceType.coal: 3,
        ResourceType.stone: 4,
      },
      keep: const {
        ResourceType.gold: 1,
        ResourceType.coal: 1,
        ResourceType.stone: 1,
      },
    );

    final excessPlan = MiningSalePlan.of(content, excessState);

    // Authored Homeworld site order: Landing Basin (Gold), Carbon Ridge
    // (Coal), Granite Crater (Stone).
    expect(excessPlan.soldFromStock.keys.toList(), [
      ResourceType.gold,
      ResourceType.coal,
      ResourceType.stone,
    ]);
    expect(excessPlan.soldFromStock, {
      ResourceType.gold: 1,
      ResourceType.coal: 2,
      ResourceType.stone: 3,
    });
  });

  test('lowering keep below held stock sells the excess as its own floored '
      'total', () {
    final state = saleState(
      unlockedPlanets: const {MiningPlanetId.homeworld},
      stock: const {ResourceType.coal: 5},
      keep: const {ResourceType.coal: 2},
    );

    final plan = MiningSalePlan.of(content, state);

    expect(plan.stockAfter[ResourceType.coal], 2);
    expect(plan.kept, isEmpty);
    expect(plan.soldFromStock, {ResourceType.coal: 3});
    expect(plan.sold, {ResourceType.coal: 3});
    // floor(3 * 3 * 1.5) = floor(13.5) = 13.
    expect(plan.revenue, 13);
    expect(plan.isEmpty, isFalse);
  });

  test('the stock floor pools every excess resource into one total', () {
    final state = saleState(
      unlockedPlanets: const {MiningPlanetId.homeworld},
      stock: const {ResourceType.coal: 2, ResourceType.stone: 2},
      keep: const {ResourceType.coal: 1, ResourceType.stone: 1},
    );

    final plan = MiningSalePlan.of(content, state);

    // floor(1 * 3 * 1.5 + 1 * 5 * 1.5) = floor(4.5 + 7.5) = 12.
    expect(plan.revenue, 12);
    expect(plan.soldFromStock, {ResourceType.coal: 1, ResourceType.stone: 1});
    expect(plan.kept, isEmpty);
  });

  test('the stock floor is separate from the cargo floors', () {
    final state = saleState(
      unlockedPlanets: const {MiningPlanetId.homeworld},
      cargo: const {MiningSiteId.landingBasin: 0.125},
      stock: const {ResourceType.coal: 2},
      keep: const {ResourceType.coal: 1},
    );

    final plan = MiningSalePlan.of(content, state);

    // Stock: floor(1 * 3 * 1.5) = floor(4.5) = 4.
    // Cargo: floor(0.125 * 4 * 1.5) = floor(0.75) = 0.
    expect(plan.revenue, 4);
    expect(plan.soldFromStock, {ResourceType.coal: 1});
    expect(plan.kept, isEmpty);
    expect(plan.sold, {ResourceType.gold: 0.125, ResourceType.coal: 1});
  });

  test('keeping units from a planet cargo changes that planet floor', () {
    MiningSave state(Map<ResourceType, int?> keep) => saleState(
      cargo: const {
        MiningSiteId.graniteCrater: 2.9,
        MiningSiteId.frozenBasin: 1,
      },
      keep: keep,
    );

    final keptOne = MiningSalePlan.of(
      content,
      state(const {ResourceType.stone: 1}),
    );
    final keptNone = MiningSalePlan.of(content, state(const {}));

    // Homeworld keeps 1 of 2.9 Stone, selling 1.9: floor(1.9 * 5 * 1.5) =
    // floor(14.25) = 14, down from floor(2.9 * 7.5) = 21.
    // Lunar sells its whole 1 Water Ice: floor(1 * 6 * 1.5) = 9.
    expect(keptOne.stockAfter[ResourceType.stone], 1);
    expect(keptOne.kept, {ResourceType.stone: 1});
    expect(keptOne.sold, {ResourceType.stone: 1.9, ResourceType.waterIce: 1});
    expect(keptOne.revenue, 23);
    expect(keptNone.revenue, 30);
  });

  test(
    'unrepresentable ALL stock keeps exact cargo accounting in the preview',
    () {
      final maxStock = kIsWeb
          ? 0x1fffffffffffff
          : int.parse('9223372036854775807');
      final state = saleState(
        unlockedPlanets: const {MiningPlanetId.homeworld},
        cargo: const {MiningSiteId.landingBasin: 4},
        stock: {ResourceType.gold: maxStock},
        keep: const {ResourceType.gold: null},
      );

      final plan = MiningSalePlan.of(content, state);

      expect(plan.hasUnrepresentableStock, isTrue);
      expect(plan.kept, {ResourceType.gold: 4});
      expect(plan.soldFromStock, isEmpty);
      expect(plan.sold, isEmpty);
      expect(plan.exactRevenue, BigInt.zero);
      expect(plan.revenue, 0);
    },
  );

  test('held stock at its threshold is not kept and leaves an empty plan', () {
    final state = saleState(
      unlockedPlanets: const {MiningPlanetId.homeworld},
      stock: const {ResourceType.coal: 4},
      keep: const {ResourceType.coal: 4},
    );

    final plan = MiningSalePlan.of(content, state);

    expect(plan.kept, isEmpty);
    expect(plan.sold, isEmpty);
    expect(plan.soldFromStock, isEmpty);
    expect(plan.stockAfter[ResourceType.coal], 4);
    expect(plan.revenue, 0);
    expect(plan.isEmpty, isTrue);
  });

  test('nothing to sell makes an empty plan even with cargo on locked '
      'planets', () {
    final initial = MiningSave.initial(nowUtc: now);
    final empty = MiningSalePlan.of(content, initial);
    expect(empty.isEmpty, isTrue);
    expect(empty.kept, isEmpty);
    expect(empty.revenue, 0);
    final state = initial.copyWith(
      sites: {
        ...initial.sites,
        MiningSiteId.ochreBasin: initial.sites[MiningSiteId.ochreBasin]!
            .copyWith(storedAmount: 5),
      },
    );

    final plan = MiningSalePlan.of(content, state);

    expect(plan.revenue, 0);
    expect(plan.stockAfter, stockMap(const {}));
    expect(plan.kept, isEmpty);
    expect(plan.soldFromStock, isEmpty);
    expect(plan.sold, isEmpty);
    expect(plan.isEmpty, isTrue);
  });
}
