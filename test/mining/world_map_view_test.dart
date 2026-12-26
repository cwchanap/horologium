import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/world_map_view.dart';

import '../support/mining_grid_fixtures.dart';

final _content = MiningContentRegistry.stellarMining();
final _now = DateTime.utc(2026, 12, 24);

SiteProgress _progress({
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

MiningSave _stateWith({
  Map<MiningSiteId, SiteProgress>? sites,
  Set<MiningPlanetId>? unlockedPlanetIds,
  MiningPlanetId? activePlanetId,
  TechnologyLevels? technology,
  int? cash,
}) {
  final base = MiningSave.initial(nowUtc: _now);
  return base.copyWith(
    cash: cash,
    technology: technology,
    unlockedPlanetIds: unlockedPlanetIds,
    activePlanetId: activePlanetId,
    sites: sites == null ? null : {...base.sites, ...sites},
  );
}

SiteDeckView _deckFor(MiningSave state) =>
    SiteDeckView.from(state: state, content: _content, isBusy: false);

WorldMapView _mapFor(MiningSave state) => WorldMapView.from(_deckFor(state));

WorldMapPinView _pin(WorldMapView view, MiningSiteId id) =>
    view.pins.singleWhere((pin) => pin.id == id);

final _landingSite = _content.site(MiningSiteId.landingBasin);
final _landingCell = firstPlayableCell(_landingSite);
final _landingRig = [MiningRigPlacement(tier: RigTier.t1, cell: _landingCell)];
final _landingMineIndex = _landingSite.deposits.indexOf(
  uniqueAdjacentDeposit(deposits: _landingSite.deposits, cell: _landingCell)!,
);

/// Pristine mines with the deposit [_landingRig] works marked dry and
/// refilling, so the rig counts as idle.
List<MineProgress> _minesWithDryDeposit() => [
  for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
    if (i == _landingMineIndex)
      MineProgress(
        remainingHp: 0,
        refillAtUtc: _now.add(const Duration(hours: 1)),
        everExhausted: true,
      )
    else
      const MineProgress(),
];

void main() {
  group('WorldMapView.from', () {
    test('pins every located site in authored order with its location', () {
      final view = WorldMapView.from(_deckFor(_stateWith()));

      for (final pin in view.pins) {
        expect(pin.resource, _content.site(pin.id).resource);
      }
      expect(view.mapAsset, 'assets/images/mining/maps/earth.png');
      expect(view.pins.map((pin) => pin.id), [
        MiningSiteId.landingBasin,
        MiningSiteId.carbonRidge,
        MiningSiteId.graniteCrater,
      ]);
      expect(_pin(view, MiningSiteId.landingBasin).name, 'Landing Basin');
      expect(_pin(view, MiningSiteId.landingBasin).location, (
        lon: 64.6,
        lat: 41.5,
      ));
      expect(_pin(view, MiningSiteId.carbonRidge).location, (
        lon: 19.0,
        lat: 50.2,
      ));
      expect(_pin(view, MiningSiteId.graniteCrater).location, (
        lon: 27.5,
        lat: -27.0,
      ));
      expect(() => view.pins.clear(), throwsUnsupportedError);
    });

    test('a body without a map yields no pins', () {
      final view = _mapFor(
        _stateWith(
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.lunarFrontier,
        ),
      );

      expect(view.mapAsset, isNull);
      expect(view.pins, isEmpty);
    });

    group('pin states', () {
      test('fresh save pins built, prospect and locked-by-previous-site', () {
        final deck = _deckFor(_stateWith());
        final view = WorldMapView.from(deck);

        expect(
          _pin(view, MiningSiteId.landingBasin).state,
          WorldMapPinState.built,
        );
        expect(
          _pin(view, MiningSiteId.carbonRidge).state,
          WorldMapPinState.prospect,
        );
        expect(
          _pin(view, MiningSiteId.graniteCrater).state,
          WorldMapPinState.locked,
        );
        // The lock reason stays on the underlying card data.
        expect(
          deck.cards[MiningSiteId.graniteCrater]!.waitsForSite,
          MiningSiteId.carbonRidge,
        );
      });

      test('a prospect that waits on Surveying pins locked', () {
        // Surveying -1 sits below every authored level, so Carbon Ridge —
        // whose previous site is already built — waits on Surveying 0.
        final deck = _deckFor(
          _stateWith(technology: const TechnologyLevels(surveying: -1)),
        );
        final view = WorldMapView.from(deck);

        final carbonCard = deck.cards[MiningSiteId.carbonRidge]!;
        expect(carbonCard.waitsForSite, isNull);
        expect(carbonCard.waitsForSurveyingLevel, 0);
        expect(
          _pin(view, MiningSiteId.carbonRidge).state,
          WorldMapPinState.locked,
        );
        // Granite Crater still waits on its previous site first.
        expect(
          deck.cards[MiningSiteId.graniteCrater]!.waitsForSite,
          MiningSiteId.carbonRidge,
        );
        expect(
          _pin(view, MiningSiteId.graniteCrater).state,
          WorldMapPinState.locked,
        );
      });

      test('surveyed and commissioned sites pin their own states', () {
        final view = _mapFor(
          _stateWith(
            sites: {
              MiningSiteId.carbonRidge: _progress(
                stage: MiningSiteStage.surveyed,
              ),
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                rigs: _landingRig,
              ),
            },
          ),
        );

        expect(
          _pin(view, MiningSiteId.carbonRidge).state,
          WorldMapPinState.surveyed,
        );
        final basin = _pin(view, MiningSiteId.landingBasin);
        expect(basin.state, WorldMapPinState.commissioned);
        expect(basin.alert, isNull);
      });

      test('a prospect short on cash stays a prospect', () {
        final view = _mapFor(_stateWith(cash: 0));

        expect(
          _pin(view, MiningSiteId.carbonRidge).state,
          WorldMapPinState.prospect,
        );
      });
    });

    group('pin alerts', () {
      test('a fresh save carries no alert', () {
        final view = _mapFor(_stateWith());
        for (final pin in view.pins) {
          expect(pin.alert, isNull, reason: pin.name);
        }
      });

      test('a cargo-full operational site alerts FULL', () {
        final view = _mapFor(
          _stateWith(
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
                storedAmount: 900,
                rigs: _landingRig,
              ),
            },
          ),
        );

        final pin = _pin(view, MiningSiteId.landingBasin);
        expect(pin.state, WorldMapPinState.built);
        expect(pin.alert, WorldMapPinAlert.full);
      });

      test('a commissioned site with no rigs alerts IDLE', () {
        final view = _mapFor(
          _stateWith(
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
              ),
            },
          ),
        );

        final pin = _pin(view, MiningSiteId.landingBasin);
        expect(pin.state, WorldMapPinState.commissioned);
        expect(pin.alert, WorldMapPinAlert.idle);
      });

      test('rigs parked on a dry mine alert IDLE', () {
        final view = _mapFor(
          _stateWith(
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 100,
                rigs: _landingRig,
                mines: _minesWithDryDeposit(),
              ),
            },
          ),
        );

        final pin = _pin(view, MiningSiteId.landingBasin);
        expect(pin.state, WorldMapPinState.commissioned);
        expect(pin.alert, WorldMapPinAlert.idle);
      });

      test('FULL wins when cargo is full and a rig is idle', () {
        final view = _mapFor(
          _stateWith(
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 900,
                rigs: _landingRig,
                mines: _minesWithDryDeposit(),
              ),
            },
          ),
        );

        expect(
          _pin(view, MiningSiteId.landingBasin).alert,
          WorldMapPinAlert.full,
        );
      });

      test('a built uncommissioned site with no rigs has no alert', () {
        final view = _mapFor(_stateWith());
        final pin = _pin(view, MiningSiteId.landingBasin);

        expect(pin.state, WorldMapPinState.built);
        expect(pin.alert, isNull);
      });
    });
  });
}
