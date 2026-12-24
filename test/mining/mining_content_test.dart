import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';

import '../support/mining_grid_fixtures.dart';

/// Independent authored HP multiples over each planet's pocket HP; the
/// Motherlode is absent because it is unlimited.
const finiteBandHpMultiplier = <MiningBand, double>{
  MiningBand.pockets: 1,
  MiningBand.seams: 4.5,
  MiningBand.lodes: 16,
};

/// A minimal site carrying only an authored world-map location, for planet
/// constructor checks.
MiningSiteDefinition _locatedSite(MiningSiteLocation? location) =>
    MiningSiteDefinition(
      id: MiningSiteId.landingBasin,
      name: 'Landing Basin',
      resource: ResourceType.gold,
      surveyCost: 0,
      buildCost: 0,
      requiredSite: null,
      requiredSurveyingLevel: 0,
      baseRatePerSecond: 0.50,
      baseCapacity: 3600,
      gridWidth: MiningContentRegistry.mineGridWidth,
      gridHeight: MiningContentRegistry.mineGridHeight,
      deposits: const <MiningDepositDefinition>[],
      cavernAsset: 'assets/images/mining/caverns/gold.png',
      depositAsset: 'assets/images/mining/nodes/gold.png',
      cardAsset: 'assets/images/mining/sites/landing_basin.png',
      location: location,
    );

MiningPlanetDefinition _mappedPlanet({
  required List<MiningSiteDefinition> sites,
  String? mapAsset = 'assets/images/mining/maps/earth.png',
}) => MiningPlanetDefinition(
  id: MiningPlanetId.homeworld,
  name: 'Homeworld',
  sites: sites,
  unlockRequiredMasteryPlanetId: null,
  unlockRequiredSurveyingLevel: 0,
  surveyCost: 0,
  unlockCashCost: 0,
  masteryRewardCash: 0,
  rigSpawnCost: 25,
  planetAsset: 'assets/images/mining/planets/homeworld.png',
  mapPosition: const Offset(0, .92),
  minePocketHp: 600,
  t1DamagePerSecond: 10,
  mapAsset: mapAsset,
);

