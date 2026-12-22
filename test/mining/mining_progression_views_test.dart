import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_state.dart';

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
}
