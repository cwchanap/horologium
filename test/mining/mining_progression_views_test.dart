import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';

import '../support/mining_content_fixtures.dart';
import '../support/mining_grid_fixtures.dart';

SiteProgress progress({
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
  mines: mines,
);

MiningSave stateWith({
  required DateTime now,
  int? cash,
  TechnologyLevels? technology,
  Set<MiningPlanetId>? unlockedPlanets,
  Set<MiningPlanetId>? surveyedPlanets,
  MiningPlanetId? activePlanetId,
  Map<MiningSiteId, SiteProgress>? sites,
}) {
  var base = MiningSave.initial(nowUtc: now);
  if (unlockedPlanets != null) {
    base = base.copyWith(unlockedPlanetIds: unlockedPlanets);
  }
  return base.copyWith(
    cash: cash,
    technology: technology,
    surveyedPlanetIds: surveyedPlanets,
    activePlanetId: activePlanetId,
    sites: sites == null ? null : {...base.sites, ...sites},
  );
}

void main() {
  final content = MiningContentRegistry.stellarMining();
  final now = DateTime.utc(2026, 8, 18, 12);

  group('TechnologySheetView', () {
    test('exposes level, effects, cost, unlocked gate, and affordability', () {
      final view = TechnologySheetView.from(
        state: stateWith(now: now, cash: 500),
        content: content,
      );
      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.level, 0);
      expect(extraction.currentEffect, 'Mining rate ×1.00');
      expect(extraction.nextEffect, 'Mining rate ×1.10');
      expect(extraction.cost, 300);
      expect(extraction.gateSiteName, 'Landing Basin');
      expect(extraction.gateLabel, 'Build Landing Basin');
      // A fresh Landing Basin is unlocked but never commissioned.
      expect(extraction.isGateSatisfied, isTrue);
      expect(extraction.isAffordable, isTrue);
      expect(extraction.canPurchase, isTrue);
      expect(extraction.disabledReason, isNull);
    });

    test('a locked gate blocks purchase and names its unlock step', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          cash: 800,
          technology: const TechnologyLevels(extraction: 1),
        ),
        content: content,
      );
      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.isGateSatisfied, isFalse);
      expect(extraction.canPurchase, isFalse);
      expect(extraction.gateLabel, 'Build Carbon Ridge');
      expect(extraction.disabledReason, 'Build the Carbon Ridge site first.');
    });

    test('a planet-locked starter-site gate names the planet', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          cash: 800,
          technology: const TechnologyLevels(extraction: 3),
        ),
        content: content,
      );

      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.gateLabel, 'Unlock Lunar Frontier');
      expect(extraction.disabledReason, 'Unlock Lunar Frontier first.');
    });

    test('a surveyed gate site stays unsatisfied', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          cash: 800,
          technology: const TechnologyLevels(extraction: 1),
          sites: {
            MiningSiteId.carbonRidge: progress(stage: MiningSiteStage.surveyed),
          },
        ),
        content: content,
      );
      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.isGateSatisfied, isFalse);
      expect(extraction.canPurchase, isFalse);
      expect(extraction.disabledReason, 'Build the Carbon Ridge site first.');
    });

    test('insufficient cash blocks purchase when the gate is unlocked', () {
      final view = TechnologySheetView.from(
        state: stateWith(now: now, cash: 200),
        content: content,
      );
      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.isAffordable, isFalse);
      expect(extraction.canPurchase, isFalse);
      expect(extraction.disabledReason, 'Need 300 cash.');
    });

    test('gate and cost advance with the current level', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          cash: 800,
          technology: const TechnologyLevels(extraction: 1),
          sites: {
            MiningSiteId.carbonRidge: progress(stage: MiningSiteStage.built),
          },
        ),
        content: content,
      );
      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.level, 1);
      expect(extraction.cost, 700);
      expect(extraction.gateSiteName, 'Carbon Ridge');
      expect(extraction.currentEffect, 'Mining rate ×1.10');
      expect(extraction.nextEffect, 'Mining rate ×1.25');
      expect(extraction.canPurchase, isTrue);
    });

    test('max level exposes max state without cost or next effect', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          cash: 99999,
          technology: const TechnologyLevels(extraction: 5),
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          },
        ),
        content: content,
      );
      final extraction = view.track(TechnologyTrack.extraction);
      expect(extraction.isMaxLevel, isTrue);
      expect(extraction.cost, isNull);
      expect(extraction.nextEffect, isNull);
      expect(extraction.gateSiteName, isNull);
      expect(extraction.canPurchase, isFalse);
      expect(extraction.disabledReason, 'Technology is at max level.');
    });

    test('logistics effect strings show storage and its fill window', () {
      final view = TechnologySheetView.from(
        state: stateWith(now: now),
        content: content,
      );
      final logistics = view.track(TechnologyTrack.logistics);
      expect(logistics.currentEffect, 'Storage ×1.00 · fills in 2h 00m at T1');
      expect(logistics.nextEffect, 'Storage ×1.15 · fills in 2h 18m at T1');
    });

    test('logistics fill window shortens with current Extraction', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(extraction: 5, logistics: 1),
        ),
        content: content,
      );
      final logistics = view.track(TechnologyTrack.logistics);
      expect(logistics.currentEffect, 'Storage ×1.15 · fills in 1h 09m at T1');
      expect(logistics.nextEffect, 'Storage ×1.30 · fills in 1h 18m at T1');
    });

    test(
      'surveying effect explains what each level adds on the active planet',
      () {
        final view = TechnologySheetView.from(
          state: stateWith(now: now),
          content: content,
        );
        final surveying = view.track(TechnologyTrack.surveying);
        expect(
          surveying.currentEffect,
          'Carbon Ridge revealed · Granite Crater revealed',
        );
        expect(surveying.nextEffect, 'No new site or frontier at this level');
      },
    );

    test('surveying effect names the frontier a level unlocks', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 2),
        ),
        content: content,
      );
      final surveying = view.track(TechnologyTrack.surveying);
      expect(surveying.currentEffect, 'No site or frontier at this level');
      expect(surveying.nextEffect, 'Needed for an unsurveyed body');
    });

    test('surveying effect names a frontier only once it is surveyed', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 2),
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
        ),
        content: content,
      );
      final surveying = view.track(TechnologyTrack.surveying);
      expect(surveying.currentEffect, 'No site or frontier at this level');
      expect(surveying.nextEffect, 'Needed for Lunar Frontier');

      final current = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 3),
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
        ),
        content: content,
      ).track(TechnologyTrack.surveying);
      expect(current.currentEffect, 'Permits Lunar Frontier');
    });

    test(
      'surveying effect follows the active planet and skips unlocked work',
      () {
        final lunar = stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.lunarFrontier,
        );
        final surveying = TechnologySheetView.from(
          state: lunar,
          content: content,
        ).track(TechnologyTrack.surveying);
        expect(surveying.currentEffect, 'Frozen Basin revealed');
        expect(surveying.nextEffect, 'Reveals Titanium Highlands');

        final siteUnlocked = TechnologySheetView.from(
          state: lunar.copyWith(
            sites: {
              ...lunar.sites,
              MiningSiteId.frozenBasin: progress(stage: MiningSiteStage.built),
            },
          ),
          content: content,
        ).track(TechnologyTrack.surveying);
        expect(siteUnlocked.currentEffect, 'No site or frontier at this level');
      },
    );

    test('Homeworld Surveying 1 and 2 describe no new site or frontier', () {
      final levelOne = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 1),
        ),
        content: content,
      ).track(TechnologyTrack.surveying);
      expect(levelOne.currentEffect, 'No site or frontier at this level');
      expect(levelOne.nextEffect, 'No new site or frontier at this level');

      final levelTwo = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 2),
        ),
        content: content,
      ).track(TechnologyTrack.surveying);
      expect(levelTwo.currentEffect, 'No site or frontier at this level');
      expect(levelTwo.nextEffect, 'Needed for an unsurveyed body');
    });

    test('surveying effect admits when a level adds nothing on the planet', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 3),
        ),
        content: content,
      );
      expect(
        view.track(TechnologyTrack.surveying).nextEffect,
        'No new site or frontier at this level',
      );
    });

    test('surveying effect still describes the max level', () {
      final view = TechnologySheetView.from(
        state: stateWith(
          now: now,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          sites: {
            for (final id in MiningSiteId.values)
              id: progress(stage: MiningSiteStage.built, commissioned: true),
          },
        ),
        content: content,
      );
      final surveying = view.track(TechnologyTrack.surveying);
      expect(surveying.isMaxLevel, isTrue);
      expect(surveying.nextEffect, isNull);
      expect(surveying.currentEffect, 'No site or frontier at this level');
    });

    test('isBusy disables track purchase and explains the pending wait', () {
      final view = TechnologySheetView.from(
        state: stateWith(now: now, cash: 1000000),
        content: content,
        isBusy: true,
      );
      final track = view.track(TechnologyTrack.extraction);
      expect(track.canPurchase, isFalse);
      expect(track.disabledReason, 'Finishing previous action…');
    });
  });

  group('StarMapView', () {
    Map<MiningSiteId, SiteProgress> commissionedSites(MiningPlanetId planetId) {
      final sites = <MiningSiteId, SiteProgress>{};
      for (final definition in content.planet(planetId).sites) {
        sites[definition.id] = progress(
          stage: MiningSiteStage.built,
          commissioned: true,
        );
      }
      return sites;
    }

    test('fresh save shows Homeworld and Lunar but not Mars', () {
      final view = StarMapView.from(
        state: MiningSave.initial(nowUtc: now),
        content: content,
      );

      expect(view.planets.map((planet) => planet.id), [
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      ]);
      expect(
        view.planets.any((planet) => planet.id == MiningPlanetId.marsFrontier),
        isFalse,
      );
      expect(view.planet(MiningPlanetId.lunarFrontier).canUnlock, isFalse);
    });

    test('Lunar unlock reveals a locked Mars entry', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        content: content,
      );

      expect(view.planets.map((planet) => planet.id), [
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
        MiningPlanetId.marsFrontier,
      ]);
      expect(view.planet(MiningPlanetId.marsFrontier).isUnlocked, isFalse);
      expect(view.planet(MiningPlanetId.marsFrontier).canUnlock, isFalse);
    });

    test('Ceres stays hidden until Mars is unlocked', () {
      final lunar = StarMapView.from(
        state: stateWith(
          now: now,
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        content: content,
      );
      expect(
        lunar.planets.any(
          (planet) => planet.id == MiningPlanetId.ceresFrontier,
        ),
        isFalse,
      );

      final mars = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 30000000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          sites: {
            ...commissionedSites(MiningPlanetId.homeworld),
            ...commissionedSites(MiningPlanetId.lunarFrontier),
            ...commissionedSites(MiningPlanetId.marsFrontier),
          },
        ),
        content: content,
      );
      expect(mars.planets.map((planet) => planet.id), [
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
        MiningPlanetId.marsFrontier,
        MiningPlanetId.ceresFrontier,
      ]);
      final ceres = mars.planet(MiningPlanetId.ceresFrontier);
      expect(ceres.isUnlocked, isFalse);
      expect(ceres.requiredMasteryPlanetId, MiningPlanetId.marsFrontier);
      expect(ceres.hasRequiredMastery, isTrue);
      expect(ceres.requiredSurveyingLevel, 5);
      expect(ceres.unlockCashCost, 28500000);
      expect(ceres.siteTotal, 3);
      expect(ceres.canUnlock, isTrue);
    });

    test('Io stays hidden until Ceres is unlocked, then shows its gates', () {
      final mars = StarMapView.from(
        state: stateWith(
          now: now,
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
        ),
        content: content,
      );
      expect(
        mars.planets.any((planet) => planet.id == MiningPlanetId.ioFrontier),
        isFalse,
      );

      final ioUnlockCost = content
          .planet(MiningPlanetId.ioFrontier)
          .unlockCashCost;
      final ceres = StarMapView.from(
        state: stateWith(
          now: now,
          cash: ioUnlockCost,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
            MiningPlanetId.ceresFrontier,
          },
          sites: {
            ...commissionedSites(MiningPlanetId.homeworld),
            ...commissionedSites(MiningPlanetId.lunarFrontier),
            ...commissionedSites(MiningPlanetId.marsFrontier),
            ...commissionedSites(MiningPlanetId.ceresFrontier),
          },
        ),
        content: content,
      );
      expect(ceres.planets.map((planet) => planet.id), [
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
        MiningPlanetId.marsFrontier,
        MiningPlanetId.ceresFrontier,
        MiningPlanetId.ioFrontier,
      ]);
      final io = ceres.planet(MiningPlanetId.ioFrontier);
      expect(io.isUnlocked, isFalse);
      expect(io.requiredMasteryPlanetId, MiningPlanetId.ceresFrontier);
      expect(io.hasRequiredMastery, isTrue);
      expect(io.requiredSurveyingLevel, 5);
      expect(io.hasSurveying, isTrue);
      expect(io.unlockCashCost, ioUnlockCost);
      expect(io.hasCash, isTrue);
      expect(io.siteTotal, 3);
      expect(io.canUnlock, isTrue);
      expect(io.requirements.map((requirement) => requirement.label), [
        'Ceres Frontier sites 3/3',
        'Surveying 5',
        '85.50M cash',
      ]);
      expect(io.requirements.map((requirement) => requirement.isSatisfied), [
        true,
        true,
        true,
      ]);
    });

    test('each planet reports commissioned progress from its own sites', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
            MiningSiteId.frozenBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
            MiningSiteId.titaniumHighlands: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
            MiningSiteId.ochreBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          },
        ),
        content: content,
      );

      expect(view.planet(MiningPlanetId.homeworld).sitesCommissioned, 1);
      expect(view.planet(MiningPlanetId.homeworld).siteTotal, 3);
      expect(view.planet(MiningPlanetId.lunarFrontier).sitesCommissioned, 2);
      expect(view.planet(MiningPlanetId.lunarFrontier).siteTotal, 3);
      expect(view.planet(MiningPlanetId.marsFrontier).sitesCommissioned, 1);
      expect(view.planet(MiningPlanetId.marsFrontier).siteTotal, 3);
    });

    test('locked Lunar references Homeworld commissioned mastery', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          sites: commissionedSites(MiningPlanetId.homeworld),
        ),
        content: content,
      );

      final lunar = view.planet(MiningPlanetId.lunarFrontier);
      expect(lunar.requiredMasteryPlanetId, MiningPlanetId.homeworld);
      expect(lunar.hasRequiredMastery, isTrue);
      expect(lunar.sitesCommissioned, 0);
      expect(lunar.siteTotal, 3);
      expect(lunar.canUnlock, isFalse);
    });

    test('locked Mars references Lunar mastery and authored requirements', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 16000000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: {
            ...commissionedSites(MiningPlanetId.homeworld),
            ...commissionedSites(MiningPlanetId.lunarFrontier),
          },
        ),
        content: content,
      );

      final mars = view.planet(MiningPlanetId.marsFrontier);
      expect(mars.requiredMasteryPlanetId, MiningPlanetId.lunarFrontier);
      expect(mars.hasRequiredMastery, isTrue);
      expect(mars.requiredSurveyingLevel, 5);
      expect(mars.hasSurveying, isTrue);
      expect(mars.unlockCashCost, 9500000);
      expect(mars.hasCash, isTrue);
      expect(mars.canUnlock, isTrue);
    });

    test('unlocked planet is not unlockable when requirements are met', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 16000000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          sites: {
            ...commissionedSites(MiningPlanetId.homeworld),
            ...commissionedSites(MiningPlanetId.lunarFrontier),
          },
        ),
        content: content,
      );

      final mars = view.planet(MiningPlanetId.marsFrontier);
      expect(mars.isUnlocked, isTrue);
      expect(mars.isActive, isFalse);
      expect(mars.canUnlock, isFalse);
    });

    test('an unlocked paid planet keeps its cash gate satisfied', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 0,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          sites: {
            ...commissionedSites(MiningPlanetId.homeworld),
            ...commissionedSites(MiningPlanetId.lunarFrontier),
          },
        ),
        content: content,
      );

      final mars = view.planet(MiningPlanetId.marsFrontier);
      expect(mars.isUnlocked, isTrue);
      expect(mars.hasCash, isTrue);
      expect(mars.canUnlock, isFalse);
      expect(
        mars.requirements
            .singleWhere((requirement) => requirement.label == '9.50M cash')
            .isSatisfied,
        isTrue,
      );
    });

    test('reports planet totals, requirements, indicators, and busy state', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 200,
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          },
        ),
        content: content,
        isBusy: true,
      );

      final homeworld = view.planet(MiningPlanetId.homeworld);
      expect(homeworld.isBusy, isTrue);
      expect(homeworld.commissionedCount, 1);
      expect(homeworld.siteIndicators, hasLength(3));
      expect(homeworld.siteIndicators.first.state, MiningSiteCardState.idle);
      expect(homeworld.cargo, 0);
      expect(homeworld.capacity, 0);
      expect(homeworld.rate, 0);
      expect(homeworld.projectedValue, 0);
      expect(homeworld.requirements, isEmpty);
      expect(
        () => homeworld.siteIndicators.add(homeworld.siteIndicators.first),
        throwsUnsupportedError,
      );
      expect(() => view.planets.add(homeworld), throwsUnsupportedError);
    });

    test('reports a dry staffed site at zero rate with full capacity', () {
      final content = eventMineContent;
      final site = content.site(MiningSiteId.landingBasin);
      final cell = firstPlayableCell(site);
      final depositIndex = site.deposits.indexOf(
        uniqueAdjacentDeposit(deposits: site.deposits, cell: cell)!,
      );
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 10,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
              mines: [
                for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
                  i == depositIndex
                      ? MineProgress(
                          remainingHp: 0,
                          refillAtUtc: now.add(const Duration(hours: 1)),
                          everExhausted: true,
                        )
                      : const MineProgress(),
              ],
            ),
          },
        ),
        content: content,
      );

      final homeworld = view.planet(MiningPlanetId.homeworld);
      final indicator = homeworld.siteIndicator(MiningSiteId.landingBasin);
      expect(indicator.state, MiningSiteCardState.operational);
      expect(indicator.rate, 0);
      expect(indicator.capacity, 900);
      expect(indicator.cargo, 10);
      expect(homeworld.rate, 0);
      expect(homeworld.capacity, 900);
    });

    test(
      'locked planet requirements use commissioned mastery, surveying, and cash',
      () {
        final view = StarMapView.from(
          state: stateWith(now: now, cash: 100),
          content: content,
        );
        final lunar = view.planet(MiningPlanetId.lunarFrontier);

        expect(
          lunar.requirements.map((requirement) => requirement.isSatisfied),
          [false, false, false],
        );
        expect(lunar.requirements.map((requirement) => requirement.label), [
          'Homeworld sites 0/3',
          'Surveying 3',
          '190,000 cash',
        ]);
      },
    );

    test('unmet successor gates project current cash and Surveying values', () {
      final view = StarMapView.from(
        state: stateWith(now: now, cash: 100),
        content: content,
      );
      final lunar = view.planet(MiningPlanetId.lunarFrontier);

      expect(lunar.requirements.map((requirement) => requirement.label), [
        'Homeworld sites 0/3',
        'Surveying 3',
        '190,000 cash',
      ]);
      expect(lunar.requirements.map((requirement) => requirement.isSatisfied), [
        false,
        false,
        false,
      ]);
      expect(
        lunar.requirements.map((requirement) => requirement.currentValue),
        [null, 'now LV 0', '100'],
      );
    });

    test('met successor gates project their current values', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 200000,
          technology: const TechnologyLevels(surveying: 3),
          sites: commissionedSites(MiningPlanetId.homeworld),
        ),
        content: content,
      );
      final lunar = view.planet(MiningPlanetId.lunarFrontier);

      expect(lunar.canUnlock, isTrue);
      expect(lunar.requirements.map((requirement) => requirement.label), [
        'Homeworld sites 3/3',
        'Surveying 3',
        '190,000 cash',
      ]);
      expect(lunar.requirements.map((requirement) => requirement.isSatisfied), [
        true,
        true,
        true,
      ]);
      expect(
        lunar.requirements.map((requirement) => requirement.currentValue),
        [null, 'now LV 3', '200,000'],
      );
    });

    test('current values follow live cash and Surveying, not thresholds', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 1234567,
          technology: const TechnologyLevels(surveying: 2),
        ),
        content: content,
      );
      final lunar = view.planet(MiningPlanetId.lunarFrontier);

      expect(lunar.requirements.map((requirement) => requirement.label), [
        'Homeworld sites 0/3',
        'Surveying 3',
        '190,000 cash',
      ]);
      expect(lunar.requirements.map((requirement) => requirement.isSatisfied), [
        false,
        false,
        true,
      ]);
      expect(
        lunar.requirements.map((requirement) => requirement.currentValue),
        [null, 'now LV 2', '1.23M'],
      );
    });

    test('unlocked planets keep their gates and project live cash', () {
      final view = StarMapView.from(
        state: stateWith(
          now: now,
          cash: 0,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          sites: {
            ...commissionedSites(MiningPlanetId.homeworld),
            ...commissionedSites(MiningPlanetId.lunarFrontier),
          },
        ),
        content: content,
      );
      final mars = view.planet(MiningPlanetId.marsFrontier);

      expect(mars.isUnlocked, isTrue);
      expect(mars.requirements.map((requirement) => requirement.label), [
        'Lunar Frontier sites 3/3',
        'Surveying 5',
        '9.50M cash',
      ]);
      expect(mars.requirements.map((requirement) => requirement.isSatisfied), [
        true,
        true,
        true,
      ]);
      expect(mars.requirements.map((requirement) => requirement.currentValue), [
        null,
        'now LV 5',
        '0',
      ]);
    });

    test('a zero-cost planet invents no cash gate or current value', () {
      expect(content.planet(MiningPlanetId.homeworld).unlockCashCost, 0);
      final view = StarMapView.from(
        state: MiningSave.initial(nowUtc: now),
        content: content,
      );

      expect(view.planet(MiningPlanetId.homeworld).requirements, isEmpty);
      const requirement = StarMapRequirementView(
        label: 'Homeworld sites 3/3',
        isSatisfied: true,
      );
      expect(requirement.currentValue, isNull);
    });

    test('relaunch reads derive from final-planet mastery and busy state', () {
      MiningSave masteredSave({int relaunchCount = 0}) => stateWith(
        now: now,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: MiningPlanetId.values.toSet(),
        sites: {
          for (final id in MiningSiteId.values)
            id: progress(stage: MiningSiteStage.built, commissioned: true),
        },
      ).copyWith(relaunchCount: relaunchCount);

      // The final planet one site short of mastery keeps relaunch locked.
      final shortOneSite = StarMapView.from(
        state: masteredSave().copyWith(
          sites: {
            ...masteredSave().sites,
            MiningSiteId.osmiumCaldera: progress(stage: MiningSiteStage.built),
          },
        ),
        content: content,
      );
      expect(shortOneSite.isRelaunchUnlocked, isFalse);
      expect(shortOneSite.canRelaunch, isFalse);

      final mastered = StarMapView.from(
        state: masteredSave(),
        content: content,
      );
      expect(mastered.isRelaunchUnlocked, isTrue);
      expect(mastered.canRelaunch, isTrue);
      expect(mastered.relaunchCount, 0);
      expect(mastered.nextSaleMultiplier, 1.5);

      // Busy keeps the unlock state but disables the action.
      final busy = StarMapView.from(
        state: masteredSave(relaunchCount: 1),
        content: content,
        isBusy: true,
      );
      expect(busy.isRelaunchUnlocked, isTrue);
      expect(busy.canRelaunch, isFalse);
      expect(busy.relaunchCount, 1);
      expect(busy.nextSaleMultiplier, 2.0);
    });
  });
}