void main() {
  test('formats cash with separators, then truncated M and B', () {
    for (final entry in {
      0: '0',
      999: '999',
      1000: '1,000',
      999999: '999,999',
      1000000: '1.00M',
      1250000: '1.25M',
      16000000: '16.00M',
      999999999: '999.99M',
      1000000000: '1.00B',
    }.entries) {
      expect(formatMiningCash(entry.key), entry.value, reason: '${entry.key}');
    }
  });

  test('formats resource units with one decimal, then separators', () {
    for (final entry in {
      0.0: '0.0',
      0.5: '0.5',
      0.3: '0.3',
      90.0: '90.0',
      999.9: '999.9',
      999.99: '999.9',
      1000.0: '1,000',
      12960.4: '12,960',
      1250000.0: '1.25M',
    }.entries) {
      expect(formatMiningUnits(entry.key), entry.value, reason: '${entry.key}');
    }
  });

  test('formats HP and damage in the shared precision mode', () {
    for (final entry in {
      0.0: '0',
      0.01: '<0.1',
      0.1: '0.1',
      1.0: '1',
      1.25: '1.2',
      999.9: '999.9',
      999.99: '999.9',
      1000.0: '1,000',
      100000.0: '100,000',
      3600000000.0: '3.60B',
      57600000000.0: '57.60B',
    }.entries) {
      expect(
        formatMiningUnits(entry.key, hpPrecision: true),
        entry.value,
        reason: '${entry.key}',
      );
    }
  });

  test('formats tight-chrome amounts compactly from 10,000, truncated', () {
    for (final entry in {
      0: '0',
      9999: '9,999',
      10000: '10K',
      10099: '10K',
      12500: '12.5K',
      40000: '40K',
      99999: '99.9K',
      100000: '100K',
      160000: '160K',
      719999: '719K',
      720000: '720K',
      999999: '999K',
      // From one million the compact form is the cash format.
      1000000: '1.00M',
      6750000: '6.75M',
      11520000: '11.52M',
      3600000000: '3.60B',
    }.entries) {
      expect(
        formatMiningCompact(entry.key),
        entry.value,
        reason: '${entry.key}',
      );
    }
  });

  test('compact units switch HP labels to the short form from 10,000', () {
    for (final entry in {
      0.0: '0',
      0.01: '<0.1',
      999.9: '999.9',
      9999.0: '9,999',
      10000.0: '10K',
      719999.9: '719K',
      720000.0: '720K',
      3600000000.0: '3.60B',
    }.entries) {
      expect(
        formatMiningUnits(entry.key, hpPrecision: true, compact: true),
        entry.value,
        reason: '${entry.key}',
      );
    }
    // The default mode is unchanged: cash-style separators and M/B.
    expect(formatMiningUnits(720000, hpPrecision: true), '720,000');
  });

  test('formats waits in whole minutes, rounding up', () {
    for (final entry in {
      Duration.zero: '0m',
      const Duration(seconds: 59): '<1m',
      const Duration(minutes: 1): '1m',
      const Duration(minutes: 14): '14m',
      const Duration(minutes: 14, seconds: 1): '15m',
      const Duration(hours: 1, minutes: 52): '1h 52m',
      const Duration(hours: 1, minutes: 52, seconds: 1): '1h 53m',
      const Duration(hours: 2): '2h 00m',
      const Duration(hours: 24): '24h 00m',
    }.entries) {
      expect(
        formatMiningDuration(entry.key),
        entry.value,
        reason: '${entry.key}',
      );
    }
  });

  test('formats the maximum exact Duration without integer overflow', () {
    final microseconds = kIsWeb
        ? 0x1fffffffffffff
        : int.parse('9223372036854775807');
    expect(
      formatMiningDuration(Duration(microseconds: microseconds)),
      kIsWeb ? '2501999h 48m' : '2562047788h 01m',
    );
  });

  test('authored finite mine HP retains its intended decimal value', () {
    final content = MiningContentRegistry.stellarMining(
      maxMineHp: const {
        MiningSiteId.landingBasin: {0: 0.00015000000000000001},
      },
    );

    expect(content.maxMineHp(MiningSiteId.landingBasin, 0), .00015);
  });

  test(
    'authored finite mine HP preserves large exact integers and double.maxFinite',
    () {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: const {
          MiningSiteId.landingBasin: {
            0: 36028797018963968.0,
            1: 9007199254740991.0,
            2: double.maxFinite,
          },
        },
      );

      expect(
        content.maxMineHp(MiningSiteId.landingBasin, 0),
        36028797018963968.0,
      );
      expect(
        content.maxMineHp(MiningSiteId.landingBasin, 1),
        9007199254740991.0,
      );
      expect(content.maxMineHp(MiningSiteId.landingBasin, 2), double.maxFinite);
    },
  );

  test('scales sale multiplier by one half per relaunch', () {
    expect(MiningContentRegistry.saleMultiplier(0), 1.0);
    expect(MiningContentRegistry.saleMultiplier(1), 1.5);
    expect(MiningContentRegistry.saleMultiplier(2), 2.0);
  });

  test('final planet is Io Frontier', () {
    expect(
      MiningContentRegistry.stellarMining().finalPlanetId,
      MiningPlanetId.ioFrontier,
    );
  });

  test('authors 13 finite deposits and an unlimited Motherlode per site', () {
    final content = MiningContentRegistry.stellarMining();

    expect(MiningContentRegistry.minesPerSite, 14);
    var finite = 0;
    var unlimited = 0;
    for (final site in content.planets.values.expand(
      (planet) => planet.sites,
    )) {
      expect(
        site.deposits,
        hasLength(MiningContentRegistry.minesPerSite),
        reason: site.name,
      );
      final authoring = content.planet(content.planetForSite(site.id));
      for (var index = 0; index < site.deposits.length; index++) {
        final band = bandForDeposit(site.deposits[index]);
        final maxHp = content.maxMineHp(site.id, index);
        if (band == MiningBand.motherlode) {
          expect(maxHp, isNull, reason: '${site.name} mine $index');
          unlimited++;
          continue;
        }
        expect(
          maxHp,
          authoring.minePocketHp * finiteBandHpMultiplier[band]!,
          reason: '${site.name} mine $index ${band.label}',
        );
        finite++;
      }
    }
    expect(finite, 195);
    expect(unlimited, 15);
  });

  test('uses one authored pocket HP and T1 drain per planet', () {
    final content = MiningContentRegistry.stellarMining();
    // HPA-1184: pocket HP is 2/3 of the old base so each band keeps its old
    // total at the new 6/4/3 mine counts (Mars 6.75M -> 4.5M).
    const expected = <MiningPlanetId, (double, double, Duration)>{
      MiningPlanetId.homeworld: (600, 10, Duration(seconds: 60)),
      MiningPlanetId.lunarFrontier: (480000, 100, Duration(seconds: 4800)),
      MiningPlanetId.marsFrontier: (4500000, 1000, Duration(seconds: 4500)),
      MiningPlanetId.ceresFrontier: (96000000, 10000, Duration(seconds: 9600)),
      MiningPlanetId.ioFrontier: (2400000000, 100000, Duration(seconds: 24000)),
    };

    for (final entry in expected.entries) {
      final planet = content.planet(entry.key);
      final (pocketHp, drain, clearTime) = entry.value;
      expect(planet.minePocketHp, pocketHp, reason: planet.name);
      expect(planet.t1DamagePerSecond, drain, reason: planet.name);
      expect(content.mineDrainPerSecond(entry.key, RigTier.t1, 0), drain);
      expect(
        pocketHp / content.mineDrainPerSecond(entry.key, RigTier.t1, 0),
        clearTime.inSeconds,
        reason: '${planet.name} pocket clears in $clearTime',
      );
      final firstSite = planet.sites.first;
      expect(content.maxMineHp(firstSite.id, 0), pocketHp);
      expect(content.maxMineHp(firstSite.id, 6), pocketHp * 4.5);
      expect(content.maxMineHp(firstSite.id, 10), pocketHp * 16);
      expect(content.maxMineHp(firstSite.id, 13), isNull);
    }
  });

  test('conserves old finite band totals with the new band counts', () {
    // Independent literals: the old 10-mine layout had band totals 4P
    // (pockets), 12P (seams) and 32P (lodes) over the old pocket base P.
    const oldPocketHp = <MiningPlanetId, int>{
      MiningPlanetId.homeworld: 900,
      MiningPlanetId.lunarFrontier: 720000,
      MiningPlanetId.marsFrontier: 6750000,
      MiningPlanetId.ceresFrontier: 144000000,
      MiningPlanetId.ioFrontier: 3600000000,
    };
    // New per-mine HP from the design table.
    const newBandHp = <MiningPlanetId, (int, int, int)>{
      MiningPlanetId.homeworld: (600, 2700, 9600),
      MiningPlanetId.lunarFrontier: (480000, 2160000, 7680000),
      MiningPlanetId.marsFrontier: (4500000, 20250000, 72000000),
      MiningPlanetId.ceresFrontier: (96000000, 432000000, 1536000000),
      MiningPlanetId.ioFrontier: (2400000000, 10800000000, 38400000000),
    };

    final content = MiningContentRegistry.stellarMining();
    for (final planetEntry in content.planets.entries) {
      final oldBase = oldPocketHp[planetEntry.key]!;
      final (pocket, seam, lode) = newBandHp[planetEntry.key]!;
      // Design-table literals keep their independent conservation identity.
      expect(6 * pocket, 4 * oldBase, reason: '${planetEntry.key} pockets');
      expect(4 * seam, 12 * oldBase, reason: '${planetEntry.key} seams');
      expect(3 * lode, 32 * oldBase, reason: '${planetEntry.key} lodes');

      // The registry itself must sum to the same old totals: actual
      // per-band HP per site, for every site of every planet.
      for (final site in planetEntry.value.sites) {
        final totals = {for (final band in MiningBand.values) band: 0.0};
        for (var index = 0; index < site.deposits.length; index++) {
          final band = bandForDeposit(site.deposits[index]);
          final hp = content.maxMineHp(site.id, index) ?? 0;
          totals[band] = totals[band]! + hp;
        }
        expect(
          totals[MiningBand.pockets],
          4 * oldBase,
          reason: '${site.name} pocket sum',
        );
        expect(
          totals[MiningBand.seams],
          12 * oldBase,
          reason: '${site.name} seam sum',
        );
        expect(
          totals[MiningBand.lodes],
          32 * oldBase,
          reason: '${site.name} lode sum',
        );
      }
    }
  });

  test('factory replaces the entire HP table when supplied', () {
    final finite = MiningContentRegistry.stellarMining(
      maxMineHp: const {
        // Index 12 is the third lode in the widened layout: a high finite
        // entry must take the override too.
        MiningSiteId.landingBasin: {0: 120.0, 12: 38400000000.0},
      },
    );

    expect(finite.maxMineHp(MiningSiteId.landingBasin, 0), 120.0);
    expect(finite.maxMineHp(MiningSiteId.landingBasin, 12), 38400000000.0);
    // Unspecified entries stay unlimited: the override replaces the table.
    expect(finite.maxMineHp(MiningSiteId.landingBasin, 1), isNull);
    expect(finite.maxMineHp(MiningSiteId.landingBasin, 13), isNull);
    expect(finite.maxMineHp(MiningSiteId.carbonRidge, 0), isNull);
    expect(
      MiningContentRegistry.stellarMining().maxMineHp(
        MiningSiteId.landingBasin,
        0,
      ),
      600,
    );

    final unlimited = MiningContentRegistry.stellarMining(maxMineHp: const {});
    for (final site in unlimited.planets.values.expand((p) => p.sites)) {
      for (var index = 0; index < site.deposits.length; index++) {
        expect(
          unlimited.maxMineHp(site.id, index),
          isNull,
          reason: '${site.name} mine $index',
        );
      }
    }
  });

  test('mine drain scales authored tier and Extraction values per planet', () {
    final content = MiningContentRegistry.stellarMining();

    expect(
      [
        for (final tier in RigTier.values)
          content.mineDrainPerSecond(MiningPlanetId.homeworld, tier, 0),
      ],
      [10.0, 15.0, 22.5, 32.5, 45.0],
    );
    expect(
      content.mineDrainPerSecond(MiningPlanetId.homeworld, RigTier.t1, 1),
      11.0,
    );
    expect(
      content.mineDrainPerSecond(MiningPlanetId.homeworld, RigTier.t3, 1),
      24.75,
    );
    expect(
      content.mineDrainPerSecond(MiningPlanetId.homeworld, RigTier.t3, 5),
      45.0,
    );
    expect(
      content.mineDrainPerSecond(MiningPlanetId.homeworld, RigTier.t5, 5),
      90.0,
    );
    expect(
      content.mineDrainPerSecond(MiningPlanetId.ioFrontier, RigTier.t5, 5),
      900000.0,
    );
  });

  test('authored mines refill after exactly two hours', () {
    expect(MiningContentRegistry.mineRefillDuration, const Duration(hours: 2));
  });

  test('cargoValue applies the exact relaunch multiplier unrounded', () {
    final content = MiningContentRegistry.stellarMining();
    final ten = MiningAmount.integer(10);

    expect(
      content.cargoValue(MiningSiteId.landingBasin, ten, 0),
      MiningAmount.integer(40),
    );
    expect(
      content.cargoValue(MiningSiteId.landingBasin, ten, 2),
      MiningAmount.integer(80),
    );
  });

  test('resourceValue prices a resource directly', () {
    expect(
      MiningContentRegistry.resourceValue(
        ResourceType.silica,
        MiningAmount.integer(10),
        1,
      ),
      MiningAmount.integer(825),
    );
  });

  test('formats sale multiplier with up to two trimmed decimals', () {
    expect(formatSaleMultiplier(1.0), '×1');
    expect(formatSaleMultiplier(1.5), '×1.5');
    expect(formatSaleMultiplier(1.75), '×1.75');
    expect(formatSaleMultiplier(2.0), '×2');
  });

  test('keeps closed site, bay, and rig identities', () {
    expect(MiningSiteId.values, hasLength(15));
    expect(DockBayId.values.map((id) => id.name), ['b1', 'b2', 'b3', 'b4']);
    expect(RigTier.values.map((tier) => tier.name), [
      't1',
      't2',
      't3',
      't4',
      't5',
    ]);
  });

  test('reuses current rate and capacity ladders for rigs', () {
    expect(MiningContentRegistry.rateMultipliers, [1.0, 1.5, 2.25, 3.25, 4.5]);
    expect(MiningContentRegistry.capacityMultipliers, [
      1.0,
      1.5,
      2.0,
      3.0,
      4.0,
    ]);
  });

  test('exposes planets and sites in authored order', () {
    final content = MiningContentRegistry.stellarMining();

    expect(MiningPlanetId.values, [
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.marsFrontier,
      MiningPlanetId.ceresFrontier,
      MiningPlanetId.ioFrontier,
    ]);
    expect(content.planets.keys, [
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.marsFrontier,
      MiningPlanetId.ceresFrontier,
      MiningPlanetId.ioFrontier,
    ]);
    expect(content.planet(MiningPlanetId.homeworld).sites.map((s) => s.id), [
      MiningSiteId.landingBasin,
      MiningSiteId.carbonRidge,
      MiningSiteId.graniteCrater,
    ]);
    expect(
      content.planet(MiningPlanetId.lunarFrontier).sites.map((s) => s.id),
      [
        MiningSiteId.frozenBasin,
        MiningSiteId.titaniumHighlands,
        MiningSiteId.heliumMare,
      ],
    );
    expect(content.planet(MiningPlanetId.marsFrontier).sites.map((s) => s.id), [
      MiningSiteId.ochreBasin,
      MiningSiteId.silicaDunes,
      MiningSiteId.cobaltChasm,
    ]);
    expect(
      content.planet(MiningPlanetId.ceresFrontier).sites.map((s) => s.id),
      [
        MiningSiteId.nickelShoals,
        MiningSiteId.platinumRift,
        MiningSiteId.iridiumSpire,
      ],
    );
    expect(content.planet(MiningPlanetId.ioFrontier).sites.map((s) => s.id), [
      MiningSiteId.sulfurFlats,
      MiningSiteId.cinnabarVents,
      MiningSiteId.osmiumCaldera,
    ]);

    final siteIds = [
      for (final planet in content.planets.values)
        for (final site in planet.sites) site.id,
    ];
    expect(siteIds.toSet(), hasLength(15));
    expect({
      for (final planet in content.planets.values)
        for (final site in planet.sites) site.resource,
    }, ResourceType.values.toSet());
  });

  test('freezes all site economy and progression availability values', () {
    final content = MiningContentRegistry.stellarMining();

    final expected = <MiningSiteId, Map<String, Object?>>{
      MiningSiteId.landingBasin: {
        'resource': ResourceType.gold,
        'requiredSite': null,
        'surveying': 0,
        'unlock': 0,
        'rate': 0.50,
        'capacity': 3600,
        'sale': 4,
      },
      MiningSiteId.carbonRidge: {
        'resource': ResourceType.coal,
        'requiredSite': MiningSiteId.landingBasin,
        'surveying': 0,
        'unlock': 250,
        'rate': 0.75,
        'capacity': 5400,
        'sale': 3,
      },
      MiningSiteId.graniteCrater: {
        'resource': ResourceType.stone,
        'requiredSite': MiningSiteId.carbonRidge,
        'surveying': 0,
        'unlock': 700,
        'rate': 0.60,
        'capacity': 4320,
        'sale': 5,
      },
      MiningSiteId.frozenBasin: {
        'resource': ResourceType.waterIce,
        'requiredSite': null,
        'surveying': 3,
        'unlock': 0,
        'rate': 1.00,
        'capacity': 7200,
        'sale': 6,
      },
      MiningSiteId.titaniumHighlands: {
        'resource': ResourceType.titaniumOre,
        'requiredSite': MiningSiteId.frozenBasin,
        'surveying': 4,
        'unlock': 250000,
        'rate': 0.80,
        'capacity': 5760,
        'sale': 12,
      },
      MiningSiteId.heliumMare: {
        'resource': ResourceType.helium3,
        'requiredSite': MiningSiteId.titaniumHighlands,
        'surveying': 5,
        'unlock': 650000,
        'rate': 0.55,
        'capacity': 3960,
        'sale': 30,
      },
      MiningSiteId.ochreBasin: {
        'resource': ResourceType.ironOre,
        'requiredSite': null,
        'surveying': 5,
        'unlock': 0,
        'rate': 0.75,
        'capacity': 5400,
        'sale': 32,
      },
      MiningSiteId.silicaDunes: {
        'resource': ResourceType.silica,
        'requiredSite': MiningSiteId.ochreBasin,
        'surveying': 5,
        'unlock': 6000000,
        'rate': 0.55,
        'capacity': 3960,
        'sale': 55,
      },
      MiningSiteId.cobaltChasm: {
        'resource': ResourceType.cobaltOre,
        'requiredSite': MiningSiteId.silicaDunes,
        'surveying': 5,
        'unlock': 15000000,
        'rate': 0.35,
        'capacity': 2520,
        'sale': 110,
      },
      MiningSiteId.nickelShoals: {
        'resource': ResourceType.nickelOre,
        'requiredSite': null,
        'surveying': 5,
        'unlock': 0,
        'rate': 0.60,
        'capacity': 4320,
        'sale': 100,
      },
      MiningSiteId.platinumRift: {
        'resource': ResourceType.platinum,
        'requiredSite': MiningSiteId.nickelShoals,
        'surveying': 5,
        'unlock': 18000000,
        'rate': 0.45,
        'capacity': 3240,
        'sale': 180,
      },
      MiningSiteId.iridiumSpire: {
        'resource': ResourceType.iridium,
        'requiredSite': MiningSiteId.platinumRift,
        'surveying': 5,
        'unlock': 45000000,
        'rate': 0.30,
        'capacity': 2160,
        'sale': 350,
      },
      MiningSiteId.sulfurFlats: {
        'resource': ResourceType.sulfur,
        'requiredSite': null,
        'surveying': 5,
        'unlock': 0,
        'rate': 0.60,
        'capacity': 4320,
        'sale': 300,
      },
      MiningSiteId.cinnabarVents: {
        'resource': ResourceType.cinnabar,
        'requiredSite': MiningSiteId.sulfurFlats,
        'surveying': 5,
        'unlock': 55000000,
        'rate': 0.45,
        'capacity': 3240,
        'sale': 550,
      },
      MiningSiteId.osmiumCaldera: {
        'resource': ResourceType.osmium,
        'requiredSite': MiningSiteId.cinnabarVents,
        'surveying': 5,
        'unlock': 135000000,
        'rate': 0.30,
        'capacity': 2160,
        'sale': 1050,
      },
    };

    expect(expected.keys, MiningSiteId.values);

    for (final entry in expected.entries) {
      final site = content.site(entry.key);
      final values = entry.value;
      expect(site.resource, values['resource']);
      expect(site.requiredSite, values['requiredSite']);
      expect(site.requiredSurveyingLevel, values['surveying']);
      expect(site.surveyCost + site.buildCost, values['unlock']);
      expect(site.baseRatePerSecond, values['rate']);
      expect(site.baseCapacity, values['capacity']);
      expect(
        MiningContentRegistry.saleValuePerUnit(site.resource),
        values['sale'],
      );
      expect(site.cavernAsset, startsWith('assets/images/mining/caverns/'));
      expect(site.depositAsset, startsWith('assets/images/mining/nodes/'));
      expect(site.cardAsset, startsWith('assets/images/mining/'));
    }
  });

  test('splits each unlock total into a 15% survey and the rest build', () {
    final content = MiningContentRegistry.stellarMining();
    const unlockTotals = <MiningSiteId, int>{
      MiningSiteId.landingBasin: 0,
      MiningSiteId.carbonRidge: 250,
      MiningSiteId.graniteCrater: 700,
      MiningSiteId.frozenBasin: 0,
      MiningSiteId.titaniumHighlands: 250000,
      MiningSiteId.heliumMare: 650000,
      MiningSiteId.ochreBasin: 0,
      MiningSiteId.silicaDunes: 6000000,
      MiningSiteId.cobaltChasm: 15000000,
      MiningSiteId.nickelShoals: 0,
      MiningSiteId.platinumRift: 18000000,
      MiningSiteId.iridiumSpire: 45000000,
      MiningSiteId.sulfurFlats: 0,
      MiningSiteId.cinnabarVents: 55000000,
      MiningSiteId.osmiumCaldera: 135000000,
    };
    int roundOneSignificant(double value) {
      var magnitude = 1.0;
      while (value / magnitude >= 10) {
        magnitude *= 10;
      }
      while (value / magnitude < 1) {
        magnitude /= 10;
      }
      return ((value / magnitude).round() * magnitude).round();
    }

    expect(unlockTotals.keys, MiningSiteId.values);
    for (final entry in unlockTotals.entries) {
      final site = content.site(entry.key);
      expect(
        site.surveyCost + site.buildCost,
        entry.value,
        reason: '${site.name} keeps today\'s unlock total',
      );
      if (site.requiredSite == null) {
        expect(site.surveyCost, 0, reason: '${site.name} is a starter');
        expect(site.buildCost, 0, reason: '${site.name} is a starter');
      } else {
        expect(
          site.surveyCost,
          roundOneSignificant(entry.value * 0.15),
          reason: '${site.name} survey is 15% rounded to one sig fig',
        );
        expect(
          site.buildCost,
          entry.value - site.surveyCost,
          reason: '${site.name} build pays the rest',
        );
      }
    }
  });

  test('freezes technology, offline, planet, and reward metadata', () {
    final content = MiningContentRegistry.stellarMining();

    expect(MiningContentRegistry.technologyCosts, [
      300,
      700,
      1500,
      300000,
      750000,
    ]);
    expect(MiningContentRegistry.technologySiteGates, [
      MiningSiteId.landingBasin,
      MiningSiteId.carbonRidge,
      MiningSiteId.graniteCrater,
      MiningSiteId.frozenBasin,
      MiningSiteId.titaniumHighlands,
    ]);
    expect(MiningContentRegistry.offlineAccrualCap, const Duration(hours: 24));
    expect(MiningContentRegistry.storageWindow, const Duration(hours: 2));
    for (final site in content.planets.values.expand((p) => p.sites)) {
      expect(
        site.baseCapacity,
        closeTo(
          site.baseRatePerSecond *
              MiningContentRegistry.storageWindow.inSeconds,
          1e-9,
        ),
        reason: '${site.name} storage holds two hours of base production',
      );
    }

    final homeworld = content.planet(MiningPlanetId.homeworld);
    expect(homeworld.rigSpawnCost, 25);
    expect(homeworld.unlockRequiredMasteryPlanetId, isNull);
    expect(homeworld.unlockRequiredSurveyingLevel, 0);
    expect(homeworld.surveyCost, 0);
    expect(homeworld.unlockCashCost, 0);
    expect(homeworld.masteryRewardCash, 0);
    expect(homeworld.planetAsset, 'assets/images/mining/planets/homeworld.png');
    expect(homeworld.mapPosition, const Offset(0, .92));

    final lunar = content.planet(MiningPlanetId.lunarFrontier);
    expect(lunar.rigSpawnCost, 40000);
    expect(lunar.unlockRequiredMasteryPlanetId, MiningPlanetId.homeworld);
    expect(lunar.unlockRequiredSurveyingLevel, 3);
    expect(lunar.surveyCost, 10000);
    expect(lunar.unlockCashCost, 190000);
    expect(lunar.masteryRewardCash, 0);
    expect(
      lunar.planetAsset,
      'assets/images/mining/planets/lunar_frontier.png',
    );
    expect(lunar.mapPosition, const Offset(.32, .36));

    final mars = content.planet(MiningPlanetId.marsFrontier);
    expect(mars.name, 'Mars Frontier');
    expect(mars.rigSpawnCost, 1000000);
    expect(mars.unlockRequiredMasteryPlanetId, MiningPlanetId.lunarFrontier);
    expect(mars.unlockRequiredSurveyingLevel, 5);
    expect(mars.surveyCost, 500000);
    expect(mars.unlockCashCost, 9500000);
    expect(mars.masteryRewardCash, 0);
    expect(mars.planetAsset, 'assets/images/mining/planets/mars_frontier.png');
    expect(mars.mapPosition, const Offset(.66, .92));

    final ceres = content.planet(MiningPlanetId.ceresFrontier);
    expect(ceres.name, 'Ceres Frontier');
    expect(ceres.rigSpawnCost, 3000000);
    expect(ceres.unlockRequiredMasteryPlanetId, MiningPlanetId.marsFrontier);
    expect(ceres.unlockRequiredSurveyingLevel, 5);
    expect(ceres.surveyCost, 1500000);
    expect(ceres.unlockCashCost, 28500000);
    expect(ceres.masteryRewardCash, 0);
    expect(
      ceres.planetAsset,
      'assets/images/mining/planets/ceres_frontier.png',
    );
    expect(ceres.mapPosition, const Offset(1, .40));

    final io = content.planet(MiningPlanetId.ioFrontier);
    expect(io.name, 'Io Frontier');
    expect(io.rigSpawnCost, 4000000);
    expect(io.unlockRequiredMasteryPlanetId, MiningPlanetId.ceresFrontier);
    expect(io.unlockRequiredSurveyingLevel, 5);
    expect(io.surveyCost, 4500000);
    expect(io.unlockCashCost, 85500000);
    expect(io.masteryRewardCash, 90000000);
    expect(io.masteryRewardCash, io.surveyCost + io.unlockCashCost);
    expect(io.planetAsset, 'assets/images/mining/planets/io_frontier.png');
    expect(io.mapPosition, const Offset(.68, 0));

    expect(
      content.planets.values
          .where((planet) => planet.masteryRewardCash > 0)
          .map((planet) => planet.id),
      [MiningPlanetId.ioFrontier],
      reason: 'the game grants exactly one completion reward',
    );
    for (final planet in content.planets.values) {
      final ids = planet.sites.map((site) => site.id).toList();
      for (final (index, site) in planet.sites.indexed) {
        if (site.requiredSite == null) continue;
        expect(
          ids.indexOf(site.requiredSite!),
          lessThan(index),
          reason: '${site.name} requires an earlier site on ${planet.name}',
        );
      }
    }
  });

  test('authors body surveys as 5% of the former unlock prices', () {
    final content = MiningContentRegistry.stellarMining();
    const formerUnlockPrices = <MiningPlanetId, int>{
      MiningPlanetId.lunarFrontier: 200000,
      MiningPlanetId.marsFrontier: 10000000,
      MiningPlanetId.ceresFrontier: 30000000,
      MiningPlanetId.ioFrontier: 90000000,
    };
    for (final entry in formerUnlockPrices.entries) {
      final planet = content.planet(entry.key);
      expect(
        planet.surveyCost + planet.unlockCashCost,
        entry.value,
        reason: '${planet.name} survey plus unlock equals the former price',
      );
      expect(
        planet.surveyCost * 20,
        entry.value,
        reason: '${planet.name} survey is exactly 5% of the former price',
      );
    }
  });

  test(
    'authored routes join each mastery prerequisite and reach every body',
    () {
      final content = MiningContentRegistry.stellarMining();
      expect(content.routes, [
        (MiningPlanetId.homeworld, MiningPlanetId.lunarFrontier),
        (MiningPlanetId.lunarFrontier, MiningPlanetId.marsFrontier),
        (MiningPlanetId.marsFrontier, MiningPlanetId.ceresFrontier),
        (MiningPlanetId.ceresFrontier, MiningPlanetId.ioFrontier),
      ]);
      for (final planet in content.planets.values) {
        final prerequisite = planet.unlockRequiredMasteryPlanetId;
        if (prerequisite == null) continue;
        expect(
          content.hasRouteToAny(planet.id, [prerequisite]),
          isTrue,
          reason: '${planet.name} is joined to its mastery prerequisite',
        );
      }
      final reached = <MiningPlanetId>{MiningPlanetId.homeworld};
      var changed = true;
      while (changed) {
        changed = false;
        for (final id in MiningPlanetId.values) {
          if (!reached.contains(id) && content.hasRouteToAny(id, reached)) {
            reached.add(id);
            changed = true;
          }
        }
      }
      expect(reached, MiningPlanetId.values.toSet());
    },
  );

  test('hasRouteToAny checks both directions and one route only', () {
    final content = MiningContentRegistry.stellarMining();
    expect(
      content.hasRouteToAny(MiningPlanetId.homeworld, {
        MiningPlanetId.lunarFrontier,
      }),
      isTrue,
    );
    expect(
      content.hasRouteToAny(MiningPlanetId.lunarFrontier, {
        MiningPlanetId.homeworld,
      }),
      isTrue,
    );
    expect(
      content.hasRouteToAny(MiningPlanetId.marsFrontier, {
        MiningPlanetId.homeworld,
      }),
      isFalse,
      reason: 'Mars is two routes away from Homeworld',
    );
    expect(
      content.hasRouteToAny(MiningPlanetId.homeworld, {
        MiningPlanetId.marsFrontier,
      }),
      isFalse,
      reason: 'the pair rule is symmetric',
    );
  });

  // Section 5 measured tuning: Io T1 8M -> 4M and Mars pocket HP 9M -> 6.75M
  // (asserted with the other planet HP values above).
  test('applies the authored price changes and the measured rig tuning', () {
    final content = MiningContentRegistry.stellarMining();

    expect(content.planet(MiningPlanetId.marsFrontier).unlockCashCost, 9500000);
    final silica = content.site(MiningSiteId.silicaDunes);
    final cobalt = content.site(MiningSiteId.cobaltChasm);
    expect(silica.surveyCost + silica.buildCost, 6000000);
    expect(cobalt.surveyCost + cobalt.buildCost, 15000000);
    expect(content.rigCost(MiningPlanetId.marsFrontier, RigTier.t1), 1000000);
    expect(content.rigCost(MiningPlanetId.ceresFrontier, RigTier.t1), 3000000);
    expect(content.rigCost(MiningPlanetId.ioFrontier, RigTier.t1), 4000000);
  });

  test('preserves optional Mars site copy and final asset paths', () {
    final content = MiningContentRegistry.stellarMining();
    final ochre = content.site(MiningSiteId.ochreBasin);

    expect(ochre.facilityName, 'Iron Rig');
    expect(
      ochre.discoveryText,
      'iron-rich regolith supports the first heavy extraction rig.',
    );
    expect(ochre.cavernAsset, 'assets/images/mining/caverns/iron_ore.png');
    expect(ochre.depositAsset, 'assets/images/mining/nodes/iron_ore.png');
    expect(ochre.cardAsset, 'assets/images/mining/caverns/iron_ore.png');
  });

  test('authors frontier facility copy and asset paths', () {
    final content = MiningContentRegistry.stellarMining();
    final expected = {
      MiningSiteId.nickelShoals: (
        'Nickel Shoals',
        'Nickel Dredge',
        'shallow nickel-iron shoals ring the crater floor.',
        'nickel_ore',
      ),
      MiningSiteId.platinumRift: (
        'Platinum Rift',
        'Platinum Cutter',
        'a fractured rift exposes platinum seams under the salt crust.',
        'platinum',
      ),
      MiningSiteId.iridiumSpire: (
        'Iridium Spire',
        'Iridium Lance',
        "the ice volcano's flank hides the belt's richest iridium.",
        'iridium',
      ),
      MiningSiteId.sulfurFlats: (
        'Sulfur Flats',
        'Sulfur Skimmer',
        'a yellow sulfur crust steams over a warm floor.',
        'sulfur',
      ),
      MiningSiteId.cinnabarVents: (
        'Cinnabar Vents',
        'Cinnabar Bore',
        'red cinnabar veins wrap the cooled lava channels.',
        'cinnabar',
      ),
      MiningSiteId.osmiumCaldera: (
        'Osmium Caldera',
        'Osmium Drill',
        "the caldera floor hides the system's densest metal.",
        'osmium',
      ),
    };

    for (final MapEntry(key: id, value: (name, facility, discovery, art))
        in expected.entries) {
      final site = content.site(id);
      expect(site.name, name);
      expect(site.facilityName, facility);
      expect(site.discoveryText, discovery);
      expect(site.cavernAsset, 'assets/images/mining/caverns/$art.png');
      expect(site.depositAsset, 'assets/images/mining/nodes/$art.png');
      expect(site.cardAsset, 'assets/images/mining/caverns/$art.png');
    }
  });

  test('weights each rig by its deposit size and preserves base values', () {
    final content = MiningContentRegistry.stellarMining();
    const pocket = (tier: RigTier.t1, depositSize: 1);
    const motherlode = (tier: RigTier.t1, depositSize: 4);

    final landing = content.site(MiningSiteId.landingBasin);
    expect(landing.baseRatePerSecond, 0.50);
    expect(landing.baseCapacity, 3600);

    expect(
      content.effectiveSiteCapacity(MiningSiteId.landingBasin, const [
        pocket,
      ], 0),
      900,
    );
    expect(
      content.effectiveSiteCapacity(MiningSiteId.landingBasin, const [
        motherlode,
      ], 0),
      3600,
    );
    expect(
      content.effectiveSiteCapacity(MiningSiteId.landingBasin, const [
        motherlode,
        motherlode,
        motherlode,
        motherlode,
      ], 0),
      14400,
    );
    expect(
      content.effectiveSiteCapacity(MiningSiteId.landingBasin, const [
        (tier: RigTier.t5, depositSize: 4),
        (tier: RigTier.t5, depositSize: 4),
        (tier: RigTier.t5, depositSize: 4),
        (tier: RigTier.t5, depositSize: 4),
      ], 5),
      115200,
    );
  });

  test('mixed bands and tiers weight rate and capacity individually', () {
    final content = MiningContentRegistry.stellarMining();
    const mixed = [
      (tier: RigTier.t1, depositSize: 1),
      (tier: RigTier.t2, depositSize: 2),
      (tier: RigTier.t5, depositSize: 3),
      (tier: RigTier.t1, depositSize: 4),
    ];

    expect(
      content.effectiveSiteRate(MiningSiteId.landingBasin, mixed, 0),
      2.6875,
    );
    expect(
      content.effectiveSiteRate(MiningSiteId.landingBasin, mixed, 1),
      2.95625,
    );
    expect(
      content.effectiveSiteCapacity(MiningSiteId.landingBasin, mixed, 0),
      18000,
    );
    expect(
      content.effectiveSiteCapacity(MiningSiteId.landingBasin, mixed, 2),
      23400,
    );

    // Motherlode-only placements match the pre-depth tier-only values.
    const motherlodeMixed = [
      (tier: RigTier.t1, depositSize: 4),
      (tier: RigTier.t2, depositSize: 4),
      (tier: RigTier.t5, depositSize: 4),
    ];
    expect(
      content.effectiveSiteRate(MiningSiteId.landingBasin, motherlodeMixed, 0),
      0.5 * (1.0 + 1.5 + 4.5),
    );
    expect(
      content.effectiveSiteCapacity(
        MiningSiteId.landingBasin,
        motherlodeMixed,
        1,
      ),
      26910,
    );
  });

  test('decimal contributions keep authored decimal values', () {
    final content = MiningContentRegistry.stellarMining();
    expect(
      content.effectiveSiteRate(MiningSiteId.titaniumHighlands, const [
        (tier: RigTier.t3, depositSize: 1),
      ], 0),
      0.45,
    );
    expect(
      content.effectiveSiteRate(MiningSiteId.titaniumHighlands, const [
        (tier: RigTier.t5, depositSize: 3),
      ], 2),
      3.375,
    );
  });

  test('site and planet lookups resolve globally unique site ids', () {
    final content = MiningContentRegistry.stellarMining();

    expect(
      content.planetForSite(MiningSiteId.frozenBasin),
      MiningPlanetId.lunarFrontier,
    );
    expect(
      content.planetForSite(MiningSiteId.landingBasin),
      MiningPlanetId.homeworld,
    );
  });

  test('planet mastery requires all three sites on that planet', () {
    final content = MiningContentRegistry.stellarMining();
    const homeworld = {
      MiningSiteId.landingBasin,
      MiningSiteId.carbonRidge,
      MiningSiteId.graniteCrater,
    };
    const lunar = {
      MiningSiteId.frozenBasin,
      MiningSiteId.titaniumHighlands,
      MiningSiteId.heliumMare,
    };
    const mars = {
      MiningSiteId.ochreBasin,
      MiningSiteId.silicaDunes,
      MiningSiteId.cobaltChasm,
    };

    expect(
      content.isPlanetMastered(MiningPlanetId.homeworld, homeworld),
      isTrue,
    );
    expect(
      content.isPlanetMastered(MiningPlanetId.lunarFrontier, lunar),
      isTrue,
    );
    expect(content.isPlanetMastered(MiningPlanetId.marsFrontier, mars), isTrue);
    const ceres = {
      MiningSiteId.nickelShoals,
      MiningSiteId.platinumRift,
      MiningSiteId.iridiumSpire,
    };
    const io = {
      MiningSiteId.sulfurFlats,
      MiningSiteId.cinnabarVents,
      MiningSiteId.osmiumCaldera,
    };
    expect(
      content.isPlanetMastered(MiningPlanetId.ceresFrontier, ceres),
      isTrue,
    );
    expect(content.isPlanetMastered(MiningPlanetId.ioFrontier, io), isTrue);
    expect(
      content.isPlanetMastered(
        MiningPlanetId.ioFrontier,
        {...io}..remove(MiningSiteId.osmiumCaldera),
      ),
      isFalse,
    );
    expect(
      content.isPlanetMastered(
        MiningPlanetId.ceresFrontier,
        {...ceres}..remove(MiningSiteId.iridiumSpire),
      ),
      isFalse,
    );
    expect(
      content.isPlanetMastered(
        MiningPlanetId.homeworld,
        {...homeworld}..remove(MiningSiteId.graniteCrater),
      ),
      isFalse,
    );
    expect(
      content.isPlanetMastered(
        MiningPlanetId.lunarFrontier,
        {...lunar}..remove(MiningSiteId.heliumMare),
      ),
      isFalse,
    );
  });

  test('resource silhouettes retain every resource identity', () {
    final silhouettes = MiningContentRegistry.resourceSilhouettes;

    expect(silhouettes.keys.toSet(), ResourceType.values.toSet());
    final water = silhouettes[ResourceType.waterIce]!;
    final titanium = silhouettes[ResourceType.titaniumOre]!;
    final helium = silhouettes[ResourceType.helium3]!;
    expect({water.icon, titanium.icon, helium.icon}.length, 3);
    expect({water.name, titanium.name, helium.name}.length, 3);
    expect({water.color, titanium.color, helium.color}.length, 3);
    expect(water.icon, isA<IconData>());
    final nickel = silhouettes[ResourceType.nickelOre]!;
    final platinum = silhouettes[ResourceType.platinum]!;
    final iridium = silhouettes[ResourceType.iridium]!;
    expect(
      (nickel.icon, nickel.name, nickel.color),
      (Icons.hexagon, 'Nickel Ore', Colors.lightGreenAccent),
    );
    expect(
      (platinum.icon, platinum.name, platinum.color),
      (Icons.auto_awesome, 'Platinum', const Color(0xFFE5E4E2)),
    );
    expect(
      (iridium.icon, iridium.name, iridium.color),
      (Icons.flare, 'Iridium', Colors.purpleAccent),
    );
    final sulfur = silhouettes[ResourceType.sulfur]!;
    final cinnabar = silhouettes[ResourceType.cinnabar]!;
    final osmium = silhouettes[ResourceType.osmium]!;
    expect(
      (sulfur.icon, sulfur.name, sulfur.color),
      (Icons.volcano, 'Sulfur', Colors.yellowAccent),
    );
    expect(
      (cinnabar.icon, cinnabar.name, cinnabar.color),
      (Icons.opacity, 'Cinnabar', Colors.redAccent),
    );
    expect(
      (osmium.icon, osmium.name, osmium.color),
      (Icons.view_in_ar, 'Osmium', const Color(0xFF9FB4C7)),
    );
    expect(silhouettes.values.map((s) => s.icon).toSet(), hasLength(15));
  });

  test('caches the generated stellar mining registry', () {
    expect(
      identical(
        MiningContentRegistry.stellarMining(),
        MiningContentRegistry.stellarMining(),
      ),
      isTrue,
    );
  });

  test('authors one 12x22 fourteen-mine layout for every site', () {
    final content = MiningContentRegistry.stellarMining();

    // Exact 14 ordered origin/size tuples, band then ascending x.
    const expectedGeometry = <MiningBand, List<(int, int, int)>>{
      MiningBand.pockets: [
        (0, 20, 1),
        (2, 20, 1),
        (4, 20, 1),
        (7, 20, 1),
        (9, 20, 1),
        (11, 20, 1),
      ],
      MiningBand.seams: [(0, 15, 2), (3, 15, 2), (7, 15, 2), (10, 15, 2)],
      MiningBand.lodes: [(0, 9, 3), (4, 9, 3), (9, 9, 3)],
      MiningBand.motherlode: [(4, 2, 4)],
    };
    final footprintCounts = {
      for (final band in MiningBand.values)
        band.footprint: expectedGeometry[band]!.length,
    };
    expect(footprintCounts, {1: 6, 2: 4, 3: 3, 4: 1});
    expect(
      [for (final band in MiningBand.values) band.labelRow],
      [18, 13, 7, 0],
      reason: 'label rows stay unchanged',
    );

    for (final siteId in MiningSiteId.values) {
      final site = content.site(siteId);
      expect(site.gridWidth, 12, reason: site.name);
      expect(site.gridHeight, 22, reason: site.name);
      expect(site.deposits, hasLength(14), reason: site.name);
      expect(site.deposits.toSet(), hasLength(14), reason: site.name);
      expect(
        [
          for (final deposit in site.deposits)
            (deposit.x, deposit.y, deposit.size),
        ],
        [for (final band in MiningBand.values) ...expectedGeometry[band]!],
        reason: site.name,
      );
      for (final deposit in site.deposits) {
        expect(
          deposit.x,
          inInclusiveRange(0, site.gridWidth - deposit.size),
          reason: site.name,
        );
        expect(
          deposit.y,
          inInclusiveRange(0, site.gridHeight - deposit.size),
          reason: site.name,
        );
        expect(
          bandForDeposit(deposit).footprint,
          deposit.size,
          reason: site.name,
        );
      }
      // No overlapping footprints: the union of all footprint cells counts
      // every deposit's size² cells exactly once.
      final footprintCells = {
        for (final deposit in site.deposits)
          for (var dy = 0; dy < deposit.size; dy++)
            for (var dx = 0; dx < deposit.size; dx++)
              MiningGridCell(deposit.x + dx, deposit.y + dy),
      };
      expect(
        footprintCells,
        hasLength(6 + 4 * 4 + 3 * 9 + 16),
        reason: site.name,
      );

      // At least width unique legal perimeter cells per deposit, each
      // adjacent to exactly one deposit.
      expect(
        site.perimeterCellsByDeposit.keys.toSet(),
        site.deposits.toSet(),
        reason: site.name,
      );
      for (final entry in site.perimeterCellsByDeposit.entries) {
        expect(
          entry.value.length,
          greaterThanOrEqualTo(entry.key.size),
          reason: '${site.name} ${entry.key}',
        );
        for (final cell in entry.value) {
          expect(
            cell.x,
            inInclusiveRange(0, site.gridWidth - 1),
            reason: '${site.name} $cell',
          );
          expect(
            cell.y,
            inInclusiveRange(0, site.gridHeight - 1),
            reason: '${site.name} $cell',
          );
          expect(
            uniqueAdjacentDeposit(deposits: site.deposits, cell: cell),
            entry.key,
            reason: '${site.name} $cell',
          );
        }
      }

      // Edge cells at x=11 stay usable: every deposit whose right edge
      // reaches the last column keeps a legal cell in that column.
      for (final deposit in site.deposits) {
        if (deposit.x + deposit.size != site.gridWidth) continue;
        expect(
          site.perimeterCellsByDeposit[deposit]!.any(
            (cell) => cell.x == site.gridWidth - 1,
          ),
          isTrue,
          reason: '${site.name} edge deposit ${deposit.x},${deposit.y}',
        );
      }
    }
  });

  test('maps each authored footprint to its one band', () {
    expect([
      for (final size in [1, 2, 3, 4])
        bandForDeposit(MiningDepositDefinition(x: 0, y: 0, size: size)),
    ], MiningBand.values);
    expect(MiningBand.pockets.label, 'Pockets');
    expect(MiningBand.seams.label, 'Seams');
    expect(MiningBand.lodes.label, 'Lodes');
    expect(MiningBand.motherlode.label, 'Motherlode');
  });

  test('names the eleven expected shared-adjacency cells', () {
    final expected = <MiningGridCell>{
      MiningGridCell(1, 20),
      MiningGridCell(3, 20),
      MiningGridCell(8, 20),
      MiningGridCell(10, 20),
      MiningGridCell(2, 15),
      MiningGridCell(2, 16),
      MiningGridCell(9, 15),
      MiningGridCell(9, 16),
      MiningGridCell(3, 9),
      MiningGridCell(3, 10),
      MiningGridCell(3, 11),
    };
    final content = MiningContentRegistry.stellarMining();

    for (final siteId in MiningSiteId.values) {
      final site = content.site(siteId);
      final ambiguous = <MiningGridCell>[];
      for (var y = 0; y < site.gridHeight; y++) {
        for (var x = 0; x < site.gridWidth; x++) {
          final cell = MiningGridCell(x, y);
          if (site.deposits.any((deposit) => deposit.contains(cell))) continue;
          if (site.deposits
                  .where((d) => d.isOrthogonallyAdjacent(cell))
                  .length >
              1) {
            ambiguous.add(cell);
          }
        }
      }
      expect(ambiguous.toSet(), expected, reason: site.name);
    }
  });

  test('keeps every deposit uniquely placeable in every open band', () {
    final content = MiningContentRegistry.stellarMining();

    for (final siteId in MiningSiteId.values) {
      final site = content.site(siteId);
      for (final entry in site.perimeterCellsByDeposit.entries) {
        expect(entry.value, isNotEmpty, reason: '${site.name} ${entry.key}');
        for (final cell in entry.value) {
          expect(
            uniqueAdjacentDeposit(deposits: site.deposits, cell: cell),
            entry.key,
            reason: '${site.name} $cell',
          );
        }
      }

      for (final band in MiningBand.values) {
        final openBands = band.index + 1;
        final uniqueLegal = <MiningGridCell>{
          for (final cell in deployableMiningCells(site, openBands: openBands))
            cell,
        };
        expect(
          uniqueLegal.length,
          greaterThanOrEqualTo(MiningContentRegistry.maxDeployedRigsPerSite),
          reason: '${site.name} must fill all four rigs through ${band.label}',
        );
      }
    }
  });

  test('leaves all four label rows clear of mines and legal cells', () {
    final content = MiningContentRegistry.stellarMining();

    for (final siteId in MiningSiteId.values) {
      final site = content.site(siteId);
      final legal = <MiningGridCell>{
        for (final cells in site.perimeterCellsByDeposit.values) ...cells,
      };
      for (final band in MiningBand.values) {
        final row = band.labelRow;
        expect(row, inInclusiveRange(0, site.gridHeight - 1));
        for (var x = 0; x < site.gridWidth; x++) {
          final cell = MiningGridCell(x, row);
          expect(
            site.deposits.any((deposit) => deposit.contains(cell)),
            isFalse,
            reason: '${site.name} ${band.label} row $row',
          );
          expect(
            legal.contains(cell),
            isFalse,
            reason: '${site.name} ${band.label} row $row',
          );
        }
      }
    }
  });

  test('every authored band exposes unique placement cells', () {
    final content = MiningContentRegistry.stellarMining();

    for (final siteId in MiningSiteId.values) {
      final site = content.site(siteId);
      expect(site.requiredSurveyingLevel, inInclusiveRange(0, 5));
      for (final band in MiningBand.values) {
        final deposits = site.deposits
            .where((deposit) => bandForDeposit(deposit) == band)
            .toList();
        expect(deposits, isNotEmpty, reason: '${site.name} ${band.label}');
        for (final deposit in deposits) {
          expect(
            site.perimeterCellsByDeposit[deposit],
            isNotEmpty,
            reason: '${site.name} ${band.label} ${deposit.x},${deposit.y}',
          );
        }
        expect(
          deployableMiningCells(site, openBands: band.index + 1).length,
          greaterThanOrEqualTo(MiningContentRegistry.maxDeployedRigsPerSite),
          reason: '${site.name} ${band.label}',
        );
      }
    }
  });

  group('world map content', () {
    test('authors the Homeworld map asset and site locations', () {
      final content = MiningContentRegistry.stellarMining();
      final homeworld = content.planet(MiningPlanetId.homeworld);

      expect(homeworld.mapAsset, 'assets/images/mining/maps/earth.png');
      expect(homeworld.sites.map((site) => site.location), [
        (lon: 64.6, lat: 41.5),
        (lon: 19.0, lat: 50.2),
        (lon: 27.5, lat: -27.0),
      ]);
      for (final planet in content.planets.values) {
        if (planet.id == MiningPlanetId.homeworld) continue;
        expect(planet.mapAsset, isNull, reason: planet.name);
        for (final site in planet.sites) {
          expect(site.location, isNull, reason: site.name);
        }
      }
    });

    test('a mapped planet accepts in-crop locations', () {
      expect(
        () => _mappedPlanet(sites: [_locatedSite((lon: 64.6, lat: 41.5))]),
        returnsNormally,
      );
      // The crop edges are inclusive: 78°N, 58°S and ±180° longitude.
      expect(
        () => _mappedPlanet(
          sites: [
            _locatedSite((lon: -180, lat: 78)),
            _locatedSite((lon: 180, lat: -58)),
          ],
        ),
        returnsNormally,
      );
    });

    test('a mapped planet rejects a missing location', () {
      final content = MiningContentRegistry.stellarMining();
      expect(
        () => _mappedPlanet(sites: [content.site(MiningSiteId.frozenBasin)]),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => _mappedPlanet(sites: [_locatedSite(null)]),
        throwsA(isA<AssertionError>()),
      );
    });

    test('a mapped planet rejects locations outside the crop', () {
      for (final location in [
        (lon: 0.0, lat: 78.1),
        (lon: 0.0, lat: -58.1),
        (lon: 180.1, lat: 0.0),
        (lon: -180.1, lat: 0.0),
        (lon: double.nan, lat: 0.0),
      ]) {
        expect(
          () => _mappedPlanet(sites: [_locatedSite(location)]),
          throwsA(isA<AssertionError>()),
          reason: '$location',
        );
      }
    });

    test('a planet without a map skips the location check', () {
      final content = MiningContentRegistry.stellarMining();
      expect(
        () => _mappedPlanet(
          sites: [content.site(MiningSiteId.frozenBasin)],
          mapAsset: null,
        ),
        returnsNormally,
      );
    });
  });
}
