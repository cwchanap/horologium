import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/star_map_view.dart';

final _content = MiningContentRegistry.stellarMining();
final _now = DateTime.utc(2026, 8, 18, 12);

SiteProgress _progress({
  MiningSiteStage stage = MiningSiteStage.prospect,
  bool commissioned = false,
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: 0,
  rigPlacements: const [],
);

MiningSave _stateWith({
  int? cash,
  TechnologyLevels? technology,
  Set<MiningPlanetId>? unlockedPlanets,
  Set<MiningPlanetId>? surveyedPlanets,
  MiningPlanetId? activePlanetId,
  Map<MiningSiteId, SiteProgress>? sites,
  int relaunchCount = 0,
}) {
  var base = MiningSave.initial(nowUtc: _now, relaunchCount: relaunchCount);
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

Map<MiningSiteId, SiteProgress> _commissioned(MiningPlanetId planetId) => {
  for (final site in _content.planet(planetId).sites)
    site.id: _progress(stage: MiningSiteStage.built, commissioned: true),
};

MiningSave _masteredSave({int relaunchCount = 0}) => _stateWith(
  technology: const TechnologyLevels(surveying: 5),
  unlockedPlanets: MiningPlanetId.values.toSet(),
  activePlanetId: MiningPlanetId.values.last,
  sites: {
    for (final planetId in MiningPlanetId.values) ..._commissioned(planetId),
  },
  relaunchCount: relaunchCount,
);

void main() {
  group('StarMapView bodies and routes', () {
    test('fresh save exposes all five bodies and their route states', () {
      final state = MiningSave.initial(nowUtc: _now);
      final view = StarMapView.from(state: state, content: _content);

      expect(view.bodies.map((body) => body.id), MiningPlanetId.values);
      expect(view.bodies.map((body) => body.state), [
        PlanetBodyState.reached,
        PlanetBodyState.detected,
        PlanetBodyState.unknown,
        PlanetBodyState.unknown,
        PlanetBodyState.unknown,
      ]);
      for (final body in view.bodies) {
        expect(body.position, _content.planet(body.id).mapPosition);
        expect(body.siteCount, 3);
      }
      expect(view.activeBodyId, MiningPlanetId.homeworld);
      expect(view.suggestedBodyId, MiningPlanetId.lunarFrontier);
      expect(view.routes.map((route) => (route.from, route.to, route.kind)), [
        (
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
          StarMapRouteKind.heldNext,
        ),
        (
          MiningPlanetId.lunarFrontier,
          MiningPlanetId.marsFrontier,
          StarMapRouteKind.unknown,
        ),
        (
          MiningPlanetId.marsFrontier,
          MiningPlanetId.ceresFrontier,
          StarMapRouteKind.unknown,
        ),
        (
          MiningPlanetId.ceresFrontier,
          MiningPlanetId.ioFrontier,
          StarMapRouteKind.unknown,
        ),
      ]);

      final homeworld = view.body(MiningPlanetId.homeworld);
      expect(homeworld.commissionedCount, 0);
      expect(homeworld.rate, 0);
      expect(homeworld.canAct, isFalse);
      expect(homeworld.blockedReason, isNull);
      expect(homeworld.requirements, isEmpty);

      final lunar = view.body(MiningPlanetId.lunarFrontier);
      expect(lunar.canAct, isFalse);
      expect(lunar.blockedReason, 'Not enough cash.');
      expect(lunar.requirements, hasLength(1));
      final survey = lunar.requirements.single;
      expect(survey.kind, StarMapRequirementKind.survey);
      expect(survey.have, 100);
      expect(survey.need, 10000);
      expect(survey.met, isFalse);
      expect(lunar.resources, isEmpty);

      final mars = view.body(MiningPlanetId.marsFrontier);
      expect(mars.canAct, isFalse);
      expect(mars.blockedReason, isNull);
      expect(mars.requirements, isEmpty);
      expect(mars.resources, isEmpty);
    });

    test('held and surveyed bodies expose their states, routes and gates', () {
      final surveyedLunar = StarMapView.from(
        state: _stateWith(
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
        ),
        content: _content,
      );
      expect(
        surveyedLunar.body(MiningPlanetId.lunarFrontier).state,
        PlanetBodyState.surveyed,
      );
      expect(surveyedLunar.routes.first.kind, StarMapRouteKind.heldNext);
      expect(
        surveyedLunar.body(MiningPlanetId.marsFrontier).state,
        PlanetBodyState.unknown,
      );

      final lunarHeld = StarMapView.from(
        state: _stateWith(
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        content: _content,
      );
      expect(
        lunarHeld.body(MiningPlanetId.lunarFrontier).state,
        PlanetBodyState.reached,
      );
      expect(
        lunarHeld.body(MiningPlanetId.marsFrontier).state,
        PlanetBodyState.detected,
      );
      expect(lunarHeld.routes.map((route) => route.kind), [
        StarMapRouteKind.heldHeld,
        StarMapRouteKind.heldNext,
        StarMapRouteKind.unknown,
        StarMapRouteKind.unknown,
      ]);

      final allHeld = StarMapView.from(
        state: _stateWith(unlockedPlanets: MiningPlanetId.values.toSet()),
        content: _content,
      );
      expect(
        allHeld.routes.every(
          (route) => route.kind == StarMapRouteKind.heldHeld,
        ),
        isTrue,
      );
      expect(
        allHeld.bodies.every((body) => body.state == PlanetBodyState.reached),
        isTrue,
      );
    });

    test(
      'surveyed requirements carry live have/need values and mastery id',
      () {
        final state = _stateWith(
          cash: 8200000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          surveyedPlanets: const {MiningPlanetId.marsFrontier},
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          },
        );
        final mars = StarMapView.from(
          state: state,
          content: _content,
        ).body(MiningPlanetId.marsFrontier);

        expect(mars.requirements.map((requirement) => requirement.kind), [
          StarMapRequirementKind.mastery,
          StarMapRequirementKind.surveying,
          StarMapRequirementKind.cash,
        ]);
        final mastery = mars.requirements[0];
        expect(mastery.masteryPlanetId, MiningPlanetId.lunarFrontier);
        expect(mastery.have, 0);
        expect(mastery.need, 3);
        expect(mastery.met, isFalse);
        final surveying = mars.requirements[1];
        expect(surveying.have, 3);
        expect(surveying.need, 5);
        expect(surveying.met, isFalse);
        final cash = mars.requirements[2];
        expect(cash.have, 8200000);
        expect(cash.need, 9500000);
        expect(cash.met, isFalse);
      },
    );

    test('a detected body exposes only its survey', () {
      final state = _stateWith(
        cash: 499999,
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      );
      final mars = StarMapView.from(
        state: state,
        content: _content,
      ).body(MiningPlanetId.marsFrontier);

      expect(mars.state, PlanetBodyState.detected);
      expect(mars.resources, isEmpty);
      expect(mars.requirements, hasLength(1));
      final survey = mars.requirements.single;
      expect(survey.kind, StarMapRequirementKind.survey);
      expect(survey.have, 499999);
      expect(survey.need, 500000);
      expect(survey.met, isFalse);
      expect(mars.blockedReason, 'Not enough cash.');
    });

    test('resource flags follow discoveredResources', () {
      final state = _stateWith(
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        surveyedPlanets: const {MiningPlanetId.marsFrontier},
        sites: {
          MiningSiteId.ochreBasin: _progress(stage: MiningSiteStage.built),
        },
      );
      final discovered = discoveredResources(_content, state.sites).toSet();
      final view = StarMapView.from(state: state, content: _content);

      for (final body in view.bodies) {
        for (final resource in body.resources) {
          expect(
            resource.isMined,
            discovered.contains(resource.resource),
            reason: '${body.name} ${resource.resource.name}',
            skip:
                body.state == PlanetBodyState.unknown ||
                    body.state == PlanetBodyState.detected
                ? 'hidden body'
                : null,
          );
        }
      }
      final mars = view.body(MiningPlanetId.marsFrontier);
      expect(mars.resources.map((resource) => resource.isMined), [
        true,
        false,
        false,
      ]);
      final homeworld = view.body(MiningPlanetId.homeworld);
      expect(homeworld.resources.map((resource) => resource.isMined), [
        true,
        false,
        false,
      ]);
    });
  });

  group('StarMapView blocked reasons and canAct', () {
    test('detected cash boundary follows the survey price', () {
      final short = StarMapView.from(
        state: _stateWith(cash: 9999),
        content: _content,
      ).body(MiningPlanetId.lunarFrontier);
      expect(short.blockedReason, 'Not enough cash.');
      expect(short.canAct, isFalse);

      final ready = StarMapView.from(
        state: _stateWith(cash: 10000),
        content: _content,
      ).body(MiningPlanetId.lunarFrontier);
      expect(ready.blockedReason, isNull);
      expect(ready.canAct, isTrue);
      expect(ready.requirements.single.met, isTrue);
    });

    test('surveyed reasons follow the controller order', () {
      final lunarHeld = {
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      };
      final marsSurveyed = _stateWith(
        cash: 0,
        technology: const TechnologyLevels(surveying: 0),
        unlockedPlanets: lunarHeld,
        surveyedPlanets: const {MiningPlanetId.marsFrontier},
      );
      expect(
        StarMapView.from(
          state: marsSurveyed,
          content: _content,
        ).body(MiningPlanetId.marsFrontier).blockedReason,
        'Commission every Lunar Frontier site first.',
      );

      final lunarMastered = _stateWith(
        cash: 0,
        technology: const TechnologyLevels(surveying: 4),
        unlockedPlanets: lunarHeld,
        surveyedPlanets: const {MiningPlanetId.marsFrontier},
        sites: _commissioned(MiningPlanetId.lunarFrontier),
      );
      expect(
        StarMapView.from(
          state: lunarMastered,
          content: _content,
        ).body(MiningPlanetId.marsFrontier).blockedReason,
        'Requires Surveying 5.',
      );

      final surveyingMet = _stateWith(
        cash: 9499999,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: lunarHeld,
        surveyedPlanets: const {MiningPlanetId.marsFrontier},
        sites: _commissioned(MiningPlanetId.lunarFrontier),
      );
      expect(
        StarMapView.from(
          state: surveyingMet,
          content: _content,
        ).body(MiningPlanetId.marsFrontier).blockedReason,
        'Not enough cash.',
      );

      final ready = _stateWith(
        cash: 9500000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: lunarHeld,
        surveyedPlanets: const {MiningPlanetId.marsFrontier},
        sites: _commissioned(MiningPlanetId.lunarFrontier),
      );
      final mars = StarMapView.from(
        state: ready,
        content: _content,
      ).body(MiningPlanetId.marsFrontier);
      expect(mars.blockedReason, isNull);
      expect(mars.canAct, isTrue);
    });

    test(
      'reached travel and busy state gate canAct without inventing reasons',
      () {
        final state = _stateWith(
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.homeworld,
        );
        final view = StarMapView.from(state: state, content: _content);
        expect(view.body(MiningPlanetId.homeworld).canAct, isFalse);
        expect(view.body(MiningPlanetId.homeworld).blockedReason, isNull);
        expect(view.body(MiningPlanetId.lunarFrontier).canAct, isTrue);
        expect(view.body(MiningPlanetId.lunarFrontier).blockedReason, isNull);

        final busy = StarMapView.from(
          state: state,
          content: _content,
          isBusy: true,
        );
        expect(busy.isBusy, isTrue);
        expect(busy.body(MiningPlanetId.lunarFrontier).blockedReason, isNull);
        expect(busy.body(MiningPlanetId.lunarFrontier).canAct, isFalse);

        final detectedBusy = StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
          isBusy: true,
        ).body(MiningPlanetId.lunarFrontier);
        expect(detectedBusy.blockedReason, isNull);
        expect(detectedBusy.canAct, isFalse);
      },
    );

    test('an unlocked body keeps its gates met even after cash drops', () {
      final state = _stateWith(
        cash: 0,
        technology: const TechnologyLevels(surveying: 3),
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: _commissioned(MiningPlanetId.homeworld),
      );
      final lunar = StarMapView.from(
        state: state,
        content: _content,
      ).body(MiningPlanetId.lunarFrontier);
      expect(lunar.requirements, hasLength(3));
      expect(
        lunar.requirements.every((requirement) => requirement.met),
        isTrue,
      );
      expect(
        lunar.requirements
            .singleWhere(
              (requirement) => requirement.kind == StarMapRequirementKind.cash,
            )
            .have,
        0,
      );
    });
  });

  group('StarMapView suggested body', () {
    test('fresh save suggests the detected successor', () {
      final view = StarMapView.from(
        state: MiningSave.initial(nowUtc: _now),
        content: _content,
      );
      expect(view.suggestedBodyId, MiningPlanetId.lunarFrontier);
    });

    test('another held unmastered body wins over a detected body', () {
      final state = _stateWith(
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.homeworld,
        sites: _commissioned(MiningPlanetId.homeworld),
      );
      final view = StarMapView.from(state: state, content: _content);
      expect(
        view.body(MiningPlanetId.lunarFrontier).state,
        PlanetBodyState.reached,
      );
      expect(
        view.body(MiningPlanetId.marsFrontier).state,
        PlanetBodyState.detected,
      );
      expect(view.suggestedBodyId, MiningPlanetId.lunarFrontier);
    });

    test('an active unmastered body does not count as another held body', () {
      final state = _stateWith(
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: _commissioned(MiningPlanetId.homeworld),
      );
      final view = StarMapView.from(state: state, content: _content);
      expect(view.suggestedBodyId, MiningPlanetId.marsFrontier);
    });

    test('surveys and detections are suggested when no other held body is '
        'unmastered', () {
      final surveyed = StarMapView.from(
        state: _stateWith(
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
          sites: _commissioned(MiningPlanetId.homeworld),
        ),
        content: _content,
      );
      expect(surveyed.suggestedBodyId, MiningPlanetId.lunarFrontier);

      final detected = StarMapView.from(
        state: _stateWith(sites: _commissioned(MiningPlanetId.homeworld)),
        content: _content,
      );
      expect(
        detected.body(MiningPlanetId.lunarFrontier).state,
        PlanetBodyState.detected,
      );
      expect(detected.suggestedBodyId, MiningPlanetId.lunarFrontier);
    });

    test('all held and mastered suggests the active body', () {
      final view = StarMapView.from(state: _masteredSave(), content: _content);
      expect(view.suggestedBodyId, MiningPlanetId.ioFrontier);
    });
  });

  group('StarMapView relaunch', () {
    test('reads derive from final-planet mastery and busy state', () {
      final mastered = _masteredSave();
      final shortOneSite = mastered.copyWith(
        sites: {
          ...mastered.sites,
          MiningSiteId.osmiumCaldera: _progress(stage: MiningSiteStage.built),
        },
      );
      final locked = StarMapView.from(state: shortOneSite, content: _content);
      expect(locked.isRelaunchUnlocked, isFalse);
      expect(locked.canRelaunch, isFalse);

      final ready = StarMapView.from(state: mastered, content: _content);
      expect(ready.isRelaunchUnlocked, isTrue);
      expect(ready.canRelaunch, isTrue);
      expect(ready.relaunchCount, 0);
      expect(ready.nextSaleMultiplier, 1.5);

      final busy = StarMapView.from(
        state: mastered,
        content: _content,
        isBusy: true,
      );
      expect(busy.isRelaunchUnlocked, isTrue);
      expect(busy.canRelaunch, isFalse);

      final second = StarMapView.from(
        state: _masteredSave(relaunchCount: 1),
        content: _content,
      );
      expect(second.relaunchCount, 1);
      expect(second.nextSaleMultiplier, 2.0);
    });
  });
}
